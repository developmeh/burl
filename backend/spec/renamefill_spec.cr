require "./spec_helper"
require "../src/burl/sync_tree"
require "../src/burl/sync_up"
require "file_utils"

# A file renamed in a copy without attachments keeps the new name alone, in
# the copy and at home. Helpers are prefixed `rn_`.

private def rn_note(db : Burl::Database) : Int64
  Burl::Notes.new(db.db).all.find! { |n| n.title == "Alpha" }.id
end

private def rn_names(db : Burl::Database) : Array(String)
  Burl::Attachments.new(db.db).list(rn_note(db)).map(&.filename).sort!
end

private def rn_add(db : Burl::Database, name : String, text : String, large : Bool = false) : Nil
  files = Burl::Attachments.new(db.db)
  id = rn_note(db)
  large ? files.add_chunked(id, name, text.to_slice) : files.add(id, name, text.to_slice)
  db.save
end

private def rn_remove(db : Burl::Database, name : String) : Nil
  files = Burl::Attachments.new(db.db)
  files.remove(files.list(rn_note(db)).find! { |a| a.filename == name })
  db.save
end

private def rn_home(&)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
    home.save
    yield home
  end
end

private def rn_copy(home : Burl::Database, stripped : Bool = true, &)
  with_scratch_path do |path|
    stripped ? home.publish_stripped_snapshot_to(path) : home.publish_snapshot_to(path)
    copy = Burl::Database.open(path)
    begin
      sleep 20.milliseconds
      yield copy, path
    ensure
      copy.close
    end
  end
end

private def rn_merge(home : Burl::Database, path : String) : Nil
  home.import_from!(path)
  home.save
end

private def rn_send(home : Burl::Database, copy : Burl::Database) : Nil
  with_scratch_path(".spool") do |spool|
    Dir.mkdir_p(spool)
    up = Burl::SyncExchange.up(copy, [] of String)
    Burl::SyncExchange.lacking(home, up, spool).each do |digest|
      File.write(File.join(spool, digest), Burl::SyncExchange.bytes_of(copy, digest).not_nil!)
    end
    pin = Burl::SyncExchange.ingest_up!(home, up)
    begin
      Burl::Import.apply_objects!(home, up, "copy", spool: spool)
      home.save
    ensure
      Burl::SyncExchange.release_up!(home, pin)
      FileUtils.rm_rf(spool)
    end
  end
end

# Sync as the app runs it: take home's tree by diff, then send.
private def rn_sync(home : Burl::Database, copy : Burl::Database) : Nil
  served = Burl::SyncExchange.root_rows(home, nil)
  Burl::Import.shared_base(copy, served.map(&.hash))
  unless home.merkle.root_hash == copy.merkle.root_hash
    plan = Burl::SyncExchange.plan_pull(copy, served, nil)
    tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
    Burl::Meetings.offered!(home, nil, tree.live, plan.held)
    with_scratch_path do |dest|
      Burl::SyncExchange.rebuild!(copy, Burl::SyncExchange::Tree.from_json(tree.to_json), plan, dest) do |hash|
        Burl::SyncExchange.bytes_of(home, hash) || raise "home has no bytes for #{hash[0, 8]}"
      end
      copy.import_from!(dest)
      Burl::SyncExchange.keep_pulled!(copy, dest)
      copy.save
    end
  end
  rn_send(home, copy) unless home.merkle.root_hash == copy.merkle.root_hash
end

private def rn_rename(db : Burl::Database, from : String, to : String) : Nil
  Burl::Verbs.find("attachment.rename").not_nil!.call(Burl::Notes.new(db.db),
    Burl::Verbs::Args.new(JSON.parse(%({"note":#{rn_note(db)},"file":"#{from}","name":"#{to}"}))))
  db.save
end

private def rn_merge_down(home : Burl::Database, copy : Burl::Database) : Nil
  with_scratch_path do |path|
    home.publish_snapshot_to(path)
    copy.import_from!(path)
    copy.save
  end
end

private def rn_road(road : String, home : Burl::Database, copy : Burl::Database, path : String) : Nil
  case road
  when "sync" then rn_sync(home, copy)
  when "send, then sync"
    rn_send(home, copy)
    rn_sync(home, copy)
  when "home's file merged into the copy, then sync"
    rn_merge_down(home, copy)
    rn_sync(home, copy)
  else
    rn_merge(home, path)
    rn_merge_down(home, copy)
  end
end

private RN_ROADS = {"sync", "send, then sync", "home's file merged into the copy, then sync",
                    "the copy's file merged into home, then back"}

describe "a file renamed in a copy" do
  {true, false}.each do |stripped|
    kind = stripped ? "without attachments" : "whole"
    RN_ROADS.each do |road|
      it "has the new name alone: copy #{kind}, by #{road}" do
        rn_home do |home|
          rn_add(home, "x.bin", "X")
          rn_copy(home, stripped: stripped) do |copy, path|
            rn_rename(copy, "x.bin", "y.bin")
            rn_road(road, home, copy, path)
            {rn_names(home), rn_names(copy)}.should eq({["y.bin"], ["y.bin"]})
          end
        end
      end
    end
  end

  {"sync", "send, then sync"}.each do |road|
    it "keeps the name the copy never showed beside the new one, by #{road}" do
      rn_home do |home|
        rn_add(home, "a.bin", "X")
        rn_add(home, "b.bin", "X")
        rn_copy(home) do |copy, path|
          rn_names(copy).should eq(["a.bin"])
          rn_rename(copy, "a.bin", "z.bin")
          rn_road(road, home, copy, path)
          {rn_names(home), rn_names(copy)}.should eq({["b.bin", "z.bin"], ["b.bin", "z.bin"]})
        end
      end
    end
  end
end

# Takes an object of the tree under `base` out of `db`, its root or the
# object of its note Alpha, as a damaged file lacks it.
private def rn_drop(db : Burl::Database, base : String, what : String) : Nil
  return unless db.merkle.object_kind(base) == "root"
  hash = what == "root" ? base : db.merkle.root_children(base).find! { |h| db.merkle.note_object(h).title == "Alpha" }
  db.db.using_connection do |conn|
    conn.exec "PRAGMA foreign_keys = OFF"
    conn.exec "INSERT INTO object_delete_allowed DEFAULT VALUES"
    conn.exec "DELETE FROM objects WHERE hash = ?", hash.hexbytes
    conn.exec "DELETE FROM object_delete_allowed"
    conn.exec "PRAGMA foreign_keys = ON"
  end
end

# The base both sides had is home's root as the copy was made. Home's file
# carries it too, so it is taken from home as well, but only once home has
# changed, or home's own tree would be the damaged one.
private def rn_unreadable(home, copy, gone : String, home_changed : Bool, &)
  base = home.merkle.root_hash
  rn_rename(copy, "x.bin", "y.bin")
  rn_add(home, "c.bin", "C") if home_changed
  unless gone == "nothing"
    rn_drop(home, base, gone) if home_changed
    rn_drop(copy, base, gone)
  end
  yield
end

# Where the base is gone from both sides the merge is refused as it reads
# the base, before anything is filled, so no case here gets that far.
describe "a file renamed in a copy whose base cannot be read" do
  { {"nothing", false}, {"nothing", true}, {"note", false} }.each do |(gone, home_changed)|
    what = home_changed ? "home changed" : "home unchanged"
    kept = home_changed ? ["c.bin", "y.bin"] : ["y.bin"]
    # An old name may come back where the base cannot say it went.
    names = gone == "nothing" ? kept : ["x.bin"] + kept

    it "merges, gone: #{gone}, #{what}" do
      rn_home do |home|
        rn_add(home, "x.bin", "X")
        rn_copy(home) do |copy, _|
          rn_unreadable(home, copy, gone, home_changed) do
            rn_merge_down(home, copy)
            rn_names(copy).should eq(names)
          end
        end
      end
    end

    it "previews, gone: #{gone}, #{what}" do
      rn_home do |home|
        rn_add(home, "x.bin", "X")
        rn_copy(home) do |copy, _|
          rn_unreadable(home, copy, gone, home_changed) do
            with_scratch_path do |path|
              home.publish_snapshot_to(path)
              copy.import_report(path).nothing_to_do.should be_false
            end
            rn_names(copy).should eq(["y.bin"])
          end
        end
      end
    end
  end

  it "shows no name of a tree it cannot read" do
    rn_home do |home|
      rn_add(home, "x.bin", "X")
      base = home.merkle.root_hash
      Burl::Import.shown_names(home.merkle, base).map(&.[2]).should eq(["x.bin"])
      Burl::Import.shown_names(home.merkle, "0" * 64).should be_empty
      rn_add(home, "c.bin", "C")
      rn_drop(home, base, "note")
      Burl::Import.shown_names(home.merkle, base).should be_empty
      rn_drop(home, base, "root")
      Burl::Import.shown_names(home.merkle, base).should be_empty
    end
  end
end

require "./spec_helper"
require "../src/burl/sync_tree"
require "../src/burl/sync_up"
require "file_utils"

# A copy without attachments shows one name per contents. Where a note holds
# the same contents in both ways, it shows the large way's name, whatever
# order the names sort in; a name it never showed is not taken off home.
# Helpers are prefixed `sn_`.

private def sn_note(db : Burl::Database) : Int64
  Burl::Notes.new(db.db).all.find! { |n| n.title == "Alpha" }.id
end

private def sn_names(db : Burl::Database) : Array(String)
  Burl::Attachments.new(db.db).list(sn_note(db)).map(&.filename).sort!
end

private def sn_add(db : Burl::Database, name : String, text : String, large : Bool = false) : Nil
  files = Burl::Attachments.new(db.db)
  id = sn_note(db)
  large ? files.add_chunked(id, name, text.to_slice) : files.add(id, name, text.to_slice)
  db.save
end

private def sn_remove(db : Burl::Database, name : String) : Nil
  files = Burl::Attachments.new(db.db)
  files.remove(files.list(sn_note(db)).find! { |a| a.filename == name })
  db.save
end

private def sn_home(&)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
    home.save
    yield home
  end
end

private def sn_copy(home : Burl::Database, stripped : Bool = true, &)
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

private def sn_merge(home : Burl::Database, path : String) : Nil
  home.import_from!(path)
  home.save
end

private def sn_send(home : Burl::Database, copy : Burl::Database) : Nil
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
private def sn_sync(home : Burl::Database, copy : Burl::Database) : Nil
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
  sn_send(home, copy) unless home.merkle.root_hash == copy.merkle.root_hash
end

# A light copy fills at its first Sync that pulls, so home has to have
# changed since the copy was made.
private def sn_filled_by_sync(home : Burl::Database, copy : Burl::Database) : Nil
  sleep 20.milliseconds
  sn_add(home, "c.bin", "C")
  sn_sync(home, copy)
end

# Syncs until both hold what they will, and checks a further Sync writes
# nothing. Their root hashes may differ: a copy holds what it filled the
# large way.
private def sn_settle(home : Burl::Database, copy : Burl::Database) : Nil
  sn_sync(home, copy)
  sn_sync(home, copy)
  roots = {home.merkle.root_hash, copy.merkle.root_hash}
  names = {sn_names(home), sn_names(copy)}
  sn_sync(home, copy)
  {home.merkle.root_hash, copy.merkle.root_hash}.should eq(roots)
  {sn_names(home), sn_names(copy)}.should eq(names)
end

private def sn_road(road : String, home : Burl::Database, copy : Burl::Database, path : String) : Nil
  case road
  when "merge" then sn_merge(home, path)
  when "send"  then sn_send(home, copy)
  else              sn_sync(home, copy)
  end
end

# {small name, large name}, in both orders.
private SN_ORDERS = { {"a.bin", "f.bin"}, {"f.bin", "a.bin"} }

# The contents arriving in the copy by something other than a merge.
private def sn_fill(db : Burl::Database, text : String) : Nil
  files = Burl::Attachments.new(db.db)
  files.fill!(files.absent_handles.find! { |h| h.content_hash == Burl::Attachments.content_digest(text.to_slice) }, text.to_slice)
  db.save
end

# X on Alpha under both names, and K, which gives a copy something else to
# hold empty.
private def sn_twice(small : String, large : String, &)
  sn_home do |home|
    sn_add(home, small, "X")
    sn_add(home, large, "X", large: true)
    sn_add(home, "k.bin", "K")
    yield home
  end
end

private def sn_all(*names : String) : Array(String)
  names.to_a.sort!
end

describe "a name a copy without attachments never showed" do
  SN_ORDERS.each do |(small, large)|
    {"merge", "send", "sync"}.each do |road|
      it "stays when the copy adds a file: small #{small}, large #{large}, by #{road}" do
        sn_twice(small, large) do |home|
          sn_copy(home) do |copy, path|
            sn_names(copy).should eq(sn_all(large, "k.bin"))
            sn_add(copy, "c.bin", "C")
            sn_road(road, home, copy, path)
          end
          sn_names(home).should eq(sn_all(small, large, "c.bin", "k.bin"))
        end
      end
    end

    {"merge", "send"}.each do |road|
      it "stays when the copy removes the shown one: small #{small}, large #{large}, by #{road}" do
        sn_twice(small, large) do |home|
          sn_copy(home) do |copy, path|
            sn_remove(copy, large)
            sn_road(road, home, copy, path)
          end
          sn_names(home).should eq(sn_all(small, "k.bin"))
        end
      end
    end

    # LOST, and known. A sync takes home's files first; no entry for these
    # contents is left to fill, so the copy never learns of the other name,
    # and after the fill it reads as a whole one.
    it "goes with the shown one when the copy removes it and syncs: small #{small}, large #{large}" do
      sn_twice(small, large) do |home|
        sn_copy(home) do |copy, _|
          sn_remove(copy, large)
          sn_sync(home, copy)
        end
        sn_names(home).should eq(["k.bin"])
      end
    end

    it "stays when the copy was filled by a rehydrate: small #{small}, large #{large}" do
      sn_twice(small, large) do |home|
        sn_copy(home) do |copy, _|
          sn_fill(copy, "X")
          sn_fill(copy, "K")
          sn_add(copy, "c.bin", "C")
          sn_send(home, copy)
        end
        sn_names(home).should eq(sn_all(small, large, "c.bin", "k.bin"))
      end
    end

    {"merge", "send"}.each do |road|
      it "stays when the copy attaches the contents again elsewhere: small #{small}, large #{large}, by #{road}" do
        sn_twice(small, large) do |home|
          beta = Burl::Notes.new(home.db).create(nil, "Beta", body: "b")
          home.save
          sn_copy(home) do |copy, path|
            Burl::Attachments.new(copy.db).add_chunked(beta.id, "r.bin", "X".to_slice)
            copy.save
            Burl::Attachments.new(copy.db).list(sn_note(copy)).find!(&.filename.==(large)).absent?.should be_false
            sn_add(copy, "c.bin", "C")
            sn_road(road, home, copy, path)
          end
          sn_names(home).should eq(sn_all(small, large, "c.bin", "k.bin"))
        end
      end
    end

    # By file merge this shape is refused, nothing written, before and after.
    {"send", "sync"}.each do |road|
      it "leaves a deleted note deleted: small #{small}, large #{large}, by #{road}" do
        sn_twice(small, large) do |home|
          beta = Burl::Notes.new(home.db).create(nil, "Beta", body: "b")
          home.save
          sn_copy(home) do |copy, path|
            Burl::Notes.new(home.db).delete(sn_note(home))
            home.save
            Burl::Notes.new(copy.db).set_body(beta.id, "b2")
            copy.save
            sn_road(road, home, copy, path)
          end
          Burl::Notes.new(home.db).all.map(&.title).should_not contain("Alpha")
        end
      end
    end

    {small, large}.each do |gone|
      kept = gone == small ? large : small

      {"home", "the filled copy"}.each do |at|
        it "#{gone == small ? "comes back" : "is gone on both"} when removed at #{at} after a sync: #{gone} of small #{small}" do
          sn_twice(small, large) do |home|
            sn_copy(home) do |copy, _|
              sn_filled_by_sync(home, copy)
              sn_names(copy).should eq(sn_all(small, large, "k.bin", "c.bin"))
              sleep 20.milliseconds
              sn_remove(at == "home" ? home : copy, gone)
              sn_settle(home, copy)
              left = gone == small ? sn_all(small, large, "k.bin", "c.bin") : sn_all(kept, "k.bin", "c.bin")
              sn_names(home).should eq(left)
              sn_names(copy).should eq(left)
            end
          end
        end
      end

      it "is gone on both when removed at home before the copy was filled: #{gone} of small #{small}" do
        sn_twice(small, large) do |home|
          sn_copy(home) do |copy, _|
            sleep 20.milliseconds
            sn_remove(home, gone)
            sn_sync(home, copy)
            sn_sync(home, copy)
            sn_names(home).should eq(sn_all(kept, "k.bin"))
          end
        end
      end

      {"merge", "send", "sync"}.each do |road|
        it "#{gone == small ? "comes back" : "is gone"} when a whole copy removes it: #{gone} of small #{small}, by #{road}" do
          sn_twice(small, large) do |home|
            sn_copy(home, stripped: false) do |copy, path|
              sn_remove(copy, gone)
              sn_road(road, home, copy, path)
            end
            sn_names(home).should eq(gone == small ? sn_all(small, large, "k.bin") : sn_all(kept, "k.bin"))
          end
        end
      end
    end

    # The two ways a removal of the small name stays.
    {"home", "the filled copy"}.each do |at|
      it "stays removed when it is removed on both: small #{small}, first at #{at}" do
        sn_twice(small, large) do |home|
          sn_copy(home) do |copy, _|
            sn_filled_by_sync(home, copy)
            sleep 20.milliseconds
            sn_remove(at == "home" ? home : copy, small)
            sn_remove(at == "home" ? copy : home, small)
            sn_settle(home, copy)
            sn_names(home).should eq(sn_all(large, "k.bin", "c.bin"))
            sn_names(copy).should eq(sn_all(large, "k.bin", "c.bin"))
          end
        end
      end

      it "stays removed when both names go and one is added again: small #{small}, at #{at}" do
        sn_twice(small, large) do |home|
          sn_copy(home) do |copy, _|
            sn_filled_by_sync(home, copy)
            sleep 20.milliseconds
            side = at == "home" ? home : copy
            sn_remove(side, small)
            sn_remove(side, large)
            sn_settle(home, copy)
            sn_names(home).should eq(sn_all("k.bin", "c.bin"))
            sn_names(copy).should eq(sn_all("k.bin", "c.bin"))
            sleep 20.milliseconds
            sn_add(side, large, "X", large: true)
            sn_settle(home, copy)
            sn_names(home).should eq(sn_all(large, "k.bin", "c.bin"))
            sn_names(copy).should eq(sn_all(large, "k.bin", "c.bin"))
          end
        end
      end
    end

    # A large file of the same contents on another note hides nothing here.
    {"merge", "send", "sync"}.each do |road|
      it "does go when the copy showed it and removed it, by #{road}: #{small}" do
        sn_home do |home|
          other = Burl::Notes.new(home.db).create(nil, "Beta", body: "b")
          Burl::Attachments.new(home.db).add_chunked(other.id, "z.bin", "X".to_slice)
          sn_add(home, small, "X")
          sn_add(home, "k.bin", "K")
          sn_copy(home) do |copy, path|
            sn_remove(copy, small)
            sn_road(road, home, copy, path)
          end
          sn_names(home).should eq(["k.bin"])
        end
      end
    end
  end
end

describe "two whole notebooks with one small file under two names" do
  {false, true}.each do |large_elsewhere|
    {"a.bin", "b.bin"}.each do |gone|
      {"home", "the computer"}.each do |at|
        it "keeps a removal of #{gone} at #{at}, large file elsewhere: #{large_elsewhere}" do
          sn_home do |home|
            sn_add(home, "a.bin", "X")
            sn_add(home, "b.bin", "X")
            sn_add(home, "z.bin", "Z", large: true) if large_elsewhere
            sn_copy(home, stripped: false) do |copy, _|
              sn_remove(at == "home" ? home : copy, gone)
              sn_sync(home, copy)
              sn_sync(home, copy)
              left = ["a.bin", "b.bin"] - [gone]
              left << "z.bin" if large_elsewhere
              sn_names(home).should eq(left)
              sn_names(copy).should eq(left)
            end
          end
        end
      end
    end
  end
end

# Home has `base` (name, large?) of one contents on Alpha and K; a copy,
# whole or without attachments, does `change` and sends.
private def sn_row(base : Array({String, Bool}), stripped : Bool, left : Array(String), &change : Burl::Database ->)
  sn_home do |home|
    base.each { |(name, large)| sn_add(home, name, "X", large: large) }
    sn_add(home, "k.bin", "K")
    sn_copy(home, stripped: stripped) do |copy, _|
      change.call(copy)
      sn_send(home, copy)
    end
    sn_names(home).should eq((left + ["k.bin"]).sort!)
  end
end

# The table in plan 3035, "when a merge keeps a name the other side lacks".
# R1 is "stays when the copy adds a file", R4 "two whole notebooks", R7
# "stays when the copy removes the shown one", R9 "does go when the copy
# showed it and removed it".
describe "a small name the other side lacks, by what that side shows" do
  it "R2: goes when it shows the contents large and the base had no other name" do
    sn_row([{"a.bin", false}], false, ["f.bin"]) do |copy|
      sn_remove(copy, "a.bin")
      sn_add(copy, "f.bin", "X", large: true)
    end
  end

  it "R3: stays when it shows a small name and a large one" do
    sn_row([{"a.bin", false}, {"b.bin", false}, {"f.bin", true}], false, ["a.bin", "b.bin", "f.bin"]) do |copy|
      sn_remove(copy, "b.bin")
    end
  end

  {false, true}.each do |filled|
    it "R5: stays as the later of two small names, the shown one removed, filled: #{filled}" do
      sn_row([{"a.bin", false}, {"b.bin", false}], true, ["b.bin"]) do |copy|
        if filled
          sn_fill(copy, "X")
          sn_fill(copy, "K")
        end
        sn_remove(copy, "a.bin")
      end
    end
  end

  it "R6: goes with the other when a whole notebook removes both small names" do
    sn_row([{"a.bin", false}, {"b.bin", false}], false, [] of String) do |copy|
      sn_remove(copy, "a.bin")
      sn_remove(copy, "b.bin")
    end
  end

  it "R8: goes with the large name when a whole notebook removes both" do
    sn_row([{"a.bin", false}, {"f.bin", true}], false, [] of String) do |copy|
      sn_remove(copy, "a.bin")
      sn_remove(copy, "f.bin")
    end
  end
end

require "./spec_helper"
require "file_utils"

# A file that left a note for another note is no edit of the note it left,
# so it does not bring that note back when another computer deleted it for
# good. Helpers are prefixed `mvo_`.

private MVO_F = "moved words".to_slice
private MVO_G = "other words".to_slice
private MVO_E = "extra words".to_slice

# A home and two computers, `A` and `B`, each a copy of it. Paired ones
# sign and are known by a key; the others type a code.
private class MvoWorld
  getter home : Burl::Database

  def initialize(@dir : String, @paired : Bool, bare : Bool, &seed : Burl::Database ->)
    mvo_be('H')
    @home = Burl::Database.create(File.join(@dir, "h.burl"))
    notes = Burl::Notes.new(@home.db)
    notes.create(nil, "One", body: "one")
    notes.create(nil, "Two", body: "two")
    mvo_attach(@home, "One", "f.bin", MVO_F)
    mvo_attach(@home, "Two", "g.bin", MVO_G)
    seed.call(@home)
    @home.save
    @computers = {} of Char => Burl::Database
    @theirs = {} of Char => String
    {'A', 'B'}.each do |x|
      path = File.join(@dir, "#{x}.burl")
      mvo_be('H')
      bare ? @home.publish_stripped_snapshot_to(path) : @home.publish_snapshot_to(path)
      mvo_be(x)
      @computers[x] = Burl::Database.open(path)
    end
  end

  def close : Nil
    @computers.each_value(&.close)
    @home.close
  end

  def db(x : Char) : Burl::Database
    x == 'H' ? @home : @computers[x]
  end

  def on(x : Char, &) : Nil
    sleep 20.milliseconds
    mvo_be(x)
    yield db(x)
    db(x).save
  end

  def sync(x : Char) : Nil
    pull(x)
    send_up(x)
  end

  private def key(x : Char) : String?
    "SHA256:#{x.to_s * 43}" if @paired
  end

  private def answered(x : Char) : Array(Burl::SyncExchange::RootRow)
    mvo_be('H')
    Burl::SyncExchange.root_rows(@home, key(x))
  end

  private def pull(x : Char) : Nil
    a = db(x)
    served = answered(x)
    mvo_be(x)
    Burl::Import.shared_base(a, served.map(&.hash))
    live = @home.merkle.root_hash
    return if {@theirs[x]?, a.merkle.root_hash}.includes?(live)
    plan = Burl::SyncExchange.plan_pull(a, served, key('H'))
    mvo_be('H')
    tree = Burl::SyncExchange.tree_down(@home, plan.want, plan.held)
    Burl::Meetings.offered!(@home, key(x), tree.live, plan.held)
    wire = tree.to_json
    mvo_be(x)
    path = File.join(@dir, "pulled.burl")
    Burl::SyncExchange.rebuild!(a, Burl::SyncExchange::Tree.from_json(wire), plan, path) do |hash|
      Burl::SyncExchange.bytes_of(@home, hash) || raise "home has no bytes for #{hash[0, 8]}"
    end
    begin
      a.import_from!(path)
      Burl::SyncExchange.keep_pulled!(a, path)
      a.save
    ensure
      {"", "-wal", "-shm"}.each { |s| File.delete?("#{path}#{s}") }
    end
    @theirs[x] = live
  end

  private def send_up(x : Char) : Nil
    a = db(x)
    named = answered(x).map(&.hash)
    mvo_be(x)
    Burl::Import.shared_base(a, named, "Nothing was sent")
    return if Burl::Proposals.waiting_from(a, named) > 0
    mine = a.merkle.root_hash
    return if @home.merkle.root_hash == mine
    begin
      Burl::Identity::RootSign.sign_live!(a)
    rescue Exception
    end
    held = named.uniq.select { |hash| a.merkle.object_kind(hash) }
    wire = Burl::SyncExchange.up(a, held).to_json
    mvo_be('H')
    up = Burl::SyncExchange::Up.from_json(wire)
    spool = File.join(@dir, "spool")
    Dir.mkdir_p(spool)
    Burl::SyncExchange.lacking(@home, up, spool).each do |digest|
      File.write(File.join(spool, digest), Burl::SyncExchange.bytes_of(a, digest).not_nil!)
    end
    pin = Burl::SyncExchange.ingest_up!(@home, up)
    begin
      merged = Burl::Import.apply_objects!(@home, up, "computer", spool: spool, peer: key(x))
    ensure
      FileUtils.rm_rf(spool)
      Burl::SyncExchange.release_up!(@home, pin)
    end
    @home.save unless merged.nothing_to_do
    mvo_be(x)
    key('H').try { |known| Burl::Meetings.sent!(a, known, up.root) }
    @theirs[x] = mine if merged.merged_root == mine
  end
end

private def mvo_be(who : Char) : Nil
  ENV["BURL_DEVICE_ID"] = {'H' => "1", 'A' => "2", 'B' => "3"}[who] * 32
end

private def mvo_note(db : Burl::Database, title : String) : Burl::Note?
  Burl::Notes.new(db.db).all.find { |n| n.title == title }
end

private def mvo_id(db : Burl::Database, title : String) : Int64
  mvo_note(db, title).not_nil!.id
end

private def mvo_attach(db : Burl::Database, title : String, name : String, bytes : Bytes) : Nil
  Burl::Attachments.new(db.db).add(mvo_id(db, title), name, bytes)
end

private def mvo_file(db : Burl::Database, title : String, name : String) : Burl::Attachment
  Burl::Attachments.new(db.db).list(mvo_id(db, title)).find! { |a| a.filename == name }
end

private def mvo_move(db : Burl::Database, name : String, from : String, to : String) : Nil
  Burl::Attachments.new(db.db).move(mvo_file(db, from, name), mvo_id(db, to))
end

private def mvo_detach(db : Burl::Database, title : String, name : String) : Nil
  Burl::Attachments.new(db.db).remove(mvo_file(db, title, name))
end

private def mvo_purge(db : Burl::Database, title : String) : Nil
  notes = Burl::Notes.new(db.db)
  id = mvo_id(db, title)
  Burl::Deleted.trash!(notes, id)
  Burl::Deleted.purge!(notes, id)
end

# The titles of the notes that list a file called `name`.
private def mvo_listed(db : Burl::Database, name : String) : Array(String)
  files = Burl::Attachments.new(db.db)
  Burl::Notes.new(db.db).all.select { |n| files.list(n.id).any? { |a| a.filename == name } }.map(&.title).sort!
end

private def mvo_bytes?(db : Burl::Database, bytes : Bytes) : Bool
  files = Burl::Attachments.new(db.db)
  Burl::Notes.new(db.db).all.any? do |n|
    files.list(n.id).any? { |a| !a.absent? && files.open_bytes(a) == bytes }
  end
end

private def mvo_state(world : MvoWorld) : Array({String, Array(String)})
  {'H', 'A', 'B'}.map do |x|
    db = world.db(x)
    shown = Burl::Notes.new(db.db).all.map do |n|
      "#{n.title}:#{Burl::Attachments.new(db.db).list(n.id).map(&.filename).sort!.join(',')}"
    end
    {db.merkle.root_hash, shown.sort!}
  end.to_a
end

# `A` does `deleter`, `B` does `mover`, both before either syncs; `first`
# syncs, then each in turn until nothing more moves, and a further round
# must write nothing.
private def mvo_run(paired : Bool, bare : Bool, first : Char,
                    seed : Burl::Database ->, deleter : Burl::Database ->,
                    mover : Burl::Database ->, &)
  was = ENV["BURL_DEVICE_ID"]?
  dir = File.tempname("burl-movedoff")
  Dir.mkdir_p(dir)
  world = MvoWorld.new(dir, paired, bare) { |db| seed.call(db) }
  begin
    world.on('A') { |db| deleter.call(db) }
    world.on('B') { |db| mover.call(db) }
    second = first == 'A' ? 'B' : 'A'
    3.times do
      world.sync(first)
      world.sync(second)
    end
    before = mvo_state(world)
    world.sync(first)
    world.sync(second)
    mvo_state(world).should eq(before)
    yield world
  ensure
    world.close
    FileUtils.rm_rf(dir)
    was ? (ENV["BURL_DEVICE_ID"] = was) : ENV.delete("BURL_DEVICE_ID")
  end
end

private MVO_NO_SEED = ->(_db : Burl::Database) : Nil { }

private MVO_MOVE = ->(db : Burl::Database) : Nil { mvo_move(db, "f.bin", "One", "Two") }

private MVO_MOVE_AND_DELETE = ->(db : Burl::Database) : Nil do
  mvo_move(db, "f.bin", "One", "Two")
  mvo_purge(db, "One")
end

private MVO_DELETE = ->(db : Burl::Database) : Nil { mvo_purge(db, "One") }

describe "a file moved off a note another computer deleted for good" do
  {true, false}.each do |paired|
    {false, true}.each do |bare|
      {'A', 'B'}.each do |first|
        how = "#{paired ? "paired" : "typed code"}, #{bare ? "without attachments" : "whole"}, " \
              "#{first == 'A' ? "the deleting computer" : "the other"} syncs first"

        # In a copy without attachments that syncs after the other, the
        # pull is refused after most deletions, whatever moved. Those
        # orders are left out.
        refused = bare && first == 'A'

        {true, false}.each do |moved_too|
          next if refused && !moved_too
          it "leaves the note deleted, the deleter #{moved_too ? "having moved the file too" : "not having moved it"}: #{how}" do
            deleter = moved_too ? MVO_MOVE_AND_DELETE : MVO_DELETE
            mvo_run(paired, bare, first, MVO_NO_SEED, deleter, MVO_MOVE) do |world|
              {'H', 'A', 'B'}.each do |x|
                mvo_note(world.db(x), "One").should be_nil
                mvo_listed(world.db(x), "f.bin").should eq(["Two"])
              end
              mvo_bytes?(world.home, MVO_F).should be_true
            end
          end
        end

        unless refused
          it "keeps the file listed when the note it moved to is deleted for good too: #{how}" do
            deleter = ->(db : Burl::Database) : Nil do
              mvo_purge(db, "One")
              mvo_purge(db, "Two")
            end
            mvo_run(paired, bare, first, MVO_NO_SEED, deleter, MVO_MOVE) do |world|
              {'H', 'A', 'B'}.each { |x| mvo_listed(world.db(x), "f.bin").should_not be_empty }
            end
          end

          it "keeps the file listed when only the note it moved to is deleted for good: #{how}" do
            deleter = ->(db : Burl::Database) : Nil { mvo_purge(db, "Two") }
            mvo_run(paired, bare, first, MVO_NO_SEED, deleter, MVO_MOVE) do |world|
              {'H', 'A', 'B'}.each { |x| mvo_listed(world.db(x), "f.bin").should_not be_empty }
            end
          end

          it "keeps the note when its text was edited as well: #{how}" do
            mover = ->(db : Burl::Database) : Nil do
              mvo_move(db, "f.bin", "One", "Two")
              Burl::Notes.new(db.db).set_body(mvo_id(db, "One"), "one, edited")
            end
            mvo_run(paired, bare, first, MVO_NO_SEED, MVO_DELETE, mover) do |world|
              {'H', 'A', 'B'}.each do |x|
                mvo_note(world.db(x), "One").should_not be_nil
                mvo_listed(world.db(x), "f.bin").should eq(["Two"])
              end
            end
          end

          it "keeps the note when another file was detached from it: #{how}" do
            seed = ->(db : Burl::Database) : Nil { mvo_attach(db, "One", "e.bin", MVO_E) }
            mover = ->(db : Burl::Database) : Nil do
              mvo_move(db, "f.bin", "One", "Two")
              mvo_detach(db, "One", "e.bin")
            end
            mvo_run(paired, bare, first, seed, MVO_DELETE, mover) do |world|
              {'H', 'A', 'B'}.each do |x|
                mvo_note(world.db(x), "One").should_not be_nil
                mvo_listed(world.db(x), "f.bin").should eq(["Two"])
                mvo_listed(world.db(x), "e.bin").should be_empty
              end
            end
          end
        end

        it "keeps the note a file was only detached from: #{how}" do
          mover = ->(db : Burl::Database) : Nil { mvo_detach(db, "One", "f.bin") }
          mvo_run(paired, bare, first, MVO_NO_SEED, MVO_DELETE, mover) do |world|
            {'H', 'A', 'B'}.each { |x| mvo_note(world.db(x), "One").should_not be_nil }
          end
        end

        # Every note that listed the file is deleted by hand, so nothing is
        # held back by its having been taken off the first one.
        it "leaves both notes deleted when the second already held the same file: #{how}" do
          seed = ->(db : Burl::Database) : Nil { mvo_attach(db, "Two", "f.bin", MVO_F) }
          deleter = ->(db : Burl::Database) : Nil do
            mvo_purge(db, "One")
            mvo_purge(db, "Two")
          end
          mover = ->(db : Burl::Database) : Nil { mvo_detach(db, "One", "f.bin") }
          mvo_run(paired, bare, first, seed, deleter, mover) do |world|
            {'H', 'A', 'B'}.each do |x|
              mvo_note(world.db(x), "One").should be_nil
              mvo_note(world.db(x), "Two").should be_nil
            end
          end
        end unless refused

        unless refused
          # An archived note is read-only, so the file moves in first.
          it "leaves the note deleted when the file moved to a note that was then archived: #{how}" do
            seed = ->(db : Burl::Database) : Nil { Burl::Notes.new(db.db).create(nil, "Three", body: "three") }
            mover = ->(db : Burl::Database) : Nil do
              mvo_move(db, "f.bin", "One", "Three")
              Burl::Archive.archive!(Burl::Notes.new(db.db), mvo_id(db, "Three"))
            end
            mvo_run(paired, bare, first, seed, MVO_DELETE, mover) do |world|
              {'H', 'A', 'B'}.each do |x|
                mvo_note(world.db(x), "One").should be_nil
                mvo_listed(world.db(x), "f.bin").should eq(["Three"])
              end
            end
          end

          # The other computer is asked about the note, and holds its send
          # until that is answered. The file is listed through both answers.
          {true, false}.each do |taken|
            it "keeps the file listed when it moved to a note that then went under Deleted, " \
               "the question #{taken ? "taken" : "turned down"}: #{how}" do
              seed = ->(db : Burl::Database) : Nil { Burl::Notes.new(db.db).create(nil, "Three", body: "three") }
              mover = ->(db : Burl::Database) : Nil do
                mvo_move(db, "f.bin", "One", "Three")
                Burl::Deleted.trash!(Burl::Notes.new(db.db), mvo_id(db, "Three"))
              end
              mvo_run(paired, bare, first, seed, MVO_DELETE, mover) do |world|
                mvo_listed(world.db('B'), "f.bin").should_not be_empty
                {'H', 'B'}.each do |x|
                  world.on(x) do |db|
                    Burl::Conflicts.pending(db).each do |row|
                      taken ? Burl::Proposals.accept!(db, row.id) : Burl::Proposals.decline!(db, row.id)
                    end
                  end
                end
                2.times do
                  world.sync('B')
                  world.sync('A')
                end
                {'H', 'A', 'B'}.each { |x| mvo_listed(world.db(x), "f.bin").should_not be_empty }
              end
            end
          end
        end
      end
    end
  end
end

# The control: home itself deletes, and there is one computer.
describe "a file moved off a note home deleted for good" do
  {true, false}.each do |paired|
    {false, true}.each do |bare|
      {true, false}.each do |moved_too|
        next if bare && !moved_too
        it "leaves the note deleted, home #{moved_too ? "having moved the file too" : "not having moved it"}: " \
           "#{paired ? "paired" : "typed code"}, #{bare ? "without attachments" : "whole"}" do
          was = ENV["BURL_DEVICE_ID"]?
          dir = File.tempname("burl-movedoff")
          Dir.mkdir_p(dir)
          world = MvoWorld.new(dir, paired, bare) { |_| }
          begin
            world.on('H') { |db| (moved_too ? MVO_MOVE_AND_DELETE : MVO_DELETE).call(db) }
            world.on('B') { |db| MVO_MOVE.call(db) }
            3.times { world.sync('B') }
            {'H', 'B'}.each do |x|
              mvo_note(world.db(x), "One").should be_nil
              mvo_listed(world.db(x), "f.bin").should eq(["Two"])
            end
          ensure
            world.close
            FileUtils.rm_rf(dir)
            was ? (ENV["BURL_DEVICE_ID"] = was) : ENV.delete("BURL_DEVICE_ID")
          end
        end
      end
    end
  end
end

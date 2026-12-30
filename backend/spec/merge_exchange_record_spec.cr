require "./spec_helper"
require "file_utils"

# A computer that types a code merges home's whole notebook after another
# computer has synced, whether it types a code or is paired. Helpers are prefixed `mxr_`.

private MXR_F = "absent words".to_slice
private MXR_G = "other words".to_slice

# A home and two computers, `A` and `B`, each a copy of it. Paired ones
# sign and are known by a key; the others type a code.
private class MxrWorld
  getter home : Burl::Database

  def initialize(@dir : String, @paired : Bool, bare : Bool, &seed : Burl::Database ->)
    mxr_be('H')
    @home = Burl::Database.create(File.join(@dir, "h.burl"))
    notes = Burl::Notes.new(@home.db)
    notes.create(nil, "One", body: "one")
    notes.create(nil, "Two", body: "two")
    mxr_attach(@home, "One", "f.bin", MXR_F)
    mxr_attach(@home, "Two", "g.bin", MXR_G)
    seed.call(@home)
    @home.save
    @computers = {} of Char => Burl::Database
    @theirs = {} of Char => String
    {'A', 'B'}.each do |x|
      path = File.join(@dir, "#{x}.burl")
      mxr_be('H')
      bare ? @home.publish_stripped_snapshot_to(path) : @home.publish_snapshot_to(path)
      mxr_be(x)
      @computers[x] = Burl::Database.open(path)
    end
  end

  def swap(x : Char, path : String) : Nil
    mxr_be(x)
    @computers[x].close
    @computers[x] = Burl::Database.open(path)
  end

  def file_of(x : Char) : String
    File.join(@dir, "#{x}.burl")
  end

  def home_file : String
    path = File.tempname("home-whole", ".burl", dir: @dir)
    mxr_be('H')
    @home.publish_snapshot_to(path)
    path
  end

  def reopen(x : Char) : Nil
    @computers[x].close
    mxr_be(x)
    @computers[x] = Burl::Database.open(file_of(x))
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
    mxr_be(x)
    yield db(x)
    db(x).save
  end

  # One half of a Sync alone, saying how it went.
  def pulled(x : Char) : String
    pull(x)
    "ok"
  rescue ex : Burl::Checkout::Error
    "refused"
  end

  def sent(x : Char) : Nil
    send_up(x)
  end

  # A new copy from home as it stands now, as `x`.
  def recopy(x : Char, bare : Bool) : Nil
    path = File.tempname("#{x}-new", ".burl", dir: @dir)
    mxr_be('H')
    bare ? @home.publish_stripped_snapshot_to(path) : @home.publish_snapshot_to(path)
    mxr_be(x)
    @computers[x].close
    @computers[x] = Burl::Database.open(path)
    @theirs.delete(x)
  end

  def sync(x : Char) : Nil
    pull(x)
    send_up(x)
  end

  private def key(x : Char) : String?
    "SHA256:#{x.to_s * 43}" if @paired
  end

  private def answered(x : Char) : Array(Burl::SyncExchange::RootRow)
    mxr_be('H')
    Burl::SyncExchange.root_rows(@home, key(x))
  end

  private def pull(x : Char) : Nil
    a = db(x)
    served = answered(x)
    mxr_be(x)
    Burl::Import.shared_base(a, served.map(&.hash))
    live = @home.merkle.root_hash
    return if {@theirs[x]?, a.merkle.root_hash}.includes?(live)
    plan = Burl::SyncExchange.plan_pull(a, served, key('H'))
    mxr_be('H')
    tree = Burl::SyncExchange.tree_down(@home, plan.want, plan.held)
    Burl::Meetings.offered!(@home, key(x), tree.live, plan.held)
    wire = tree.to_json
    mxr_be(x)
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
    mxr_be(x)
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
    mxr_be('H')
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
    mxr_be(x)
    key('H').try { |known| Burl::Meetings.sent!(a, known, up.root) }
    @theirs[x] = mine if merged.merged_root == mine
  end
end

private def mxr_be(who : Char) : Nil
  ENV["BURL_DEVICE_ID"] = {'H' => "1", 'A' => "2", 'B' => "3"}[who] * 32
end

private def mxr_id(db : Burl::Database, title : String) : Int64
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }.id
end

private def mxr_attach(db : Burl::Database, title : String, name : String, bytes : Bytes) : Nil
  Burl::Attachments.new(db.db).add(mxr_id(db, title), name, bytes)
end

private def mxr_files(db : Burl::Database, title : String) : Array(Burl::Attachment)
  Burl::Attachments.new(db.db).list(mxr_id(db, title))
end

private def mxr_names(db : Burl::Database, title : String) : Array(String)
  mxr_files(db, title).map(&.filename).sort!
end

# `A` is a whole copy. `B` edits and syncs, then `A` merges home's whole
# notebook from a file.
private def mxr_world(paired : Bool, &)
  was = ENV["BURL_DEVICE_ID"]?
  dir = File.tempname("burl-mxr")
  Dir.mkdir_p(dir)
  world = MxrWorld.new(dir, paired, false) { |_| }
  begin
    yield world, dir
  ensure
    world.close
    FileUtils.rm_rf(dir)
    was ? (ENV["BURL_DEVICE_ID"] = was) : ENV.delete("BURL_DEVICE_ID")
  end
end

private def mxr_merge(world : MxrWorld) : Nil
  source = world.home_file
  mxr_be('A')
  world.db('A').import_from!(source)
  world.db('A').save
end

private def mxr_bodies(db : Burl::Database) : Array(String)
  Burl::Notes.new(db.db).all.map { |n| "#{n.title}: #{n.body}" }.sort!
end

{false, true}.each do |paired|
  describe "a whole notebook merged from a file after another computer synced, #{paired ? "paired" : "with a code"}" do
    it "takes what the other computer wrote" do
      mxr_world(paired) do |world, _|
        world.on('B') { |db| Burl::Notes.new(db.db).set_body(mxr_id(db, "Two"), "two, by B") }
        world.sync('B')
        mxr_merge(world)
        mxr_bodies(world.db('A')).should eq(mxr_bodies(world.home))
        {"One", "Two"}.each { |title| mxr_names(world.db('A'), title).should eq(mxr_names(world.home, title)) }
      end
    end

    it "keeps the bytes of a file home only names" do
      mxr_world(paired) do |world, dir|
        path = File.join(dir, "bare-b.burl")
        mxr_be('H')
        world.home.publish_stripped_snapshot_to(path)
        world.swap('B', path)
        world.on('H') do |db|
          id = mxr_id(db, "One")
          Burl::Deleted.trash!(Burl::Notes.new(db.db), id)
          Burl::Deleted.purge!(Burl::Notes.new(db.db), id)
        end
        world.on('B') { |db| Burl::Attachments.new(db.db).move(mxr_files(db, "One").first, mxr_id(db, "Two")) }
        world.sync('B')
        mxr_merge(world)
        mxr_names(world.db('A'), "Two").should eq(["f.bin", "g.bin"])
        Burl::Notes.new(world.db('A').db).all.map(&.title).should_not contain("One")
        mxr_files(world.db('A'), "Two").map(&.absent?).should eq([false, false])
      end
    end
  end
end

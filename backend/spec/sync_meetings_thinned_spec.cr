require "./spec_helper"
require "../src/burl/serve"

# Where two computers last met, second part: a send by a typed code with no
# fetch before it, a sent state the sender thinned away since, and a home whose
# clock ran ahead before the copy was made (plan 2622). Helpers are prefixed
# `smq_`, since every backend spec shares one binary.

private SMQ_OLD = (1..6).map { |i| "old #{i}" }

# Notebooks on several computers. Any of them can be home for a sync.
private class SmqFleet
  getter files = {} of String => Burl::Database
  # The key a computer signs with: its name, unless two files share one.
  getter keys = {} of String => String

  def initialize(first : Burl::Database)
    @files["a"] = first
    @paths = [] of String
  end

  def close : Nil
    @files.each { |name, file| file.close unless name == "a" }
    @paths.each { |path| FileUtils.rm_rf(path) }
  end

  # A whole copy of `from`'s notebook, now the one `name` has open.
  def copy(name : String, from : String) : Nil
    open(name, save_as(from))
  end

  def save_as(name : String) : String
    path = File.tempname("burl-smq", ".burl")
    @files[name].publish_snapshot_to(path)
    @paths << path
    path
  end

  def open(name : String, path : String) : Nil
    @files[name]?.try { |file| file.close unless name == "a" }
    @files[name] = Burl::Database.open(path)
  end

  # As burl does it hours later: of the states of ten minutes only the newest
  # stays.
  def thin(name : String) : Nil
    later = (Time.utc + 3.hours).to_s("%Y-%m-%dT%H:%M:%S.%LZ")
    @files[name].merkle.prune_checkpoints!(48, 365, 3650, now: later).should be > 0
  end

  def key(name : String) : String
    @keys[name]? || name
  end

  # `name` fetches from `home`, up to the point where its merge would begin.
  def pull(name : String, home : String, into : String, signed : Bool = true) : Nil
    sleep 2.milliseconds
    mine, theirs = @files[name], @files[home]
    signer = signed ? key(name) : nil
    plan = Burl::SyncExchange.plan_pull(mine, Burl::SyncExchange.root_rows(theirs, signer), signed ? key(home) : nil)
    tree = Burl::SyncExchange.tree_down(theirs, plan.want, plan.held)
    Burl::Meetings.offered!(theirs, signer, tree.live, plan.held)
    Burl::SyncExchange.rebuild!(mine, tree, plan, into) { |hash| raise "fetched #{hash}" }
  end

  def merge(name : String, pulled : String) : Nil
    sleep 2.milliseconds
    mine = @files[name]
    mine.import_from!(pulled).conflict_count.should eq(0)
    Burl::SyncExchange.keep_pulled!(mine, pulled)
    mine.save
  end

  def fetch_and_merge(name : String, home : String, signed : Bool = true) : Nil
    with_scratch_path do |pulled|
      pull(name, home, pulled, signed)
      merge(name, pulled)
    end
  end

  def send(name : String, home : String, signed : Bool = true, breaks : Bool = false) : Nil
    sleep 2.milliseconds
    mine, theirs = @files[name], @files[home]
    signer = signed ? key(name) : nil
    up = Burl::SyncExchange.up(mine, Burl::SyncExchange.plan_pull(mine, Burl::SyncExchange.root_rows(theirs, signer)).held)
    pin = Burl::SyncExchange.ingest_up!(theirs, up)
    begin
      Burl::Import.apply_objects!(theirs, up, name, peer: signer).conflict_count.should eq(0) unless breaks
    ensure
      Burl::SyncExchange.release_up!(theirs, pin)
    end
    Burl::Meetings.sent!(mine, key(home), up.root) if signed && !breaks
    theirs.save
  end

  # A click on Sync at `name`, with `home` the computer it syncs with.
  def sync(name : String, home : String, signed : Bool = true) : Nil
    fetch_and_merge(name, home, signed)
    send(name, home, signed)
  end

  def lines(name : String) : Array(String)
    Burl::Notes.new(@files[name].db).blocks.of(id(name)).map(&.text)
  end

  def add(name : String, text : String, under : String = "old 3") : Nil
    edit(name) { |all| all.insert(all.index! { |line| line[1] == under } + 1, {nil.as(String?), text}) }
  end

  def delete(name : String, text : String) : Nil
    lines(name).should contain(text) # the control: it did arrive
    edit(name, &.reject { |line| line[1] == text })
  end

  private def edit(name : String, & : Array({String?, String}) -> Array({String?, String})) : Nil
    sleep 2.milliseconds
    notes = Burl::Notes.new(@files[name].db)
    kept = notes.blocks.of(id(name)).map { |block| {block.stable_id.as(String?), block.text} }
    notes.set_body_lines(id(name), yield kept)
    @files[name].save
  end

  private def id(name : String) : Int64
    @files[name].db.query_one("SELECT id FROM notes WHERE title = 'P'", as: Int64)
  end

  # Every computer named in `syncs` shows `lines`, also after two more rounds.
  def settled(lines : Array(String), *syncs : {String, String}, line = __LINE__) : Nil
    names = syncs.to_a.flat_map(&.to_a).uniq!
    3.times do
      names.each { |name| {name, lines(name)}.should eq({name, lines}), line: line }
      syncs.each { |(name, home)| sync(name, home) }
    end
  end
end

# a, and a copy of it on b (and on c when asked), after one sync each.
private def smq_fleet(third : Bool = false, & : SmqFleet ->) : Nil
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "P", body: SMQ_OLD.join('\n'))
    home.save
    fleet = SmqFleet.new(home)
    begin
      others = third ? ["b", "c"] : ["b"]
      others.each { |name| fleet.copy(name, "a") }
      others.each do |name|
        fleet.add(name, "first #{name}", under: "old 6")
        fleet.sync(name, "a")
      end
      yield fleet
    ensure
      fleet.close
    end
  end
end

private SMQ_ONE = SMQ_OLD + ["first b"]

describe Burl::Meetings, "when what was sent was thinned away, or sent by a typed code (plan 2622, OLDBASE)" do
  {"a", "b"}.each do |deleter|
    it "keeps a line deleted on #{deleter} that was sent by a typed code with no fetch before it" do
      smq_fleet do |fleet|
        fleet.add("b", "new")
        fleet.send("b", "a", signed: false)
        fleet.delete(deleter, "new")
        fleet.sync("b", "a")
        fleet.settled(SMQ_ONE, {"b", "a"})
      end
    end
  end

  # b goes on writing after the sync, and hours later keeps only the newest
  # state of those minutes. Home still has the state that b sent.
  it "keeps a line deleted at home when the sender thinned away the state it sent" do
    smq_fleet do |fleet|
      fleet.add("b", "new")
      fleet.sync("b", "a")
      fleet.add("b", "more", under: "old 1")
      fleet.thin("b")
      fleet.delete("a", "new")
      fleet.sync("b", "a")
      fleet.settled(["old 1", "more"] + SMQ_ONE[1..], {"b", "a"})
    end
  end

  # Home has nothing new, so Sync goes straight to the send.
  it "keeps a line deleted by the sender when it thinned away the state it sent" do
    smq_fleet do |fleet|
      fleet.add("b", "new")
      fleet.sync("b", "a")
      fleet.delete("b", "new")
      fleet.thin("b")
      fleet.send("b", "a")
      fleet.settled(SMQ_ONE, {"b", "a"})
    end
  end

  # The control for the two above: the same with nothing thinned.
  it "keeps a line deleted by the sender when only the send runs" do
    smq_fleet do |fleet|
      fleet.add("b", "new")
      fleet.sync("b", "a")
      fleet.delete("b", "new")
      fleet.send("b", "a")
      fleet.settled(SMQ_ONE, {"b", "a"})
    end
  end

  # Every row home had when b was copied carries tomorrow's time.
  {"a", "b"}.each do |deleter|
    it "keeps a line deleted on #{deleter} when home's clock ran a day ahead until the copy was made" do
      with_test_db do |home|
        Burl::Notes.new(home.db).create(nil, "P", body: SMQ_OLD.join('\n'))
        home.save
        home.db.exec("UPDATE merkle_roots SET created_at = strftime('%Y-%m-%dT%H:%M:%fZ', created_at, '+1 day')").rows_affected.should be > 0
        fleet = SmqFleet.new(home)
        begin
          fleet.copy("b", "a")
          fleet.add("a", "new")
          fleet.sync("b", "a")
          fleet.delete(deleter, "new")
          fleet.sync("b", "a")
          fleet.settled(SMQ_OLD, {"b", "a"})
        ensure
          fleet.close
        end
      end
    end
  end

  # Two computers that only ever type a code have no records, only the names
  # of the trees they took in and of their merges' results.
  {"a", "b"}.each do |writer|
    {"a", "b"}.each do |deleter|
      it "keeps a line deleted between two that type codes (written on #{writer}, deleted on #{deleter})" do
        with_test_db do |home|
          Burl::Notes.new(home.db).create(nil, "P", body: SMQ_OLD.join('\n'))
          home.save
          fleet = SmqFleet.new(home)
          begin
            fleet.copy("b", "a")
            fleet.sync("b", "a", signed: false)
            fleet.add(writer, "new")
            fleet.add(writer == "a" ? "b" : "a", "other", under: "old 6")
            fleet.sync("b", "a", signed: false)
            fleet.delete(deleter, "new")
            3.times do
              fleet.sync("b", "a", signed: false)
              {"a", "b"}.each { |name| {name, fleet.lines(name)}.should eq({name, SMQ_OLD + ["other"]}) }
            end
          ensure
            fleet.close
          end
        end
      end
    end
  end
end

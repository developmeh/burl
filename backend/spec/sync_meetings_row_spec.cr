require "./spec_helper"
require "../src/burl/serve"

# Three computers in a row: `a` is home to `b` and syncs with `h` itself. What
# `a` and `h` exchanged says nothing about where `a` and `b` last met, also when
# that was a state `b` once had (plan 2622). Helpers are prefixed `smc_`, since
# every backend spec shares one binary.

private SMC_OLD = (1..6).map { |i| "old #{i}" }

# Notebooks on several computers. Any of them can be home for a sync.
private class SmcFleet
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
    path = File.tempname("burl-smc", ".burl")
    @files[name].publish_snapshot_to(path)
    @paths << path
    path
  end

  def open(name : String, path : String) : Nil
    @files[name]?.try { |file| file.close unless name == "a" }
    @files[name] = Burl::Database.open(path)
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
private def smc_fleet(third : Bool = false, & : SmcFleet ->) : Nil
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "P", body: SMC_OLD.join('\n'))
    home.save
    fleet = SmcFleet.new(home)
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

private SMC_ONE = SMC_OLD + ["first b"]

# All three hold one state; then a line is written on `writer` and reaches all.
private def smc_row(writer : String, & : SmcFleet, String ->) : Nil
  smc_fleet do |fleet|
    fleet.copy("h", "a")
    before = fleet.files["a"].merkle.root_hash
    %w[b h].each { |name| fleet.files[name].merkle.root_hash.should eq(before) }
    fleet.add(writer, "new")
    fleet.sync("b", "a")
    fleet.sync("a", "h")
    fleet.sync("b", "a")
    yield fleet, before
  end
end

describe Burl::Meetings, "for three computers in a row (plan 2622, OLDBASE)" do
  {"a", "b", "h"}.each do |writer|
    # `a` sends the state without the line to `h` before `b` syncs.
    it "keeps a line written on #{writer} deleted when the middle one deleted it and sent that on first" do
      smc_row(writer) do |fleet, before|
        fleet.delete("a", "new")
        fleet.files["a"].merkle.root_hash.should eq(before) # the state all once had
        fleet.sync("a", "h")
        fleet.sync("b", "a")
        fleet.settled(SMC_ONE, {"b", "a"}, {"a", "h"})
      end
    end

    # `a` takes the state without the line in from `h` before `b` syncs.
    it "keeps a line written on #{writer} deleted when it was deleted at the far end" do
      smc_row(writer) do |fleet, before|
        fleet.delete("h", "new")
        fleet.sync("a", "h")
        fleet.files["a"].merkle.root_hash.should eq(before)
        fleet.sync("b", "a")
        fleet.settled(SMC_ONE, {"b", "a"}, {"a", "h"})
      end
    end

    # The control: `a` deletes it, and `b` syncs before `h` does.
    it "keeps a line written on #{writer} deleted when the near one syncs first" do
      smc_row(writer) do |fleet, _|
        fleet.delete("a", "new")
        fleet.sync("b", "a")
        fleet.sync("a", "h")
        fleet.settled(SMC_ONE, {"b", "a"}, {"a", "h"})
      end
    end
  end
end

require "./spec_helper"
require "../src/burl/serve"

# Where two computers last met, when they met in more than one way: each is
# home to the other, a whole copy was taken again, a sync by a typed code came
# between, a send broke off, an older file was put back, a clock was wrong
# (plan 2622). A line one side deleted after both had it stays deleted, and a
# line only one side has written since they met arrives. Helpers are prefixed
# `smr_`, since every backend spec shares one binary.

private SMR_OLD = (1..6).map { |i| "old #{i}" }

# Notebooks on several computers. Any of them can be home for a sync.
private class SmrFleet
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
    path = File.tempname("burl-smr", ".burl")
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
private def smr_fleet(third : Bool = false, & : SmrFleet ->) : Nil
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "P", body: SMR_OLD.join('\n'))
    home.save
    fleet = SmrFleet.new(home)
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

private SMR_ONE = SMR_OLD + ["first b"]

describe Burl::Meetings, "for computers that met in more than one way (plan 2622, OLDBASE)" do
  # The control: one is home, always.
  it "keeps a line deleted when one computer is always home" do
    smr_fleet do |fleet|
      fleet.add("a", "new")
      fleet.sync("b", "a")
      fleet.delete("a", "new")
      fleet.sync("b", "a")
      fleet.settled(SMR_ONE, {"b", "a"})
    end
  end

  # Each serves, and each has a Sync button for the other.
  {"a", "b"}.each do |writer|
    {"a", "b"}.each do |deleter|
      it "keeps a line deleted when each is home to the other (written on #{writer}, deleted on #{deleter})" do
        smr_fleet do |fleet|
          fleet.add(writer, "new")
          fleet.sync("a", "b") # this time b is home
          fleet.delete(deleter, "new")
          fleet.sync("b", "a")
          fleet.settled(SMR_ONE, {"b", "a"}, {"a", "b"})
        end
      end
    end
  end

  it "keeps a line deleted when the computer took a whole new copy since its last sync" do
    smr_fleet do |fleet|
      fleet.add("a", "new")
      fleet.copy("b", "a")
      fleet.delete("a", "new")
      fleet.sync("b", "a")
      fleet.settled(SMR_ONE, {"b", "a"})
    end
  end

  it "keeps a line deleted on a whole new copy" do
    smr_fleet do |fleet|
      fleet.add("a", "new")
      fleet.copy("b", "a")
      fleet.delete("b", "new")
      fleet.sync("b", "a")
      fleet.settled(SMR_ONE, {"b", "a"})
    end
  end

  {"a", "b"}.each do |deleter|
    it "keeps a line deleted on #{deleter} when a sync by a typed code came between" do
      smr_fleet do |fleet|
        fleet.add("a", "new")
        fleet.sync("b", "a", signed: false)
        fleet.delete(deleter, "new")
        fleet.sync("b", "a")
        fleet.settled(SMR_ONE, {"b", "a"})
      end
    end
  end

  it "keeps a line deleted at home that reached the computer through a third one" do
    smr_fleet(third: true) do |fleet|
      fleet.sync("b", "a")
      fleet.add("a", "new")
      fleet.sync("c", "a")
      fleet.sync("b", "c")
      fleet.delete("a", "new")
      fleet.sync("b", "a")
      fleet.sync("c", "a")
      fleet.lines("a").should_not contain("new")
      fleet.lines("b").should_not contain("new")
    end
  end

  # b is a desk of a and home to c.
  it "keeps a line deleted at either end of a chain" do
    smr_fleet do |fleet|
      fleet.copy("c", "b")
      fleet.add("a", "from a")
      fleet.add("c", "from c", under: "old 1")
      2.times do
        fleet.sync("c", "b")
        fleet.sync("b", "a")
      end
      fleet.sync("c", "b")
      fleet.delete("c", "from a")
      fleet.delete("a", "from c")
      2.times do
        fleet.sync("b", "a")
        fleet.sync("c", "b")
      end
      fleet.settled(SMR_ONE, {"c", "b"}, {"b", "a"})
    end
  end

  {false, true}.each do |reached|
    {"a", "b"}.each do |deleter|
      it "keeps a line deleted on #{deleter} after a send that broke off#{reached ? " once its objects were home" : ""}" do
        smr_fleet do |fleet|
          fleet.add("a", "new")
          fleet.fetch_and_merge("b", "a")
          fleet.send("b", "a", breaks: true) if reached
          fleet.delete(deleter, "new")
          fleet.sync("b", "a")
          fleet.settled(SMR_ONE, {"b", "a"})
        end
      end
    end
  end

  it "keeps lines deleted when two computers were in a sync at once" do
    smr_fleet(third: true) do |fleet|
      fleet.sync("b", "a")
      fleet.add("b", "from b")
      fleet.add("c", "from c", under: "old 1")
      with_scratch_path do |for_b|
        with_scratch_path do |for_c|
          fleet.pull("b", "a", for_b)
          fleet.pull("c", "a", for_c)
          fleet.merge("c", for_c)
          fleet.merge("b", for_b)
        end
      end
      fleet.send("b", "a")
      fleet.send("c", "a")
      fleet.lines("a").should contain("from b")
      fleet.lines("a").should contain("from c")
      fleet.delete("b", "from b")
      fleet.delete("c", "from c")
      2.times do
        fleet.sync("b", "a")
        fleet.sync("c", "a")
      end
      %w[a b c].each { |name| fleet.lines(name).select(&.starts_with?("from")).should be_empty }
    end
  end

  {"a", "b"}.each do |deleter|
    it "keeps a line deleted on #{deleter} when the pairing ended and was made again with a new key" do
      smr_fleet do |fleet|
        fleet.add("a", "new")
        fleet.sync("b", "a")
        fleet.files["a"].db.using_connection { |conn| Burl::Meetings.forget!(conn, "b") }
        fleet.keys["b"] = "b again"
        fleet.delete(deleter, "new")
        fleet.sync("b", "a")
        fleet.settled(SMR_ONE, {"b", "a"})
      end
    end
  end

  # What was written since is new to the older file, and what was deleted
  # since is still deleted.
  {"a", "b"}.each do |restored|
    it "brings an older file put back on #{restored} up to date and nothing deleted back" do
      smr_fleet do |fleet|
        fleet.add("a", "gone")
        fleet.sync("b", "a")
        older = fleet.save_as(restored)
        fleet.delete("a", "gone")
        fleet.sync("b", "a")
        fleet.add("b", "late")
        fleet.sync("b", "a")
        kept = fleet.lines("a")
        kept.should contain("late")
        if restored == "b"
          fleet.open("b", older)
          fleet.sync("b", "a")
          fleet.settled(kept, {"b", "a"})
        else
          fleet.open("home put back", older)
          fleet.sync("b", "home put back")
          fleet.settled(kept, {"b", "home put back"})
        end
      end
    end
  end

  # Home's clock ran a day ahead, and was put right after the first sync.
  {"a", "b"}.each do |deleter|
    {false, true}.each do |broken|
      it "keeps a line deleted on #{deleter} when home's clock was put back a day#{broken ? " and a send broke off" : ""}" do
        smr_fleet do |fleet|
          fleet.files["a"].db.exec("UPDATE merkle_roots SET created_at = strftime('%Y-%m-%dT%H:%M:%fZ', created_at, '+1 day') WHERE name LIKE 'met:%'").rows_affected.should be > 0
          fleet.add("a", "new")
          fleet.fetch_and_merge("b", "a")
          fleet.send("b", "a") unless broken
          fleet.delete(deleter, "new")
          fleet.sync("b", "a")
          fleet.settled(SMR_ONE, {"b", "a"})
        end
      end
    end
  end

  # Each notes it under the other's name, also after a fetch alone.
  it "notes on both what each took in of the other's" do
    smr_fleet do |fleet|
      fleet.add("a", "new")
      fleet.fetch_and_merge("b", "a")
      fleet.files["b"].merkle.root_named("met:a:took").try(&.hash).should eq(fleet.files["a"].merkle.root_hash)
      fleet.add("b", "more")
      fleet.send("b", "a")
      fleet.files["a"].merkle.root_named("met:b:took").try(&.hash).should eq(fleet.files["b"].merkle.root_hash)
    end
  end

  # Home cannot tell them apart, so what it took from c says nothing about b.
  it "keeps a line deleted when two computers type a code" do
    smr_fleet(third: true) do |fleet|
      fleet.sync("b", "a", signed: false)
      fleet.add("b", "new")
      fleet.sync("b", "a", signed: false)
      fleet.add("b", "other", under: "old 5")
      fleet.delete("b", "new")
      fleet.add("c", "from c", under: "old 1")
      fleet.sync("c", "a", signed: false)
      2.times { %w[b c].each { |name| fleet.sync(name, "a", signed: false) } }
      %w[a b c].each { |name| {name, fleet.lines(name)}.should eq({name, fleet.lines("a")}) }
      fleet.lines("a").should_not contain("new")
      fleet.lines("a").should contain("other")
      fleet.lines("a").should contain("from c")
    end
  end

  it "keeps the record of a tree c sent when b's next merge starts from that tree" do
    smr_fleet(third: true) do |fleet|
      fleet.sync("b", "a")
      fleet.add("c", "from c")
      fleet.sync("c", "a")
      from_c = -> { fleet.files["a"].merkle.roots.select { |root| root.reason == "from c" && root.name.ends_with?(":consumed") }.map(&.hash) }
      kept = from_c.call
      kept.should_not be_empty
      fleet.fetch_and_merge("b", "a")
      fleet.add("b", "from b")
      fleet.send("b", "a")
      from_c.call.should eq(kept)
    end
  end

  # A pull can end before its merge: only what the computer names is `handed`.
  it "takes an offered tree for handed over only once the computer names it" do
    smr_fleet do |fleet|
      home = fleet.files["a"]
      handed = -> { home.merkle.root_named("met:p:handed").try(&.hash) }
      first = home.merkle.root_hash
      Burl::Meetings.offered!(home, "p", first, [] of String)
      fleet.add("a", "new")
      second = home.merkle.root_hash
      Burl::Meetings.offered!(home, "p", second, [] of String)
      handed.call.should be_nil
      Burl::Meetings.offered!(home, "p", second, [second])
      handed.call.should eq(second)
    end
  end

  it "shows no computer another one's records, in a copy it syncs from or in what it sends" do
    smr_fleet(third: true) do |fleet|
      with_scratch_path do |pulled|
        fleet.pull("b", "a", pulled)
        file = Burl::Database.open(pulled)
        begin
          file.merkle.roots.map(&.name).select(&.starts_with?("met:")).reject { |name| Burl::Meetings::SHOWN.includes?(name) }.should be_empty
        ensure
          file.close
        end
      end
      fleet.copy("b", "a")
      Burl::SyncExchange.up(fleet.files["b"], [] of String).roots.map(&.name).select(&.starts_with?("met:")).should be_empty
    end
  end
end

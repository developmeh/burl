require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"

# A sync after a sync: the tree two computers last met on is the base of the
# next merge, also when one of them has gone back to an older state since, and
# when that tree was a merge's own result (plan 2622, OLDBASE). Home is served
# and the desk runs `pull`, `merge` and `send`, as a person's two computers do.
# Helpers are prefixed `lm_`, since every backend spec shares one binary.

private LM_OLD = (1..6).map { |i| "old #{i}" }

private def lm_config(&)
  base = File.tempname("burl-lm-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

private def lm_run(*argv : String) : Nil
  sleep 2.milliseconds
  stderr = IO::Memory.new
  status = Burl::CLI.run(argv.to_a, IO::Memory.new, stderr)
  raise "#{argv[0]}: #{stderr}" unless status == Burl::CLI::OK
end

private class LmPair
  getter home : Burl::Database

  def initialize(@home, @desk : String, @url : String, @gate : Burl::Serve::Gate)
  end

  def fetch_and_merge : Nil
    with_scratch_path do |pulled|
      lm_run("pull", @desk, @url, pulled, "--code=#{@gate.code}")
      lm_run("merge", @desk, pulled)
    end
  end

  def send : Nil
    lm_run("send", @desk, @url, "--code=#{@gate.code}")
  end

  def sync : Nil
    fetch_and_merge
    send
  end

  # P's lines at home, or on the desk.
  def lines(where : Symbol) : Array(String)
    found = [] of String
    open(where) { |db| found = Burl::Notes.new(db.db).blocks.of(id(db, "P")).map(&.text) }
    found
  end

  def edit(where : Symbol, title : String = "P", & : Array({String?, String}) -> Array({String?, String})) : Nil
    sleep 2.milliseconds
    open(where) do |db|
      notes = Burl::Notes.new(db.db)
      kept = notes.blocks.of(id(db, title)).map { |b| {b.stable_id.as(String?), b.text} }
      notes.set_body_lines(id(db, title), yield kept)
      db.save
    end
  end

  def add(where : Symbol, under : String, *texts : String) : Nil
    edit(where) do |all|
      at = all.index! { |line| line[1] == under } + 1
      all[0...at] + texts.to_a.map { |text| {nil.as(String?), text} } + all[at..]
    end
  end

  def delete(where : Symbol, *texts : String) : Nil
    edit(where) { |all| all.reject { |line| texts.includes?(line[1]) } }
  end

  def change(where : Symbol, was : String, text : String) : Nil
    edit(where) { |all| all.map { |(id, line)| {id, line == was ? text : line} } }
  end

  # A change to the other note, which P's lines have no part in.
  def elsewhere(where : Symbol, text : String) : Nil
    edit(where, "Q") { |all| all << {nil.as(String?), text} }
  end

  def open(where : Symbol, &) : Nil
    return yield @home if where == :home
    db = Burl::Database.open(@desk)
    begin
      yield db
    ensure
      db.close
    end
  end

  private def id(db : Burl::Database, title : String) : Int64
    db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64)
  end
end

private def lm_pair(&)
  lm_config do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "P", body: LM_OLD.join('\n'))
      notes.create(nil, "Q", body: "q")
      home.save
      with_scratch_path do |desk|
        home.publish_snapshot_to(desk)
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          yield LmPair.new(home, desk, host.base_url, gate)
        ensure
          host.close
        end
      end
    end
  end
end

# Both computers show `lines`, and two more syncs change nothing.
private def lm_settled(pair : LmPair, lines : Array(String), line = __LINE__) : Nil
  pair.lines(:desk).should eq(lines), line: line
  pair.lines(:home).should eq(lines), line: line
  2.times { pair.sync }
  pair.lines(:desk).should eq(lines), line: line
  pair.lines(:home).should eq(lines), line: line
end

describe "the base of a sync after a sync (plan 2622, OLDBASE)" do
  it "keeps a line deleted that this computer added and synced before" do
    lm_pair do |pair|
      pair.add(:desk, "old 3", "new")
      pair.sync
      pair.delete(:desk, "new")
      pair.sync
      lm_settled(pair, LM_OLD)
    end
  end

  it "keeps words changed back that this computer changed and synced before" do
    lm_pair do |pair|
      pair.change(:desk, "old 3", "changed")
      pair.sync
      pair.change(:desk, "changed", "old 3")
      pair.sync
      lm_settled(pair, LM_OLD)
    end
  end

  it "keeps a line deleted when home wrote elsewhere between the two syncs" do
    lm_pair do |pair|
      pair.add(:desk, "old 3", "new")
      pair.sync
      pair.delete(:desk, "new")
      pair.elsewhere(:home, "home was here")
      pair.sync
      lm_settled(pair, LM_OLD)
    end
  end

  it "keeps a line deleted at home that this computer sent" do
    lm_pair do |pair|
      pair.add(:desk, "old 3", "new")
      pair.sync
      pair.delete(:home, "new")
      pair.elsewhere(:desk, "the desk was here")
      pair.sync
      lm_settled(pair, LM_OLD)
    end
  end

  # What happened to a note on 2026-12-22: home was written to between the
  # desk's fetch and its send, so home merged, and the desk took in exactly
  # that merge's result. Nothing named that tree once home was edited again.
  it "keeps lines deleted at home that arrived there while a sync ran" do
    lm_pair do |pair|
      pair.sync
      pair.elsewhere(:home, "home first")
      pair.elsewhere(:desk, "desk one")
      pair.fetch_and_merge
      pair.add(:home, "old 3", "a 1", "a 2", "a 3")
      pair.send
      pair.sync
      pair.lines(:desk).should contain("a 2")
      pair.delete(:home, "a 1", "a 2", "a 3")
      pair.add(:home, "old 3", "b 1", "b 2", "b 3")
      pair.elsewhere(:desk, "desk two")
      pair.sync
      lm_settled(pair, LM_OLD[0, 3] + ["b 1", "b 2", "b 3"] + LM_OLD[3..])
    end
  end

  # The control: a line that is new since the two met still arrives, both ways.
  it "still brings over what each side added since" do
    lm_pair do |pair|
      pair.add(:desk, "old 1", "desk 1")
      pair.sync
      pair.delete(:desk, "desk 1")
      pair.add(:desk, "old 2", "desk 2")
      pair.add(:home, "old 5", "home 5")
      pair.sync
      lm_settled(pair, ["old 1", "old 2", "desk 2", "old 3", "old 4", "old 5", "home 5", "old 6"])
    end
  end
end

describe Burl::Drains, ".merged_names (plan 2622, OLDBASE)" do
  # Home after one drain that changed something on both sides, so its result
  # is a tree neither side had.
  it "names a merge's result until a kept root does, and never one that is no longer stored" do
    lm_pair do |pair|
      pair.elsewhere(:home, "home")
      pair.fetch_and_merge
      pair.elsewhere(:desk, "desk")
      pair.elsewhere(:home, "home again")
      pair.send
      result = pair.home.merkle.root_hash
      names = Burl::Drains.merged_names(pair.home.db)
      names.map(&.[1]).should eq([result])
      names[0][0].should match(/\Aimport:.+:merged\z/)
      Burl::SyncExchange.merged_rows(pair.home).map(&.hash).should eq([result])

      pair.home.merkle.pin!("kept", result)
      Burl::Drains.merged_names(pair.home.db).should be_empty
      pair.home.merkle.unpin!("kept")
      Burl::Drains.merged_names(pair.home.db).map(&.[1]).should eq([result])

      pair.elsewhere(:home, "moved on")
      Burl::Drains.merged_names(pair.home.db).map(&.[1]).should eq([result])
      # The newest arrival's own pin keeps it stored while its history row is kept.
      pair.home.compact!
      Burl::Drains.merged_names(pair.home.db).map(&.[1]).should eq([result])
      pair.home.compact!(history_keep: 0)
      Burl::Drains.merged_names(pair.home.db).should be_empty
    end
  end

  it "leaves out a result that a revert took back" do
    lm_pair do |pair|
      pair.elsewhere(:desk, "desk")
      pair.elsewhere(:home, "home")
      pair.send
      id = pair.home.db.query_one("SELECT import_id FROM imports", as: String)
      Burl::Drains.merged_names(pair.home.db).size.should eq(1)
      pair.home.db.using_connection { |conn| Burl::Drains.decline!(conn, id) }
      Burl::Drains.merged_names(pair.home.db).should be_empty
    end
  end
end

# Computers that sync only with home, by the calls a host and a signed client
# make, each under its own key's name.
private class LmHub
  getter home : Burl::Database
  getter computers = {} of String => Burl::Database

  def initialize(@home, names : Array(String))
    @paths = [] of String
    names.each do |name|
      path = File.tempname("burl-lm-hub", ".burl")
      @home.publish_snapshot_to(path)
      @paths << path
      @computers[name] = Burl::Database.open(path)
    end
  end

  def close : Nil
    @computers.each_value(&.close)
    @paths.each { |path| FileUtils.rm_rf(path) }
  end

  def [](name : String) : Burl::Database
    name == "home" ? @home : @computers[name]
  end

  def pull(name : String, into : String) : Nil
    sleep 2.milliseconds
    desk = self[name]
    plan = Burl::SyncExchange.plan_pull(desk, Burl::SyncExchange.root_rows(@home, name), "home")
    tree = Burl::SyncExchange.tree_down(@home, plan.want, plan.held)
    Burl::Meetings.offered!(@home, name, tree.live, plan.held)
    Burl::SyncExchange.rebuild!(desk, tree, plan, into) { |hash| raise "fetched #{hash}" }
  end

  def merge(name : String, pulled : String) : Nil
    sleep 2.milliseconds
    desk = self[name]
    desk.import_from!(pulled).conflict_count.should eq(0)
    Burl::SyncExchange.keep_pulled!(desk, pulled)
    desk.save
  end

  def send(name : String) : Nil
    sleep 2.milliseconds
    desk = self[name]
    held = Burl::SyncExchange.plan_pull(desk, Burl::SyncExchange.root_rows(@home, name)).held
    up = Burl::SyncExchange.up(desk, held)
    pin = Burl::SyncExchange.ingest_up!(@home, up)
    Burl::Import.apply_objects!(@home, up, name, peer: name).conflict_count.should eq(0)
    Burl::SyncExchange.release_up!(@home, pin)
    Burl::Meetings.sent!(desk, "home", up.root)
    @home.save
  end

  def sync(*names : String) : Nil
    names.each do |name|
      with_scratch_path do |pulled|
        pull(name, pulled)
        merge(name, pulled)
      end
      send(name)
    end
  end

  def lines(name : String) : Array(String)
    Burl::Notes.new(self[name].db).blocks.of(id(name)).map(&.text)
  end

  def edit(name : String, & : Array({String?, String}) -> Array({String?, String})) : Nil
    sleep 2.milliseconds
    notes = Burl::Notes.new(self[name].db)
    kept = notes.blocks.of(id(name)).map { |b| {b.stable_id.as(String?), b.text} }
    notes.set_body_lines(id(name), yield kept)
    self[name].save
  end

  def add(name : String, text : String) : Nil
    edit(name) { |all| all.insert(3, {nil.as(String?), text}) }
  end

  def delete(name : String, text : String) : Nil
    edit(name, &.reject { |line| line[1] == text })
  end

  # As burl does it hours later: of ten minutes' states only the newest stays.
  # Then the trees no root names are collected.
  def thin(name : String) : Nil
    later = (Time.utc + 3.hours).to_s("%Y-%m-%dT%H:%M:%S.%LZ")
    self[name].merkle.prune_checkpoints!(48, 365, 3650, now: later)
    self[name].merkle.prune_history!(1, 3650)
    self[name].merkle.gc!
  end

  # Every computer shows `lines`, and another round changes nothing.
  def settled(lines : Array(String), line = __LINE__) : Nil
    everyone = ["home"] + @computers.keys
    2.times do
      everyone.each { |name| {name, lines(name)}.should eq({name, lines}), line: line }
      @computers.each_key { |name| sync(name) }
    end
    everyone.map { |name| self[name].merkle.root_hash }.uniq!.size.should eq(1), line: line
  end

  private def id(name : String) : Int64
    self[name].db.query_one("SELECT id FROM notes WHERE title = 'P'", as: Int64)
  end
end

private def lm_hub(*names : String, &)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "P", body: LM_OLD.join('\n'))
    home.save
    hub = LmHub.new(home, names.to_a)
    begin
      yield hub
    ensure
      hub.close
    end
  end
end

describe Burl::Meetings, "(plan 2622, OLDBASE)" do
  # Home took the state without the line from b. That is not where c and home
  # last met, though c once held that state too.
  it "keeps a line deleted on another computer than the one that wrote it" do
    lm_hub("b", "c", "d") do |hub|
      hub.add("c", "new")
      hub.sync("c", "b")
      hub.delete("b", "new")
      hub.sync("b", "c", "d")
      hub.settled(LM_OLD)
    end
  end

  it "keeps a line deleted when old states were thinned away on both sides since" do
    lm_hub("b", "c") do |hub|
      hub.add("c", "new")
      hub.sync("c", "b")
      hub.add("home", "other")
      hub.delete("home", "new")
      hub.thin("home")
      hub.thin("b")
      hub.thin("c")
      hub.sync("b", "c")
      hub.settled(LM_OLD[0, 3] + ["other"] + LM_OLD[3..])
    end
  end

  # The state b sent is no root's any more on b, and its tree is collected.
  {"home", "b"}.each do |deleter|
    it "keeps a line deleted on #{deleter} when the sender wrote on and thinned what it sent" do
      lm_hub("b") do |hub|
        hub.add("b", "new")
        hub.sync("b")
        hub.add("b", "later")
        hub.delete("b", "later") if deleter == "home"
        hub.add("b", "more")
        hub.delete(deleter, "new")
        hub.thin("b")
        hub.sync("b")
        left = deleter == "home" ? ["more"] : ["more", "later"]
        hub.settled(LM_OLD[0, 3] + left + LM_OLD[3..])
      end
    end
  end

  it "keeps a line deleted when only the send runs, and what was sent was thinned" do
    lm_hub("b") do |hub|
      hub.add("b", "new")
      hub.sync("b")
      hub.delete("b", "new")
      hub.thin("b")
      hub.send("b")
      hub.settled(LM_OLD)
    end
  end

  it "keeps the last meeting when a pull never reached its merge" do
    lm_hub("b") do |hub|
      hub.add("home", "new")
      hub.sync("b")
      hub.delete("home", "new")
      hub.add("home", "late")
      2.times { with_scratch_path { |pulled| hub.pull("b", pulled) } }
      hub.thin("home")
      hub.delete("home", "late")
      hub.add("b", "mine")
      hub.sync("b")
      hub.settled(LM_OLD[0, 3] + ["mine"] + LM_OLD[3..])
    end
  end

  # An older copy put back holds an older meeting. What home got since is new
  # to it, and nothing it lacks counts as deleted.
  it "takes in what an older copy put back on a computer has missed" do
    lm_hub("b") do |hub|
      hub.add("home", "first")
      hub.sync("b")
      with_scratch_path do |older|
        hub["b"].publish_snapshot_to(older)
        hub.add("b", "second")
        hub.sync("b")
        hub.computers["b"].close
        hub.computers["b"] = Burl::Database.open(older)
        hub.sync("b")
        hub.lines("b").should eq(hub.lines("home"))
        hub.lines("home").should contain("second")
        hub.lines("home").should contain("first")
      end
    end
  end

  it "forgets that home took a tree when a revert takes that sync back" do
    lm_hub("b") do |hub|
      hub.add("b", "new")
      hub.sync("b")
      hub.home.merkle.roots.map(&.name).should contain("met:b:took")
      before = hub.home.merkle.roots("history").find! { |root| root.reason.try(&.starts_with?("import ")) }
      hub.home.revert_to!(before.name)
      hub.home.merkle.roots.map(&.name).should_not contain("met:b:took")
    end
  end

  it "shows a computer its own records and never another's, and sends none on" do
    lm_hub("b", "c") do |hub|
      hub.add("b", "from b")
      hub.sync("b", "c")
      shown = Burl::SyncExchange.root_rows(hub.home, "b").select { |row| Burl::Meetings.record?(row.name) }
      shown.map(&.name).sort!.should eq(%w[met:offered met:took])
      shown.find!(&.name.==("met:took")).hash.should eq(hub["b"].merkle.root_hash)
      Burl::SyncExchange.root_rows(hub.home, "c").map(&.name).select(&.starts_with?("met:")).sort!.should eq(%w[met:offered met:took])
      Burl::SyncExchange.root_rows(hub.home, nil).any? { |row| Burl::Meetings.record?(row.name) }.should be_false
      Burl::SyncExchange.up(hub.home, [] of String).roots.any? { |row| Burl::Meetings.record?(row.name) }.should be_false
    end
  end

  # Home syncs with h itself, and c syncs with home. b is told of neither.
  it "tells a computer nothing about the others home syncs with" do
    lm_hub("b", "c") do |hub|
      hub.add("c", "from c")
      hub.sync("b", "c")
      Burl::Meetings.sent!(hub.home, "h", hub.home.merkle.root_hash)
      kept = hub.home.merkle.roots
      kept.map(&.name).should contain("met:h:sent")
      kept.map(&.name).should contain("met:c:took")
      kept.count(&.name.ends_with?(":consumed")).should be > 0
      {"b", nil}.each do |asker|
        shown = Burl::SyncExchange.root_rows(hub.home, asker).map(&.name)
        shown.select(&.starts_with?("met:")).reject { |name| Burl::Meetings::SHOWN.includes?(name) }.should be_empty
        shown.count(&.ends_with?(":consumed")).should eq(0)
      end
      Burl::SyncExchange.root_rows(hub.home, "c").count(&.name.ends_with?(":consumed")).should be > 0
    end
  end

  it "replaces a computer's records at every sync, and drops them with the link" do
    lm_hub("b") do |hub|
      4.times do |i|
        hub.add("b", "b #{i}")
        hub.add("home", "home #{i}")
        hub.sync("b")
      end
      kept = -> { hub.home.merkle.roots.map(&.name).select { |name| Burl::Meetings.record?(name) }.sort! }
      kept.call.should eq(%w[met:b:handed met:b:offered met:b:took])
      hub.home.db.using_connection { |conn| Burl::Meetings.forget!(conn, "b") }
      kept.call.should be_empty
    end
  end
end

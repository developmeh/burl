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

require "./spec_helper"
require "../src/burl/recipe/counts"

# The file burl-mcp counts sent recipes' steps in (note 2960, Part 2; the
# reads of burl-coordinator and security-coordinator, 2026-12-25).

private alias Counts = Burl::Recipe::Counts

private ID    = "0123456789abcdef0123456789abcdef"
private OTHER = "fedcba9876543210fedcba9876543210"

private def known : Array(String)
  Counts.known.reject { |t| t == "a verb" || t == "?" }.sort!
end

private def key(at : Int32 = 0) : String
  "whole: #{known[at]}"
end

private def run_once : Counts::Delta
  Counts::Delta.new(runs: 1)
end

private def with_dir(&)
  root = File.tempname("counts")
  Dir.mkdir_p(root)
  begin
    yield root, File.join(root, "recipe-counts")
  ensure
    FileUtils.rm_rf(root)
  end
end

# Every file and folder under `root`, hidden ones too.
private def under(root : String) : Array(String)
  Dir.glob("#{root}/**/*", match: File::MatchOptions::DotFiles).sort!
end

describe Burl::Recipe::Counts do
  it "names burl's own steps by name and slots, and nothing typed" do
    known.should_not be_empty
    known.each { |token| token.should match(/\A[A-Za-z_. ]+\([a-z,]*\)\z/) }
  end

  it "keeps the whole and every run of 2 to 5 neighbors, each once" do
    a, b = known[0], known[1]
    keys = Counts.keys([a, b, a, b], [2, 3, 4, 5], nil).map(&.[0])
    keys.sort.should eq(["whole: #{a} > #{b} > #{a} > #{b}", "#{a} > #{b}", "#{b} > #{a}",
                         "#{a} > #{b} > #{a}", "#{b} > #{a} > #{b}", "#{a} > #{b} > #{a} > #{b}"].sort)
  end

  it "keeps no whole of more than 20 steps, and at most 100 keys a recipe" do
    tokens = Array.new(60) { |i| known[i % known.size] }
    keys = Counts.keys(tokens, (1..tokens.size).to_a, nil).map(&.[0])
    keys.any?(&.starts_with?("whole: ")).should be_false
    keys.size.should eq(100)
    keys.all? { |k| k.split(" > ").size <= 5 }.should be_true
  end

  it "says which keys hold one of the lines asked about" do
    a, b, c = known[0], known[1], known[2]
    held = Counts.keys([a, b, c], [2, 3, 4], Set{4}).to_h
    held["#{a} > #{b}"].should be_false
    held["#{b} > #{c}"].should be_true
    held["whole: #{a} > #{b} > #{c}"].should be_true
  end

  it "adds up, with the first and last day and the day counting began" do
    with_dir do |_, dir|
      counts = Counts.new(dir)
      counts.add(ID, {key => run_once}, "2026-12-25").should be_true
      counts.add(ID, {key => Counts::Delta.new(runs: 1, failed: 1, sessions: 1)}, "2026-12-27").should be_true
      read = counts.read(ID)
      read.since.should eq("2026-12-25")
      row = read.rows[key]
      {row.runs, row.failed, row.sessions, row.marked, row.undone, row.previews}.should eq({2, 1, 1, 0, 0, 0})
      {row.first, row.last}.should eq({"2026-12-25", "2026-12-27"})
    end
  end

  it "makes the folder for this person only, and the file 0600" do
    with_dir do |_, dir|
      Counts.new(dir).add(ID, {key => run_once}, "2026-12-25")
      File.info(dir).permissions.value.should eq(0o700)
      File.info(File.join(dir, "#{ID}.json")).permissions.value.should eq(0o600)
      Dir.children(dir).sort.should eq(["#{ID}.json", "#{ID}.lock"])
    end
  end

  it "writes and deletes nothing for an id burl did not make" do
    with_dir do |root, dir|
      victim = File.join(root, "victim.json")
      File.write(victim, "mine")
      counts = Counts.new(dir)
      ["../victim", "#{root}/victim", "", "a" * 10_000, ID.upcase, "#{ID}\n"].each do |id|
        counts.add(id, {key => run_once}, "2026-12-25").should be_false
        counts.delete(id).should be_false
        counts.read(id).state.unknown_id?.should be_true
      end
      File.read(victim).should eq("mine")
      under(root).should eq([victim])
    end
  end

  it "follows no link: not the folder's, the file's or the lock's" do
    with_dir do |root, dir|
      elsewhere = File.join(root, "elsewhere")
      Dir.mkdir(elsewhere)
      File.symlink(elsewhere, dir)
      Counts.new(dir).add(ID, {key => run_once}, "2026-12-25").should be_false
      Dir.children(elsewhere).should be_empty
      File.delete(dir)

      Dir.mkdir(dir)
      target = File.join(root, "target")
      File.write(target, "mine")
      ["#{ID}.json", "#{ID}.lock"].each do |name|
        link = File.join(dir, name)
        File.delete?(link)
        File.symlink(target, link)
        Counts.new(dir).add(ID, {key => run_once}, "2026-12-25").should be_false
        File.read(target).should eq("mine")
        File.delete(link)
      end
    end
  end

  it "reads back only compiled names, bounded numbers and days" do
    with_dir do |_, dir|
      Dir.mkdir(dir)
      row = ->(runs : Int64, day : String) do
        {"runs" => runs, "sessions" => -4, "failed" => "many", "marked" => 0, "undone" => 0,
         "previews" => 0, "first" => day, "last" => day}
      end
      File.write(File.join(dir, "#{ID}.json"), {"version" => 1, "since" => "a diary", "keys" => {
        "whole: my secret plan"       => row.call(1_i64, "2026-12-25"),
        "#{known[0]} > Frobnicate(z)" => row.call(1_i64, "2026-12-25"),
        key(1)                        => row.call(1_i64, "yesterday"),
        key                           => row.call(Int64::MAX, "2026-12-25"),
        "#{known[0]} > a verb > ?"    => row.call(-1_i64, "2026-12-25"),
      }}.to_json)
      read = Counts.new(dir).read(ID)
      read.rows.keys.sort!.should eq([key, "#{known[0]} > a verb > ?"].sort)
      read.since.should eq("")
      read.rows[key].runs.should eq(1_000_000_000)
      {read.rows[key].sessions, read.rows[key].failed}.should eq({0, 0})
      read.rows["#{known[0]} > a verb > ?"].runs.should eq(0)
    end
  end

  it "leaves a broken, newer or over-size file alone and drops the count" do
    with_dir do |_, dir|
      Dir.mkdir(dir)
      file = File.join(dir, "#{ID}.json")
      ["not json", %({"version":2,"keys":{}}), "[]", " " * 1_100_000].each do |text|
        File.write(file, text)
        counts = Counts.new(dir)
        counts.read(ID).state.unreadable?.should be_true
        counts.add(ID, {key => run_once}, "2026-12-25").should be_false
        (File.read(file) == text).should be_true
        counts.delete(ID).should be_true
        File.exists?(file).should be_false
      end
    end
  end

  it "drops the count at once while another holds the lock" do
    with_dir do |_, dir|
      counts = Counts.new(dir)
      counts.add(ID, {key => run_once}, "2026-12-25")
      File.open(File.join(dir, "#{ID}.lock"), "a") do |lock|
        lock.flock_exclusive do
          began = Time.instant
          counts.add(ID, {key => run_once}, "2026-12-25").should be_false
          (Time.instant - began).should be < 1.second
        end
      end
      counts.read(ID).rows[key].runs.should eq(1)
    end
  end

  it "holds 2,000 keys and 1 MiB, and makes room from the fewest runs, then the oldest" do
    with_dir do |_, dir|
      counts = Counts.new(dir)
      pairs = known.first(50).flat_map { |a| known.first(50).map { |b| "#{a} > #{b}" } }
      counts.add(ID, {key => Counts::Delta.new(runs: 9)}, "2026-12-01")
      counts.add(ID, {key(1) => run_once}, "2026-12-01")
      counts.add(ID, pairs.first(2000).to_h { |k| {k, run_once} }, "2026-12-25").should be_true
      rows = counts.read(ID).rows
      rows.size.should be <= 2000
      rows.has_key?(key).should be_true
      rows.has_key?(key(1)).should be_false
      File.size(File.join(dir, "#{ID}.json")).should be <= 1_048_576
    end
  end

  it "drops a key unused for more than 180 days" do
    with_dir do |_, dir|
      counts = Counts.new(dir)
      counts.add(ID, {key => Counts::Delta.new(runs: 9)}, "2026-01-01")
      counts.add(ID, {key(1) => run_once}, "2026-12-25")
      counts.read(ID).rows.keys.should eq([key(1)])
    end
  end

  it "keeps one notebook's counts apart from another's, and deletes only its own" do
    with_dir do |_, dir|
      counts = Counts.new(dir)
      counts.add(ID, {key => run_once}, "2026-12-25")
      counts.add(OTHER, {key => run_once}, "2026-12-25")
      counts.delete(ID).should be_true
      counts.read(ID).state.empty?.should be_true
      counts.read(OTHER).rows[key].runs.should eq(1)
      counts.delete(ID).should be_false
    end
  end

  it "waits for a count being written before it deletes, and keeps the lock file" do
    with_dir do |_, dir|
      counts = Counts.new(dir)
      counts.add(ID, {key => run_once}, "2026-12-25")
      data = File.join(dir, "#{ID}.json")
      deleted = Channel(Bool).new
      File.open(File.join(dir, "#{ID}.lock"), "a") do |lock|
        lock.flock_exclusive do
          spawn { deleted.send(counts.delete(ID)) }
          sleep 300.milliseconds
          File.exists?(data).should be_true
        end
      end
      deleted.receive.should be_true
      File.exists?(data).should be_false
      Dir.children(dir).should eq(["#{ID}.lock"])
    end
  end

  it "is in burl's state folder" do
    ENV["XDG_STATE_HOME"] = "/nowhere/state"
    Counts.default_dir.should eq("/nowhere/state/burl/recipe-counts")
  end
end

require "./spec_helper"
require "../src/burl_mount/read_log"

private alias Kept = Burl::Mount::ReadLog

private def with_path(&)
  dir = File.tempname("mountlog")
  begin
    yield File.join(dir, "state", "mount-reads.log")
  ensure
    Dir.glob("#{dir}/state/*").each { |f| File.delete(f) }
    Dir.delete?(File.join(dir, "state"))
    Dir.delete?(dir)
  end
end

private def caller(program = "vim")
  Kept::Caller.new(42_u32, 900_u64, program)
end

private NOW = Time.utc(2026, 12, 27, 12)

describe Burl::Mount::ReadLog do
  it "writes one line with the time, note, version, handle and process, and no more" do
    with_path do |path|
      log = Kept.new(path)
      log.add("0190aa", "beef", 3_u64, caller, NOW)
      File.read(path).should eq(
        %({"t":"2026-12-27T12:00:00.000Z","note":"0190aa","version":"beef",) +
        %("handle":3,"pid":42,"start":900,"program":"vim"}\n))
    end
  end

  it "keeps the file for its owner alone, made so or found otherwise" do
    with_path do |path|
      Kept.new(path)
      File.info(path).permissions.value.should eq(0o600)
      File.chmod(path, 0o644)
      Kept.new(path)
      File.info(path).permissions.value.should eq(0o600)
    end
  end

  it "stays under its size, dropping the oldest lines" do
    with_path do |path|
      log = Kept.new(path, max_bytes: 1000)
      40.times { |i| log.add("note", "v", i.to_u64, caller, NOW + i.seconds) }
      File.size(path).should be <= 1000
      handles = File.read_lines(path).map { |l| JSON.parse(l)["handle"].as_i }
      handles.last.should eq(39)
      handles.should eq((handles.first..39).to_a)
    end
  end

  it "drops lines past their age, and lines it did not write" do
    with_path do |path|
      Kept.new(path).add("old", "v", 1_u64, caller, Time.utc - 40.days)
      Kept.new(path).add("new", "v", 2_u64, caller)
      File.open(path, "a", &.puts("not a line of ours"))
      Kept.new(path)
      File.read(path).should contain(%("note":"new"))
      File.read(path).should_not contain("old")
      File.read(path).should_not contain("ours")
    end
  end

  {% if flag?(:linux) %}
    it "reads a thread's process, start time and short name" do
      own = Kept::Caller.of(Process.pid.to_u32)
      own.pid.should eq(Process.pid)
      own.start.should be > 0
      own.program.should eq(File.read("/proc/self/comm").chomp)
    end

    it "keeps the thread's number for a process that has gone" do
      Kept::Caller.of(4_000_000_u32).should eq(Kept::Caller.new(4_000_000_u32, 0_u64, ""))
      Kept::Caller.of(0_u32).pid.should eq(0)
    end
  {% end %}
end

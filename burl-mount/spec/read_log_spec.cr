require "./spec_helper"
require "../src/burl_mount/read_log"

private alias Kept = Burl::Mount::ReadLog
private alias Both = Burl::Mount::ReadLogs

private def with_dir(&)
  dir = File.tempname("mountlog")
  begin
    yield File.join(dir, "state")
  ensure
    Dir.each_child("#{dir}/state") { |f| File.delete("#{dir}/state/#{f}") } if Dir.exists?("#{dir}/state")
    Dir.delete?(File.join(dir, "state"))
    Dir.delete?(dir)
  end
end

private def with_path(&)
  with_dir { |dir| yield File.join(dir, "mount-reads.log") }
end

private def caller(pid = 42, start = 900, program = "vim")
  Kept::Caller.new(pid.to_u32, start.to_u64, program)
end

private NOW = Time.utc(2026, 12, 27, 12)

private def rows(path) : Array(JSON::Any)
  return [] of JSON::Any unless File.exists?(path)
  File.read_lines(path).map { |l| JSON.parse(l) }.select(&.["note"]?)
end

private def handles(path)
  rows(path).map(&.["handle"].as_i)
end

private def head(path)
  JSON.parse(File.read_lines(path).first)
end

describe Burl::Mount::ReadLog do
  it "writes one line with the time, note, version, handle and process, and no more" do
    with_path do |path|
      Kept.new(path, now: NOW).add("0190aa", "beef", 3_u64, caller, NOW)
      File.read_lines(path).last.should eq(
        %({"t":"2026-12-27T12:00:00.000Z","note":"0190aa","version":"beef",) +
        %("handle":3,"pid":42,"start":900,"program":"vim"}))
    end
  end

  it "says from what time it is complete" do
    with_path do |path|
      Kept.new(path, now: NOW)
      File.read(path).should eq(
        %({"complete_from":"2026-12-27T12:00:00.000Z","earlier_rows":false}\n))
    end
  end

  it "keeps the file for its owner alone, made so or found otherwise" do
    with_path do |path|
      Kept.new(path)
      File.info(path).permissions.value.should eq(0o600)
      File.chmod(path, 0o644)
      Kept.new(path).add("n", "v", 1_u64, caller)
      File.info(path).permissions.value.should eq(0o600)
    end
  end

  it "starts a new file when one is full, and keeps the full one beside it" do
    with_path do |path|
      log = Kept.new(path, max_bytes: 2000, now: NOW)
      40.times { |i| log.add("note", "v", i.to_u64, caller, NOW + i.seconds) }
      older = "#{path}.1"
      (File.size(path) + File.size(older)).should be <= 2000
      (handles(older) + handles(path)).should eq((handles(older).first..39).to_a)
      head(path)["earlier_rows"].as_bool.should be_true
      head(path)["complete_from"].as_s.should eq(rows(path).first["t"].as_s)
      File.info(older).permissions.value.should eq(0o600)
    end
  end

  it "never rewrites a line: a full file is the same file under its new name" do
    with_path do |path|
      log = Kept.new(path, max_bytes: 2000, now: NOW)
      log.add("note", "v", 0_u64, caller, NOW)
      first = File.info(path)
      i = 0
      until File.exists?("#{path}.1")
        log.add("note", "v", (i += 1).to_u64, caller, NOW)
      end
      File.info("#{path}.1").same_file?(first).should be_true
    end
  end

  it "drops rows past their age" do
    with_path do |path|
      Kept.new(path, now: NOW).add("old", "v", 1_u64, caller, NOW)
      Kept.new(path, now: NOW + 31.days).add("new", "v", 2_u64, caller, NOW + 31.days)
      rows(path).map(&.["note"].as_s).should eq(["new"])
      File.exists?("#{path}.1").should be_false
      head(path)["earlier_rows"].as_bool.should be_true
    end
  end

  it "still says rows came before, after a long time with nothing opened" do
    with_path do |path|
      Kept.new(path, now: NOW).add("old", "v", 1_u64, caller, NOW)
      Kept.new(path, now: NOW + 31.days)
      Kept.new(path, now: NOW + 62.days).add("new", "v", 2_u64, caller, NOW + 62.days)
      head(path)["earlier_rows"].as_bool.should be_true
      handles(path).should eq([2])
    end
  end

  it "gives a file left empty, as by a kill between two steps, its first line again" do
    with_path do |path|
      Kept.new(path, now: NOW).add("kept", "v", 1_u64, caller, NOW)
      File.rename(path, "#{path}.1")
      File.write(path, "")
      Kept.new(path, now: NOW).add("new", "v", 2_u64, caller, NOW)
      head(path)["earlier_rows"].as_bool.should be_true
      handles("#{path}.1").should eq([1])
      handles(path).should eq([2])
    end
  end

  {% if flag?(:linux) %}
    it "raises for a row it cannot write" do
      with_path do |path|
        Dir.mkdir_p(File.dirname(path))
        File.symlink("/dev/full", path)
        expect_raises(IO::Error, "No space left") do
          Kept.new(path, now: NOW).add("n", "v", 1_u64, caller, NOW)
        end
      end
    end

    # Run by hand on a small filesystem of its own, never a real disk:
    # BURL_MOUNT_FULL_DIR names an empty folder on one.
    if full = ENV["BURL_MOUNT_FULL_DIR"]?
      it "leaves no part of a row behind on a full disk" do
        path = File.join(full, "mount-reads.log")
        log = Kept.new(path, now: NOW)
        written = 0
        expect_raises(IO::Error) do
          loop do
            log.add("note", "v" * 64, written.to_u64, caller, NOW)
            written += 1
          end
        end
        handles(path).should eq((0...written).to_a)
        File.read(path).should end_with("}\n")
      end
    end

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

private def add(log, n, who = caller, at = NOW)
  log.add("note", "v", n.to_u64, who, at)
end

describe Burl::Mount::ReadLogs do
  it "writes a process's first 16 opens in 60 s to one file and the rest to the other" do
    with_dir do |dir|
      log = Both.new(dir, now: NOW)
      20.times { |i| add(log, i) }
      handles("#{dir}/mount-reads.log").should eq((0..15).to_a)
      handles("#{dir}/mount-search-reads.log").should eq((16..19).to_a)
      add(log, 20, at: NOW + 60.seconds)
      handles("#{dir}/mount-reads.log").last.should eq(20)
    end
  end

  it "counts each process apart, a reused number among them" do
    with_dir do |dir|
      log = Both.new(dir, now: NOW)
      17.times { |i| add(log, i) }
      add(log, 17, caller(start: 901))
      add(log, 18, caller(pid: 43))
      handles("#{dir}/mount-reads.log").last(2).should eq([17, 18])
    end
  end

  it "writes past 200 opens in 60 s over all processes to the other file" do
    with_dir do |dir|
      log = Both.new(dir, now: NOW)
      205.times { |i| add(log, i, caller(pid: i)) }
      handles("#{dir}/mount-reads.log").should eq((0..199).to_a)
      handles("#{dir}/mount-search-reads.log").should eq((200..204).to_a)
      add(log, 205, caller(pid: 999), NOW + 60.seconds)
      handles("#{dir}/mount-reads.log").last.should eq(205)
    end
  end
end

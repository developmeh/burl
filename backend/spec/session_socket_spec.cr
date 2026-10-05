require "./spec_helper"
require "../src/burl/mcp"

# Plan 309, slice 1. `SessionSocket.resolve` over a process table built
# under a temp directory, shaped like the one measured 2026-10-05: each
# burl-mcp's parent is a `.claude-unwrapp` that owns `cc-socks/<pid>.sock`
# (bound in `net/unix`, its inode held in the parent's fds).
private class FakeProc
  getter root : String
  getter dir : String

  def initialize
    @root = File.join(Dir.tempdir, "burl-session-socket-#{Random::Secure.hex(6)}")
    @dir = File.join(@root, "cc-socks")
    Dir.mkdir_p(File.join(@root, "net"))
    Dir.mkdir_p(@dir)
    @unix = ["Num       RefCount Protocol Flags    Type St Inode Path"]
    flush
  end

  # A process: its comm (which may hold spaces and parentheses, as the
  # kernel allows) and its parent, written as `stat` lays them out.
  def process(pid : Int64, comm : String, ppid : Int64) : Nil
    base = File.join(@root, pid.to_s)
    Dir.mkdir_p(File.join(base, "fd"))
    File.write(File.join(base, "comm"), "#{comm}\n")
    File.write(File.join(base, "stat"), "#{pid} (#{comm}) S #{ppid} #{pid} #{pid} 0 -1 4194560 0 0")
  end

  # A socket bound at `<dir>/<name>` to `inode`, held open by `holder`
  # when there is one.
  def socket(name : String, inode : Int32, holder : Int64?) : Nil
    path = File.join(@dir, name)
    File.write(path, "")
    @unix << "0000000000000000: 00000002 00000000 00010000 0001 01 #{inode} #{path}"
    flush
    if pid = holder
      fd = File.join(@root, pid.to_s, "fd", "3")
      File.symlink("socket:[#{inode}]", fd)
    end
  end

  # A socket file left behind by a process that is gone: on disk, not
  # bound.
  def stale(name : String) : Nil
    File.write(File.join(@dir, name), "")
  end

  def resolve(pid : Int64) : Burl::MCP::SessionSocket
    Burl::MCP::SessionSocket.resolve(proc: @root, dir: @dir, pid: pid)
  end

  def cleanup : Nil
    FileUtils.rm_rf(@root)
  end

  private def flush : Nil
    File.write(File.join(@root, "net", "unix"), @unix.join("\n") + "\n")
  end
end

private def with_fake_proc(&)
  fake = FakeProc.new
  begin
    yield fake
  ensure
    fake.cleanup
  end
end

describe Burl::MCP::SessionSocket do
  # The measured shape: burl-mcp -> Claude, which owns `<pid>.sock`.
  it "resolves the socket of the Claude session that is its parent" do
    with_fake_proc do |fake|
      fake.process(3497, "bash", 3451)
      fake.process(9726, ".claude-unwrapp", 3497)
      fake.process(9809, "burl-mcp", 9726)
      fake.socket("9726.sock", 31505, holder: 9726)
      found = fake.resolve(9809)
      found.path.should eq(File.join(fake.dir, "9726.sock"))
      found.owner.should eq("9726 (.claude-unwrapp) owns #{File.join(fake.dir, "9726.sock")}")
      found.reason.should be_nil
      found.describe.should eq(found.owner)
    end
  end

  # The control: the same table with burl-mcp started from a terminal.
  it "resolves none for a burl-mcp started by hand from a terminal" do
    with_fake_proc do |fake|
      fake.process(3497, "bash", 3451)
      fake.process(9726, ".claude-unwrapp", 3497)
      fake.socket("9726.sock", 31505, holder: 9726)
      fake.process(4000, "bash", 3451)
      fake.process(4010, "burl-mcp", 4000)
      found = fake.resolve(4010)
      found.path.should be_nil
      found.owner.should be_nil
      found.reason.should eq("4000 (bash): #{File.join(fake.dir, "4000.sock")} is absent")
      found.describe.should eq("none: #{found.reason}")
    end
  end

  # The coordinator's ruling: the parent only. A scratch burl-mcp from an
  # agent's Bash tool must not take that agent's session as its own.
  it "resolves none for a burl-mcp under a Claude session's shell, not the session's socket" do
    with_fake_proc do |fake|
      fake.process(9726, ".claude-unwrapp", 3497)
      fake.socket("9726.sock", 31505, holder: 9726)
      fake.process(1780914, "bash", 9726)
      fake.process(1780990, "burl-mcp", 1780914)
      found = fake.resolve(1780990)
      found.path.should be_nil
      found.reason.not_nil!.should contain("1780914 (bash)")
    end
  end

  # A session that died without removing its socket: the file is there,
  # nothing is bound to it (measured: `1609777.sock`, no process 1609777).
  it "resolves none for a socket file nothing is bound to" do
    with_fake_proc do |fake|
      fake.process(1609777, ".claude-unwrapp", 3497)
      fake.process(1609800, "burl-mcp", 1609777)
      fake.stale("1609777.sock")
      found = fake.resolve(1609800)
      found.path.should be_nil
      found.reason.not_nil!.should contain("not bound (stale)")
    end
  end

  # A reused pid: the parent's pid names a bound socket, but the inode
  # bound there is held by some other process, not by the parent.
  it "resolves none when the socket named for its parent is held by another process" do
    with_fake_proc do |fake|
      fake.process(5000, "bash", 3451)
      fake.process(5001, "burl-mcp", 5000)
      fake.process(7777, ".claude-unwrapp", 3497)
      fake.socket("5000.sock", 42000, holder: 7777)
      found = fake.resolve(5001)
      found.path.should be_nil
      found.reason.not_nil!.should contain("bound, but not by 5000")
    end
  end

  # `stat`'s comm may hold spaces and a `)`; the PPID is read after the
  # last one. The comm is burl-mcp's own: its `stat` is the one parsed.
  it "reads the parent past a comm holding spaces and parentheses" do
    with_fake_proc do |fake|
      fake.process(9726, ".claude-unwrapp", 3497)
      fake.process(9809, "burl (mcp) 2", 9726)
      fake.socket("9726.sock", 31505, holder: 9726)
      fake.resolve(9809).path.should eq(File.join(fake.dir, "9726.sock"))
    end
  end

  # A process whose parent is gone (reparented to init) has no session.
  it "resolves none past init" do
    with_fake_proc do |fake|
      fake.process(9809, "burl-mcp", 1)
      found = fake.resolve(9809)
      found.path.should be_nil
      found.reason.should eq("no parent past 9809")
    end
  end
end

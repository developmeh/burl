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
    socket_at(File.join(@dir, name), inode, holder)
  end

  # The same, at a path outside `dir`: where `$CLAUDE_CODE_MESSAGING_SOCKET`
  # points when Claude Code bound somewhere else.
  def socket_at(path : String, inode : Int32, holder : Int64?) : Nil
    Dir.mkdir_p(File.dirname(path))
    File.write(path, "")
    @unix << "0000000000000000: 00000002 00000000 00010000 0001 01 #{inode} #{path}"
    flush
    if pid = holder
      fd = File.join(@root, pid.to_s, "fd", "3")
      File.symlink("socket:[#{inode}]", fd)
    end
  end

  # A connection to `<dir>/<name>` the listener has not accepted yet: a
  # second line under the same path, state 02 and inode 0 (burl-ff,
  # measured 2026-10-05). Written after whatever is already listed.
  def pending(name : String) : Nil
    @unix << "0000000000000000: 00000002 00000000 00000000 0001 02 0 #{File.join(@dir, name)}"
    flush
  end

  # A socket file left behind by a process that is gone: on disk, not
  # bound.
  def stale(name : String) : Nil
    File.write(File.join(@dir, name), "")
  end

  # `hint` is passed even when nil, so the spec process's own
  # `$CLAUDE_CODE_MESSAGING_SOCKET` (set when run from an agent's shell)
  # cannot reach the resolver.
  def resolve(pid : Int64, hint : String? = nil) : Burl::MCP::SessionSocket
    Burl::MCP::SessionSocket.resolve(proc: @root, dir: @dir, pid: pid, hint: hint)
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

  # Claude Code bound outside `cc-socks` (a path past 103 bytes falls
  # back to `/tmp/cc-socks-<uid>`, or `--messaging-socket-path`) and
  # exported where: the hint is tried after the name, under the same test.
  it "resolves the exported path when the session bound its socket elsewhere" do
    with_fake_proc do |fake|
      fake.process(9726, ".claude-unwrapp", 3497)
      fake.process(9809, "burl-mcp", 9726)
      elsewhere = File.join(fake.root, "tmp", "cc-socks-1000", "9726.sock")
      fake.socket_at(elsewhere, 31505, holder: 9726)
      fake.resolve(9809).path.should be_nil # the control: the name alone misses it
      found = fake.resolve(9809, hint: elsewhere)
      found.path.should eq(elsewhere)
      found.owner.should eq("9726 (.claude-unwrapp) owns #{elsewhere}")
    end
  end

  # The hint with no standing: an agent's Bash tool inherits the session's
  # variable, so a burl-mcp started there carries the session's real,
  # bound path. Its parent is the shell, which does not hold it.
  it "refuses the exported path when its parent does not hold it" do
    with_fake_proc do |fake|
      fake.process(9726, ".claude-unwrapp", 3497)
      fake.socket("9726.sock", 31505, holder: 9726)
      fake.process(1780914, "bash", 9726)
      fake.process(1780990, "burl-mcp", 1780914)
      hint = File.join(fake.dir, "9726.sock")
      found = fake.resolve(1780990, hint: hint)
      found.path.should be_nil
      found.reason.not_nil!.should contain("#{hint} is bound, but not by 1780914")
    end
  end

  # burl-ff, 2026-10-05: one connection waiting on the session's inbox
  # lists the path twice, the listener first and the pending one after
  # it with inode 0. Keeping one inode per path kept the 0, and the
  # session's own socket read "bound, but not by" it.
  it "resolves the session's socket while a connection to it is pending" do
    with_fake_proc do |fake|
      fake.process(9726, ".claude-unwrapp", 3497)
      fake.process(9809, "burl-mcp", 9726)
      fake.socket("9726.sock", 31505, holder: 9726)
      fake.pending("9726.sock")
      File.read(File.join(fake.root, "net", "unix")).lines.count(&.ends_with?("9726.sock")).should eq(2)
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

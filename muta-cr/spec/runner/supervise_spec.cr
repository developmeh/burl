require "./runner_helper"

private def supervised(limits = Muta::Runner::Limits.new(deadline: 20.seconds, mem_max_mb: 0_i64, grace: 500.milliseconds))
  s = Muta::Runner::Supervised.new(limits)
  s.tick = 50.milliseconds
  s
end

private def run(s : Muta::Runner::Supervised, dir : String, argv : Array(String), wait = 15.seconds) : Int32
  RunnerSupport.within(wait, argv.join(" ")) do
    s.run(argv, chdir: dir, env: nil, log: File.join(dir, "stdout.log"), readings: File.join(dir, "readings.tsv"))
  end
end

# Starts the command the way `Supervised#run` does, and answers its pid.
private def start(s : Muta::Runner::Supervised, argv : Array(String)) : Process
  cmd = s.command(argv)
  Process.new(cmd[0], cmd[1..], input: Process::Redirect::Close, output: Process::Redirect::Close,
    error: Process::Redirect::Close)
end

describe "runner" do
  it "deadline: a command that finishes returns its own status" do
    dir = RunnerSupport.tmp("fast")
    run(supervised, dir, ["sh", "-c", "exit 7"]).should eq(7)
    File.exists?(File.join(dir, "readings.tsv")).should be_false
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "deadline: a death by signal reads as 128 plus the signal" do
    dir = RunnerSupport.tmp("sig")
    run(supervised, dir, ["sh", "-c", "kill -SEGV $$"]).should eq(139)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "deadline: a command past its deadline is ended and answers 124" do
    dir = RunnerSupport.tmp("slow")
    s = supervised(Muta::Runner::Limits.new(deadline: 1.second, mem_max_mb: 0_i64, grace: 500.milliseconds))
    run(s, dir, ["sh", "-c", "echo $$ > pid; exec sleep 30"]).should eq(124)
    RunnerSupport.gone?(File.read(File.join(dir, "pid")).to_i64).should be_true
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "deadline: the readings are taken before the kill" do
    dir = RunnerSupport.tmp("readings")
    s = supervised(Muta::Runner::Limits.new(deadline: 1.second, mem_max_mb: 0_i64, grace: 500.milliseconds))
    run(s, dir, ["sh", "-c", "exec sleep 30"])
    readings = File.read_lines(File.join(dir, "readings.tsv"))
    readings[0].should eq("# deadline 1s expired; sampled before the kill")
    readings.reject(&.starts_with?('#')).map(&.split('\t').last).should contain("sleep")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "deadline: counted on the clock, not in passes of the loop" do
    dir = RunnerSupport.tmp("wall")
    s = supervised(Muta::Runner::Limits.new(deadline: 1.second, mem_max_mb: 0_i64, grace: 500.milliseconds))
    # Each pass costs 0.5 s, as on a box in a swap storm: counted in
    # 50 ms passes, a 1 s deadline would take 20 of them, 10 s.
    s.on_tick = -> { sleep 500.milliseconds }
    started = Time.instant
    run(s, dir, ["sh", "-c", "exec sleep 30"]).should eq(124)
    (Time.instant - started).should be < 4.seconds
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "deadline: a member that ignores TERM is killed" do
    dir = RunnerSupport.tmp("stubborn")
    s = supervised(Muta::Runner::Limits.new(deadline: 1.second, mem_max_mb: 0_i64, grace: 500.milliseconds))
    run(s, dir, ["sh", "-c", "trap '' TERM; echo $$ > pid; while :; do sleep 1; done"]).should eq(124)
    RunnerSupport.gone?(File.read(File.join(dir, "pid")).to_i64).should be_true
  ensure
    # A loop that ignores TERM never ends by itself, so a run of this
    # example that fails must not leave it behind.
    if dir
      File.read(File.join(dir, "pid")).to_i64?.try { |pid| Process.signal(Signal::KILL, pid) } rescue nil
      FileUtils.rm_rf(dir)
    end
  end

  it "deadline: a background member of the group does not outlive the kill" do
    dir = RunnerSupport.tmp("orphan")
    s = supervised(Muta::Runner::Limits.new(deadline: 1.second, mem_max_mb: 0_i64, grace: 500.milliseconds))
    # The leader dies of TERM; its child ignores TERM and would live on.
    run(s, dir, ["sh", "-c", "(exec sh -c 'trap \"\" TERM; echo $$ > pid; sleep 30') & sleep 30"]).should eq(124)
    RunnerSupport.gone?(File.read(File.join(dir, "pid")).to_i64).should be_true
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "group: the command leads a process group of its own" do
    s = supervised
    child = start(s, ["sleep", "20"])
    pid = child.pid.to_i64
    200.times { break if Muta::Runner::Supervised.pgid(pid) == pid; sleep 50.milliseconds }
    Muta::Runner::Supervised.pgid(pid).should eq(pid)
    Muta::Runner::Supervised.pgid(pid).should_not eq(Muta::Runner::Supervised.pgid(Process.pid.to_i64))
  ensure
    child.try &.signal(Signal::KILL) rescue nil
    child.try &.wait
  end

  it "group: a child that joins its group late is waited for, then signalled as a group" do
    s = supervised
    err = IO::Memory.new
    s.stderr = err
    # setsid(1) made late, the race a busy box loses: read at once, the
    # child is still in the caller's group.
    s.setsid = ["sh", "-c", %(sleep 0.5; exec setsid "$@"), "sh"]
    child = start(s, ["sleep", "20"])
    pid = child.pid.to_i64
    Muta::Runner::Supervised.pgid(pid).should eq(Muta::Runner::Supervised.pgid(Process.pid.to_i64))
    s.signal_group(Signal::KILL, pid)
    RunnerSupport.within(5.seconds, "the child's death") { child.wait }.exit_signal?.should eq(Signal::KILL)
    err.to_s.should eq("")
  ensure
    child.try &.signal(Signal::KILL) rescue nil
  end

  it "group: a child that never joins its group is signalled alone, and the caller's group is left" do
    dir = RunnerSupport.tmp("held")
    fifo = File.join(dir, "hold")
    Process.run("mkfifo", [fifo]).success?.should be_true
    s = supervised
    err = IO::Memory.new
    s.stderr = err
    # The shim opens a fifo nothing writes, so the child stays outside
    # its group however late the signal is sent.
    s.setsid = ["sh", "-c", %(read -r _ < "$0"; exec setsid "$@"), fifo]
    child = start(s, ["sleep", "20"])
    pid = child.pid.to_i64
    s.signal_group(Signal::KILL, pid)
    RunnerSupport.within(5.seconds, "the child's death") { child.wait }.exit_signal?.should eq(Signal::KILL)
    err.to_s.should contain("signalling it alone")
  ensure
    child.try &.signal(Signal::KILL) rescue nil
    FileUtils.rm_rf(dir) if dir
  end

  it "memory: sampled while the command runs, with the pids it was read from" do
    dir = RunnerSupport.tmp("mem")
    s = supervised(Muta::Runner::Limits.new(deadline: 20.seconds, mem_max_mb: 0_i64, mem_every: 200.milliseconds))
    run(s, dir, ["sh", "-c", "sleep 1; :"]).should eq(0)
    row = File.read_lines(File.join(dir, "memory.tsv")).reject(&.starts_with?('#')).first.split('\t')
    row[0].to_i.should be > 0
    row[4].split.size.should be >= 1
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "memory: a command that grows past the cap is killed at once, and the readings name the cap" do
    dir = RunnerSupport.tmp("cap")
    s = supervised(Muta::Runner::Limits.new(deadline: 30.seconds, mem_max_mb: 60_i64, mem_every: 200.milliseconds))
    # Under `ulimit -v` so a cap that does not fire ends this fixture
    # with a status of its own and never reaches the box.
    grow = %(ulimit -v 1048576; s="$(head -c 1048576 /dev/zero | tr "\\0" x)"; a=(); while :; do a+=("$s"); sleep 0.01; done)
    run(s, dir, ["bash", "-c", grow], wait: 40.seconds).should eq(124)
    File.read_lines(File.join(dir, "readings.tsv"))[0].should match(/\A# memory cap 60 MiB exceeded: \d+ MiB rss\+swap at \d+s; killed at once, nothing sampled after\z/)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "memory: a command that stays under the cap returns its own status" do
    dir = RunnerSupport.tmp("under")
    s = supervised(Muta::Runner::Limits.new(deadline: 30.seconds, mem_max_mb: 400_i64, mem_every: 200.milliseconds))
    run(s, dir, ["sh", "-c", "sleep 1; exit 3"]).should eq(3)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "memory: the scope arm asks systemd-run for a scope with MemoryMax, no swap, and OOMPolicy=continue" do
    s = supervised(Muta::Runner::Limits.new(mem_max_mb: 512_i64, arm: Muta::Runner::MemArm::Scope))
    cmd = s.command(["crystal", "spec"], "/tmp/e")
    at = cmd.index!("systemd-run")
    cmd[at, 12].should eq(["systemd-run", "--user", "--scope", "--quiet", "--collect", "-p", "MemoryMax=512M",
                           "-p", "MemorySwapMax=0", "-p", "OOMPolicy=continue", "--"])
    cmd.last(2).should eq(["crystal", "spec"])
    supervised(Muta::Runner::Limits.new(mem_max_mb: 512_i64)).command(["true"]).should_not contain("systemd-run")
  end

  it "memory: a kernel kill inside the scope is a limit that fired, not the command's own status" do
    dir = RunnerSupport.tmp("scope")
    # No user systemd answers inside a build sandbox, so the scope is a
    # stand-in that runs the command, and the kill count is a file.
    File.write(File.join(dir, "systemd-run"), %(#!/bin/sh\nwhile [ "$1" != -- ]; do shift; done; shift; exec "$@"\n))
    File.chmod(File.join(dir, "systemd-run"), 0o755)
    File.write(File.join(dir, "events"), "low 0\nhigh 0\nmax 41\noom 1\noom_kill 1\noom_group_kill 0\n")
    s = supervised(Muta::Runner::Limits.new(deadline: 20.seconds, mem_max_mb: 512_i64, arm: Muta::Runner::MemArm::Scope))
    s.systemd_run = [File.join(dir, "systemd-run")]
    s.events_file = File.join(dir, "events")
    run(s, dir, ["sh", "-c", "kill -KILL $$"]).should eq(124)
    File.read_lines(File.join(dir, "readings.tsv"))[0].should start_with("# memory cap 512 MiB exceeded: the kernel killed 1 process(es) in the run's scope")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "memory: a scope with no kernel kill returns the command's own status" do
    dir = RunnerSupport.tmp("scope0")
    File.write(File.join(dir, "systemd-run"), %(#!/bin/sh\nwhile [ "$1" != -- ]; do shift; done; shift; exec "$@"\n))
    File.chmod(File.join(dir, "systemd-run"), 0o755)
    File.write(File.join(dir, "events"), "low 0\nhigh 0\nmax 0\noom 0\noom_kill 0\n")
    s = supervised(Muta::Runner::Limits.new(deadline: 20.seconds, mem_max_mb: 512_i64, arm: Muta::Runner::MemArm::Scope))
    s.systemd_run = [File.join(dir, "systemd-run")]
    s.events_file = File.join(dir, "events")
    run(s, dir, ["sh", "-c", "exit 3"]).should eq(3)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "oom score: the command and what it starts run at 1000" do
    dir = RunnerSupport.tmp("adj")
    run(supervised, dir, ["sh", "-c", "cat /proc/self/oom_score_adj"]).should eq(0)
    File.read(File.join(dir, "stdout.log")).strip.should eq("1000")
  ensure
    FileUtils.rm_rf(dir) if dir
  end
end

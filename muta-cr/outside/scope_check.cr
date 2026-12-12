require "../spec/runner/runner_helper"

# The kernel arm of the memory cap, against the real `systemd-run`. It is
# outside spec/ because a nix build has no user systemd, and the suite
# there may not pend. Run it from muta-cr/ on a machine that has one:
#
#     crystal spec outside/scope_check.cr
#
# With no user systemd it fails and says so; it never pends, because a
# pending case reads as one that passed.
describe "scope" do
  it "a command that grows past MemoryMax is ended by the kernel, and the run is DID-NOT-FINISH" do
    unless Muta::Runner::Supervised.scope_available?
      fail "no user systemd answers `systemd-run --user --scope` here, so the kernel arm cannot be shown"
    end
    dir = RunnerSupport.tmp("realscope")
    limits = Muta::Runner::Limits.new(deadline: 60.seconds, mem_max_mb: 100_i64, mem_every: 30.seconds,
      arm: Muta::Runner::MemArm::Scope)
    s = Muta::Runner::Supervised.new(limits)
    # Sampled every 30 s, so only the kernel can be what ends it. Under
    # `ulimit -v` so a cap that does not fire ends the fixture with a
    # status of its own.
    grow = %(ulimit -v 1048576; s="$(head -c 1048576 /dev/zero | tr "\\0" x)"; a=(); while :; do a+=("$s"); sleep 0.01; done)
    rc = RunnerSupport.within(90.seconds, "the capped run") do
      s.run(["bash", "-c", grow], chdir: dir, env: nil, log: File.join(dir, "stdout.log"),
        readings: File.join(dir, "readings.tsv"))
    end
    rc.should eq(124)
    File.read_lines(File.join(dir, "readings.tsv"))[0].should start_with("# memory cap 100 MiB exceeded: the kernel killed")
  ensure
    FileUtils.rm_rf(dir) if dir
  end
end

require "./runner_helper"

private def outcome(dir, rc, want = nil, log = RunnerSupport::NO_KERNEL_LOG)
  Muta::Runner::Outcome.of(dir, rc, want, "the run", log)
end

# A full-suite run held to a baseline of `baseline`'s rows.
private def full(dir, rc, baseline : Array(String))
  Muta::Runner::Outcome.of(dir, rc, baseline.size, "the run", RunnerSupport::NO_KERNEL_LOG, baseline)
end

private def write_crash(dir, rc)
  Muta::Runner::Outcome.write_crash(dir, rc, 0, "-", RunnerSupport::NO_KERNEL_LOG)
end

private def crash_file(text : String) : String
  dir = RunnerSupport.tmp("crashfile")
  path = File.join(dir, "crash.txt")
  File.write(path, text)
  path
end

# A JUnit file whose middle row holds a 21 MB message, as a spec printing
# a whole `Bytes` diff writes it (rehydrate_spec, 2026-12-14). `tag` is
# the row's child element; `after` follows its message, as `type` does.
private def big_junit(dir : String, tag : String, after : String = "") : Nil
  Dir.mkdir_p(dir)
  File.open(File.join(dir, "output.xml"), "w") do |f|
    f << %(<?xml version="1.0"?>\n<testsuite tests="3">\n)
    f << %(  <testcase file="a_spec.cr" classname="a" name="passes 0" line="1" time="0.0"/>\n)
    f << %(  <testcase file="a_spec.cr" classname="a" name="prints a whole diff" line="2" time="0.0">\n)
    f << "    <" << tag << %( message="Expected: Bytes[88,\n)
    3_000_000.times { f << "  172,\n" }
    f << %(]"#{after}>x</#{tag}>\n  </testcase>\n)
    f << %(  <testcase file="a_spec.cr" classname="a" name="passes 1" line="3" time="0.0"/>\n)
    f << "</testsuite>\n"
  end
end

# Bytes that are not UTF-8, as a mutant can make a spec print them:
# mutant 507 (2026-12-15) had the host answer with a whole SQLite file,
# which a spec quoted in its error message.
RAW_ANSWER = Bytes[0x53, 0x51, 0x4c, 0x00, 0x10, 0x80, 0xc3, 0xff, 0x0a]

# A JUnit file whose middle row has a raw byte in its name and the raw
# answer in its error message, as Crystal's JUnit formatter writes them.
private def raw_junit(dir : String) : Nil
  File.open(File.join(dir, "output.xml"), "w") do |f|
    f << %(<?xml version="1.0"?>\n<testsuite tests="3">\n)
    f << %(  <testcase file="a_spec.cr" classname="a" name="passes 0" line="1" time="0.0"/>\n)
    f << %(  <testcase file="a_spec.cr" classname="a" name="reads the answer )
    f.write(Bytes[0xff])
    f << %(" line="2" time="0.0">\n    <error message="the host answered 200: )
    f.write(RAW_ANSWER)
    f << %(" type="Spec::AssertionFailed">x</error>\n  </testcase>\n)
    f << %(  <testcase file="a_spec.cr" classname="a" name="passes 1" line="3" time="0.0"/>\n)
    f << "</testsuite>\n"
  end
end

QUIET = "# crashed: exit 1, signal -\n# signal read from: -\n# testcases recorded 0, baseline -\n# signature: none\n"
LOUD  = "# crashed: exit 139, signal SEGV\n# signal read from: exit status\n# testcases recorded 0, baseline -\n# signature: none\n"

describe "runner" do
  it "outcome: a run that recorded its testcases ran" do
    dir = RunnerSupport.tmp("ran")
    RunnerSupport.junit(dir, 3, ["fails"])
    outcome(dir, 1).ran?.should be_true
    outcome(dir, 1, 4).ran?.should be_true
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: status 124 is DID-NOT-FINISH whatever the JUnit holds" do
    dir = RunnerSupport.tmp("dnf")
    RunnerSupport.junit(dir, 3)
    outcome(dir, 124, 3).did_not_finish?.should be_true
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: a one-file run with no testcase crashed, even with exit 0" do
    dir = RunnerSupport.tmp("empty")
    Dir.mkdir_p(dir)
    outcome(dir, 0).crashed?.should be_true
    File.exists?(File.join(dir, "crash.txt")).should be_true
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: a full run short of the baseline's count crashed" do
    dir = RunnerSupport.tmp("short")
    RunnerSupport.junit(dir, 2, ["fails"])
    outcome(dir, 1, 10).crashed?.should be_true
    File.read(File.join(dir, "crash.txt")).should contain("# testcases recorded 3, baseline 10")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: a full run short of the baseline's count with exit 0 refuses with 5" do
    dir = RunnerSupport.tmp("short0")
    RunnerSupport.junit(dir, 3)
    RunnerSupport.refusal { outcome(dir, 0, 10) }.status.should eq(5)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: a full run with more testcases than the baseline refuses with 5" do
    dir = RunnerSupport.tmp("more")
    RunnerSupport.junit(dir, 12)
    RunnerSupport.refusal { outcome(dir, 1, 10) }.status.should eq(5)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: a full run whose only extra is a failing report of its own file ran" do
    dir = RunnerSupport.tmp("leak")
    RunnerSupport.junit(dir, 10)
    RunnerSupport.report(dir, RunnerSupport::LEAK_FILE, RunnerSupport::LEAK_CLASS, RunnerSupport::LEAK_NAME)
    full(dir, 1, RunnerSupport.passing_ids(10)).ran?.should be_true
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: a full run whose only extra is a failing report under an example's own file and line ran" do
    dir = RunnerSupport.tmp("busy")
    RunnerSupport.junit(dir, 10)
    RunnerSupport.report(dir, "a_spec.cr", "a", "passes 3 [busy guard]", line: 1)
    full(dir, 1, RunnerSupport.passing_ids(10)).ran?.should be_true
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: an extra passing testcase refuses with 5" do
    dir = RunnerSupport.tmp("extrapass")
    RunnerSupport.junit(dir, 10)
    RunnerSupport.report(dir, RunnerSupport::LEAK_FILE, RunnerSupport::LEAK_CLASS, RunnerSupport::LEAK_NAME, failing: false)
    RunnerSupport.refusal { full(dir, 1, RunnerSupport.passing_ids(10)) }.status.should eq(5)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: a missing baseline testcase beside failing extras refuses with 5" do
    dir = RunnerSupport.tmp("missing")
    RunnerSupport.junit(dir, 9)
    RunnerSupport.report(dir, RunnerSupport::LEAK_FILE, RunnerSupport::LEAK_CLASS, RunnerSupport::LEAK_NAME)
    RunnerSupport.report(dir, "a_spec.cr", "a", "passes 3 [busy guard]", line: 1)
    RunnerSupport.refusal { full(dir, 1, RunnerSupport.passing_ids(10)) }.status.should eq(5)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: a failing extra in a run that exited 0 refuses with 5" do
    dir = RunnerSupport.tmp("exit0")
    RunnerSupport.junit(dir, 10)
    RunnerSupport.report(dir, RunnerSupport::LEAK_FILE, RunnerSupport::LEAK_CLASS, RunnerSupport::LEAK_NAME)
    RunnerSupport.refusal { full(dir, 0, RunnerSupport.passing_ids(10)) }.status.should eq(5)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: a report the baseline already failed is in its count, not an extra" do
    dir = RunnerSupport.tmp("known")
    RunnerSupport.junit(dir, 10)
    RunnerSupport.report(dir, "spec/support/old.cr", "spec.support.old", "was red unmutated")
    RunnerSupport.report(dir, RunnerSupport::LEAK_FILE, RunnerSupport::LEAK_CLASS, RunnerSupport::LEAK_NAME)
    full(dir, 1, RunnerSupport.passing_ids(10) + ["spec.support.old.was red unmutated"]).ran?.should be_true
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "outcome: a name the baseline used, recorded once more, refuses with 5" do
    dir = RunnerSupport.tmp("again")
    RunnerSupport.junit(dir, 10)
    RunnerSupport.report(dir, "spec/support/old.cr", "spec.support.old", "was red unmutated")
    RunnerSupport.report(dir, "spec/support/old.cr", "spec.support.old", "was red unmutated")
    RunnerSupport.refusal { full(dir, 1, RunnerSupport.passing_ids(10) + ["spec.support.old.was red unmutated"]) }.status.should eq(5)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "conditional: a failing leak guard and a failing busy guard are the suite's own reports, an ordinary failure is not" do
    dir = RunnerSupport.tmp("cond")
    RunnerSupport.junit(dir, 3)
    RunnerSupport.report(dir, RunnerSupport::LEAK_FILE, RunnerSupport::LEAK_CLASS, RunnerSupport::LEAK_NAME)
    RunnerSupport.report(dir, "a_spec.cr", "a", "passes 1 [busy guard]", line: 1)
    RunnerSupport.report(dir, "spec/support/old.cr", "spec.support.old", "was red unmutated")
    Muta::Runner::Outcome.conditional_failures(dir).sort.should eq(
      ["a.passes 1 [busy guard]", "spec.support.leak_guard.#{RunnerSupport::LEAK_NAME}"])
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "conditional: a passing leak guard is not a failure to retake for" do
    dir = RunnerSupport.tmp("condpass")
    RunnerSupport.junit(dir, 3)
    RunnerSupport.report(dir, RunnerSupport::LEAK_FILE, RunnerSupport::LEAK_CLASS, RunnerSupport::LEAK_NAME, failing: false)
    Muta::Runner::Outcome.conditional_failures(dir).should be_empty
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "rows: a failure whose message runs to megabytes is read, and so is every row after it" do
    dir = RunnerSupport.tmp("bigbody")
    big_junit(dir, "failure")
    Muta::Runner::Outcome.rows(dir).should eq(
      [{"a.passes 0", false}, {"a.prints a whole diff", true}, {"a.passes 1", false}])
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "oracle: an error whose message runs to megabytes is read, with its type, and so is every row after it" do
    dir = RunnerSupport.tmp("bigerror")
    big_junit(dir, "error", %( type="Spec::AssertionFailed"))
    Muta::Oracle.parse(File.read(File.join(dir, "output.xml"))).should eq([
      Muta::Oracle::Example.new("a", "passes 0", Muta::Oracle::Outcome::Pass),
      Muta::Oracle::Example.new("a", "prints a whole diff", Muta::Oracle::Outcome::Error, "Spec::AssertionFailed"),
      Muta::Oracle::Example.new("a", "passes 1", Muta::Oracle::Outcome::Pass),
    ])
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "rows: an escaped </testcase> in an error message does not end its row" do
    dir = RunnerSupport.tmp("escbody")
    Dir.mkdir_p(dir)
    File.write(File.join(dir, "output.xml"), <<-XML)
      <?xml version="1.0"?>
      <testsuite tests="2">
        <testcase file="a_spec.cr" classname="a" name="quotes a row" line="1" time="0.0">
          <error message="Expected: &lt;/testcase&gt; and &lt;failure&gt;">x</error>
        </testcase>
        <testcase file="a_spec.cr" classname="a" name="passes 0" line="2" time="0.0"/>
      </testsuite>
      XML
    Muta::Runner::Outcome.rows(dir).should eq([{"a.quotes a row", true}, {"a.passes 0", false}])
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "identities: an error whose name and message hold raw bytes is read, and its killer's name is valid text" do
    dir = RunnerSupport.tmp("rawids")
    raw_junit(dir)
    ids = Muta::Runner::Outcome.identities(dir)
    ids.should eq(Set{ {"error", "a.reads the answer �"} })
    ids.all? { |_, name| name.valid_encoding? }.should be_true
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "rows: a row whose name and message hold raw bytes is read, and so is every row after it" do
    dir = RunnerSupport.tmp("rawrows")
    raw_junit(dir)
    Muta::Runner::Outcome.rows(dir).should eq(
      [{"a.passes 0", false}, {"a.reads the answer �", true}, {"a.passes 1", false}])
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "floor: a baseline that recorded fewer testcases than the floor refuses with 5" do
    dir = RunnerSupport.tmp("floor")
    RunnerSupport.junit(dir, 3)
    Muta::Runner::Outcome.assert_ran(dir, "the baseline", 3).should eq(3)
    RunnerSupport.refusal { Muta::Runner::Outcome.assert_ran(dir, "the baseline", 4) }.status.should eq(5)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "floor: a baseline with no JUnit file refuses with 5" do
    dir = RunnerSupport.tmp("nofile")
    RunnerSupport.refusal { Muta::Runner::Outcome.assert_ran(dir, "the baseline", 1) }.status.should eq(5)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "crash: a status over 128 names the signal" do
    dir = RunnerSupport.tmp("c1")
    write_crash(dir, 139)
    crash = File.read_lines(File.join(dir, "crash.txt"))
    crash[0].should eq("# crashed: exit 139, signal SEGV")
    crash[1].should eq("# signal read from: exit status")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "crash: Crystal's own handler is read from the log's (signal N)" do
    dir = RunnerSupport.tmp("c2")
    File.write(File.join(dir, "stdout.log"), "Invalid memory access (signal 11) at address 0x0\n")
    write_crash(dir, 11)
    crash = File.read_lines(File.join(dir, "crash.txt"))
    crash[0].should eq("# crashed: exit 11, signal SEGV")
    crash[3].should eq("# signature: Invalid memory access")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "crash: a signal the driver reports as a sentence is read from the sentence" do
    dir = RunnerSupport.tmp("c3")
    File.write(File.join(dir, "stdout.log"), "....\nProcess terminated abnormally\n")
    write_crash(dir, 1)
    crash = File.read_lines(File.join(dir, "crash.txt"))
    crash[0].should eq("# crashed: exit 1, signal ABRT|HUP|KILL|QUIT|TERM")
    crash[1].should eq("# signal read from: crystal's driver: Process terminated abnormally")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "crash: the readings end with the log's last lines" do
    dir = RunnerSupport.tmp("c4")
    File.write(File.join(dir, "stdout.log"), (1..30).map { |i| "line #{i}" }.join("\n") + "\n")
    write_crash(dir, 1)
    crash = File.read_lines(File.join(dir, "crash.txt"))
    crash.should contain("line 30")
    crash.should contain("line 11")
    crash.should_not contain("line 10")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "crash: a log of raw bytes is read, and so is the driver's sentence after them" do
    dir = RunnerSupport.tmp("c4raw")
    File.open(File.join(dir, "stdout.log"), "w") do |f|
      f.write(RAW_ANSWER)
      f << "Process terminated abnormally\n"
    end
    write_crash(dir, 1)
    text = File.read(File.join(dir, "crash.txt"))
    text.valid_encoding?.should be_true
    text.lines[0].should eq("# crashed: exit 1, signal ABRT|HUP|KILL|QUIT|TERM")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "crash: the memory sampled before it died is in the readings" do
    dir = RunnerSupport.tmp("c5")
    File.write(File.join(dir, "memory.tsv"), "# x\n# started_epoch\t1000\n# peak_kb\tpeak_at_s\tlast_kb\tlast_at_s\tpids\n2048000\t4\t1024000\t6\t77 78\n")
    write_crash(dir, 137)
    File.read(File.join(dir, "crash.txt")).should contain("# memory: peak 2000 MiB rss+swap at 4s; last sample 1000 MiB at 6s")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "kernel: a kill of a sampled pid inside the run's window is this run's" do
    dir = RunnerSupport.tmp("k1")
    memory = File.join(dir, "memory.tsv")
    File.write(memory, "# started_epoch\t1000\n100\t1\t100\t1\t77 78\n")
    log = Muta::Runner::Outcome::KernelLog.new { |_s| "1005.5 box kernel: Out of memory: Killed process 78 (other) total-vm:1kB, oom_score_adj:0\n" }
    Muta::Runner::Outcome.oom_line(memory, log, 1010_i64).should eq("# kernel: Out of memory: Killed process 78 (other) total-vm:1kB, oom_score_adj:0")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "kernel: a kill before the run's window is not this run's, whatever its pid" do
    dir = RunnerSupport.tmp("k2")
    memory = File.join(dir, "memory.tsv")
    File.write(memory, "# started_epoch\t1000\n100\t1\t100\t1\t77 78\n")
    log = Muta::Runner::Outcome::KernelLog.new { |_s| "900.0 box kernel: Out of memory: Killed process 78 (other) total-vm:1kB, oom_score_adj:0\n" }
    Muta::Runner::Outcome.oom_line(memory, log, 1010_i64).should eq("# kernel: no OOM kill in the run's window")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "kernel: an unsampled crystal-run-* at oom_score_adj 1000 is this run's" do
    dir = RunnerSupport.tmp("k3")
    memory = File.join(dir, "memory.tsv")
    File.write(memory, "# started_epoch\t1000\n100\t1\t100\t1\t77 78\n")
    log = Muta::Runner::Outcome::KernelLog.new { |_s| "1003.0 box kernel: Out of memory: Killed process 4242 (crystal-run-__m) total-vm:1kB, oom_score_adj:1000\n" }
    Muta::Runner::Outcome.oom_line(memory, log, 1010_i64).should start_with("# kernel: Out of memory: Killed process 4242")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "kernel: a neighbour's kill inside the window is counted and not claimed" do
    dir = RunnerSupport.tmp("k4")
    memory = File.join(dir, "memory.tsv")
    File.write(memory, "# started_epoch\t1000\n100\t1\t100\t1\t77 78\n")
    log = Muta::Runner::Outcome::KernelLog.new { |_s| "1003.0 box kernel: Out of memory: Killed process 4242 (grafana) total-vm:1kB, oom_score_adj:975\n" }
    Muta::Runner::Outcome.oom_line(memory, log, 1010_i64).should start_with("# kernel: 1 OOM kill(s) in the run's window, none of this run's")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "kernel: a log this user may not read is said, not read as no kill" do
    dir = RunnerSupport.tmp("k5")
    memory = File.join(dir, "memory.tsv")
    File.write(memory, "# started_epoch\t1000\n")
    Muta::Runner::Outcome.oom_line(memory, RunnerSupport::NO_KERNEL_LOG, 1010_i64).should eq("# kernel: log not readable here (journalctl -k); OOM not checked")
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "crash streak: three unexplained crashes in a row refuse with 10" do
    quiet = crash_file(QUIET)
    streak = Muta::Runner::CrashStreak.new
    streak.record("CRASHED", quiet)
    streak.record("CRASHED", quiet)
    RunnerSupport.refusal { streak.record("CRASHED", quiet) }.status.should eq(10)
  end

  it "crash streak: three crashes whose file is empty refuse with 10" do
    empty = crash_file("")
    streak = Muta::Runner::CrashStreak.new
    2.times { streak.record("CRASHED", empty) }
    RunnerSupport.refusal { streak.record("CRASHED", empty) }.status.should eq(10)
  end

  it "crash streak: three crashes whose file is missing refuse with 10" do
    missing = "#{crash_file(QUIET)}.missing"
    streak = Muta::Runner::CrashStreak.new
    2.times { streak.record("CRASHED", missing) }
    RunnerSupport.refusal { streak.record("CRASHED", missing) }.status.should eq(10)
  end

  it "crash streak: three crashes that name no file refuse with 10" do
    streak = Muta::Runner::CrashStreak.new
    2.times { streak.record("CRASHED", nil) }
    RunnerSupport.refusal { streak.record("CRASHED", nil) }.status.should eq(10)
  end

  it "crash streak: a crash that names its signal does not count" do
    loud = crash_file(LOUD)
    streak = Muta::Runner::CrashStreak.new
    5.times { streak.record("CRASHED", loud) }
    streak.count.should eq(0)
  end

  it "crash streak: a crash with a signature in its log does not count" do
    signed = crash_file(QUIET.sub("signature: none", "signature: Unhandled exception"))
    streak = Muta::Runner::CrashStreak.new
    5.times { streak.record("CRASHED", signed) }
    streak.count.should eq(0)
  end

  it "crash streak: a crash that recorded a testcase does not count" do
    partial = crash_file(QUIET.sub("recorded 0,", "recorded 7,"))
    streak = Muta::Runner::CrashStreak.new
    5.times { streak.record("CRASHED", partial) }
    streak.count.should eq(0)
  end

  it "crash streak: a row that ran no spec leaves the count where it is" do
    quiet = crash_file(QUIET)
    streak = Muta::Runner::CrashStreak.new
    streak.record("CRASHED", quiet)
    streak.record("STILLBORN", nil)
    streak.record("NOT-APPLIED", nil)
    streak.record("NO-AFFINE", nil)
    streak.record("AFFINE-UNUSABLE", nil)
    streak.record("CRASHED", quiet)
    streak.count.should eq(2)
  end

  it "crash streak: a row that ran resets the count" do
    quiet = crash_file(QUIET)
    streak = Muta::Runner::CrashStreak.new
    streak.record("CRASHED", quiet)
    streak.record("CRASHED", quiet)
    streak.record("KILLED-BY-AFFINE", nil)
    streak.count.should eq(0)
  end

  it "stillborn streak: the fifth in a row builds the unmutated tree once" do
    streak = Muta::Runner::StillbornStreak.new
    controls = 0
    4.times { streak.record("STILLBORN") { controls += 1; true } }
    controls.should eq(0)
    streak.record("STILLBORN") { controls += 1; true }
    controls.should eq(1)
    streak.count.should eq(0)
  end

  it "stillborn streak: a tree that does not build unmutated refuses with 11" do
    streak = Muta::Runner::StillbornStreak.new
    4.times { streak.record("STILLBORN") { true } }
    RunnerSupport.refusal { streak.record("STILLBORN") { false } }.status.should eq(11)
  end

  it "stillborn streak: a row that built resets the count, and NOT-APPLIED leaves it" do
    streak = Muta::Runner::StillbornStreak.new
    3.times { streak.record("STILLBORN") { true } }
    streak.record("NOT-APPLIED") { true }
    streak.count.should eq(3)
    streak.record("SURVIVED") { true }
    streak.count.should eq(0)
  end
end

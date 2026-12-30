require "../runner/runner_helper"

private def refused(w : RunnerSupport::World, rows : Array(String), **named) : Muta::Runner::Refusal
  RunnerSupport.refusal { w.run(rows, **named) }
end

describe "run" do
  it "a mutant its affine spec fails by assertion is KILLED-BY-AFFINE, by that example" do
    RunnerSupport.world do |w|
      row = w.run([w.site("affine-failure")])[0]
      row.verdict.should eq("KILLED-BY-AFFINE")
      row.killers.should eq([Muta::Gate::Results::Killer.new("failure", "calc.is less")])
      row.landed.should eq("yes")
      row.affine.should eq("app/spec/calc_spec.cr")
      row.build.should eq("0")
    end
  end

  it "a kill by exception is told from a kill by assertion" do
    RunnerSupport.world do |w|
      row = w.run([w.site("affine-error")])[0]
      row.verdict.should eq("KILLED-BY-AFFINE")
      row.killers.should eq([Muta::Gate::Results::Killer.new("error", "calc.is more")])
    end
  end

  it "a mutant only the whole suite fails is KILLED-BY-SUITE" do
    RunnerSupport.world do |w|
      rows = w.run([w.site("suite-failure"), w.site("suite-error")])
      rows.map(&.verdict).should eq(["KILLED-BY-SUITE", "KILLED-BY-SUITE"])
      rows[0].killers.should eq([Muta::Gate::Results::Killer.new("failure", "suite.holds together")])
      rows[1].killers.should eq([Muta::Gate::Results::Killer.new("error", "suite.stays up")])
    end
  end

  it "a failing suite-level report past the baseline's testcases is KILLED-BY-SUITE, the report named" do
    RunnerSupport.world do |w|
      row = w.run([w.site("suite-report")])[0]
      row.verdict.should eq("KILLED-BY-SUITE")
      row.killers.should eq([Muta::Gate::Results::Killer.new("failure",
        "spec.support.leak_guard.the ui suite leaves nothing open or behind")])
    end
  end

  it "a failing second result under an example's own file and line is KILLED-BY-SUITE, the result named" do
    RunnerSupport.world do |w|
      row = w.run([w.site("busy-report")])[0]
      row.verdict.should eq("KILLED-BY-SUITE")
      row.killers.should eq([Muta::Gate::Results::Killer.new("failure", "calc.is less [busy guard]")])
    end
  end

  it "a mutant nothing fails is SURVIVED, and the baseline's own red example kills nothing" do
    RunnerSupport.world do |w|
      row = w.run([w.site("none")])[0]
      row.verdict.should eq("SURVIVED")
      row.killers.should be_empty
      w.stdout.to_s.should contain("baseline app: exit 1, 1 non-passing example(s)")
    end
  end

  it "past the full-suite budget an affine survivor stays AFFINE-SURVIVOR" do
    RunnerSupport.world do |w|
      w.verdicts([w.site("none"), w.site("suite-failure"), w.site("affine-failure")], full_budget: 1)
        .should eq(["SURVIVED", "AFFINE-SURVIVOR", "KILLED-BY-AFFINE"])
      w.stub_calls.count("spec suite suite-failure").should eq(0)
    end
  end

  it "a mutant the compiler refuses is STILLBORN and runs no spec" do
    RunnerSupport.world do |w|
      row = w.run([w.site("stillborn")])[0]
      row.verdict.should eq("STILLBORN")
      row.build.should eq("1")
      w.stub_calls.select(&.ends_with?(" stillborn")).should eq(["build spec/__mut_entry.cr stillborn"])
    end
  end

  it "a source with no spec file of its own is NO-AFFINE" do
    RunnerSupport.world do |w|
      row = w.run(["app/src/lonely.cr:2:CMP_BOUNDARY:<"])[0]
      row.verdict.should eq("NO-AFFINE")
      row.affine.should eq("none")
    end
  end

  it "a root with `affine: false` is judged by the whole suite alone, its sources with no spec file included" do
    RunnerSupport.world("    affine: false\n") do |w|
      rows = w.run([w.site("suite-failure"), w.site("affine-failure"), "app/src/lonely.cr:2:CMP_BOUNDARY:<", "app/src/broken.cr:2:CMP_BOUNDARY:<"])
      rows.map(&.verdict).should eq(["KILLED-BY-SUITE", "SURVIVED", "SURVIVED", "SURVIVED"])
      rows.map(&.affine).uniq!.should eq(["none"])
      w.stub_calls.select(&.starts_with?("spec ")).none?(&.includes?("_spec.cr")).should be_true
    end
  end

  it "a root with `affine: false` neither stops at the full-suite budget nor spends it, across a resume too" do
    solo = {"solo/src/one.cr" => "def one(a, b)\n  a < b # mutant: none\nend\n", "solo/spec/one_spec.cr" => "# one\n"}
    RunnerSupport.world("  - name: solo\n    dir: solo\n    affine: false\n", solo) do |w|
      rows = ["solo/src/one.cr:2:CMP_BOUNDARY:<", w.site("none"), w.site("suite-failure")]
      w.status(rows, full_budget: 1, chunk: 1).should eq(Muta::Runner::Run::CHUNK_DONE)
      w.verdicts(rows, full_budget: 1, resume: true).should eq(["SURVIVED", "SURVIVED", "AFFINE-SURVIVOR"])
    end
    RunnerSupport.world("    affine: false\n") do |w|
      w.verdicts([w.site("none")], full_budget: 0).should eq(["SURVIVED"])
    end
  end

  it "an affine file that does not compile alone is AFFINE-UNUSABLE, and is named" do
    RunnerSupport.world do |w|
      w.verdicts(["app/src/broken.cr:2:CMP_BOUNDARY:<"]).should eq(["AFFINE-UNUSABLE"])
      w.stdout.to_s.should contain("affine UNUSABLE: app/spec/broken_spec.cr -- Error: undefined method 'helper'")
    end
  end

  it "a spec file is compiled alone when its first mutant comes, once a start, and not for a mutant the start does not reach" do
    RunnerSupport.world do |w|
      sites = [w.site("none"), w.site("stillborn"), "app/src/widgets/thing.cr:2:CMP_BOUNDARY:<"]
      alone = -> { w.stub_calls.select(&.matches?(/\Abuild spec\/[a-z]+_spec\.cr clean\z/)) }
      w.run(sites, chunk: 2)
      alone.call.should eq(["build spec/calc_spec.cr clean"])
      w.run(sites, chunk: 2, resume: true)
      alone.call.should eq(["build spec/calc_spec.cr clean", "build spec/widgets_spec.cr clean"])
    end
  end

  it "a root's baseline is taken when its first mutant comes, and none for a root with nothing left to run" do
    other = {"lib/src/calc.cr" => "def calc(a, b)\n  a < b # mutant: none\nend\n", "lib/spec/calc_spec.cr" => "# calc\n"}
    RunnerSupport.world(config: "  - name: lib\n    dir: lib\n", extra: other) do |w|
      sites = [w.site("none"), w.site("stillborn"), "lib/src/calc.cr:2:CMP_BOUNDARY:<"]
      w.run(sites, chunk: 2)
      {w.baselines, Dir.exists?(File.join(w.dest, "baseline-lib"))}.should eq({1, false})
      w.run(sites, chunk: 2, resume: true)
      {w.baselines, Dir.exists?(File.join(w.dest, "baseline-lib"))}.should eq({2, true})
    end
  end

  it "a site that is not on its line is NOT-APPLIED and builds nothing" do
    RunnerSupport.world do |w|
      row = w.run(["app/src/calc.cr:1:CMP_BOUNDARY:<"])[0]
      row.verdict.should eq("NOT-APPLIED")
      row.landed.should eq("NO-notfound")
      row.build.should eq("-")
      w.stub_calls.select(&.starts_with?("build spec/__mut_entry.cr")).should be_empty
    end
  end

  it "a spec run that dies is CRASHED, with its readings named in the row" do
    RunnerSupport.world do |w|
      row = w.run([w.site("crash")])[0]
      row.verdict.should eq("CRASHED")
      row.killers.should eq([Muta::Gate::Results::Killer.new("readings", File.join(w.dest, "affine-1", "crash.txt"))])
      File.read(row.killers[0].name).should start_with("# crashed: exit 11")
    end
  end

  it "a full run that stops short of the baseline's testcases is CRASHED, not scored" do
    RunnerSupport.world do |w|
      w.verdicts([w.site("short")]).should eq(["CRASHED"])
    end
  end

  it "a spec run a limit ended is DID-NOT-FINISH, with its readings named in the row" do
    RunnerSupport.world do |w|
      row = w.run([w.site("dnf")])[0]
      row.verdict.should eq("DID-NOT-FINISH")
      row.killers.should eq([Muta::Gate::Results::Killer.new("readings", File.join(w.dest, "affine-1", "readings.tsv"))])
    end
  end

  it "a mutant that hangs is ended at the deadline and the run goes on" do
    RunnerSupport.world do |w|
      limits = Muta::Runner::Limits.new(deadline: 1.second, mem_max_mb: 0_i64, grace: 500.milliseconds)
      w.verdicts([w.site("hang"), w.site("affine-failure")], limits: limits).should eq(["DID-NOT-FINISH", "KILLED-BY-AFFINE"])
    end
  end

  it "the tree is the committed one after every mutant" do
    RunnerSupport.world do |w|
      w.run([w.site("affine-failure"), w.site("stillborn"), w.site("none")])
      w.dirt.should eq("")
      File.exists?(Muta::Runner::Entry.path(w.root)).should be_false
    end
  end

  it "each mutant is built and run alone, on the committed tree plus its one edit" do
    RunnerSupport.world do |w|
      w.run([w.site("affine-failure"), w.site("affine-error")])
      w.stub_calls.select(&.starts_with?("spec spec/calc_spec.cr")).should eq(
        ["spec spec/calc_spec.cr affine-failure", "spec spec/calc_spec.cr affine-error"])
    end
  end

  it "a tree that is dirty before the baseline refuses with 3 and runs nothing" do
    RunnerSupport.world do |w|
      File.write(File.join(w.dir, "app/src/lonely.cr"), "def lonely(a, b)\n  a <= b\nend\n")
      refused(w, [w.site("none")]).status.should eq(3)
      w.stub_calls.should be_empty
    end
  end

  it "a spec that writes into the tree refuses with 3 after that mutant, its row written" do
    RunnerSupport.world do |w|
      refused(w, [w.site("dirty"), w.site("none")]).status.should eq(3)
      w.rows.map(&.verdict).should eq(["SURVIVED"])
    end
  end

  it "a refusal in the middle of a mutant leaves the mutation off the disk" do
    RunnerSupport.world do |w|
      refused(w, [w.site("buildfail")]).status.should eq(9)
      RunnerSupport.git(w.dir, "status", "--porcelain", "--untracked-files=no").should eq("")
      File.exists?(Muta::Runner::Entry.path(w.root)).should be_false
    end
  end

  it "a baseline that writes into the tree refuses with 3 before any mutant" do
    RunnerSupport.world do |w|
      FileUtils.touch(File.join(w.stub_dir, "baseline-writes"))
      refused(w, [w.site("none")]).status.should eq(3)
      File.exists?(File.join(w.dest, "results.tsv")).should be_false
    end
  end

  it "a baseline the suite's own reporter failed is taken again, and a clean retake is the baseline" do
    RunnerSupport.world do |w|
      File.write(File.join(w.stub_dir, "baseline-flaky"), "1")
      w.run([w.site("none")])[0].verdict.should eq("SURVIVED")
      w.stdout.to_s.should contain("baseline app: the suite's own reporter failed (calc.is more [busy guard]); taking it again")
      w.stdout.to_s.should contain("baseline app: exit 1, 1 non-passing example(s)")
      File.read(w.stub_log).scan("spec suite clean").size.should eq(2)
      Muta::Runner::Outcome.conditional_failures(File.join(w.dest, "baseline-app-first")).should eq(["calc.is more [busy guard]"])
    end
  end

  it "a baseline the suite's own reporter fails twice refuses with 19, no mutant run" do
    RunnerSupport.world do |w|
      File.write(File.join(w.stub_dir, "baseline-flaky"), "2")
      refused(w, [w.site("none")]).status.should eq(19)
      File.read(w.stub_log).scan("spec suite clean").size.should eq(2)
      File.exists?(File.join(w.dest, "results.tsv")).should be_false
    end
  end

  it "a baseline that records fewer testcases than the floor refuses with 5" do
    RunnerSupport.world do |w|
      refused(w, [w.site("none")], floor: 7).status.should eq(5)
      File.exists?(File.join(w.dest, "results.tsv")).should be_false
    end
  end

  it "a shared compiler cache refuses with 2 before anything is built" do
    RunnerSupport.world do |w|
      env = w.env.merge({"CRYSTAL_CACHE_DIR" => File.join(w.work, ".cache/crystal")})
      refused(w, [w.site("none")], env: env).status.should eq(2)
      w.stub_calls.should be_empty
    end
  end

  it "three unexplained crashes in a row refuse with 10, their rows written" do
    RunnerSupport.world(extra: {"app/src/more.cr" => "def more(a, b)\n  a < b # mutant: quiet\n  a < b # mutant: quiet\nend\n", "app/spec/more_spec.cr" => ""}) do |w|
      rows = [w.site("quiet"), "app/src/more.cr:2:CMP_BOUNDARY:<", "app/src/more.cr:3:CMP_BOUNDARY:<", w.site("none")]
      refused(w, rows).status.should eq(10)
      w.rows.map(&.verdict).should eq(["CRASHED", "CRASHED", "CRASHED"])
    end
  end

  it "five STILLBORN in a row build the unmutated tree once, and the run goes on" do
    RunnerSupport.world do |w|
      w.verdicts((1..5).map { |i| w.stillborn(i) } + [w.site("affine-failure")])
        .should eq(["STILLBORN"] * 5 + ["KILLED-BY-AFFINE"])
      w.stub_calls.count("build spec/__mut_entry.cr clean").should eq(1)
    end
  end

  it "five STILLBORN in a row on a tree that no longer builds refuse with 11" do
    RunnerSupport.world do |w|
      # The stub's build breaks once the precheck has run, as a toolchain
      # that stops working mid-run does.
      File.write(File.join(w.stub_dir, "crystal"), File.read(File.join(w.stub_dir, "crystal")).sub(
        %(if [ -e "$STUB_DIR/break-the-build" ]), %(if [ "$(grep -c stillborn "$STUB_LOG")" -ge 5 ])))
      refused(w, (1..6).map { |i| w.stillborn(i) }).status.should eq(11)
      w.rows.size.should eq(5)
    end
  end

  it "a process a mutant leaves running out of the cache is ended before the tree is restored" do
    RunnerSupport.world do |w|
      w.verdicts([w.site("leak")]).should eq(["SURVIVED"])
      pid = File.read(File.join(w.stub_dir, "leaked.pid")).to_i64
      begin
        RunnerSupport.gone?(pid, 1.second).should be_true
      ensure
        Process.signal(Signal::KILL, pid) rescue nil
      end
    end
  end

  it "the toolchain is entered once for a root, however many mutants it has" do
    enter = %(#!/bin/sh\necho entered >> "$STUB_DIR/entries"\nexec "$@"\n)
    RunnerSupport.world(config: "    toolchain: [sh, \"{project}/enter.sh\"]\n", extra: {"enter.sh" => enter}) do |w|
      w.run([w.site("affine-failure"), w.site("none"), w.site("stillborn")])
      File.read_lines(File.join(w.stub_dir, "entries")).size.should eq(1)
    end
  end

  it "a root's prepare command runs once before the first build, and its failure refuses with 15" do
    prepare = "    prepare: [sh, -c, \"echo prepared >> $STUB_LOG\"]\n"
    RunnerSupport.world(config: prepare, extra: {".gitignore" => "generated/\n"}) do |w|
      w.run([w.site("none")])
      w.stub_calls.first.should eq("prepared")
      w.stub_calls.count("prepared").should eq(1)
    end
    RunnerSupport.world(config: "    prepare: [sh, -c, \"echo no help text; exit 4\"]\n") do |w|
      refused(w, [w.site("none")]).status.should eq(15)
      w.stub_calls.should be_empty
    end
  end

  it "a sites file about another commit refuses with 7 before the tree is touched" do
    RunnerSupport.world do |w|
      options = w.options([w.site("none")])
      File.write(options.sites, "#rev #{"0" * 40}\n#{w.site("none")}\n")
      RunnerSupport.refusal { Muta::Runner::Run.new(options).run }.status.should eq(7)
      w.stub_calls.should be_empty
    end
  end

  it "the command line answers a refusal with its status and says why" do
    RunnerSupport.world do |w|
      printed = IO::Memory.new
      err = IO::Memory.new
      sites = w.sites_file([w.site("none")], rev: nil)
      argv = ["--config", File.join(w.dir, "muta-cr.yml"), "--sites", sites, "--out", w.dest, "--mem-arm", "sampled"]
      Muta::Runner::CLI.run(argv, printed, err, w.env).should eq(7)
      err.to_s.should start_with("muta-cr: REFUSING -- ")
      Muta::Runner::CLI.run(["--sites", sites], printed, err, w.env).should eq(1)
    end
  end

  it "the command line runs the sites and writes the results" do
    RunnerSupport.world do |w|
      printed = IO::Memory.new
      sites = w.sites_file([w.site("affine-failure")])
      argv = ["--config", File.join(w.dir, "muta-cr.yml"), "--sites", sites, "--out", w.dest, "--floor", "5",
              "--mem-arm", "sampled", "--mem-max-mb", "4096", "--deadline", "30", "--full-budget", "0"]
      Muta::Runner::CLI.run(argv, printed, IO::Memory.new, w.env).should eq(0)
      printed.to_s.should contain("memory cap: 4096 MB, sampled")
      w.rows.map(&.verdict).should eq(["KILLED-BY-AFFINE"])
    end
  end
end

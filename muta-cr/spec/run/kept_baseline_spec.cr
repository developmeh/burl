require "../runner/runner_helper"

# A project whose unmutated suite passes, run under a baseline key.
private def keyed(config : String = "", &)
  RunnerSupport.world(config) do |w|
    w.stub("green")
    w.key = "night-1"
    yield w
  end
end

describe "run" do
  it "a second start under the same key uses the baseline again, and each row names it and its age" do
    keyed do |w|
      sites = [w.site("none"), w.site("stillborn"), w.site("none")]
      w.run(sites.first(1))
      w.now += 10.minutes
      rows = w.run(sites.first(2), resume: true)
      w.baselines.should eq(1)
      rows.map(&.baseline).should eq(["app-20261228T034000Z"] * 2)
      rows.map(&.baseline_age).should eq(["0", "600"])
      rows.map(&.verdict).should eq(["SURVIVED", "STILLBORN"])
      w.stdout.to_s.should contain("baseline app: using app-20261228T034000Z again, 600 s old")
    end
  end

  it "without a key every start takes its own baseline" do
    keyed do |w|
      w.key = nil
      w.run([w.site("none")])
      w.now += 1.minute
      rows = w.run([w.site("none"), w.site("affine-failure")], resume: true)
      w.baselines.should eq(2)
      rows.map(&.baseline).should eq(["app-20261228T034000Z", "app-20261228T034100Z"])
      rows[1].recheck.should eq("-")
    end
  end

  it "a baseline is not used again once anything it rests on has changed" do
    keyed do |w|
      sites = [w.site("stillborn"), w.stillborn(2), w.stillborn(3), w.stillborn(4), w.stillborn(5), w.stillborn(6)]
      limits = Muta::Runner::Limits.new(deadline: 20.seconds, mem_max_mb: 0_i64, grace: 500.milliseconds)
      env = w.env
      w.run(sites.first(1), limits: limits, env: env)

      w.key = "night-2"
      w.run(sites.first(2), resume: true, limits: limits, env: env)
      {w.baselines, w.stdout.to_s.scan("was taken with another key\n").size}.should eq({2, 1})

      limits = Muta::Runner::Limits.new(deadline: 20.seconds, mem_max_mb: 9000_i64, grace: 500.milliseconds, arm: Muta::Runner::MemArm::Sampled)
      w.run(sites.first(3), resume: true, limits: limits, env: env)
      {w.baselines, w.stdout.to_s.scan("was taken with another memory cap\n").size}.should eq({3, 1})

      env = env.merge({"TZ" => "UTC"})
      w.run(sites.first(4), resume: true, limits: limits, env: env)
      {w.baselines, w.stdout.to_s.scan("was taken with another env TZ\n").size}.should eq({4, 1})

      File.open(File.join(w.stub_dir, "crystal"), "a") { |f| f << "# another compiler\n" }
      w.run(sites.first(5), resume: true, limits: limits, env: env)
      {w.baselines, w.stdout.to_s.scan("was taken with another compiler\n").size}.should eq({5, 1})

      w.commit("# more\n")
      w.run(sites, resume: true, limits: limits, env: env)
      {w.baselines, w.stdout.to_s.scan("was taken with another commit\n").size}.should eq({6, 1})
    end
  end

  it "a variable that differs at every start does not cost a baseline" do
    keyed do |w|
      w.run([w.site("none")], env: w.env.merge({"INVOCATION_ID" => "1", "MANAGERPID" => "2100", "NIX_BUILD_TOP" => "/tmp/nix-shell.a"}))
      w.run([w.site("none"), w.site("stillborn")], resume: true,
        env: w.env.merge({"INVOCATION_ID" => "2", "MANAGERPID" => "2200", "NIX_BUILD_TOP" => "/tmp/nix-shell.b"}))
      w.baselines.should eq(1)
    end
  end

  it "a kept baseline holds no value of a variable" do
    keyed do |w|
      w.run([w.site("none")], env: w.env.merge({"SOME_TOKEN" => "hunter2"}))
      kept = File.read(File.join(w.dest, "baseline-app", "kept.json"))
      kept.should contain("env SOME_TOKEN")
      kept.should_not contain("hunter2")
    end
  end

  it "a baseline that is not all green is not kept" do
    keyed do |w|
      File.delete(File.join(w.stub_dir, "green"))
      w.run([w.site("none")])
      w.run([w.site("none"), w.site("stillborn")], resume: true)
      w.baselines.should eq(2)
      w.stdout.to_s.should contain("baseline app: not kept for another start, because it is not all green")
    end
  end

  it "a baseline that dirtied the tree is not kept" do
    keyed do |w|
      w.stub("baseline-writes")
      RunnerSupport.refusal { w.run([w.site("none")]) }.status.should eq(3)
      File.exists?(File.join(w.dest, "baseline-app", "kept.json")).should be_false
    end
  end

  it "a baseline that was cut short is not used again" do
    keyed do |w|
      w.run([w.site("none")])
      # A start under another key replaces it and ends before its own is
      # whole; the first key must not find the pieces.
      w.key = "night-2"
      RunnerSupport.refusal { w.run([w.site("none"), w.site("stillborn")], resume: true, floor: 7) }.status.should eq(5)
      w.key = "night-1"
      w.run([w.site("none"), w.site("stillborn")], resume: true)
      w.baselines.should eq(3)

      xml = File.join(w.dest, "baseline-app", "output.xml")
      File.write(xml, File.read(xml).lines.first(4).join("\n"))
      w.run([w.site("none"), w.site("stillborn"), w.stillborn(2)], resume: true)
      w.baselines.should eq(4)
      w.stdout.to_s.should contain("recorded 6 testcases and its files hold 2")
    end
  end

  it "a kill on a reused baseline stands when its examples pass on the unchanged tree" do
    keyed do |w|
      sites = [w.site("none"), w.site("affine-failure"), w.site("suite-error"), w.site("busy-report")]
      w.run(sites.first(1))
      rows = w.run(sites, resume: true)
      rows.map(&.verdict).should eq(["SURVIVED", "KILLED-BY-AFFINE", "KILLED-BY-SUITE", "KILLED-BY-SUITE"])
      rows.map(&.recheck).should eq(["-", "passed", "passed", "passed"])
      w.stub_calls.select(&.includes?("s.cr:")).should eq(
        ["spec spec/calc_spec.cr clean s.cr:1", "spec suite clean s.cr:5", "spec suite clean s.cr:1"])
      w.baselines.should eq(1)
      File.exists?(File.join(w.dest, "void.tsv")).should be_false
    end
  end

  it "a kill on a baseline this start took is not run again" do
    keyed do |w|
      row = w.run([w.site("affine-failure")])[0]
      row.verdict.should eq("KILLED-BY-AFFINE")
      row.recheck.should eq("-")
      w.stub_calls.count(&.includes?("s.cr:")).should eq(0)
    end
  end

  it "a kill whose example fails on the unchanged tree too is void, and the mutant runs again on a new baseline" do
    keyed do |w|
      sites = [w.site("none"), "app/src/widgets/thing.cr:2:CMP_BOUNDARY:<"]
      w.run(sites.first(1))
      w.stub("drift", "holds together")
      w.now += 1.hour
      row = w.run(sites, resume: true, full_budget: 2)[1]
      row.verdict.should eq("SURVIVED")
      row.recheck.should eq("retaken")
      row.baseline.should eq("app-20261228T044000Z")
      row.baseline_age.should eq("0")
      w.baselines.should eq(2)
      File.read(File.join(w.dest, "void.tsv")).should eq(
        "2\tapp/src/widgets/thing.cr\t2\tKILLED-BY-SUITE\tapp-20261228T034000Z\t3600\t" \
        "on the unchanged tree these fail too: suite.holds together\n")
      w.dirt.should eq("")
    end
  end

  it "a kill is void when the run of its examples on the unchanged tree is not green" do
    keyed do |w|
      w.run([w.site("none")])
      w.stub("rerun-dies")
      row = w.run([w.site("none"), w.site("suite-failure")], resume: true)[1]
      {row.verdict, row.recheck}.should eq({"KILLED-BY-SUITE", "retaken"})
      File.read(File.join(w.dest, "void.tsv")).should contain("on the unchanged tree exited 9")
    end
  end

  it "a kill that is only a suite's own report is void on a reused baseline, and counts on a new one" do
    keyed do |w|
      w.run([w.site("none")])
      row = w.run([w.site("none"), w.site("suite-report")], resume: true)[1]
      {row.verdict, row.recheck}.should eq({"KILLED-BY-SUITE", "retaken"})
      w.baselines.should eq(2)
      File.read(File.join(w.dest, "void.tsv")).should contain("none of its killers is an example that can be run again")
    end
  end

  it "a kill whose rows name no line is void, and the whole suite is not run in their place" do
    keyed do |w|
      w.run([w.site("none")])
      w.stub("no-lines")
      row = w.run([w.site("none"), w.site("suite-failure")], resume: true)[1]
      {row.verdict, row.recheck}.should eq({"KILLED-BY-SUITE", "retaken"})
      w.baselines.should eq(2)
    end
  end

  it "the deadline, the way the cap is held and the link flags are part of what a baseline rests on" do
    keyed do |w|
      held = ->(root : Muta::Root, limits : Muta::Runner::Limits) {
        Muta::Runner::Kept.conditions("k", "c", File.join(w.stub_dir, "crystal"), root, {} of String => String, limits)
      }
      limits = Muta::Runner::Limits.new
      base = held.call(w.root, limits)
      held.call(w.root, limits).should eq(base)
      held.call(w.root, limits.copy_with(deadline: 1.second)).should_not eq(base)
      held.call(w.root, limits.copy_with(arm: Muta::Runner::MemArm::Scope)).should_not eq(base)
      RunnerSupport.world("    link_flags: [-lm]\n") do |other|
        held.call(other.root, limits).should_not eq(base)
      end
    end
  end

  it "rows of the first format are kept when their run goes on, with no baseline named" do
    keyed do |w|
      w.run([w.site("affine-failure")])
      path = File.join(w.dest, "results.tsv")
      old = File.read_lines(path)[2].split('\t').first(11).join('\t')
      File.write(path, "# muta-cr results v1\nn\tfile\tline\top\ttoken\tlanded\taffine\tbuild\tverdict\tkillers\tsecs\n#{old}\n")
      rows = w.run([w.site("affine-failure"), w.site("none")], resume: true)
      rows.map(&.verdict).should eq(["KILLED-BY-AFFINE", "SURVIVED"])
      rows.map(&.baseline).should eq(["-", "app-20261228T034000Z"])
      File.read_lines(path)[0].should eq("# muta-cr results v2")
    end
  end

  it "the command line takes --baseline-key, and not an empty one" do
    keyed do |w|
      printed = IO::Memory.new
      err = IO::Memory.new
      sites = w.sites_file([w.site("none"), w.site("stillborn")])
      argv = ["--config", File.join(w.dir, "muta-cr.yml"), "--sites", sites, "--out", w.dest, "--floor", "5",
              "--mem-arm", "sampled", "--min-free-mb", "1", "--chunk", "1", "--resume", "--baseline-key"]
      Muta::Runner::CLI.run(argv + [""], printed, err, w.env).should eq(1)
      Muta::Runner::CLI.run(argv + ["night-1"], printed, err, w.env).should eq(18)
      Muta::Runner::CLI.run(argv + ["night-1"], printed, err, w.env).should eq(0)
      w.baselines.should eq(1)
    end
  end
end

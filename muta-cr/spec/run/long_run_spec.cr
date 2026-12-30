require "../runner/runner_helper"

private def refused(w : RunnerSupport::World, rows : Array(String), **named) : Muta::Runner::Refusal
  RunnerSupport.refusal { w.run(rows, **named) }
end

# The rows less the seconds each took, which no two runs share.
private def told(rows : Array(Muta::Gate::Results::Row))
  rows.map { |r| {r.n, r.file, r.line, r.op, r.token, r.landed, r.affine, r.build, r.verdict, r.killers} }
end

describe "run" do
  it "a tree another run holds refuses with 14 before anything is written" do
    RunnerSupport.world do |w|
      held = Muta::Runner::Lock.take(w.dir)
      begin
        refused(w, [w.site("none")]).status.should eq(14)
        Dir.exists?(w.dest).should be_false
        w.stub_calls.should be_empty
      ensure
        held.close
      end
      w.verdicts([w.site("none")]).should eq(["SURVIVED"])
    end
  end

  it "a resumed run gets past a spec worker the killed run left, and ends it" do
    RunnerSupport.world do |w|
      sites = [w.site("affine-failure"), w.site("affine-error")]
      w.run(sites)
      # What a SIGKILL after the last row leaves: a worker started while
      # the run held its lock, still running out of the cache. Every site
      # is recorded, so the resumed run starts no mutant, and only its
      # recovery can end the worker: the reap after each mutant cannot.
      # A copy of bash waiting on a pipe, so it starts nothing (see the
      # reap case in spec/runner).
      held = Muta::Runner::Lock.take(w.dir)
      exe = File.join(w.cache, "crystal-run-spec.tmp")
      FileUtils.cp(Process.find_executable("bash").not_nil!, exe)
      worker = Process.new(exe, ["-c", "read line"], input: Process::Redirect::Pipe,
        output: Process::Redirect::Close, error: Process::Redirect::Close)
      begin
        RunnerSupport.within(20.seconds, "the worker's exec") do
          until Muta::Runner::Reaper.own_pids([w.cache]).includes?(worker.pid.to_i64)
            sleep 50.milliseconds
          end
        end
        held.close
        w.status(sites, resume: true).should eq(0)
        RunnerSupport.gone?(worker.pid.to_i64).should be_true
        w.dirt.should eq("")
      ensure
        worker.signal(Signal::KILL) rescue nil
        worker.wait rescue nil
      end
    end
  end

  it "results already in the output directory refuse with 16 unless the run is told to go on" do
    RunnerSupport.world do |w|
      w.run([w.site("affine-failure")])
      before = File.read(File.join(w.dest, "results.tsv"))
      refused(w, [w.site("affine-failure"), w.site("none")]).status.should eq(16)
      File.read(File.join(w.dest, "results.tsv")).should eq(before)
    end
  end

  it "a resumed run goes on from the next site, and its rows equal an unbroken run's" do
    sites = ->(w : RunnerSupport::World) { [w.site("affine-failure"), w.site("none"), w.site("stillborn")] }
    unbroken = RunnerSupport.world { |w| told(w.run(sites.call(w))) }
    RunnerSupport.world do |w|
      w.run(sites.call(w).first(1))
      calls = w.stub_calls.size
      told(w.run(sites.call(w), resume: true)).should eq(unbroken)
      w.stub_calls[calls..].count(&.includes?("affine-failure")).should eq(0)
    end
  end

  it "a run killed with a mutant on disk restores that file and no other, and runs the mutant again" do
    sites = ->(w : RunnerSupport::World) { [w.site("affine-failure"), w.site("affine-error")] }
    unbroken = RunnerSupport.world { |w| told(w.run(sites.call(w))) }
    RunnerSupport.world do |w|
      w.run(sites.call(w).first(1))
      # What a SIGKILL during mutant 2 leaves: the marker, the mutation.
      calc = File.join(w.dir, "app/src/calc.cr")
      File.write(calc, File.read(calc).sub("a < b # mutant: affine-error", "a <= b # mutant: affine-error"))
      File.write(File.join(w.dest, "in-flight.tsv"), "2\tapp/src/calc.cr\n")
      told(w.run(sites.call(w), resume: true)).should eq(unbroken)
      w.dirt.should eq("")
      File.exists?(File.join(w.dest, "in-flight.tsv")).should be_false

      # Any other change is somebody's work: refused, and left alone.
      lonely = File.join(w.dir, "app/src/lonely.cr")
      File.write(lonely, "# edited by hand\n")
      File.write(File.join(w.dest, "in-flight.tsv"), "2\tapp/src/calc.cr\n")
      refused(w, sites.call(w), resume: true).status.should eq(3)
      File.read(lonely).should eq("# edited by hand\n")
    end
  end

  it "a row the kill cut short is dropped, and its mutant runs again" do
    sites = ->(w : RunnerSupport::World) { [w.site("affine-failure"), w.site("affine-error")] }
    unbroken = RunnerSupport.world { |w| told(w.run(sites.call(w))) }
    RunnerSupport.world do |w|
      w.run(sites.call(w).first(1))
      File.open(File.join(w.dest, "results.tsv"), "a") { |f| f << "2\tapp/src/calc.cr\t3\tCMP_BOUN" }
      told(w.run(sites.call(w), resume: true)).should eq(unbroken)
    end
  end

  it "results that are about another sites file refuse with 16" do
    RunnerSupport.world do |w|
      w.run([w.site("affine-failure")])
      refused(w, [w.site("affine-error"), w.site("none")], resume: true).status.should eq(16)
      refused(w, [] of String, resume: true).status.should eq(16)
    end
  end

  it "a resumed run has the whole-suite budget an unbroken run would have left" do
    sites = ->(w : RunnerSupport::World) { [w.site("suite-failure"), w.site("suite-error")] }
    RunnerSupport.world do |w|
      w.verdicts(sites.call(w).first(1), full_budget: 1).should eq(["KILLED-BY-SUITE"])
      w.verdicts(sites.call(w), full_budget: 1, resume: true).should eq(["KILLED-BY-SUITE", "AFFINE-SURVIVOR"])
    end
  end

  it "a resumed run with every site recorded answers 0 and builds nothing" do
    # The prepare command is a build too: for the ui it is a nix build.
    prepare = "    prepare: [sh, -c, \"echo prepared >> $STUB_LOG\"]\n"
    RunnerSupport.world(config: prepare) do |w|
      w.run([w.site("affine-failure")])
      calls = w.stub_calls.size
      w.status([w.site("affine-failure")], resume: true).should eq(0)
      w.stub_calls.size.should eq(calls)
    end
  end

  it "a chunk stops after its count with 18 while sites remain, and with 0 when none do" do
    RunnerSupport.world do |w|
      sites = [w.site("affine-failure"), w.site("affine-error"), w.site("stillborn")]
      w.status(sites, chunk: 2).should eq(18)
      w.rows.size.should eq(2)
      w.status(sites, chunk: 2, resume: true).should eq(0)
      w.rows.map(&.verdict).should eq(["KILLED-BY-AFFINE", "KILLED-BY-AFFINE", "STILLBORN"])
    end
  end

  it "the mutant on disk is named in the output directory while it is there, and not after" do
    RunnerSupport.world do |w|
      marker = File.join(w.dest, "in-flight.tsv")
      w.run([w.site("affine-failure"), w.site("stillborn")], env: w.env.merge({"IN_FLIGHT_PROBE" => marker}))
      seen = File.read_lines(File.join(w.stub_dir, "in-flight-seen"))
      seen.should eq(["1\tapp/src/calc.cr", "2\tapp/src/calc.cr"])
      File.exists?(marker).should be_false
    end
  end

  it "a disk with too little room refuses with 17 before the mutant is applied" do
    RunnerSupport.world do |w|
      asked = [] of String
      probe = Muta::Runner::Disk::Probe.new { |path| asked << path; 99_i64 * 1024 }
      refused(w, [w.site("affine-failure")], min_free_mb: 100_i64, free_kb: probe).status.should eq(17)
      w.stub_calls.count(&.includes?("affine-failure")).should eq(0)
      w.dirt.should eq("")
      asked.should eq([w.dir])
      roomy = Muta::Runner::Disk::Probe.new { |_path| 100_i64 * 1024 }
      w.verdicts([w.site("affine-failure")], min_free_mb: 100_i64, free_kb: roomy).should eq(["KILLED-BY-AFFINE"])
    end
  end

  it "a free space that cannot be read refuses with 17" do
    RunnerSupport.world do |w|
      blind = Muta::Runner::Disk::Probe.new { |_path| nil.as(Int64?) }
      refused(w, [w.site("affine-failure")], min_free_mb: 1_i64, free_kb: blind).status.should eq(17)
    end
  end

  it "the free space of the tree, the output and the cache are each asked for" do
    RunnerSupport.world do |w|
      asked = [] of String
      probe = Muta::Runner::Disk::Probe.new { |path| asked << path; Int64::MAX }
      w.run([w.site("affine-failure")], min_free_mb: 1_i64, free_kb: probe)
      asked.should eq([w.dir, w.dest, w.cache])
      Muta::Runner::Disk::DF.call(w.dir).not_nil!.should be > 0
      Muta::Runner::Disk::DF.call(File.join(w.dir, "no/such/path")).should be_nil
    end
  end

  it "what entering the toolchain leaves behind is gone when the run ends" do
    enter = %(#!/bin/sh\nmktemp -d "${TMPDIR:-$STUB_DIR}/entered.XXXXXX" > "$STUB_DIR/entered"\nexec "$@"\n)
    RunnerSupport.world(config: "    toolchain: [sh, \"{project}/enter.sh\"]\n", extra: {"enter.sh" => enter}) do |w|
      w.run([w.site("stillborn")])
      left = File.read(File.join(w.stub_dir, "entered")).chomp
      left.should start_with(File.join(w.dest, "tmp") + "/")
      Dir.exists?(left).should be_false
    end
  end

  it "the command line takes --resume, --chunk and --min-free-mb" do
    RunnerSupport.world do |w|
      printed = IO::Memory.new
      err = IO::Memory.new
      sites = w.sites_file([w.site("affine-failure"), w.site("affine-error")])
      argv = ["--config", File.join(w.dir, "muta-cr.yml"), "--sites", sites, "--out", w.dest, "--floor", "5",
              "--mem-arm", "sampled", "--min-free-mb", "1"]
      Muta::Runner::CLI.run(argv + ["--chunk", "1"], printed, err, w.env).should eq(18)
      # A copy: the parser empties the array it is given.
      Muta::Runner::CLI.run(argv.dup, printed, err, w.env).should eq(16)
      Muta::Runner::CLI.run(argv + ["--resume"], printed, err, w.env).should eq(0)
      w.rows.size.should eq(2)
      Muta::Runner::CLI.run(argv + ["--chunk", "0"], printed, err, w.env).should eq(1)
    end
  end
end

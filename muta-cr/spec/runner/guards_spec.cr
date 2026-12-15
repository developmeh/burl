require "./runner_helper"

private def cache(env, refuse = [] of String)
  Muta::Runner::Cache.require_private(env, refuse)
end

private def toolchain(w : RunnerSupport::World) : Muta::Runner::Toolchain
  Muta::Runner::Toolchain.resolve(w.root, w.cache, File.join(w.work, "tmp"), w.env)
end

describe "runner" do
  it "cache: a private directory is accepted and made" do
    dir = RunnerSupport.tmp("cache")
    cache({"HOME" => dir, "CRYSTAL_CACHE_DIR" => File.join(dir, "mine")}).should eq(File.join(dir, "mine"))
    Dir.exists?(File.join(dir, "mine")).should be_true
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "cache: an unset CRYSTAL_CACHE_DIR refuses with 2" do
    refusal = RunnerSupport.refusal { cache({"HOME" => "/nonexistent"}) }
    refusal.status.should eq(2)
    refusal.message.to_s.should contain("CRYSTAL_CACHE_DIR is unset")
  end

  it "cache: the compiler's default directory refuses with 2" do
    # Under a directory this user may write: a cache that cannot be made
    # refuses with 2 as well, and would hide a default that was let through.
    dir = RunnerSupport.tmp("cache")
    home = File.join(dir, "h")
    xdg = File.join(dir, "x")
    RunnerSupport.refusal { cache({"HOME" => home, "CRYSTAL_CACHE_DIR" => File.join(home, ".cache/crystal")}) }.status.should eq(2)
    RunnerSupport.refusal { cache({"HOME" => home, "XDG_CACHE_HOME" => xdg, "CRYSTAL_CACHE_DIR" => File.join(xdg, "crystal/")}) }.status.should eq(2)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "cache: a directory the project's config refuses, refuses with 2" do
    dir = RunnerSupport.tmp("cache")
    env = {"HOME" => dir, "CRYSTAL_CACHE_DIR" => File.join(dir, "shared/backend")}
    RunnerSupport.refusal { cache(env, [File.join(dir, "shared/*")]) }.status.should eq(2)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "tree: a modified tracked file refuses with 3" do
    RunnerSupport.world do |w|
      Muta::Runner::Tree.assert_clean(w.dir, w.project.runner_paths, "before")
      File.write(File.join(w.dir, "app/src/lonely.cr"), "changed\n")
      RunnerSupport.refusal { Muta::Runner::Tree.assert_clean(w.dir, w.project.runner_paths, "before") }.status.should eq(3)
    end
  end

  it "tree: an untracked file refuses with 3" do
    RunnerSupport.world do |w|
      File.write(File.join(w.dir, "app/stray.txt"), "x\n")
      RunnerSupport.refusal { Muta::Runner::Tree.assert_clean(w.dir, w.project.runner_paths, "before") }.status.should eq(3)
    end
  end

  it "tree: the paths the runner writes are not dirt" do
    RunnerSupport.world do |w|
      File.write(File.join(w.dir, "app/spec/__mut_entry.cr"), "x\n")
      Muta::Runner::Tree.assert_clean(w.dir, w.project.runner_paths, "before")
      Muta::Runner::Tree.runner_path?("mutation/", "mutation/out/x").should be_true
      Muta::Runner::Tree.runner_path?("mutation/", "mutations.txt").should be_false
    end
  end

  it "tree: restore puts back every tracked file and leaves ignored ones" do
    RunnerSupport.world(extra: {".gitignore" => "lib/\n"}) do |w|
      Dir.mkdir_p(File.join(w.dir, "app/lib"))
      File.write(File.join(w.dir, "app/lib/vendored.cr"), "x\n")
      File.write(File.join(w.dir, "app/src/lonely.cr"), "changed\n")
      Muta::Runner::Tree.restore(w.dir)
      w.dirt.should eq("")
      File.exists?(File.join(w.dir, "app/lib/vendored.cr")).should be_true
    end
  end

  it "entry: requires each spec file by name, in byte order" do
    RunnerSupport.world(extra: {"app/spec/Zed_spec.cr" => "", "app/spec/deep/in_spec.cr" => "", "app/spec/support.cr" => ""}) do |w|
      Muta::Runner::Entry.write(w.root).should eq(5)
      File.read(Muta::Runner::Entry.path(w.root)).should eq(
        %(require "./Zed_spec.cr"\nrequire "./broken_spec.cr"\nrequire "./calc_spec.cr"\n) +
        %(require "./deep/in_spec.cr"\nrequire "./widgets_spec.cr"\n))
    end
  end

  it "entry: a spec directory behind a symlink is followed" do
    RunnerSupport.world do |w|
      shared = File.join(w.work, "shared")
      Dir.mkdir_p(shared)
      File.write(File.join(shared, "linked_spec.cr"), "")
      File.symlink(shared, File.join(w.dir, "app/spec/shared"))
      Muta::Runner::Entry.write(w.root)
      File.read(Muta::Runner::Entry.path(w.root)).should contain(%(require "./shared/linked_spec.cr"\n))
    end
  end

  it "entry: a hidden directory's specs are left out" do
    RunnerSupport.world(extra: {"app/spec/.cache/old_spec.cr" => ""}) do |w|
      Muta::Runner::Entry.write(w.root).should eq(3)
    end
  end

  it "entry: a root with no spec file refuses with 8" do
    RunnerSupport.world do |w|
      Dir.glob(File.join(w.dir, "app/spec/*_spec.cr")).each { |f| File.delete(f) }
      RunnerSupport.refusal { Muta::Runner::Entry.write(w.root) }.status.should eq(8)
    end
  end

  it "sites: a file stamped with the tree's commit is read" do
    RunnerSupport.world do |w|
      sites = Muta::Runner::SitesFile.read(w.sites_file([w.site("none"), "# a comment", ""]), w.dir)
      sites.map(&.to_s).should eq([w.site("none")])
    end
  end

  it "sites: a file with no #rev line refuses with 7" do
    RunnerSupport.world do |w|
      refusal = RunnerSupport.refusal { Muta::Runner::SitesFile.read(w.sites_file([w.site("none")], rev: nil), w.dir) }
      refusal.status.should eq(7)
      refusal.message.to_s.should contain("carries no '#rev <sha>' first line")
    end
  end

  it "sites: a file stamped with another commit refuses with 7" do
    RunnerSupport.world do |w|
      RunnerSupport.refusal { Muta::Runner::SitesFile.read(w.sites_file([w.site("none")], rev: "0" * 40), w.dir) }.status.should eq(7)
    end
  end

  it "sites: a site named twice refuses with 12" do
    RunnerSupport.world do |w|
      RunnerSupport.refusal { Muta::Runner::SitesFile.read(w.sites_file([w.site("none"), w.site("crash"), w.site("none")]), w.dir) }.status.should eq(12)
    end
  end

  it "affine: the spec file named for the source file" do
    RunnerSupport.world do |w|
      Muta::Runner::Affine.for(w.root, "src/calc.cr").should eq("spec/calc_spec.cr")
    end
  end

  it "affine: failing that, the spec file named for a directory above it" do
    RunnerSupport.world do |w|
      Muta::Runner::Affine.for(w.root, "src/widgets/thing.cr").should eq("spec/widgets_spec.cr")
    end
  end

  it "affine: a source with neither has none" do
    RunnerSupport.world do |w|
      Muta::Runner::Affine.for(w.root, "src/lonely.cr").should be_nil
    end
  end

  it "toolchain: entered once, and its environment kept" do
    enter = %(#!/bin/sh\necho entered >> "$STUB_DIR/entries"\necho "a greeting on stdout"\nexport FROM_TOOLCHAIN=yes\nexec "$@"\n)
    RunnerSupport.world(config: "    toolchain: [sh, \"{project}/enter.sh\"]\n", extra: {"enter.sh" => enter}) do |w|
      tc = toolchain(w)
      tc.env["FROM_TOOLCHAIN"]?.should eq("yes")
      3.times { |i| tc.build("spec/__mut_entry.cr", File.join(w.work, "b#{i}.log")) }
      File.read_lines(File.join(w.stub_dir, "entries")).size.should eq(1)
      w.stub_calls.size.should eq(3)
    end
  end

  it "toolchain: the run's cache and temporary directory replace the toolchain's own" do
    enter = %(#!/bin/sh\nexport CRYSTAL_CACHE_DIR=/shared TMPDIR=/gone-when-the-shell-exits\nexec "$@"\n)
    RunnerSupport.world(config: "    toolchain: [sh, \"{project}/enter.sh\"]\n", extra: {"enter.sh" => enter}) do |w|
      tc = toolchain(w)
      tc.env["CRYSTAL_CACHE_DIR"].should eq(w.cache)
      tc.env["TMPDIR"].should eq(File.join(w.work, "tmp"))
    end
  end

  it "toolchain: one that cannot be entered refuses with 13" do
    RunnerSupport.world(config: "    toolchain: [sh, -c, \"exit 3\"]\n") do |w|
      RunnerSupport.refusal { toolchain(w) }.status.should eq(13)
    end
    RunnerSupport.world(config: "    toolchain: [/nonexistent/enter]\n") do |w|
      RunnerSupport.refusal { toolchain(w) }.status.should eq(13)
    end
  end

  it "build: a tree that compiles is built" do
    RunnerSupport.world do |w|
      toolchain(w).build("spec/__mut_entry.cr", File.join(w.work, "b.log")).built?.should be_true
    end
  end

  it "build: the compiler's own Error: line is STILLBORN" do
    RunnerSupport.world do |w|
      FileUtils.touch(File.join(w.stub_dir, "break-the-build"))
      toolchain(w).build("spec/__mut_entry.cr", File.join(w.work, "b.log")).stillborn?.should be_true
    end
  end

  it "build: raw bytes before the compiler's Error: line are read, and it is STILLBORN" do
    RunnerSupport.world do |w|
      File.write(File.join(w.stub_dir, "crystal"), "#!/bin/sh\nprintf 'SQL\\000\\200\\303\\377\\n'\necho 'Error: undefined constant X'\nexit 1\n")
      toolchain(w).build("spec/__mut_entry.cr", File.join(w.work, "b.log")).stillborn?.should be_true
    end
  end

  it "build: a failure with no Error: line refuses with 9" do
    RunnerSupport.world do |w|
      File.write(File.join(w.stub_dir, "crystal"), "#!/bin/sh\necho 'error: cannot connect to the daemon'\nexit 1\n")
      RunnerSupport.refusal { toolchain(w).build("spec/__mut_entry.cr", File.join(w.work, "b.log")) }.status.should eq(9)
    end
  end

  it "build: a compiler that cannot be started refuses with 9" do
    RunnerSupport.world do |w|
      File.delete(File.join(w.stub_dir, "crystal"))
      env = w.env.merge({"PATH" => w.stub_dir})
      tc = Muta::Runner::Toolchain.resolve(w.root, w.cache, File.join(w.work, "tmp"), env)
      RunnerSupport.refusal { tc.build("spec/__mut_entry.cr", File.join(w.work, "b.log")) }.status.should eq(9)
    end
  end

  it "junit: the spec run is given a file to write, and the file holds the testcases" do
    RunnerSupport.world do |w|
      dir = File.join(w.work, "run")
      s = Muta::Runner::Supervised.new(Muta::Runner::Limits.new(mem_max_mb: 0_i64))
      toolchain(w).spec(nil, dir, s).should eq(1)
      File.file?(File.join(dir, "output.xml")).should be_true
      Muta::Runner::Outcome.testcases(dir).should eq(6)
    end
  end

  it "junit: the root's link flags reach the spec run as one argument" do
    RunnerSupport.world(config: "    link_flags: [-lone, -ltwo]\n") do |w|
      s = Muta::Runner::Supervised.new(Muta::Runner::Limits.new(mem_max_mb: 0_i64))
      toolchain(w).spec("spec/calc_spec.cr", File.join(w.work, "run"), s)
      w.stub_calls.should contain("link-flags -lone -ltwo")
    end
  end

  it "reap: a process running out of the run's cache is ended" do
    dir = RunnerSupport.tmp("reap")
    exe = File.join(dir, "crystal-run-spec.tmp")
    # A copy of bash and not of sleep: a multi-call coreutils started
    # under another name exits at once, and a process that never ran
    # reads the same as one that was reaped.
    FileUtils.cp(Process.find_executable("bash").not_nil!, exe)
    # It waits on a pipe nobody writes to, and starts nothing: a child
    # between its fork and its exec still runs the copy, and would be a
    # second pid under the directory for as long as a busy box takes.
    victim = Process.new(exe, ["-c", "read line"], input: Process::Redirect::Pipe,
      output: Process::Redirect::Close, error: Process::Redirect::Close)
    # Until the exec: before it, the child still runs this spec's binary.
    RunnerSupport.within(20.seconds, "the victim's exec") do
      until Muta::Runner::Reaper.own_pids([dir]).includes?(victim.pid.to_i64)
        sleep 50.milliseconds
      end
    end
    Muta::Runner::Reaper.own_pids([dir]).should eq([victim.pid.to_i64])
    Muta::Runner::Reaper.reap_or_refuse([dir], 200.milliseconds)
    RunnerSupport.within(3.seconds, "the victim's death") { victim.wait }.normal_exit?.should be_false
  ensure
    victim.try &.signal(Signal::KILL) rescue nil
    FileUtils.rm_rf(dir) if dir
  end

  it "reap: the reaper's own process is never one of the pids it ends" do
    # This spec's binary runs from the directory named, as a muta-cr
    # built inside the tree it mutates would.
    own = File.dirname(File.readlink("/proc/self/exe"))
    Muta::Runner::Reaper.own_pids([own]).should_not contain(Process.pid.to_i64)
  end

  it "reap: a process running from anywhere else is left alone" do
    dir = RunnerSupport.tmp("reap")
    bystander = Process.new("bash", ["-c", "while :; do sleep 1; done"], output: Process::Redirect::Close, error: Process::Redirect::Close)
    sleep 100.milliseconds
    Muta::Runner::Reaper.reap_or_refuse([dir], 200.milliseconds)
    RunnerSupport.alive?(bystander.pid.to_i64).should be_true
    # An empty directory or the root would match every process on the box.
    expect_raises(ArgumentError) { Muta::Runner::Reaper.own_pids([""]) }
    expect_raises(ArgumentError) { Muta::Runner::Reaper.own_pids(["/"]) }
  ensure
    bystander.try &.signal(Signal::KILL) rescue nil
    bystander.try &.wait
    FileUtils.rm_rf(dir) if dir
  end
end

require "./spec_helper"

# LEAKGUARD-NONBURL (plan 285): the guard calls a descriptor a notebook by
# what the file is, not by its name. A notebook at a path with no ".burl"
# in it used to count as "elsewhere", under the slack of 8, so the suite
# stayed green with it open.
describe LeakGuard do
  it "calls a SQLite file a notebook whatever it is named" do
    with_test_dir do |dir|
      path = File.join(dir, "plain-name.sqlite")
      db = Burl::Database.create(path)
      begin
        LeakGuard.open_fds.select { |d| d.target.includes?("plain-name") }.map(&.notebook).should_not be_empty
        LeakGuard.open_fds.select { |d| d.target.includes?("plain-name") }.all?(&.notebook).should be_true
      ensure
        db.close
      end
    end
  end

  # burl-support's F1: an empty .burl, held before SQLite writes a page,
  # has no header and no sibling, and was a notebook under the name test.
  it "calls an empty file named .burl a notebook" do
    with_test_dir do |dir|
      File.open(File.join(dir, "empty.burl"), "w") do
        d = LeakGuard.open_fds.select { |x| x.target.includes?("empty.burl") }
        d.size.should eq(1) # the fixture fired
        d.first.notebook.should be_true
      end
    end
  end

  it "does not call a plain file a notebook" do
    with_test_dir do |dir|
      File.open(File.join(dir, "plain.txt"), "w") do |io|
        io.puts "not sqlite"
        d = LeakGuard.open_fds.select { |x| x.target.includes?("plain.txt") }
        d.size.should eq(1) # the fixture fired
        d.first.notebook.should be_false
      end
    end
  end

  # plan 285, LEAKGUARD baseline: a second descriptor on a path the suite
  # started with is a leak, and is named.
  it "names a second descriptor on a path that was already open" do
    with_test_dir do |dir|
      path = File.join(dir, "held.burl")
      File.write(path, "")
      File.open(path) do
        before = LeakGuard.open_fds
        File.open(path) do
          LeakGuard.new_notebooks(before, LeakGuard.open_fds).should eq([path])
        end
      end
    end
  end

  it "does not name a descriptor that was open before, nor one that gained a header since" do
    with_test_dir do |dir|
      path = File.join(dir, "held.txt")
      File.write(path, "plain")
      File.open(path) do
        before = LeakGuard.open_fds
        before.select { |d| d.target == path }.map(&.notebook).should eq([false]) # the fixture fired
        LeakGuard.new_notebooks(before, LeakGuard.open_fds).should be_empty
        File.write(path, LeakGuard::SQLITE_MAGIC)
        LeakGuard.open_fds.select { |d| d.target == path }.map(&.notebook).should eq([true]) # and it is one now
        LeakGuard.new_notebooks(before, LeakGuard.open_fds).should be_empty
      end
    end
  end

  # The probe for the guard itself: with BURL_UI_SPEC_LEAK_PROBE set, this
  # leaves a notebook open at a path with no ".burl", and the suite must
  # end red under "the ui suite leaves nothing open or behind". Unset, it
  # closes it and the suite is green.
  it "leaves a nonburl notebook open only when asked to" do
    with_test_dir do |dir|
      db = Burl::Database.create(File.join(dir, "nonburl-probe.db"))
      db.close unless ENV["BURL_UI_SPEC_LEAK_PROBE"]?
    end
  end

  # FLAKY TMPGUARD (plan 281): the guard counts the suite's own temp dir.
  # 1 of 60 local runs went red on another program's entry in the shared
  # one. An entry made beside the suite's dir is not counted; one the
  # suite makes, or a process it starts makes, still is.
  it "counts entries in the suite's own temp dir, which nothing else writes to" do
    File.basename(Dir.tempdir).should start_with("burl-ui-spec-#{Process.pid}-")
    File.info(Dir.tempdir).permissions.value.should eq(0o700)
  end

  it "does not count an entry another process makes in the shared temp dir" do
    shared = File.dirname(Dir.tempdir)
    before = LeakGuard.temp_entries
    foreign = File.join(shared, "burl-tmpguard-foreign-#{Random::Secure.hex(4)}")
    Process.run("sh", ["-c", %(mkdir "$1"), "sh", foreign], env: {"TMPDIR" => shared})
    begin
      Dir.exists?(foreign).should be_true # the fixture fired: the entry exists
      LeakGuard.temp_entries.should eq(before)
    ensure
      Dir.delete(foreign) rescue nil
    end
  end

  it "still counts an entry the suite or a process it starts leaves behind" do
    before = LeakGuard.temp_entries
    own = File.tempfile("burl-tmpguard-own")
    child = IO::Memory.new
    Process.run("sh", ["-c", "mktemp"], output: child)
    made = child.to_s.strip
    begin
      File.dirname(made).should eq(Dir.tempdir) # the child inherited TMPDIR
      (LeakGuard.temp_entries - before).sort.should eq([File.basename(own.path), File.basename(made)].sort)
    ensure
      own.delete
      File.delete(made) rescue nil
    end
  end

  # LEAKGUARD-FDREUSE (plan 285), the cheap fix: a notebook descriptor the
  # baseline held and the end of the suite does not is reported, because
  # its number was free for a leaked open of the same path to take.
  it "reports a baseline notebook descriptor that is gone after the suite" do
    with_test_dir do |dir|
      path = File.join(dir, "baseline.burl")
      file = File.open(path, "w")
      before = LeakGuard.open_fds
      before.count { |d| d.target.includes?("baseline.burl") && d.notebook }.should eq(1) # the fixture fired
      file.close
      LeakGuard.lost_notebooks(before, LeakGuard.open_fds).map { |t| File.basename(t) }.should eq(["baseline.burl"])
    end
  end

  it "does not report a baseline notebook descriptor still open" do
    with_test_dir do |dir|
      File.open(File.join(dir, "still.burl"), "w") do
        before = LeakGuard.open_fds
        LeakGuard.lost_notebooks(before, LeakGuard.open_fds).select(&.includes?("still.burl")).should be_empty
      end
    end
  end

  it "does not report a closed descriptor that was not on a notebook" do
    with_test_dir do |dir|
      file = File.open(File.join(dir, "plain.txt"), "w")
      before = LeakGuard.open_fds
      file.close
      LeakGuard.lost_notebooks(before, LeakGuard.open_fds).select(&.includes?("plain.txt")).should be_empty
    end
  end

  # LEAKGUARD-CONFIGBLIND (plan 285): ~ and the XDG dirs are the suite's
  # own, inside the dir the guard scans, so a spec cannot write into the
  # builder's /build/.config or a person's real ~/.config.
  it "gives the suite its own home and XDG dirs, inside the dir it scans" do
    home = ENV["HOME"]
    home.should eq(File.join(Dir.tempdir, "home"))
    {"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME"}.each do |name|
      ENV[name].should start_with(Dir.tempdir + "/")
    end
    Burl::Paths.config_dir.should start_with(home + "/")
  end

  it "names a file left under ~/.config at its depth" do
    before = LeakGuard.temp_entries
    left = File.join(ENV["HOME"], ".config", "burl", "settings-left-behind.json")
    Dir.mkdir_p(File.dirname(left))
    File.write(left, "{}")
    begin
      (LeakGuard.temp_entries - before).should contain("home/.config/burl/settings-left-behind.json")
    ensure
      File.delete(left)
    end
  end

  it "does not count a lock file, which outlives its notebook by design, and does count a socket beside it" do
    with_test_dir do |dir|
      locks = File.join(dir, "locks")
      Dir.mkdir_p(locks)
      File.write(File.join(locks, "a.lock"), "")
      File.write(File.join(locks, "a.sock"), "")
      found = LeakGuard.temp_entries(dir)
      found.should contain("locks/a.sock")
      found.should_not contain("locks/a.lock")
    end
  end
end

# LEAKGUARD-LATE-READER: a connection still open when `with_test_db` deletes
# its notebook leaves that notebook's -wal and -shm, and the file name does
# not say which example it was.
describe "LeakGuard, a notebook still open when its example ends" do
  it "records the example that left the -wal and -shm" do
    path = ""
    late = nil.as(Burl::Database?)
    with_test_db do |db|
      path = db.path
      late = Burl::Database.open(path)
    end
    begin
      File.exists?("#{path}-wal").should be_true # the fixture fired
      LeakGuard.left_by[File.basename(path)].should contain("leak_guard_spec.cr")
      LeakGuard.left_by[File.basename(path)].should contain("records the example that left")
      LeakGuard.still_open[File.basename(path)].should contain("records the example that left")
    ensure
      late.try(&.close)
      {"-wal", "-shm"}.each { |suffix| File.delete?("#{path}#{suffix}") }
      LeakGuard.left_by.delete(File.basename(path))
      LeakGuard.still_open.delete(File.basename(path))
    end
  end

  # A notebook moved or replaced leaves both files with nothing holding them:
  # they are named if they stay, and no example is listed for them.
  it "does not list files that no descriptor is open on" do
    path = File.tempname("burl-ui-spec", ".burl")
    File.write("#{path}-wal", "")
    begin
      LeakGuard.deleted(path)
      LeakGuard.left_by.has_key?(File.basename(path)).should be_true
      LeakGuard.still_open.has_key?(File.basename(path)).should be_false
    ensure
      File.delete?("#{path}-wal")
      LeakGuard.left_by.delete(File.basename(path))
    end
  end

  it "records nothing for a notebook closed in time" do
    path = ""
    with_test_db { |db| path = db.path }
    LeakGuard.left_by.has_key?(File.basename(path)).should be_false
  end

  it "names the example beside each file it left, and no other file" do
    by = {"burl-ui-spec-abc.burl" => "a_spec.cr:12 does a thing"}
    LeakGuard.named(["other", "burl-ui-spec-abc.burl-wal", "home/burl-ui-spec-abc.burl-shm"], by).should eq([
      "burl-ui-spec-abc.burl-wal (left by a_spec.cr:12 does a thing)",
      "home/burl-ui-spec-abc.burl-shm (left by a_spec.cr:12 does a thing)",
      "other",
    ])
  end
end

# The list printed at the end of a run: every such example, also one whose
# other connection closed in time and left nothing. It fails nothing.
describe "LeakGuard, the examples that ended with a notebook still open" do
  it "lists each once, in order" do
    by = {"a.burl" => "b_spec.cr:2 two", "b.burl" => "a_spec.cr:1 one", "c.burl" => "b_spec.cr:2 two"}
    LeakGuard.report(by).should eq(
      "leak guard: 2 examples ended with their notebook still open elsewhere (listed, not failed):\n" \
      "  a_spec.cr:1 one\n  b_spec.cr:2 two")
  end

  it "says nothing when there is none" do
    LeakGuard.report({} of String => String).should be_nil
  end
end

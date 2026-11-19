require "./spec_helper"

# identity.json through `AtomicReplace` (plan 186 backlog, from
# burl-support2's break pass on lane-atomic). Before it, `Config#save!`
# wrote a fixed `.<pid>.tmp` and renamed it over the file: a linked
# identity.json became a regular file, an existing file's mode became
# 0600, and `Store#update!` read, changed and wrote back with no lock.
# Each example fails if the store loses one of those properties.

private FSYNC_WITNESS = "BURL_SPEC_FSYNC_WITNESS"

private def with_identity_dir(&)
  dir = File.tempname("burl-spec-identity-atomic", "")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def root(name : String) : Burl::Identity::Root
  Burl::Identity::Root.new("SHA256:#{name}", Bytes[1, 2, 3], name, "/keys/#{name}")
end

private def store(dir : String, wait : Time::Span = Burl::Identity::Store::LOCK_WAIT) : Burl::Identity::Store
  Burl::Identity::Store.new(dir, nil, lock_wait: wait)
end

describe "Identity::Store#update! replaces identity.json through AtomicReplace (plan 186)" do
  it "writes through a symlink, so the link stays a link and its target holds the choice" do
    with_identity_dir do |dir|
      managed = File.join(dir, "dotfiles")
      Dir.mkdir_p(managed)
      real = File.join(managed, "identity.json")
      File.write(real, "{}")
      config = File.join(dir, "config")
      Dir.mkdir_p(config)
      File.symlink(real, File.join(config, Burl::Identity::FILE))
      store(config).update! { |c| c.global = root("laptop") }
      File.symlink?(File.join(config, Burl::Identity::FILE)).should be_true
      Burl::Identity::Config.load(managed).global.should eq(root("laptop"))
    end
  end

  it "makes a new file 0600 and keeps an existing file's mode" do
    with_identity_dir do |dir|
      path = File.join(dir, Burl::Identity::FILE)
      store(dir).update! { |c| c.global = root("laptop") }
      File.info(path).permissions.value.should eq(0o600)
      File.chmod(path, 0o640)
      store(dir).update! { |c| c.global = root("desk") }
      File.info(path).permissions.value.should eq(0o640)
      Burl::Identity::Config.load(dir).global.should eq(root("desk"))
    end
  end

  # The replace, not a write in place: a reader holding the old file sees
  # it whole, and the new one arrives as a new inode. No temporary is left.
  it "replaces the file by a rename and leaves no temporary" do
    with_identity_dir do |dir|
      path = File.join(dir, Burl::Identity::FILE)
      store(dir).update! { |c| c.global = root("laptop") }
      # A hard link to the old file: a rename leaves it on the old inode,
      # while a write in place would change what it reads too.
      witness = File.join(dir, "witness")
      File.link(path, witness)
      store(dir).update! { |c| c.global = root("desk") }
      File.same?(witness, path).should be_false
      File.delete(witness)
      Dir.children(dir).sort.should eq([".identity.json.lock", Burl::Identity::FILE])
    end
  end

  it "writes a writable file in place when its directory is read-only" do
    with_identity_dir do |dir|
      path = File.join(dir, Burl::Identity::FILE)
      store(dir).update! { |c| c.global = root("laptop") }
      File.delete(File.join(dir, ".identity.json.lock"))
      File.chmod(dir, 0o555)
      begin
        store(dir).update! { |c| c.global = root("desk") }
        Burl::Identity::Config.load(dir).global.should eq(root("desk"))
        Dir.children(dir).should eq([Burl::Identity::FILE]) # no temporary, no lock file
      ensure
        File.chmod(dir, 0o755)
      end
      File.info(path).permissions.value.should eq(0o600)
    end
  end

  # flock belongs to an open file description, so a second open of the
  # lock file in this process stands in for another burl holding it.
  it "refuses an update while another holder has the lock, and writes nothing" do
    with_identity_dir do |dir|
      path = File.join(dir, Burl::Identity::FILE)
      store(dir).update! { |c| c.global = root("laptop") }
      written = File.read(path)
      File.open(File.join(dir, ".identity.json.lock"), "a") do |held|
        held.flock_exclusive
        yielded = false
        expect_raises(IO::TimeoutError) do
          store(dir, 50.milliseconds).update! { |c| yielded = true; c.global = root("desk") }
        end
        yielded.should be_false
        File.read(path).should eq(written)
      end
      # The control: the same update once the holder lets go.
      store(dir, 50.milliseconds).update! { |c| c.global = root("desk") }
      Burl::Identity::Config.load(dir).global.should eq(root("desk"))
    end
  end

  # The one property no file state shows: the temporary is fsynced before
  # the rename, so a power cut after it cannot leave identity.json naming
  # unwritten data. The spec binary runs this example again under
  # `strace`, where `FSYNC_WITNESS` makes it do the update and nothing
  # else, and reads the order of the calls off the trace: the temporary's
  # open, an fsync of THAT descriptor, then the rename, so an fsync of any
  # other file in the process cannot stand in for it (burl-support2, I4).
  # On Linux it fails, not skips, without strace: a missing tool must not
  # read as a pass. strace is Linux's, so elsewhere it is pending (I1).
  {% if flag?(:linux) %}
    it "fsyncs the temporary before renaming it over identity.json (strace witness)" do
      if dir = ENV[FSYNC_WITNESS]?
        store(dir).update! { |c| c.global = root("laptop") }
        next
      end
      # Under kcov (checks.burl-coverage) this process is already
      # ptraced and kcov follows its forks, so strace cannot attach to
      # the run it starts. burl-backend-spec runs it untraced; here it
      # is pending, said aloud, rather than a failure of the tool.
      tracer = File.read("/proc/self/status")[/^TracerPid:\s+(\d+)/m, 1]?
      pending!("under a tracer (pid #{tracer}); strace cannot attach, burl-backend-spec runs this") if tracer && tracer != "0"
      with_identity_dir do |dir|
        trace = File.join(dir, "strace.log")
        output = IO::Memory.new
        status = Process.run("strace", ["-f", "-o", trace, "-e", "trace=openat,fsync,fdatasync,rename,renameat,renameat2",
                                        Process.executable_path.not_nil!, "-e", "(strace witness)"],
          env: {FSYNC_WITNESS => dir}, output: output, error: output)
        fail "strace or the witness run failed:\n#{output}" unless status.success?
        lines = File.read_lines(trace)
        temp = /\.identity\.json\.\d+\.[0-9a-f]{8}\.tmp"/
        opened = lines.index { |line| line.includes?("openat(") && line.matches?(temp) }
        # Under -f a call another thread interrupts is split, and its
        # result is on the "<... openat resumed>" line of the same pid.
        fd = opened.try do |i|
          lines[i][%r{= (\d+)\s*$}, 1]? || begin
            pid = lines[i][/\A(\d+)/, 1]?
            lines[(i + 1)..].find { |l| l.starts_with?("#{pid} ") && l.includes?("openat resumed") }.try(&.[%r{= (\d+)\s*$}, 1]?)
          end
        end
        fail "no open of a temporary in the trace:\n#{lines.join('\n')}" unless opened && fd
        renamed = lines.index { |line| line.matches?(/rename[a-z0-9]*\(/) && line.matches?(temp) }
        fail "no rename of the temporary in the trace:\n#{lines.join('\n')}" unless renamed && renamed > opened
        synced = lines[opened...renamed].any?(&.matches?(/\bf(data)?sync\(#{fd}[)\s<]/))
        fail "no fsync(#{fd}) of the temporary before its rename:\n#{lines.join('\n')}" unless synced
      end
    end
  {% else %}
    pending "fsyncs the temporary before renaming it over identity.json (strace witness, Linux only)"
  {% end %}

  # burl-support2's I3: keeping aside the LINK put a regular file where it
  # was, and moved the lock mid-update (a second burl resolved the path to
  # itself and locked beside it). The target is kept aside instead.
  it "keeps aside a linked unreadable identity.json's target, so the link stays a link and the lock stays put" do
    with_identity_dir do |dir|
      managed = File.join(dir, "dotfiles")
      Dir.mkdir_p(managed)
      real = File.join(managed, Burl::Identity::FILE)
      File.write(real, "not json")
      config = File.join(dir, "config")
      Dir.mkdir_p(config)
      link = File.join(config, Burl::Identity::FILE)
      File.symlink(real, link)
      moved = store(config).update! { |c| c.global = root("laptop") }
      File.symlink?(link).should be_true
      File.dirname(moved.not_nil!).should eq(File.realpath(managed))
      File.read(moved.not_nil!).should eq("not json")
      Burl::Identity::Config.load(managed).global.should eq(root("laptop"))
      Dir.children(config).should eq([Burl::Identity::FILE]) # no lock beside the link
    end
  end

  # F3 inside the lock: an unreadable file is moved aside, then the
  # update writes a fresh one, and the move is reported.
  it "moves an unreadable identity.json aside under the lock before writing" do
    with_identity_dir do |dir|
      path = File.join(dir, Burl::Identity::FILE)
      File.write(path, "not json")
      moved = store(dir).update! { |c| c.global = root("laptop") }
      moved.should_not be_nil
      File.read(moved.not_nil!).should eq("not json")
      Burl::Identity::Config.load(dir).global.should eq(root("laptop"))
    end
  end
end

# A save killed between its temporary and the rename leaves the
# temporary; the next save sweeps it when its writer is gone (plan 186
# backlog, `AtomicReplace.sweep_temporaries`). A live writer's temporary,
# and a dead writer's temporary of another file, are kept: the controls
# that the sweep is by pid and by name, not of everything.
describe "Identity::Store#update! sweeps a dead writer's temporaries (plan 186)" do
  it "deletes a dead writer's temporary and keeps a live one's" do
    with_identity_dir do |dir|
      dead = Process.new("true").tap(&.wait).pid
      writer = Process.new("sleep", ["60"])
      begin
        stale = File.join(dir, ".#{Burl::Identity::FILE}.#{dead}.#{Random::Secure.hex(4)}.tmp")
        live = File.join(dir, ".#{Burl::Identity::FILE}.#{writer.pid}.#{Random::Secure.hex(4)}.tmp")
        other = File.join(dir, ".recent_hosts.#{dead}.#{Random::Secure.hex(4)}.tmp")
        [stale, live, other].each { |temp| File.write(temp, "{") }
        store(dir).update! { |c| c.global = root("laptop") }
        File.exists?(stale).should be_false
        File.exists?(live).should be_true
        File.exists?(other).should be_true
      ensure
        writer.terminate
        writer.wait
      end
    end
  end
end

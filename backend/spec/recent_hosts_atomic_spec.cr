require "./spec_helper"
require "../src/burl/serve"

# recent_hosts' write through `AtomicReplace.replace` (plan 186 backlog,
# from burl-support2's break pass on lane-atomic). It had a random
# temporary and a lock already, and no link-following: a recent_hosts a
# dotfiles manager linked became a regular file at the first pull. The
# lock is still this module's own, and discovery_d1_spec's examples hold
# it; these hold what the replace adds.

private def with_hosts_dir(&)
  dir = File.tempname("burl-spec-recent-atomic", "")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def record!(path : String, host : String) : Nil
  Burl::Serve::RecentHosts.record!("http://#{host}:7373", nil, Time.utc(2026, 11, 19), path)
end

describe "Burl::Serve::RecentHosts.record! replaces the file through AtomicReplace (plan 186)" do
  it "writes through a symlink, so the link stays a link and its target holds the hosts" do
    with_hosts_dir do |dir|
      managed = File.join(dir, "dotfiles")
      Dir.mkdir_p(managed)
      real = File.join(managed, "recent_hosts")
      File.write(real, "")
      path = File.join(dir, "recent_hosts")
      File.symlink(real, path)
      record!(path, "laptop.local")
      File.symlink?(path).should be_true
      Burl::Serve::RecentHosts.entries(real).map(&.host).should eq(["laptop.local"])
    end
  end

  it "keeps an existing file's mode" do
    with_hosts_dir do |dir|
      path = File.join(dir, "recent_hosts")
      record!(path, "laptop.local")
      File.chmod(path, 0o600)
      record!(path, "desk.local")
      File.info(path).permissions.value.should eq(0o600)
      Burl::Serve::RecentHosts.entries(path).map(&.host).sort.should eq(["desk.local", "laptop.local"])
    end
  end

  it "replaces the file by a rename and leaves no temporary" do
    with_hosts_dir do |dir|
      path = File.join(dir, "recent_hosts")
      record!(path, "laptop.local")
      # A hard link to the old file: a rename leaves it on the old inode,
      # while a write in place would change what it reads too.
      witness = File.join(dir, "witness")
      File.link(path, witness)
      record!(path, "desk.local")
      File.same?(witness, path).should be_false
      File.delete(witness)
      Dir.children(dir).sort.should eq(["recent_hosts", "recent_hosts.lock"])
    end
  end

  it "writes a writable file in place when its directory is read-only" do
    with_hosts_dir do |dir|
      path = File.join(dir, "recent_hosts")
      record!(path, "laptop.local")
      File.chmod(dir, 0o555)
      begin
        record!(path, "desk.local")
        Burl::Serve::RecentHosts.entries(path).map(&.host).sort.should eq(["desk.local", "laptop.local"])
        Dir.children(dir).sort.should eq(["recent_hosts", "recent_hosts.lock"]) # no temporary
      ensure
        File.chmod(dir, 0o755)
      end
    end
  end
end

# See identity_atomic_spec's sweep example: the same, for recent_hosts.
describe "Burl::Serve::RecentHosts.record! sweeps a dead writer's temporaries (plan 186)" do
  it "deletes a dead writer's temporary and keeps a live one's" do
    with_hosts_dir do |dir|
      path = File.join(dir, "recent_hosts")
      dead = Process.new("true").tap(&.wait).pid
      writer = Process.new("sleep", ["60"])
      begin
        stale = File.join(dir, ".recent_hosts.#{dead}.#{Random::Secure.hex(4)}.tmp")
        live = File.join(dir, ".recent_hosts.#{writer.pid}.#{Random::Secure.hex(4)}.tmp")
        other = File.join(dir, ".identity.json.#{dead}.#{Random::Secure.hex(4)}.tmp")
        [stale, live, other].each { |temp| File.write(temp, "x") }
        record!(path, "laptop.local")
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

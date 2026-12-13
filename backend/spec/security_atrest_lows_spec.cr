require "./spec_helper"
require "../src/burl/instance"
require "../src/burl/identity_file_signer"
require "../src/burl/serve/host_key"
require "../src/burl/atomic_replace"
require "../src/burl/serve"

# Plan 2542, ATREST L1, L2, L3 and L5: the permission and owner checks on
# what burl keeps outside a notebook. Modes are read under the widest umask
# where the code's own choice is the question, so a 0600 or a 0700 can only
# be the code's.

private def sal_wide_umask(&)
  old = LibC.umask(0)
  begin
    yield
  ensure
    LibC.umask(old)
  end
end

private def sal_mode(path : String) : Int32
  File.info(path).permissions.value.to_i & 0o777
end

private def sal_scratch(&)
  dir = File.tempname("burl-sal")
  Dir.mkdir(dir, 0o700)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "ATREST L1: lock files are this user's alone" do
  it "makes a new lock directory 0700 and every lock file a save takes 0600" do
    cache = File.tempname("burl-sal-cache")
    saved = ENV["XDG_CACHE_HOME"]?
    ENV["XDG_CACHE_HOME"] = cache
    begin
      sal_wide_umask do
        with_test_db do |db|
          Burl::Notes.new(db.db).create(nil, "Locked", body: "a line")
          db.save
        end
      end
      locks = Burl::Database.lock_dir
      locks.should start_with(cache)
      sal_mode(locks).should eq(0o700)
      files = Dir.children(locks).select(&.ends_with?(".lock"))
      files.should_not be_empty
      files.each { |name| {name, sal_mode(File.join(locks, name))}.should eq({name, 0o600}) }
    ensure
      saved ? (ENV["XDG_CACHE_HOME"] = saved) : ENV.delete("XDG_CACHE_HOME")
      FileUtils.rm_rf(cache)
    end
  end

  it "makes the lock beside a settings-like file 0600" do
    sal_scratch do |dir|
      target = File.join(dir, "settings.json")
      sal_wide_umask do
        Burl::AtomicReplace.locked(target, "spec", 100.milliseconds,
          ->(lock : File) { lock.flock_exclusive(blocking: false); nil }) { }
      end
      sal_mode(File.join(dir, ".settings.json.lock")).should eq(0o600)
    end
  end

  it "narrows a lock directory an older build left 0755, and leaves the files in it alone" do
    sal_in_cache do |cache|
      locks = File.join(cache, "burl", "locks")
      Dir.mkdir_p(locks)
      File.chmod(locks, 0o755)
      older = File.join(locks, "older.lock")
      File.write(older, "")
      File.chmod(older, 0o644)
      sal_save_one
      Burl::Database.lock_dir.should eq(locks)
      sal_mode(locks).should eq(0o700)
      sal_mode(older).should eq(0o644)
    end
  end

  it "leaves the directory a linked lock directory points at as it is" do
    sal_in_cache do |cache|
      target = File.join(cache, "elsewhere")
      Dir.mkdir_p(target)
      File.chmod(target, 0o755)
      Dir.mkdir_p(File.join(cache, "burl"))
      File.symlink(target, File.join(cache, "burl", "locks"))
      sal_save_one
      sal_mode(target).should eq(0o755)
    end
  end

  it "narrows a 0644 lock an older build left beside a settings-like file" do
    sal_scratch do |dir|
      lock = File.join(dir, ".settings.json.lock")
      File.write(lock, "")
      File.chmod(lock, 0o644)
      Burl::AtomicReplace.locked(File.join(dir, "settings.json"), "spec", 100.milliseconds,
        ->(held : File) { held.flock_exclusive(blocking: false); nil }) { }
      sal_mode(lock).should eq(0o600)
    end
  end

  it "narrows a 0644 lock an older build left beside recent_hosts" do
    sal_scratch do |dir|
      path = File.join(dir, "recent_hosts")
      File.write("#{path}.lock", "")
      File.chmod("#{path}.lock", 0o644)
      Burl::Serve::RecentHosts.record!("http://192.0.2.7:7373", nil, Time.utc(2026, 12, 13), path)
      sal_mode("#{path}.lock").should eq(0o600)
    end
  end
end

# A scratch XDG_CACHE_HOME for one example, put back after.
private def sal_in_cache(&)
  cache = File.tempname("burl-sal-cache")
  saved = ENV["XDG_CACHE_HOME"]?
  ENV["XDG_CACHE_HOME"] = cache
  begin
    yield cache
  ensure
    saved ? (ENV["XDG_CACHE_HOME"] = saved) : ENV.delete("XDG_CACHE_HOME")
    FileUtils.rm_rf(cache)
  end
end

private def sal_save_one : Nil
  with_test_db do |db|
    Burl::Notes.new(db.db).create(nil, "Locked", body: "a line")
    db.save
  end
end

# A stand-in listener in `dir`, answering every line "ok" and recording it.
private def sal_listener(dir : String, & : Array(String) ->)
  heard = [] of String
  server = UNIXServer.new(File.join(dir, "stand-in.sock"))
  spawn do
    while client = server.accept?
      if line = client.gets
        heard << line
        client.puts(Burl::Instance::ACK)
        client.flush
      end
      client.close
    end
  end
  Fiber.yield
  begin
    yield heard
  ensure
    server.close
  end
end

describe "ATREST L2: a handoff is sent only to this user's own burl" do
  it "sends nothing to a socket whose listener runs as another user" do
    sal_scratch do |dir|
      sal_listener(dir) do |heard|
        saved = Burl::Instance.expected_uid
        Burl::Instance.expected_uid = Burl::PeerUid.own + 1
        begin
          Burl::Instance.deliver_to_most_recent("import burl://import/x", dir).should be_false
        ensure
          Burl::Instance.expected_uid = saved
        end
        heard.should be_empty
      end
    end
  end

  it "sends to a socket of this user's own (control)" do
    sal_scratch do |dir|
      sal_listener(dir) do |heard|
        Burl::Instance.deliver_to_most_recent("import burl://import/x", dir).should be_true
        heard.should eq(["import burl://import/x"])
      end
    end
  end
end

describe "ATREST L3: a key file others can read is not used" do
  it "does not read a machine key file that is 0644, and says so in the alias key's words" do
    sal_scratch do |dir|
      path = File.join(dir, "burl_ed25519")
      File.write(path, "-----BEGIN OPENSSH PRIVATE KEY-----\n", perm: 0o644)
      File.chmod(path, 0o644)
      Burl::Identity::KeyFile.read(path).why.should eq(
        "the key #{path} has mode 0644; it needs 0600, so that no one else can read it")
    end
  end

  it "reads on to the key's contents when the file is 0600 (control)" do
    sal_scratch do |dir|
      path = File.join(dir, "burl_ed25519")
      File.write(path, "not a key", perm: 0o600)
      why = Burl::Identity::KeyFile.read(path).why.not_nil!
      why.should_not contain("has mode")
    end
  end

  it "refuses a serve host key that is 0644, and loads it at 0600 (control)" do
    sal_scratch do |dir|
      path = File.join(dir, "serve_host_key")
      key = Burl::Serve::HostKey.generate
      File.write(path, key.hex + "\n", perm: 0o600)
      Burl::Serve::HostKey.load(path).fingerprint.should eq(key.fingerprint)
      File.chmod(path, 0o644)
      expect_raises(Burl::Serve::HostKey::Error,
        "the host key #{path} has mode 0644; it needs 0600, so that no one else can read it") do
        Burl::Serve::HostKey.load(path)
      end
    end
  end
end

describe "ATREST L5: a replaced file's temporary is never wider than the file" do
  it "makes a new file 0600 when no mode is asked for, and its temporary 0600 throughout" do
    sal_scratch do |dir|
      target = File.join(dir, "recent_hosts")
      seen = nil
      sal_wide_umask do
        Burl::AtomicReplace.replace(target, "text", nil, ->(io : IO, text : String) { io << text; nil },
          ->(temp : String) { seen = sal_mode(temp); nil })
      end
      seen.should eq(0o600)
      sal_mode(target).should eq(0o600)
    end
  end

  it "keeps an existing file's 0644 (control)" do
    sal_scratch do |dir|
      target = File.join(dir, "settings.json")
      File.write(target, "{}", perm: 0o644)
      File.chmod(target, 0o644)
      sal_wide_umask do
        Burl::AtomicReplace.replace(target, "{\"a\":1}", nil, ->(io : IO, text : String) { io << text; nil })
      end
      sal_mode(target).should eq(0o644)
      File.read(target).should eq("{\"a\":1}")
    end
  end
end

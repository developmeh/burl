require "./spec_helper"
require "../src/burl/instance"
require "../src/burl/identity_file_signer"
require "../src/burl/serve/host_key"
require "../src/burl/atomic_replace"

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
end


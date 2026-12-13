require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"
require "../src/burl/upgrade"

# Plan 2542, ATREST M1 and ROUTER R2: a whole-notebook copy that has to sit
# in the shared temp directory sits in a directory of its own that only
# this user can enter, and every copy `VACUUM INTO` makes takes its
# notebook's permission bits rather than the umask's.
#
# Each snapshot is recorded where it is made (`previous_def`), with its
# directory's mode and its own, under the widest umask, so a 0700 or a
# 0600 can only be the code's own.
SSM_SEEN = [] of NamedTuple(source: String, dir: String, dir_mode: Int32, mode: Int32)

class Burl::Database
  def publish_snapshot_to(path : String) : String
    result = previous_def
    dir = File.dirname(path)
    SSM_SEEN << {source: @path, dir: dir,
                 dir_mode: File.info(dir).permissions.value.to_i & 0o777,
                 mode: File.info(path).permissions.value.to_i & 0o777}
    result
  end
end

private def ssm_wide_umask(&)
  old = LibC.umask(0)
  begin
    yield
  ensure
    LibC.umask(old)
  end
end

private def ssm_mode(path : String) : Int32
  File.info(path).permissions.value.to_i & 0o777
end

private def ssm_config(&)
  base = File.tempname("burl-ssm-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

# Home with one note to fork, served with receiving on, and a fork of it
# with one note of its own, chmodded 0600.
private def ssm_home_and_fork(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    plan = notes.create(nil, "Plan", body: "plan line")
    home.save
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, plan.id, fork_path)
        fork = Burl::Database.open(fork_path)
        begin
          forked = Burl::Notes.new(fork.db).all.find { |n| n.title == "Plan" } || raise "the fork has no Plan"
          Burl::Notes.new(fork.db).create(forked.id, "Made in the fork", body: "sent home")
          fork.save
        ensure
          fork.close
        end
        File.chmod(fork_path, 0o600)
        yield home, host, gate, fork_path
      end
    ensure
      host.close
    end
  end
end

describe "ATREST M1: a whole-notebook snapshot is this user's alone" do
  it "serves /burl from a snapshot in a directory of its own, made 0700 and gone after the answer" do
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Served", body: "a line")
      home.save
      File.chmod(home.path, 0o600)
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      SSM_SEEN.clear
      begin
        response = ssm_wide_umask do
          HTTP::Client.get("#{host.base_url}/burl", headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        end
        response.status_code.should eq(200)
      ensure
        host.close
      end
      seen = SSM_SEEN.find { |s| s[:source] == home.path } || raise "no snapshot of home was made"
      seen[:dir].should_not eq(Dir.tempdir)
      seen[:dir_mode].should eq(0o700)
      seen[:mode].should eq(0o600)
      Dir.exists?(seen[:dir]).should be_false
    end
  end

  it "sends a whole snapshot from a directory of its own, made 0700 and gone after the send" do
    ssm_config do
      ssm_home_and_fork do |home, host, gate, fork_path|
        host.sync_enabled = false # an older home: the whole snapshot goes
        SSM_SEEN.clear
        stdout, stderr = IO::Memory.new, IO::Memory.new
        status = ssm_wide_umask { Burl::CLI.run(["send", fork_path, host.base_url, "--code=#{gate.code}"], stdout, stderr) }
        stderr.to_s.should be_empty
        status.should eq(Burl::CLI::OK)
        seen = SSM_SEEN.find { |s| s[:source] == fork_path } || raise "no snapshot of the fork was made"
        seen[:dir].should_not eq(Dir.tempdir)
        seen[:dir_mode].should eq(0o700)
        seen[:mode].should eq(0o600)
        Dir.exists?(seen[:dir]).should be_false
      end
    end
  end

  # Control: a 0644 notebook's copy is 0644 where the umask is narrower,
  # so the copy follows the notebook and not the umask in both directions.
  it "gives a copy its notebook's mode, 0600 or 0644, whatever the umask" do
    {0o600, 0o644}.each do |mode|
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Copied", body: "a line")
        db.save
        File.chmod(db.path, mode)
        with_scratch_path do |copy|
          old = LibC.umask(mode == 0o600 ? 0 : 0o077)
          begin
            db.save_copy_to(copy)
          ensure
            LibC.umask(old)
          end
          ssm_mode(copy).should eq(mode)
        end
      end
    end
  end

  it "keeps a 0600 notebook's mode on its upgrade backup (ROUTER R2)" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Notes.new(db.db).create(nil, "Kept", body: "a line")
        db.save
      ensure
        db.close
      end
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |raw|
        raw.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION - 1}"
      end
      File.chmod(path, 0o600)
      outcome = ssm_wide_umask { Burl::Upgrade.run(path) }
      outcome.verdict.upgraded?.should be_true
      backup = outcome.backup || raise "no backup was kept"
      begin
        ssm_mode(backup).should eq(0o600)
      ensure
        File.delete?(backup)
      end
    end
  end
end

describe "Burl::PrivateTemp.within" do
  it "yields a path in a new 0700 directory under the parent and removes it with its contents" do
    seen = nil
    answer = Burl::PrivateTemp.within(Dir.tempdir, "x.burl", "burl-ssm") do |path|
      seen = path
      File.write(path, "bytes")
      ssm_mode(File.dirname(path)).should eq(0o700)
      File.dirname(File.dirname(path)).should eq(Dir.tempdir)
      :kept
    end
    answer.should eq(:kept)
    Dir.exists?(File.dirname(seen.not_nil!)).should be_false
  end
end

require "./spec_helper"
require "digest/sha256"
require "../src/burl/cli"

# Plan 1507, REVIEW 1586 (Paul: "Inside serve: --no-migrate"): the phone's
# serve, started by hand, refuses a notebook whose format differs from its
# own, so serving can never migrate the notebook under burl-ui. Opening is
# what migrates, so the check runs before anything opens the file, and a
# refused file is byte-for-byte as it was.

private def with_config(&)
  base = File.tempname("burl-spec-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield base
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

# A closed notebook at `path`, stamped `version` without anything else
# changed: the guard reads only the stamp, which is what decides whether
# opening it migrates.
private def with_stamped_notebook(version : Int32, &)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
      db.save
    ensure
      db.close
    end
    unless version == Burl::Migrate::CURRENT_VERSION
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        raw.exec "PRAGMA user_version = #{version}"
        raw.exec "PRAGMA wal_checkpoint(TRUNCATE)"
      ensure
        raw.close
      end
    end
    yield path
  end
end

# A port something else already holds. A refused serve never reaches it;
# a serve that wrongly gets past the guard fails on it instead of serving
# forever, so a broken guard turns these examples red rather than hanging
# them.
private def with_taken_port(&)
  taken = TCPServer.new("127.0.0.1", 0)
  begin
    yield taken.local_address.port
  ensure
    taken.close
  end
end

private def digest(path : String) : String
  Digest::SHA256.new.file(path).final.hexstring
end

describe "burl-backend serve --no-migrate=true (plan 1507, REVIEW 1586)" do
  it "reads a notebook's format off its header" do
    with_stamped_notebook(Burl::Migrate::CURRENT_VERSION - 1) do |path|
      Burl::Migrate.stamped_version(path).should eq(Burl::Migrate::CURRENT_VERSION - 1)
    end
  end

  it "refuses a notebook one format older, names both formats, and leaves the file as it was" do
    with_config do
      older = Burl::Migrate::CURRENT_VERSION - 1
      with_stamped_notebook(older) do |path|
        before = digest(path)
        stdout, stderr = IO::Memory.new, IO::Memory.new
        with_taken_port do |port|
          Burl::CLI.run(["serve", path, "--port=#{port}", "--no-migrate=true"], stdout, stderr)
            .should eq(Burl::CLI::REFUSED)
        end
        stderr.to_s.should contain("format v#{older}")
        stderr.to_s.should contain("v#{Burl::Migrate::CURRENT_VERSION}")
        stderr.to_s.should contain("nothing was changed")
        stdout.to_s.should be_empty
        digest(path).should eq(before)
        Burl::Migrate.stamped_version(path).should eq(older)
      end
    end
  end

  it "refuses a newer notebook too" do
    with_config do
      newer = Burl::Migrate::CURRENT_VERSION + 1
      with_stamped_notebook(newer) do |path|
        before = digest(path)
        stdout, stderr = IO::Memory.new, IO::Memory.new
        with_taken_port do |port|
          Burl::CLI.run(["serve", path, "--port=#{port}", "--no-migrate=true"], stdout, stderr)
            .should eq(Burl::CLI::REFUSED)
        end
        stderr.to_s.should contain("format v#{newer}")
        digest(path).should eq(before)
      end
    end
  end

  # The control: the same older file served WITHOUT the flag is migrated,
  # which is the write the flag exists to prevent. A taken port makes
  # serve stop after opening, so the example does not block.
  it "control: without the flag, the same older notebook is migrated by the open" do
    with_config do
      older = Burl::Migrate::CURRENT_VERSION - 1
      with_stamped_notebook(older) do |path|
        taken = TCPServer.new("127.0.0.1", 0)
        begin
          stdout, stderr = IO::Memory.new, IO::Memory.new
          Burl::CLI.run(["serve", path, "--port=#{taken.local_address.port}"], stdout, stderr)
          Burl::Migrate.stamped_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
        ensure
          taken.close
        end
      end
    end
  end

  # A matching notebook gets past the guard: serve goes on to open it and
  # bind, and fails only on the port, which is taken here so the example
  # ends instead of serving.
  it "lets a notebook in its own format through to serving" do
    with_config do
      with_stamped_notebook(Burl::Migrate::CURRENT_VERSION) do |path|
        taken = TCPServer.new("127.0.0.1", 0)
        begin
          stdout, stderr = IO::Memory.new, IO::Memory.new
          Burl::CLI.run(["serve", path, "--port=#{taken.local_address.port}", "--no-migrate=true"], stdout, stderr)
            .should eq(Burl::CLI::REFUSED)
          stderr.to_s.should_not contain("refusing to serve")
          stderr.to_s.lines.size.should eq(1)
        ensure
          taken.close
        end
      end
    end
  end

  it "refuses a file that is not a SQLite database, and leaves it alone" do
    with_config do
      with_scratch_path do |path|
        File.write(path, "not a notebook")
        stdout, stderr = IO::Memory.new, IO::Memory.new
        with_taken_port do |port|
          Burl::CLI.run(["serve", path, "--port=#{port}", "--no-migrate=true"], stdout, stderr)
            .should eq(Burl::CLI::REFUSED)
        end
        stderr.to_s.should contain("no SQLite header")
        File.read(path).should eq("not a notebook")
      end
    end
  end
end

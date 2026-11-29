require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"

# NOTBURL-FETCH (plan 412's backlog): `burl-backend pull` downloads a
# host's snapshot and then runs `Import.report` on the file that landed.
# A host that serves bytes that are not a notebook still passes the
# download's own checks (the sha256 it names matches what it sent), so the
# report crashed with "no such table: notes" and a backtrace. `pull` now
# refuses in one line that names the downloaded file, says it was removed,
# and imports and writes nothing.

# A real host that answers everything as `Burl::Serve::Host` does, except
# `/burl`: it serves `served` as the snapshot, with a digest header that
# matches those bytes. The host proves its key and answers `/roots` from a
# real notebook, so `pull`'s relatedness check passes and the download
# really happens.
private class NonNotebookHost < Burl::Serve::Host
  property served : Bytes = Bytes.empty

  private def serve_snapshot(context : HTTP::Server::Context) : Nil
    hex = Digest::SHA256.hexdigest(@served)
    response = context.response
    response.headers["ETag"] = %("#{hex}")
    response.headers[DIGEST_HEADER] = hex
    response.headers[ROOT_HEADER] = @database.merkle.root_hash
    response.content_type = "application/octet-stream"
    response.content_length = @served.size
    response.write(@served)
  end
end

private SERVED = {
  "an empty file"                           => Bytes.empty,
  "a plain SQLite file with no burl tables" => begin
    path = File.tempname("burl-spec-plain", ".db")
    DB.open("sqlite3://#{path}") { |raw| raw.exec "CREATE TABLE things (id INTEGER PRIMARY KEY)" }
    bytes = File.read(path).to_slice.dup
    File.delete(path)
    bytes
  end,
  "a text file" => "this is not a notebook, just text\n".to_slice,
}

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

# `home`, a related database that grew a note of its own, and a host in
# front of it that serves `served` instead of its snapshot.
private def with_host_serving(served : Bytes, &)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(title: "Shared", body: "before the fork", parent_id: nil)
    home.save

    with_scratch_path do |theirs_path|
      home.publish_snapshot_to(theirs_path)
      theirs = Burl::Database.open(theirs_path)
      begin
        Burl::Notes.new(theirs.db).create(title: "Only theirs", body: "after the fork", parent_id: nil)
        theirs.save

        gate = Burl::Serve::Gate.new
        host = NonNotebookHost.new(theirs, gate, log: nil)
        host.served = served
        # Answers `/sync/tree` as an older host does, so `pull` downloads
        # the `/burl` this host serves instead of pulling by diff.
        host.sync_enabled = false
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          yield home, host, gate
        ensure
          host.close
        end
      ensure
        theirs.close
      end
    end
  end
end

private def pull(home : Burl::Database, host, gate, destination : String) : {Int32, String, String}
  stdout, stderr = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(["pull", home.path, host.base_url, destination, "--code=#{gate.code}"], stdout, stderr)
  {status, stdout.to_s, stderr.to_s}
end

describe Burl::CLI do
  describe "pull from a host that serves a file that is not a burl notebook" do
    SERVED.each do |shape, bytes|
      it "refuses in one line, removes the download and writes nothing when the host serves #{shape}" do
        with_config do
          with_host_serving(bytes) do |home, host, gate|
            with_scratch_path do |destination|
              home_before = File.read(home.path)
              root_before = home.merkle.root_hash
              imports_before = home.db.scalar("SELECT count(*) FROM imports").as(Int64)

              status, stdout, stderr = pull(home, host, gate, destination)

              status.should eq(Burl::CLI::REFUSED)
              stderr.lines.size.should eq(1)
              stderr.should contain(" is not a burl notebook")
              stderr.should contain(destination)
              stderr.should contain("removed")
              stderr.should_not contain("no such table")
              stderr.should_not contain("SQLite")
              stdout.should_not contain("nothing was written")
              stdout.should_not contain("to apply it")
              File.exists?(destination).should be_false
              File.exists?(Burl::Serve::Client.partial_path(destination)).should be_false
              home.merkle.root_hash.should eq(root_before)
              home.db.scalar("SELECT count(*) FROM imports").as(Int64).should eq(imports_before)
              (File.read(home.path) == home_before).should be_true
            end
          end
        end
      end
    end

    it "lets the same destination be pulled again after the refusal" do
      with_config do
        with_host_serving("just text\n".to_slice) do |home, host, gate|
          with_scratch_path do |destination|
            pull(home, host, gate, destination)[0].should eq(Burl::CLI::REFUSED)
            pull(home, host, gate, destination)[2].should_not contain("already exists")
          end
        end
      end
    end

    it "still reports when the host serves a real notebook (the control)" do
      with_config do
        with_test_db do |home|
          Burl::Notes.new(home.db).create(title: "Shared", body: "before the fork", parent_id: nil)
          home.save
          with_scratch_path do |theirs_path|
            home.publish_snapshot_to(theirs_path)
            theirs = Burl::Database.open(theirs_path)
            begin
              Burl::Notes.new(theirs.db).create(title: "Only theirs", body: "after", parent_id: nil)
              theirs.save
              gate = Burl::Serve::Gate.new
              host = Burl::Serve::Host.new(theirs, gate, log: nil)
              host.bind("127.0.0.1", 0)
              spawn { host.listen }
              Fiber.yield
              begin
                with_scratch_path do |destination|
                  status, stdout, stderr = pull(home, host, gate, destination)
                  status.should eq(Burl::CLI::OK)
                  stdout.should contain("Only theirs")
                  stderr.should be_empty
                  File.exists?(destination).should be_true
                end
              ensure
                host.close
              end
            ensure
              theirs.close
            end
          end
        end
      end
    end
  end
end

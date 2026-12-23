require "./spec_helper"
require "./shared_lock_spec"
require "./support/router_pair_rig"
require "../src/burl/mcp"
require "../src/burl/cli"

# A notebook the router serves keeps SQLite's SHARED lock (plan 2622).
#
# The router read the format number of a notebook it had open with a
# `File.open` of its own, at every start and every `router list`, and
# closing that descriptor dropped the lock (`shared_lock_spec.cr` says
# why). The next sqlite3 that closed the file took itself for the last
# user and unlinked `-wal` and `-shm` under the router; what burl-mcp then
# wrote was lost, and after more writes the file was malformed.
#
# Asked of the kernel from another process, not by letting a peer close:
# whether a closing peer unlinks the files depends on its SQLite. 3.50.4
# does when the lock is gone. 3.53.3, which this binary links, also looks
# for a holder of `-shm` first, so it would pass against the broken code.

private def hlr_holder(path : String) : Int64
  output = IO::Memory.new
  Process.run(Process.executable_path.not_nil!, env: {"BURL_SPEC_LOCK_PROBE" => path},
    output: output, error: Process::Redirect::Inherit).success?.should be_true
  output.to_s.to_i64
end

private def hlr_run(*argv : String) : Nil
  err = IO::Memory.new
  Burl::CLI.run(argv.to_a, IO::Memory.new, err).should eq(Burl::CLI::OK), err.to_s
end

# What every host does for another computer: a whole fetch, a send home
# that is merged, and a pull.
private def hlr_exchange(dir : String, home : String, url : String, code : -> String) : Nil
  copy = File.join(dir, "copy.burl")
  hlr_run("fetch", url, copy, "--code=#{code.call}")
  hlr_holder(home).should eq(Process.pid)

  db = Burl::Database.open(copy)
  begin
    Burl::Notes.new(db.db).create(nil, "Made elsewhere", body: "sent home")
    db.save
  ensure
    db.close
  end
  hlr_run("send", copy, url, "--code=#{code.call}")
  hlr_holder(home).should eq(Process.pid)

  hlr_run("pull", copy, url, File.join(dir, "pulled.burl"), "--code=#{code.call}")
  hlr_holder(home).should eq(Process.pid)
end

describe "a notebook this process serves keeps SQLite's SHARED lock" do
  it "in the router: after start, `router list`, a fetch, a send and a pull" do
    with_pair_rig(["a"]) do |rig|
      path = rig.paths["a"]
      hlr_holder(path).should eq(Process.pid)

      # `router list` reads each notebook's format, and still says it.
      row = rig.control.call("list").as_a.first
      row["format"].as_i.should eq(Burl::Migrate::CURRENT_VERSION)
      hlr_holder(path).should eq(Process.pid)

      hlr_run("router", "receive", "a", "on")
      hlr_holder(path).should eq(Process.pid)
      hlr_exchange(rig.dir, path, rig.url("a"), -> { rig.code("a") })
      hlr_run("router", "list")
      hlr_holder(path).should eq(Process.pid)
    end
  end

  it "in `burl-backend serve`: after a fetch, a send and a pull" do
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Start", body: "Start")
      home.save
      dir = File.tempname("burl-held-lock")
      Dir.mkdir_p(dir)
      ENV["XDG_CONFIG_HOME"] = dir
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        hlr_exchange(dir, home.path, host.base_url, -> { gate.code })
      ensure
        host.close
        FileUtils.rm_rf(dir)
      end
    end
  end

  it "in burl-mcp: after a write and a read" do
    with_test_db do |db|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      tools.call("burl_note_create", JSON.parse(%({"title":"One","body":"a line"})))
      hlr_holder(db.path).should eq(Process.pid)
      tools.call("burl_tree", JSON.parse("{}"))
      hlr_holder(db.path).should eq(Process.pid)
    end
  end
end

# The two reads of a notebook's format off its header, which any caller may
# ask about a file this process has open.
describe "the format of a notebook this process has open" do
  it "is read without dropping its SHARED lock, through any name for the file" do
    with_test_db do |db|
      link = "#{db.path}.link.burl"
      File.symlink(db.path, link)
      begin
        {db.path, link}.each do |path|
          Burl::Migrate.stamped_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
          hlr_holder(db.path).should eq(Process.pid)
          Burl::Database.header_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
          hlr_holder(db.path).should eq(Process.pid)
        end
      ensure
        File.delete(link)
      end
    end
  end

  # `router list` answers while a request has the notebook's connection.
  # The router's pool opens a second one, and closing that keeps the lock.
  it "is answered while its connection is in use" do
    with_test_db do |db|
      db.db.using_connection do
        row = Burl::Router::Row.new("a", db.path, "/n/a/", "serving")
        row.format.should eq(Burl::Migrate::CURRENT_VERSION)
      end
      hlr_holder(db.path).should eq(Process.pid)
    end
  end

  # A pool with room for one connection cannot answer then: no format in
  # the row, and nothing raised. It waits out the pool's five seconds first.
  it "is left out, not raised, when the pool has room for no second connection" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      db = Burl::Database.open_reader(path)
      begin
        db.db.using_connection do
          Burl::Router::Row.new("a", path, "/n/a/", "serving").format.should be_nil
        end
        Burl::Router::Row.new("a", path, "/n/a/", "serving").format.should eq(Burl::Migrate::CURRENT_VERSION)
        hlr_holder(path).should eq(Process.pid)
      ensure
        db.close
      end
    end
  end

  # The control: with nothing open, both read the file itself.
  it "is read off the file once it is closed" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      Burl::Migrate.stamped_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
      Burl::Database.header_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
      hlr_holder(path).should eq(0)
    end
  end
end

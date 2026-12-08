require "./spec_helper"
require "../src/burl/router"
require "../src/burl/cli"

# Plan 1723 UPGRADE (Paul, 2026-12-08: "add a upgrade and upgrade all to the
# router vocab", and "I have headless systems and I can't migrate them
# manually in the ui"): `router upgrade NAME|all` and `burl-backend upgrade
# PATH`, with the router service running and with it down. Helpers are
# prefixed `rup_`, since every backend spec shares one binary.

private RUP_NOW = Burl::Migrate::CURRENT_VERSION
private RUP_OLD = RUP_NOW - 1

private def rup_home(&)
  dir = File.tempname("burl-router-upgrade")
  Dir.mkdir_p(dir)
  saved = {ENV["XDG_CONFIG_HOME"]?, ENV["BURL_ROUTER_SOCKET"]?}
  ENV["XDG_CONFIG_HOME"] = File.join(dir, "config")
  ENV["BURL_ROUTER_SOCKET"] = File.join(dir, "r.sock")
  ask = Burl::Upgrade.ask
  begin
    yield dir
  ensure
    Burl::Upgrade.ask = ask
    saved[0] ? (ENV["XDG_CONFIG_HOME"] = saved[0].not_nil!) : ENV.delete("XDG_CONFIG_HOME")
    saved[1] ? (ENV["BURL_ROUTER_SOCKET"] = saved[1].not_nil!) : ENV.delete("BURL_ROUTER_SOCKET")
    FileUtils.rm_rf(dir)
  end
end

private def rup_stamp(path : String, version : Int32) : Nil
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |raw|
    raw.exec "PRAGMA user_version = #{version}"
  end
end

# A notebook attached as `name`, then stamped `version`: attach refuses a
# file in another format, so the notebook is attached first, as it was
# before the router itself was upgraded.
private def rup_attached(dir : String, name : String, version : Int32) : String
  path = File.join(dir, "#{name}.burl")
  db = Burl::Database.create(path)
  begin
    Burl::Notes.new(db.db).create(nil, name, body: name)
    db.save
  ensure
    db.close
  end
  Burl::Router::Settings.new.attach(path, name)
  rup_stamp(path, version)
  path
end

private def rup_router(*argv : String) : {Int32, String, String}
  printed = IO::Memory.new
  err = IO::Memory.new
  code = Burl::Router::CLI.run(argv.to_a, printed, err)
  {code, printed.to_s, err.to_s}
end

class RupHosting < Burl::Router::Hosting
  getter served = [] of String

  def serve(notebook : Burl::Router::Notebook) : Nil
    @served << notebook.name
  end

  def unserve(name : String) : Nil
    @served.delete(name)
  end

  def state(name : String) : String?
    @served.includes?(name) ? "serving" : nil
  end
end

private def rup_cleanup_backups(dir : String) : Nil
  Dir.glob(File.join(dir, "*-backup")).each { |file| File.delete(file) }
end

describe "router upgrade (plan 1723 UPGRADE)" do
  it "upgrades an older notebook with no service running, keeps a backup, and says the service serves it" do
    rup_home do |dir|
      path = rup_attached(dir, "kitchen", RUP_OLD)
      code, printed, err = rup_router("upgrade", "kitchen", "--yes")
      err.should be_empty
      code.should eq(0)
      printed.should contain("kitchen  #{path}  v#{RUP_OLD} -> v#{RUP_NOW}")
      printed.should contain("kitchen: upgraded v#{RUP_OLD} -> v#{RUP_NOW}; the file as it was is at #{path}.v#{RUP_OLD}-backup")
      printed.should contain("the router service is not running; it serves them when it starts")
      Burl::Migrate.stamped_version(path).should eq(RUP_NOW)
      Burl::Migrate.stamped_version("#{path}.v#{RUP_OLD}-backup").should eq(RUP_OLD)
    end
  end

  it "upgrades through a running service, which then serves it" do
    rup_home do |dir|
      path = rup_attached(dir, "kitchen", RUP_OLD)
      hosting = RupHosting.new
      service = Burl::Router::Service.new(Burl::Router::Settings.new, hosting, log: nil)
      service.start
      begin
        code, printed, _ = rup_router("upgrade", "kitchen", "--yes", "--no-backup")
        code.should eq(0)
        printed.should contain("kitchen: upgraded v#{RUP_OLD} -> v#{RUP_NOW}; no backup was kept (--no-backup)")
        printed.should_not contain("not running")
        hosting.served.should contain("kitchen")
        Burl::Migrate.stamped_version(path).should eq(RUP_NOW)
        File.exists?("#{path}.v#{RUP_OLD}-backup").should be_false
      ensure
        service.close
      end
    end
  end

  it "upgrades every older one with all, leaves a newer and a current one, and names the newer" do
    rup_home do |dir|
      older = rup_attached(dir, "kitchen", RUP_OLD)
      newer = rup_attached(dir, "garage", RUP_NOW + 1)
      current = rup_attached(dir, "study", RUP_NOW)
      newer_bytes = File.read(newer)
      code, printed, err = rup_router("upgrade", "all", "--yes")
      code.should eq(1)
      err.should contain("garage: format v#{RUP_NOW + 1} is newer than this burl (v#{RUP_NOW}); update burl to use it")
      printed.should contain("study  #{current}  v#{RUP_NOW}, already this burl's format")
      Burl::Migrate.stamped_version(older).should eq(RUP_NOW)
      File.read(newer).should eq(newer_bytes)
      Burl::Migrate.stamped_version(current).should eq(RUP_NOW)
      rup_cleanup_backups(dir)
    end
  end

  it "writes nothing when the answer is no, or when there is no terminal to ask on" do
    rup_home do |dir|
      path = rup_attached(dir, "kitchen", RUP_OLD)
      Burl::Upgrade.ask = ->(_prompt : String) { "n".as(String?) }
      code, printed, _ = rup_router("upgrade", "kitchen")
      code.should eq(0)
      printed.should contain("nothing was changed")
      Burl::Migrate.stamped_version(path).should eq(RUP_OLD)

      Burl::Upgrade.ask = ->(_prompt : String) { nil.as(String?) }
      code, _, err = rup_router("upgrade", "kitchen")
      code.should eq(1)
      err.should contain("run it again with --yes")
      Burl::Migrate.stamped_version(path).should eq(RUP_OLD)
      File.exists?("#{path}.v#{RUP_OLD}-backup").should be_false
    end
  end

  it "upgrades on a yes typed at the question" do
    rup_home do |dir|
      path = rup_attached(dir, "kitchen", RUP_OLD)
      asked = [] of String
      Burl::Upgrade.ask = ->(prompt : String) { asked << prompt; "y".as(String?) }
      rup_router("upgrade", "kitchen")[0].should eq(0)
      asked.should eq(["Upgrade it? [y/N] "])
      Burl::Migrate.stamped_version(path).should eq(RUP_NOW)
      rup_cleanup_backups(dir)
    end
  end

  it "refuses a name that is not attached" do
    rup_home do |_|
      code, _, err = rup_router("upgrade", "nowhere", "--yes")
      code.should eq(1)
      err.should contain("no notebook named nowhere is attached")
    end
  end

  it "shows each format and the router's own in list, with the command for an older one" do
    rup_home do |dir|
      rup_attached(dir, "kitchen", RUP_OLD)
      printed = rup_router("list")[1]
      printed.should contain("router: burl-backend v#{RUP_NOW}")
      printed.should match(/kitchen\s+not serving\s+v#{RUP_OLD}\s/)
      printed.should contain("format v#{RUP_OLD} is older than this router (v#{RUP_NOW}); run `burl-backend router upgrade kitchen`")
    end
  end
end

describe "the refusals name the upgrade (plan 1723 UPGRADE)" do
  it "names the command for an older notebook, and says to update burl for a newer one" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      rup_stamp(path, RUP_OLD)
      refusal = Burl::Migrate.no_migrate_refusal(path, "burl-backend router upgrade kitchen").not_nil!
      refusal.should contain("Run `burl-backend router upgrade kitchen` to upgrade it")
      refusal.should_not contain("burl-ui")
      rup_stamp(path, RUP_NOW + 1)
      Burl::Migrate.no_migrate_refusal(path, "unused").not_nil!.should contain("Update burl to serve it")
    end
  end

  it "upgrades a file that is not attached with burl-backend upgrade" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      rup_stamp(path, RUP_OLD)
      printed = IO::Memory.new
      err = IO::Memory.new
      Burl::CLI.run(["upgrade", path, "--yes"], printed, err).should eq(0)
      printed.to_s.should contain("#{path}: upgraded v#{RUP_OLD} -> v#{RUP_NOW}")
      Burl::Migrate.stamped_version(path).should eq(RUP_NOW)
      File.delete?("#{path}.v#{RUP_OLD}-backup")
    end
  end

  it "names burl-backend upgrade where a read verb meets an older notebook" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      rup_stamp(path, RUP_OLD)
      printed = IO::Memory.new
      err = IO::Memory.new
      Burl::CLI.run(["stats", path], printed, err).should eq(1)
      err.to_s.should contain("run `burl-backend upgrade #{path}` once")
    end
  end
end

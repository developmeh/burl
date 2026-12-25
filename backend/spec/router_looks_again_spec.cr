require "./spec_helper"
require "../src/burl/router"

# A router refused a notebook in an older format and never looked at it
# again, so after a window upgraded it every sync answered 404 and
# `router list` kept the old reason (note 3035, ROUTER-LOOKS-AGAIN).
# Helpers are prefixed `rla_`: the backend specs share one binary.

private RLA_NOW = Burl::Migrate::CURRENT_VERSION
private RLA_OLD = RLA_NOW - 1

private def rla_stamp(path : String, version : Int32) : Nil
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |raw|
    raw.exec "PRAGMA user_version = #{version}"
  end
end

# A service over real hosts, with one attached notebook stamped `version`
# before it starts.
# `held` is called before the service starts, so a lock it takes meets the
# first open.
private def with_refused(version : Int32, held : Proc(String, Nil)? = nil, &)
  dir = File.tempname("burl-router-looks")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "kitchen.burl")
    db = Burl::Database.create(path)
    begin
      Burl::Notes.new(db.db).create(nil, "Kitchen", body: "kitchen")
      db.save
    ensure
      db.close
    end
    settings = Burl::Router::Settings.new(File.join(dir, "config"))
    settings.attach(path, "kitchen")
    rla_stamp(path, version)
    held.try(&.call(path))
    hosts = Burl::Router::Hosts.new(
      host_key: Burl::Serve::HostKey.generate,
      identity: Burl::Identity::Store.new(File.join(dir, "identity")),
      stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")),
      log: nil)
    socket = File.join(dir, "r.sock")
    service = Burl::Router::Service.new(settings, hosts, socket, log: nil)
    service.start
    begin
      yield service, hosts, path, Burl::Router::Control::Client.new(socket, 5.seconds)
    ensure
      service.close
      hosts.close
    end
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def rla_row(service) : Burl::Router::Row
  service.rows.first
end

describe "a router and a notebook it refused" do
  it "serves it once it is upgraded, with nothing asked of the router" do
    with_refused(RLA_OLD) do |_service, hosts, path, _control|
      hosts.state("kitchen").should be_nil
      rla_stamp(path, RLA_NOW)
      80.times do
        break if hosts.state("kitchen")
        sleep 100.milliseconds
      end
      hosts.state("kitchen").should eq("serving")
    end
  end

  it "lists it as served, with no old reason, as soon as it is asked" do
    with_refused(RLA_OLD) do |service, _hosts, path, _control|
      rla_row(service).state.should eq("failed")
      rla_stamp(path, RLA_NOW)
      rla_row(service).state.should eq("serving")
      rla_row(service).detail.should be_nil
    end
  end

  it "gives the reason as it is now" do
    with_refused(RLA_OLD) do |service, _hosts, path, _control|
      rla_stamp(path, RLA_NOW + 1)
      rla_row(service).detail.to_s.should contain("v#{RLA_NOW + 1}, newer than")
    end
  end

  it "leaves a still older one unopened and unchanged" do
    with_refused(RLA_OLD) do |service, hosts, path, _control|
      bytes = File.read(path)
      rla_row(service).state.should eq("failed")
      hosts.state("kitchen").should be_nil
      File.read(path).should eq(bytes)
    end
  end

  it "serves it on `router upgrade` when a window got there first" do
    with_refused(RLA_OLD) do |_service, hosts, path, control|
      rla_stamp(path, RLA_NOW)
      control.call("upgrade", {"name" => "kitchen", "backup" => "false"})
      hosts.state("kitchen").should eq("serving")
    end
  end

  # A migration is one transaction with the format set inside it.
  it "does not open a file whose upgrade has not committed" do
    with_refused(RLA_OLD) do |service, hosts, path, _control|
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |raw|
        raw.using_connection do |conn|
          conn.exec "BEGIN IMMEDIATE"
          conn.exec "PRAGMA user_version = #{RLA_NOW}"
          rla_row(service).state.should eq("failed")
          hosts.state("kitchen").should be_nil
          conn.exec "ROLLBACK"
        end
      end
    end
  end

  it "stops looking at a notebook that is paused" do
    with_refused(RLA_OLD) do |_service, hosts, path, control|
      control.call("pause", {"name" => "kitchen"})
      rla_stamp(path, RLA_NOW)
      sleep Burl::Router::Service::LOOK_EVERY + 1.second
      hosts.state("kitchen").should be_nil
    end
  end

  # A window that has just upgraded a notebook is the one most likely to be
  # writing to it.
  it "keeps looking at a notebook that was locked, and serves it once let go" do
    with_short_busy_timeout do
      lock = nil.as(DB::Database?)
      begin
        hold = ->(path : String) do
          raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}?max_pool_size=1")
          raw.exec "PRAGMA journal_mode = WAL"
          raw.exec "BEGIN IMMEDIATE"
          lock = raw
          nil
        end
        with_refused(RLA_NOW, hold) do |service, hosts, _path, _control|
          rla_row(service).detail.to_s.should contain("try again")
          started = Time.instant
          rla_row(service).state.should eq("failed")
          (Time.instant - started).should be < 1.second
          lock.not_nil!.exec "ROLLBACK"
          rla_row(service).state.should eq("serving")
          hosts.state("kitchen").should eq("serving")
        end
      ensure
        lock.try(&.close)
      end
    end
  end
end

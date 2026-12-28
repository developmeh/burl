require "./spec_helper"
require "file_utils"

# A home that lists a file by name alone cannot send a tree by diff: the
# list of files beside it has nothing to build that entry from. The pull
# takes the whole file. A later send of the contents fills the entry.
# Helpers are prefixed `pn_`.

private def pn_served(home : Burl::Database, &)
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(home, gate, log: nil, host_key: Burl::Serve::HostKey.generate)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    with_scratch_path("") do |dir|
      Dir.mkdir(dir)
      url = host.base_url
      identity = Burl::Serve::Client.identify(url, gate.code, known: File.join(dir, "known_hosts"),
        keys: File.join(dir, "known_host_keys"))
      yield host, url, gate.code, identity, File.join(dir, "pulled.burl")
    end
  ensure
    host.close
  end
end

private def pn_note(db : Burl::Database) : Int64
  db.db.query_one("SELECT id FROM notes WHERE title = 'Log'", as: Int64)
end

# `k.bin` on Log, listed with no contents, as a copy without attachments
# leaves it.
private def pn_by_name!(db : Burl::Database) : Nil
  attachments = Burl::Attachments.new(db.db)
  attachments.list(pn_note(db)).each { |a| attachments.remove(a) }
  attachments.add_chunked(pn_note(db), "k.bin", "kept words".to_slice)
  db.db.exec "DELETE FROM file_chunks"
  db.merkle.rebuild!
  db.save
end

# A home with Log and `k.bin` on it, and a whole copy of that.
private def pn_pair(&)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "Log", body: "l1")
    Burl::Attachments.new(home.db).add(pn_note(home), "k.bin", "kept words".to_slice)
    home.save
    with_scratch_path do |desk_path|
      home.publish_snapshot_to(desk_path)
      desk = Burl::Database.open(desk_path)
      begin
        sleep 20.milliseconds
        yield home, desk
      ensure
        desk.close
      end
    end
  end
end

private def pn_absent(db : Burl::Database) : Int32
  Burl::Attachments.new(db.db).absent_handles.size
end

describe "a pull from a home that lists a file by name" do
  it "is not made by diff, and leaves no file" do
    pn_pair do |home, desk|
      pn_by_name!(home)
      pn_served(home) do |_, url, code, identity, pulled|
        roots = Burl::Serve::Client.roots(url, code, identity)
        Burl::Serve::Client.pull_by_diff(desk, url, code, identity, roots, pulled).should be_nil
        File.exists?(pulled).should be_false
      end
    end
  end

  # An older puller reads 404 as a home without the route and takes the
  # whole file.
  it "is answered as by a home without the route" do
    pn_pair do |home, _|
      pn_served(home) do |_, url, code, identity, _|
        none = [] of String
        Burl::Serve::Client.sync_tree(url, code, none, none, proved: identity).should_not be_nil
        pn_by_name!(home)
        Burl::Serve::Client.sync_tree(url, code, none, none, proved: identity).should be_nil
      end
    end
  end

  it "takes the whole file when an older home sends a tree it cannot build" do
    pn_pair do |home, desk|
      pn_by_name!(home)
      pn_served(home) do |host, url, code, identity, pulled|
        host.whole_for_unfilled = false
        roots = Burl::Serve::Client.roots(url, code, identity)
        Burl::Serve::Client.pull_by_diff(desk, url, code, identity, roots, pulled).should be_nil
        File.exists?(pulled).should be_false
      end
    end
  end

  it "leaves the puller its own contents when it merges the whole file" do
    pn_pair do |home, desk|
      pn_by_name!(home)
      with_scratch_path do |whole|
        home.publish_snapshot_to(whole)
        desk.import_from!(whole)
      end
      pn_absent(desk).should eq(0)
    end
  end
end

describe "contents arriving for an entry listed by name" do
  it "fill it from a file merge" do
    pn_pair do |home, desk|
      pn_by_name!(home)
      with_scratch_path do |sent|
        desk.publish_snapshot_to(sent)
        home.import_from!(sent)
      end
      pn_absent(home).should eq(0)
    end
  end

  {false, true}.each do |changed|
    it "fill it from a send by objects, #{changed ? "with" : "without"} a change" do
      pn_pair do |home, desk|
        pn_by_name!(home)
        if changed
          Burl::Notes.new(desk.db).append_body(pn_note(desk), "l2")
          desk.save
        end
        with_scratch_path(".spool") do |spool|
          Dir.mkdir_p(spool)
          up = Burl::SyncExchange.up(desk, [] of String)
          Burl::SyncExchange.lacking(home, up, spool).each do |digest|
            File.write(File.join(spool, digest), Burl::Attachments.local_bytes(desk.db, digest).not_nil!)
          end
          pin = Burl::SyncExchange.ingest_up!(home, up)
          begin
            Burl::Import.apply_objects!(home, up, "sender", spool: spool)
          ensure
            Burl::SyncExchange.release_up!(home, pin)
          end
          FileUtils.rm_rf(spool)
        end
        pn_absent(home).should eq(0)
      end
    end
  end
end

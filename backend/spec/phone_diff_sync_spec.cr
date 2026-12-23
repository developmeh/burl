require "./spec_helper"
require "../src/burl/phone_engine"

# The diff sync over HTTP (plan 247 slice B, design note 1930): a phone's
# sync goes through home's `/sync`, keeps its file, brings home's history of
# the note, and tells home what it holds; an older home without the route
# gets today's whole-fork pull. Helpers are prefixed `pds_`, since every
# backend spec shares one binary. Home is a real Serve host on loopback.

private def pds_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
  previous_process = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      Burl::Attribution.process = previous_process
    end
  end
end

private def pds_home(sync : Bool = true, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "one")
    notes.create(active.id, "Child", body: "two")
    notes.create(nil, "Outside", body: "Not on the phone.")
    home.save
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, host_key: Burl::Serve::HostKey.generate,
        receive_enabled: true, forks_enabled: true)
      host.sync_enabled = sync
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield home, host, gate, active
      ensure
        host.close
      end
    end
  end
end

private def pds_synced_roots(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM merkle_roots WHERE reason = 'synced'").as(Int64)
end

# How many of `db`'s note objects no named root reaches, walking each
# object's list as it hashes over it (`Merkle#edges_of`), so a delta's
# base is not counted as reached by the delta.
private def pds_unreached_notes(db : Burl::Database) : Int32
  store = db.merkle
  seen = Set(String).new
  todo = db.db.query_all("SELECT hash FROM merkle_roots", as: Bytes).map { |hash| Burl::Merkle.hex(hash) }
  while hash = todo.pop?
    next unless seen.add?(hash)
    todo.concat(store.edges_of(hash))
  end
  notes = db.db.query_all("SELECT hash FROM objects WHERE kind = 'note'", as: Bytes)
  notes.count { |hash| !seen.includes?(Burl::Merkle.hex(hash)) }
end

describe "Burl::PhoneEngine syncing through /sync (plan 247, slice B)" do
  # Predicted: after home edits, a sync pulls through /sync. The phone's
  # live note reads home's text, it holds every checkpoint home names for
  # the note, home records the phone holding them (confirmed, nothing
  # pending), and a later edit brings only the newer versions.
  it "keeps the file, brings home's history, and home records what the phone holds" do
    pds_env do |app|
      pds_home do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          Burl::Notes.new(home.db).set_body(active.id, "one\nchanged at home")
          home.save
          synced = engine.sync(host.base_url, gate.code, active.stable_id)
          synced.forked.should_not be_nil
          engine.db.db.query_one("SELECT body FROM notes WHERE stable_id = ?", active.stable_id, as: String).should eq("one\nchanged at home")

          versions = Burl::SyncExchange.versions(home, active.stable_id)
          # The fixture fired: home names checkpoints for the note.
          versions.size.should be >= 2
          versions.each { |v| engine.db.merkle.root_hash_named(v.name).should_not be_nil }
          pds_synced_roots(engine.db).should eq(versions.size)

          holder = home.db.query_one("SELECT peer FROM sync_peers WHERE scope = ?", active.stable_id, as: String)
          Burl::SyncExchange.recorded_roots(home, holder, active.stable_id).should eq(versions.map(&.name).to_set)
          home.db.scalar("SELECT count(*) FROM sync_peers WHERE scope LIKE 'pending:%'").as(Int64).should eq(0)

          Burl::Notes.new(home.db).set_body(active.id, "one\nchanged again")
          home.save
          engine.sync(host.base_url, gate.code, active.stable_id)
          newer = Burl::SyncExchange.versions(home, active.stable_id)
          newer.size.should be > versions.size
          pds_synced_roots(engine.db).should eq(newer.size)
          engine.db.db.query_one("SELECT body FROM notes WHERE stable_id = ?", active.stable_id, as: String).should eq("one\nchanged again")
          # The phone wrote nothing, so neither switch kept the tree it
          # replaced: that was home's fork, which home holds (note 1930).
          engine.db.db.scalar("SELECT count(*) FROM merkle_roots WHERE kind = 'history' AND reason LIKE 'revert to fork:%'").as(Int64).should eq(0)
        ensure
          engine.close
        end
      end
    end
  end

  # Predicted: a home that answers /sync with 404, as an older build does,
  # gets today's whole-fork pull, with the same result on the phone, and
  # neither side records a sync.
  it "falls back to the whole fork for a home without /sync" do
    pds_env do |app|
      pds_home(sync: false) do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          Burl::Notes.new(home.db).set_body(active.id, "one\nchanged at home")
          home.save
          synced = engine.sync(host.base_url, gate.code, active.stable_id)
          synced.forked.should_not be_nil
          engine.db.db.query_one("SELECT body FROM notes WHERE stable_id = ?", active.stable_id, as: String).should eq("one\nchanged at home")
          pds_synced_roots(engine.db).should eq(0)
          home.db.scalar("SELECT count(*) FROM sync_peers").as(Int64).should eq(0)
        ensure
          engine.close
        end
      end
    end
  end

  # Predicted: after a diff sync the phone's file holds home's history, so
  # sending the file itself would carry it home again. The lean copy a sync
  # sends is no bigger than a fresh fork of the same note, and smaller than
  # the whole file. Sizes print with PDS_SIZES=1, for the handover.
  it "sends home a lean copy, no bigger than a fresh fork, after a diff sync" do
    pds_env do |app|
      pds_home do |home, host, gate, active|
        notes = Burl::Notes.new(home.db)
        notes.set_body(active.id, (1..200).map { |i| "line #{i} of a long note" }.join('\n'))
        home.save
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          20.times do |i|
            notes.append_body(active.id, "home edit #{i}")
            home.save
          end
          engine.sync(host.base_url, gate.code, active.stable_id)
          # The fixture fired: the phone now holds home's history.
          pds_synced_roots(engine.db).should be >= 20
          with_scratch_path do |whole|
            with_scratch_path do |lean|
              with_scratch_path do |fork|
                engine.db.publish_snapshot_to(whole)
                Burl::PhoneEngine.lean_copy(engine.db, lean)
                Burl::Fork.write!(home, active.id, fork)
                sizes = {whole: File.size(whole), lean: File.size(lean), fork: File.size(fork)}
                STDERR.puts "pds sizes: #{sizes}" if ENV["PDS_SIZES"]?
                checked = Burl::Database.open(lean)
                begin
                  checked.db.scalar("SELECT count(*) FROM merkle_roots WHERE reason = 'synced'").as(Int64).should eq(0)
                  checked.db.scalar("SELECT count(*) FROM published_copies WHERE is_copy = 1").as(Int64).should eq(1)
                  # Slice C stores a version's list as a delta of an older
                  # one, and a delta's base is one of its edges, so a synced
                  # version kept as a base would ride the lean copy home.
                  # Every note object in it is one its own roots reach.
                  pds_unreached_notes(checked).should eq(0)
                ensure
                  checked.close
                end
                sizes[:lean].should be <= sizes[:fork] + 4 * 4096
                sizes[:lean].should be < sizes[:whole]
              end
            end
          end
        ensure
          engine.close
        end
      end
    end
  end
end

private def pds_body(db : Burl::Database, title : String) : String
  db.db.query_one("SELECT body FROM notes WHERE title = ?", title, as: String)
end

private def pds_write(db : Burl::Database, title : String, body : String) : Nil
  sleep 2.milliseconds
  Burl::Notes.new(db.db).set_body(db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64), body)
  db.save
end

# A phone that holds Active, and one tap on Sync there.
private def pds_phone(sync : Bool, &)
  pds_env do |app|
    pds_home(sync: sync) do |home, host, gate, active|
      path = File.join(app, "phone.burl")
      Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
      engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
      begin
        yield home, engine, -> { engine.sync(host.base_url, gate.code, active.stable_id) }
      ensure
        engine.close
      end
    end
  end
end

# The phone takes home's text whole and merges nothing itself, so these held
# before the fix too (plan 2622, OLDBASE).
describe Burl::PhoneEngine, "and lines that were synced and then deleted" do
  {true, false}.each do |sync|
    home_kind = sync ? "a home" : "an older home without /sync"

    # The phone changes lines, as an answer does, and never deletes one.
    it "keeps words changed back on the phone, with #{home_kind}" do
      pds_phone(sync) do |home, engine, tap|
        pds_write(engine.db, "Active", "one, changed")
        tap.call
        pds_body(home, "Active").should eq("one, changed")
        pds_write(engine.db, "Active", "one")
        2.times do
          tap.call
          {pds_body(home, "Active"), pds_body(engine.db, "Active")}.should eq({"one", "one"})
        end
      end
    end

    it "keeps a line deleted that was deleted at home, when the phone wrote elsewhere, with #{home_kind}" do
      pds_phone(sync) do |home, engine, tap|
        pds_write(home, "Active", "one\nnew")
        tap.call
        pds_body(engine.db, "Active").should eq("one\nnew")
        pds_write(home, "Active", "one")
        pds_write(engine.db, "Child", "two\nfrom the phone")
        2.times do
          tap.call
          {pds_body(home, "Active"), pds_body(engine.db, "Active")}.should eq({"one", "one"})
          pds_body(home, "Child").should eq("two\nfrom the phone")
        end
      end
    end

    # Home got lines mixed together, the phone fetched them, and home was put
    # right since. The phone never sends the mix back.
    it "takes home's repaired note over the mixed one it holds, with #{home_kind}" do
      pds_phone(sync) do |home, engine, tap|
        pds_write(home, "Active", "one\nold 1\nnew 1\nold 2\nnew 2")
        tap.call
        pds_body(engine.db, "Active").should contain("old 1\nnew 1")
        pds_write(home, "Active", "one\nnew 1\nnew 2")
        pds_write(engine.db, "Child", "two\nfrom the phone")
        tap.call
        {pds_body(home, "Active"), pds_body(engine.db, "Active")}.should eq({"one\nnew 1\nnew 2", "one\nnew 1\nnew 2"})
      end
    end
  end
end

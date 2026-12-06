require "./spec_helper"
require "./support/drain_canon"
require "../src/burl/phone_engine"

# Plan 2184 SYNC-ROOTS (ADR-0069, option A): the sync files reach roots
# only through `Merkle`'s methods, and name no object, edge or root table
# themselves. Their record rows (`sync_peers`, `sync_peer_roots`,
# `published_copies`, shortcuts, identity) are not part of this.
#
# Every round trip here was recorded before the move, while the sync
# files still wrote `merkle_roots` with their own SQL, and is held to
# that record (`fixtures/sync_by_verbs_baseline.txt`): each side's rows as
# `DrainCanon` digests, which label ids by the rows they sit in and blank
# clock times. A time a root keeps from its sender is a clock column the
# digests cannot see, so each step adds a row saying how many adopted
# roots kept their sender's time. Helpers are prefixed `sbv_`, since every
# backend spec shares one binary.

# The sync files as compiled, read at compile time.
SBV_SOURCES = {
  "sync_tree.cr"     => {{ read_file("#{__DIR__}/../src/burl/sync_tree.cr") }},
  "sync_up.cr"       => {{ read_file("#{__DIR__}/../src/burl/sync_up.cr") }},
  "sync_exchange.cr" => {{ read_file("#{__DIR__}/../src/burl/sync_exchange.cr") }},
  "phone_engine.cr"  => {{ read_file("#{__DIR__}/../src/burl/phone_engine.cr") }},
}

SBV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE|DELETE\s+FROM)\s+(objects|object_edges|edge_copies|merkle_roots)\b/

private SBV_BASELINE = "#{__DIR__}/fixtures/sync_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private SBV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

# A pinned device and an attributed writer, as a person's writes are.
private def sbv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  saved = Burl::Attribution.process
  ENV[Burl::DeviceId::ENV_VAR] = SBV_PINNED_DEVICE
  Burl::Attribution.process = Burl::Attribution::Writer.new("paul", "cli", "laptop")
  begin
    yield
  ensure
    Burl::Attribution.process = saved
    if previous
      ENV[Burl::DeviceId::ENV_VAR] = previous
    else
      ENV.delete(Burl::DeviceId::ENV_VAR)
    end
  end
end

# How many of `db`'s roots named `reason` keep the time `from` gives the
# root of that name, out of how many `from` names too.
private def sbv_times(db : Burl::Database, from : Burl::Database, reason : String = "synced") : String
  theirs = from.merkle.roots.to_h { |r| {r.name, r.created_at} }
  adopted = db.merkle.roots.select { |r| r.reason == reason && theirs.has_key?(r.name) }
  kept = adopted.count { |r| theirs[r.name] == r.created_at }
  "#{kept} of #{adopted.size}"
end

# `dbs`' rows and `extra` as digests, held to the record under `key`, or
# appended to the path in `SBV_RECORD`.
private def sbv_baseline(key : String, dbs : Hash(String, Burl::Database), extra : Hash(String, String) = {} of String => String) : Nil
  rows = [] of DrainCanon::Row
  dbs.each { |prefix, db| rows.concat(DrainCanon.rows(db, "#{prefix}.")) }
  extra.each { |table, text| rows << DrainCanon.row(table, text) }
  got = DrainCanon.digest(rows)
  if path = ENV["SBV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(SBV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def sbv_rows(db : Burl::Database) : Array(Burl::SyncExchange::RootRow)
  db.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
end

private def sbv_append(db : Burl::Database, title : String, line : String) : Nil
  sbv_tick
  id = db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64)
  Burl::Notes.new(db.db).append_body(id, line)
  db.save
end

# Each write that names a checkpoint waits for the next millisecond first.
# A pull carries every shared row whose `created_at` is at or after the
# newest shared one (`SyncTree.carried_rows`), and `created_at` counts
# milliseconds. So two checkpoints written in one millisecond carry one row
# more, and the recorded digests would hold only on a machine slow enough
# never to tie. The build box tied, and this laptop did not.
private def sbv_tick : Nil
  sleep 2.milliseconds
end

# A home saved several times, so it names several checkpoints, and a
# desk that is a plain snapshot of it.
private def sbv_desk(&)
  sbv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      work = notes.create(nil, "Work", body: "w1")
      sbv_tick
      notes.create(work.id, "Log", body: (1..30).map { |i| "line #{i}" }.join('\n'))
      sbv_tick
      notes.create(nil, "Other", body: "o1")
      sbv_tick
      home.save
      sbv_tick
      notes.set_body(work.id, "w1\nw2")
      sbv_tick
      home.save
      with_scratch_path do |desk_path|
        home.publish_snapshot_to(desk_path)
        desk = Burl::Database.open(desk_path)
        begin
          yield home, desk
        ensure
          desk.close
        end
      end
    end
  end
end

# Home and a phone pulled from it through a real Serve host on loopback,
# as phone_diff_sync_spec's `pds_home` and `pds_env` run them.
private def sbv_phone(&)
  sbv_pinned do
    saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
             Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
    with_scratch_path(".app") do |app|
      begin
        Burl::PhoneEngine.home!(app)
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
            host.sync_enabled = true
            host.bind("127.0.0.1", 0)
            spawn { host.listen }
            Fiber.yield
            begin
              path = File.join(app, "phone.burl")
              Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
              engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
              begin
                yield home, engine, host, gate, active
              ensure
                engine.close unless engine.closed?
              end
            ensure
              host.close
            end
          end
        end
      ensure
        saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      end
    end
  end
end

describe "sync reaching roots through Merkle's methods (plan 2184, SYNC-ROOTS)" do
  it "names no object, edge or root table in the sync files" do
    touches = {} of String => Array(String)
    SBV_SOURCES.each do |file, source|
      touches[file] = source.lines.select { |line| line =~ SBV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
    end
    touches.should eq(SBV_SOURCES.keys.to_h { |file| {file, [] of String} })
  end

  # The desk's pull by diff: the rebuilt file keeps only home's rows and
  # its own live row (`fill!`, `only_home_rows!`); the merge keeps the
  # history the pull named (`keep_pulled!`); the send by objects is pinned
  # while it drains and released after (`ingest_up!`, `release_up!`), and
  # carries the desk's own roots but not home's synced ones (`up`).
  it "round-trips a desk's pull, merge and send" do
    sbv_desk do |home, desk|
      sbv_append(home, "Log", "home edit")
      sbv_append(desk, "Log", "desk edit")
      with_scratch_path do |dest|
        plan = Burl::SyncExchange.plan_pull(desk, sbv_rows(home))
        tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
        Burl::SyncExchange.rebuild!(desk, tree, plan, dest) { |hash| raise "fetched #{hash}" }
        rebuilt = Burl::Database.open(dest)
        begin
          sbv_baseline("desk-pull", {"rebuilt" => rebuilt}, {"times" => sbv_times(rebuilt, home)})
        ensure
          rebuilt.close
        end
        desk.import_from!(dest)
        kept = Burl::SyncExchange.keep_pulled!(desk, dest)
        desk.save
        # The fixture fired: the merge kept home's history.
        kept.should be > 0
        sbv_baseline("desk-merge", {"desk" => desk}, {"times" => sbv_times(desk, home), "kept" => kept.to_s})
      end
      sbv_append(desk, "Other", "desk again")
      held = Burl::SyncExchange.plan_pull(desk, sbv_rows(home)).held
      up = Burl::SyncExchange.up(desk, held, false)
      pin = Burl::SyncExchange.ingest_up!(home, up)
      home.merkle.root_named(pin).try(&.kind).should eq("pin")
      begin
        Burl::Import.apply_objects!(home, up, "sender")
      ensure
        Burl::SyncExchange.release_up!(home, pin)
      end
      home.save
      home.merkle.root_named(pin).should be_nil
      sent = up.roots.map { |r| "#{r.name}|#{r.kind}" }.sort!.join("\n")
      sbv_baseline("desk-send", {"home" => home}, {"sent" => sent})
    end
  end

  # The phone's sync by diff: home's history of the note arrives under
  # wrappers (`apply!`), the new live tree replaces the old fork pin
  # (`switch!`), and the lean copy it would send leaves the synced history
  # out (`lean_copy`).
  it "round-trips a phone's syncs and its lean copy" do
    sbv_phone do |home, engine, host, gate, active|
      Burl::Notes.new(home.db).set_body(active.id, "one\nchanged at home")
      home.save
      engine.sync(host.base_url, gate.code, active.stable_id)
      Burl::Notes.new(home.db).set_body(active.id, "one\nchanged again")
      home.save
      engine.sync(host.base_url, gate.code, active.stable_id)
      # The fixture fired: the phone holds home's history as synced roots.
      engine.db.merkle.roots.count { |r| r.reason == "synced" }.should be >= 2
      sbv_baseline("phone-sync", {"home" => home, "phone" => engine.db}, {"times" => sbv_times(engine.db, home)})
      with_scratch_path do |lean_path|
        Burl::PhoneEngine.lean_copy(engine.db, lean_path)
        lean = Burl::Database.open(lean_path)
        begin
          sbv_baseline("phone-lean", {"lean" => lean})
        ensure
          lean.close
        end
      end
    end
  end
end

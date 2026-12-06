require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 RECORDS-6 (ADR-0069, records decided R1): what this file has
# recorded each sync peer holding, `sync_peers` and `sync_peer_roots`, is
# reached through `SyncPeers`, never by table name from the code that uses
# it.
#
# `migrate.cr` keeps its SQL, as the interface's implementation does.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/peers_by_verbs_baseline.txt`): rows as `DrainCanon`
# digests, and the answers the readers give. Helpers are prefixed `pev_`,
# since every backend spec shares one binary.

# The files that named either table on the base, as compiled.
PEV_SOURCES = {
  "sync_exchange.cr" => {{ read_file("#{__DIR__}/../src/burl/sync_exchange.cr") }},
  "sync_tree.cr"     => {{ read_file("#{__DIR__}/../src/burl/sync_tree.cr") }},
}

PEV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?sync_peer(?:s|_roots)\b|"sync_peer(?:s|_roots)"/

private PEV_BASELINE = "#{__DIR__}/fixtures/peers_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private PEV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private PEV_PEER = "SHA256:phone"

private def pev_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = PEV_PINNED_DEVICE
  begin
    yield
  ensure
    if previous
      ENV[Burl::DeviceId::ENV_VAR] = previous
    else
      ENV.delete(Burl::DeviceId::ENV_VAR)
    end
  end
end

# Each write that names a checkpoint waits for the next millisecond, as
# sync_by_verbs_spec's `sbv_tick` says why.
private def pev_tick : Nil
  sleep 2.milliseconds
end

private def pev_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def pev_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  all = DrainCanon.rows(db, "#{prefix}.") + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["PEV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(PEV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def pev_home(&)
  pev_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      work = notes.create(nil, "Work", body: "w1")
      pev_tick
      notes.create(work.id, "Log", body: "l1\nl2")
      pev_tick
      home.save
      pev_tick
      notes.set_body(work.id, "w1\nw2")
      pev_tick
      home.save
      pev_tick
      yield home
    end
  end
end

describe "sync peers' records reached through SyncPeers (plan 2184, RECORDS-6)" do
  it "names neither peer table in the sync files" do
    touches = {} of String => Array(String)
    PEV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ PEV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  # A send waits as pending until the peer confirms it; a newer send to the
  # same scope replaces the one waiting; a confirm of a send no longer
  # waiting is refused; the confirmed roots join the peer's record.
  it "round-trips a send's pending record, its replacement and its confirm" do
    pev_home do |home|
      scope = pev_note(home, "Work").stable_id
      names = home.merkle.roots.select { |r| r.kind == "checkpoint" }.map(&.name).sort!
      answers = [] of {String, String}
      Burl::SyncExchange.pending!(home, PEV_PEER, scope, "sync-1", names[0, 1])
      Burl::SyncExchange.pending!(home, PEV_PEER, scope, "sync-2", names)
      answers << {"confirm-replaced", Burl::SyncExchange.confirm!(home, PEV_PEER, scope, "sync-1").to_s}
      answers << {"confirm", Burl::SyncExchange.confirm!(home, PEV_PEER, scope, "sync-2").to_s}
      answers << {"confirm-again", Burl::SyncExchange.confirm!(home, PEV_PEER, scope, "sync-2").to_s}
      answers << {"recorded", Burl::SyncExchange.recorded_roots(home, PEV_PEER, scope).to_a.sort!.inspect}
      Burl::SyncExchange.record!(home, PEV_PEER, scope, "sync-3", names[0, 1])
      answers << {"recorded-after", Burl::SyncExchange.recorded_roots(home, PEV_PEER, scope).to_a.sort!.inspect}
      pev_baseline("send", home, "home", answers)
    end
  end

  # A desk's pull by diff writes the rebuilt file's record of home; the
  # merge after it keeps home's history and records what the file names.
  it "round-trips a desk's pull and the merge that keeps it" do
    pev_home do |home|
      with_scratch_path do |desk_path|
        home.publish_snapshot_to(desk_path)
        desk = Burl::Database.open(desk_path)
        begin
          Burl::Notes.new(home.db).set_body(pev_note(home, "Log").id, "l1\nl2\nl3")
          pev_tick
          home.save
          pev_tick
          Burl::Notes.new(desk.db).set_body(pev_note(desk, "Work").id, "w1\nw2\nfrom the desk")
          pev_tick
          desk.save
          pev_tick
          with_scratch_path do |dest|
            rows = home.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
            plan = Burl::SyncExchange.plan_pull(desk, rows)
            tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
            Burl::SyncExchange.rebuild!(desk, tree, plan, dest) { |hash| raise "fetched #{hash}" }
            rebuilt = Burl::Database.open(dest)
            begin
              pev_baseline("pull", rebuilt, "rebuilt")
            ensure
              rebuilt.close
            end
            desk.import_from!(dest)
            pev_tick
            kept = Burl::SyncExchange.keep_pulled!(desk, dest)
            pev_tick
            desk.save
            again = Burl::SyncExchange.keep_pulled!(desk, home.path)
            pev_baseline("merge", desk, "desk", [{"kept", kept.to_s}, {"not-a-pull", again.to_s}])
          end
        ensure
          desk.close
        end
      end
    end
  end
end

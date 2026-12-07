require "./spec_helper"
require "./support/drain_canon"
require "../src/burl/phone_engine"
require "../src/burl/phone_views"

# Plan 2184 RECORDS-9d (ADR-0069, records decided R1): the sync, the
# phone, the server, burl-mcp, `Database` and the CLI reach the notes
# layer through `Notes`, `Blocks` and `Guidance`, never by table name. The
# last part of the notes-layer kind; RECORDS-9a to 9c moved the fork, the
# drain and a checkout.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/notes_sync_by_verbs_baseline.txt`): rows as
# `DrainCanon` digests, and the answers the readers give. The full-text
# index is left out, as derived. Helpers are prefixed `nsv_`, since every
# backend spec shares one binary.

# The files this part moves, as compiled.
NSV_SOURCES = {
  "cli.cr"                 => {{ read_file("#{__DIR__}/../src/burl/cli.cr") }},
  "database.cr"            => {{ read_file("#{__DIR__}/../src/burl/database.cr") }},
  "mcp/tools.cr"           => {{ read_file("#{__DIR__}/../src/burl/mcp/tools.cr") }},
  "mcp/tools/databases.cr" => {{ read_file("#{__DIR__}/../src/burl/mcp/tools/databases.cr") }},
  "phone_engine.cr"        => {{ read_file("#{__DIR__}/../src/burl/phone_engine.cr") }},
  "phone_views.cr"         => {{ read_file("#{__DIR__}/../src/burl/phone_views.cr") }},
  "serve/host_phone.cr"    => {{ read_file("#{__DIR__}/../src/burl/serve/host_phone.cr") }},
  "sync_exchange.cr"       => {{ read_file("#{__DIR__}/../src/burl/sync_exchange.cr") }},
  "sync_tree.cr"           => {{ read_file("#{__DIR__}/../src/burl/sync_tree.cr") }},
  "sync_up.cr"             => {{ read_file("#{__DIR__}/../src/burl/sync_up.cr") }},
}

NSV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?(?:notes|blocks|blocks_deferred|links|guidance_blocks)\b/

private NSV_BASELINE = "#{__DIR__}/fixtures/notes_sync_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private NSV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def nsv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = NSV_PINNED_DEVICE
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
private def nsv_tick : Nil
  sleep 2.milliseconds
end

private def nsv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def nsv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  rows = DrainCanon.rows(db, "#{prefix}.").reject(&.table.starts_with?("#{prefix}.notes_fts"))
  all = rows + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["NSV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(NSV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

# Home: "Work" with a child "Log" (lines and guidance), and "Other".
private def nsv_home(&)
  nsv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      work = notes.create(nil, "Work", body: "w1")
      nsv_tick
      log = notes.create(work.id, "Log", body: "l1\nl2\nl3")
      nsv_tick
      notes.create(nil, "Other", body: "o1")
      nsv_tick
      guidance = Burl::Guidance.new(home.db)
      guidance.set(log.id, ["log's rule"])
      guidance.accept!(log.id)
      nsv_tick
      home.save
      nsv_tick
      yield home
    end
  end
end

describe "the sync, the phone and the rest reach the notes layer through their owners (plan 2184, RECORDS-9d)" do
  it "names no notes-layer table in the sync, phone, server, mcp, database and cli files" do
    touches = {} of String => Array(String)
    NSV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ NSV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  # A phone forked from "Log", switched onto a fresh fork after home
  # edits it: the phone takes home's times and view for each note, and
  # its index page and holdings read its notes.
  it "round-trips a phone's switch and what the phone reads of its notes" do
    nsv_home do |home|
      log = nsv_note(home, "Log")
      with_scratch_path do |phone_path|
        Burl::Fork.write!(home, log.id, phone_path)
        nsv_tick
        phone = Burl::Database.open(phone_path)
        begin
          Burl::Notes.new(home.db).set_body(log.id, "l1\nl2, changed\nl3")
          nsv_tick
          home.save
          nsv_tick
          with_scratch_path do |fresh_path|
            result = Burl::Fork.write!(home, log.id, fresh_path)
            nsv_tick
            fresh = Burl::Database.open(fresh_path)
            begin
              payload = Burl::SyncExchange.down(home, "SHA256:phone", log.stable_id,
                held_roots: [phone.merkle.root_hash], fork: fresh, copy_id: result.copy_id)
              Burl::SyncExchange.apply!(phone, payload)
              Burl::SyncExchange.switch!(phone, payload.live.not_nil!) { |hash| raise "asked for #{hash}" }
            ensure
              fresh.close
            end
          end
          title = Burl::PhoneEngine.new(phone).notebook_title.inspect
          phone.save
          holds = {Burl::PhoneEngine.holds_at(phone_path, log.stable_id), Burl::PhoneEngine.holds_at(phone_path, "0" * 32)}.inspect
          # The canon writes every clock as `<time>`, so which time landed
          # where is answered here: each of the phone's notes carries
          # home's times and view.
          times_sql = "SELECT stable_id, created_at, updated_at, view FROM notes ORDER BY stable_id"
          home_times = home.db.query_all(times_sql, as: {String, String, String, String?}).to_h { |r| {r[0], r} }
          phone_times = phone.db.query_all(times_sql, as: {String, String, String, String?})
          times = {phone_times.size, phone_times.all? { |r| home_times[r[0]]? == r }}.inspect
          nsv_baseline("switch", phone, "phone", [{"title", title}, {"holds", holds}, {"times", times}])
        ensure
          phone.close
        end
      end
    end
  end

  # A desk's send: each sent note's line and guidance ordinals, and the
  # notes it lists.
  it "round-trips what a send reads of the notes" do
    nsv_home do |home|
      up = Burl::SyncExchange.up(home, [] of String, false)
      answers = [{"ordinals", up.ordinals.inspect}, {"notes", up.notes.map(&.stable_id).inspect}]
      nsv_baseline("send", home, "home", answers)
    end
  end

  # A desk's pull by diff with a shortcut on a note: the rebuilt file
  # places home's shortcut on its note.
  it "round-trips a desk's pull placing a shortcut" do
    nsv_home do |home|
      Burl::Attachments.new(home.db).add_shortcut(nsv_note(home, "Log").id, "/Users/paul/huge.mov")
      nsv_tick
      home.save
      nsv_tick
      with_scratch_path do |desk_path|
        home.publish_snapshot_to(desk_path)
        nsv_tick
        desk = Burl::Database.open(desk_path)
        begin
          Burl::Notes.new(home.db).set_body(nsv_note(home, "Other").id, "o1, later")
          nsv_tick
          home.save
          nsv_tick
          with_scratch_path do |dest|
            rows = home.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
            plan = Burl::SyncExchange.plan_pull(desk, rows)
            tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
            Burl::SyncExchange.rebuild!(desk, tree, plan, dest) { |hash| raise "fetched #{hash}" }
            rebuilt = Burl::Database.open(dest)
            begin
              nsv_baseline("pull", rebuilt, "rebuilt")
            ensure
              rebuilt.close
            end
          end
        ensure
          desk.close
        end
      end
    end
  end
end

require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 RECORDS-7b (ADR-0069, records decided R1): the record of each
# copy, `published_copies`, is reached through `Copies` by the drains, a
# checkout and a sync too, never by table name. RECORDS-7a moved where
# copies are made (`copies_by_verbs_spec.cr`).
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/copies_drain_by_verbs_baseline.txt`): rows as
# `DrainCanon` digests, and the answers the readers give. Helpers are
# prefixed `cdv_`, since every backend spec shares one binary.

# The files this half moves, as compiled.
CDV_SOURCES = {
  "checkout.cr"       => {{ read_file("#{__DIR__}/../src/burl/checkout.cr") }},
  "import.cr"         => {{ read_file("#{__DIR__}/../src/burl/import.cr") }},
  "import_file.cr"    => {{ read_file("#{__DIR__}/../src/burl/import_file.cr") }},
  "import_objects.cr" => {{ read_file("#{__DIR__}/../src/burl/import_objects.cr") }},
  "sync_exchange.cr"  => {{ read_file("#{__DIR__}/../src/burl/sync_exchange.cr") }},
  "sync_tree.cr"      => {{ read_file("#{__DIR__}/../src/burl/sync_tree.cr") }},
}

CDV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?published_copies\b/

private CDV_BASELINE = "#{__DIR__}/fixtures/copies_drain_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private CDV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def cdv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = CDV_PINNED_DEVICE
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
private def cdv_tick : Nil
  sleep 2.milliseconds
end

private def cdv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def cdv_line(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(cdv_note(db, title).id)[index].stable_id
end

private def cdv_open(path : String, & : Burl::Database ->) : Nil
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

private def cdv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  all = DrainCanon.rows(db, "#{prefix}.") + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["CDV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(CDV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def cdv_home(&)
  cdv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      cdv_tick
      notes.create(nil, "Beta", body: "untouched")
      cdv_tick
      home.save
      cdv_tick
      yield home
    end
  end
end

describe "the record of each copy reached through Copies by drains, checkouts and syncs (plan 2184, RECORDS-7b)" do
  it "names published_copies nowhere in the files this half moves" do
    touches = {} of String => Array(String)
    CDV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ CDV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  # A published copy drained twice: each drain finds the lineage the copy
  # claims, takes its base from home's record, and stamps both sides
  # consumed. Reverting the second rewinds home's record to the first's
  # tree; reverting the first clears it.
  it "round-trips a copy's two drains and their reverts" do
    cdv_home do |home|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        cdv_tick
        ids = (0..1).map do |round|
          cdv_open(copy_path) { |copy| Burl::Blocks.new(copy.db).set_text(cdv_line(copy, "Alpha", round), "copy, round #{round}") }
          cdv_tick
          Burl::Blocks.new(home.db).set_text(cdv_line(home, "Beta", 0), "home, round #{round}")
          cdv_tick
          home.save
          cdv_tick
          id = home.import_from!(copy_path).import_id.not_nil!
          cdv_tick
          id
        end
        cdv_baseline("drained", home, "home")
        copy = Burl::Database.open(copy_path)
        begin
          cdv_baseline("drained-copy", copy, "copy")
        ensure
          copy.close
        end
        ids.reverse.each_with_index do |id, i|
          home.revert_to!(home.merkle.roots("history").find! { |r| r.reason == "import #{id}" }.name)
          cdv_tick
          cdv_baseline("revert#{i}", home, "home")
        end
      end
    end
  end

  # A desk that is a snapshot of a copy: its pull by diff carries the
  # copy's own record of being one.
  it "round-trips a desk's pull of a copy's record" do
    cdv_pinned do
      with_test_db do |origin|
        Burl::Notes.new(origin.db).create(nil, "Alpha", body: "one")
        cdv_tick
        origin.save
        cdv_tick
        with_scratch_path do |home_path|
          origin.publish_copy_to(home_path)
          cdv_tick
          home = Burl::Database.open(home_path)
          begin
            with_scratch_path do |desk_path|
              home.publish_snapshot_to(desk_path)
              cdv_tick
              desk = Burl::Database.open(desk_path)
              begin
                Burl::Blocks.new(home.db).set_text(cdv_line(home, "Alpha", 0), "one, at home")
                cdv_tick
                home.save
                cdv_tick
                with_scratch_path do |dest|
                  rows = home.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
                  plan = Burl::SyncExchange.plan_pull(desk, rows)
                  tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
                  Burl::SyncExchange.rebuild!(desk, tree, plan, dest) { |hash| raise "fetched #{hash}" }
                  rebuilt = Burl::Database.open(dest)
                  begin
                    cdv_baseline("desk-pull", rebuilt, "rebuilt")
                  ensure
                    rebuilt.close
                  end
                end
              ensure
                desk.close
              end
            end
          ensure
            home.close
          end
        end
      end
    end
  end

  # A phone switched onto a fresh fork: its record of being a copy is the
  # new fork's alone.
  it "round-trips a phone's switch onto a fresh fork" do
    cdv_home do |home|
      alpha = cdv_note(home, "Alpha")
      with_scratch_path do |phone_path|
        Burl::Fork.write!(home, alpha.id, phone_path)
        cdv_tick
        phone = Burl::Database.open(phone_path)
        begin
          Burl::Blocks.new(home.db).set_text(cdv_line(home, "Alpha", 0), "one, later")
          cdv_tick
          home.save
          cdv_tick
          with_scratch_path do |fresh_path|
            result = Burl::Fork.write!(home, alpha.id, fresh_path)
            cdv_tick
            fresh = Burl::Database.open(fresh_path)
            begin
              payload = Burl::SyncExchange.down(home, "SHA256:phone", alpha.stable_id,
                held_roots: [phone.merkle.root_hash], fork: fresh, copy_id: result.copy_id)
              Burl::SyncExchange.apply!(phone, payload)
              Burl::SyncExchange.switch!(phone, payload.live.not_nil!) { |hash| raise "no bytes asked for, got #{hash}" }
            ensure
              fresh.close
            end
          end
          cdv_baseline("switch", phone, "phone", [{"own", phone.fork_copy_id.inspect}])
        ensure
          phone.close
        end
      end
    end
  end
end

require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 RECORDS-9b (ADR-0069, records decided R1): the drain reaches
# the notes layer (`notes`, `blocks`, `blocks_deferred`, `guidance_blocks`)
# through `Notes`, `Blocks` and `Guidance`, never by table name: the
# copy's notes read before anything drains, the report, and the pass's
# writes. RECORDS-9a moved the fork.
#
# Two baselines, as the coordinator ruled: a file drain and a drain by
# objects. Each was recorded before the move, and is held to that record
# (`fixtures/notes_drain_by_verbs_baseline.txt`): rows as `DrainCanon`
# digests, and the answers the readers give. The full-text index is left
# out, as notes_fork_by_verbs_spec says why. Helpers are prefixed `ndv_`,
# since every backend spec shares one binary.

# The file this part moves, as compiled.
NDV_SOURCES = {
  "import.cr" => {{ read_file("#{__DIR__}/../src/burl/import.cr") }},
}

NDV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?(?:notes|blocks|blocks_deferred|links|guidance_blocks)\b/

private NDV_BASELINE = "#{__DIR__}/fixtures/notes_drain_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private NDV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def ndv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = NDV_PINNED_DEVICE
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
private def ndv_tick : Nil
  sleep 2.milliseconds
end

private def ndv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def ndv_open(path : String, & : Burl::Database ->) : Nil
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

private def ndv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  rows = DrainCanon.rows(db, "#{prefix}.").reject(&.table.starts_with?("#{prefix}.notes_fts"))
  all = rows + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["NDV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(NDV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

# Home: Alpha with guidance and a child, Beta, Gamma, Delta, and Epsilon
# with a child of its own.
private def ndv_home(&)
  ndv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "a1\na2\na3")
      ndv_tick
      notes.create(alpha.id, "Alpha child", body: "c1")
      ndv_tick
      notes.create(nil, "Beta", body: "b1")
      ndv_tick
      notes.create(nil, "Gamma", body: "g1")
      ndv_tick
      notes.create(nil, "Delta", body: "d1")
      ndv_tick
      epsilon = notes.create(nil, "Epsilon", body: "e1")
      ndv_tick
      notes.create(epsilon.id, "Epsilon child", body: "ec1")
      ndv_tick
      guidance = Burl::Guidance.new(home.db)
      guidance.set(alpha.id, ["alpha's rule"])
      guidance.accept!(alpha.id)
      ndv_tick
      home.save
      ndv_tick
      yield home
    end
  end
end

# What one side changes before a drain: a new note, a body edit, a
# rename, a move, an archive, a delete with a child left behind, a new
# guidance line, and an icon.
private def ndv_change(db : Burl::Database) : Nil
  notes = Burl::Notes.new(db.db)
  alpha = ndv_note(db, "Alpha")
  notes.create(alpha.id, "New under Alpha", body: "n1\nn2")
  ndv_tick
  notes.set_body(alpha.id, "a1\na2, changed\na3\na4")
  ndv_tick
  notes.rename(ndv_note(db, "Beta").id, "Beta renamed")
  ndv_tick
  notes.move(ndv_note(db, "Gamma").id, alpha.id, "zz")
  ndv_tick
  notes.set_archived(ndv_note(db, "Delta").id, true)
  ndv_tick
  notes.delete(ndv_note(db, "Epsilon").id)
  ndv_tick
  Burl::Guidance.new(db.db).set(alpha.id, ["alpha's rule", "and one more"])
  ndv_tick
  notes.set_icon(ndv_note(db, "Alpha child").id, "star")
  ndv_tick
end

private def ndv_titles(db : Burl::Database) : String
  Burl::Notes.new(db.db).all.map { |n| "#{n.title}|#{n.archived?}|#{n.icon}" }.sort.inspect
end

describe "the drain reaches the notes layer through Notes, Blocks and Guidance (plan 2184, RECORDS-9b)" do
  it "names no notes-layer table in import.cr" do
    touches = {} of String => Array(String)
    NDV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ NDV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  # A copy changes every kind of note field and line; home edits Beta's
  # line too. The dry run reports it, and the drain brings it home.
  it "round-trips a file drain, its report and its apply" do
    ndv_home do |home|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        ndv_tick
        ndv_open(copy_path) { |copy| ndv_change(copy) }
        ndv_tick
        Burl::Notes.new(home.db).set_body(ndv_note(home, "Beta").id, "b1, at home")
        ndv_tick
        home.save
        ndv_tick
        report = Burl::Import.report(home, copy_path, NDV_PINNED_DEVICE)
        summary = {report.nothing_to_do, report.notes.map(&.to_s).sort, report.blocks.size, report.conflict_count}.inspect
        home.import_from!(copy_path)
        ndv_baseline("file-drain", home, "home", [{"report", summary}, {"titles", ndv_titles(home)}])
      end
    end
  end

  # The same changes made on a desk and sent by objects.
  it "round-trips a drain by objects" do
    ndv_home do |home|
      with_scratch_path do |desk_path|
        home.publish_snapshot_to(desk_path)
        ndv_tick
        desk = Burl::Database.open(desk_path)
        begin
          ndv_change(desk)
          desk.save
          ndv_tick
          rows = home.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
          held = Burl::SyncExchange.plan_pull(desk, rows).held
          up = Burl::SyncExchange.up(desk, held, false)
          pin = Burl::SyncExchange.ingest_up!(home, up)
          begin
            Burl::Import.apply_objects!(home, up, "desk")
          ensure
            Burl::SyncExchange.release_up!(home, pin)
          end
          home.save
          ndv_baseline("objects-drain", home, "home", [{"titles", ndv_titles(home)}])
        ensure
          desk.close
        end
      end
    end
  end
end

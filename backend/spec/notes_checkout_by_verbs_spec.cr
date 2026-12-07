require "./spec_helper"
require "./support/drain_canon"
require "../src/burl/cli"

# Plan 2184 RECORDS-9c (ADR-0069, records decided R1): a checkout and the
# drain's helpers (the conflict cards, the drain audit, the guidance repair)
# reach the notes layer through `Notes`, `Blocks` and `Guidance`, never by
# table name. RECORDS-9a and 9b moved the fork and the drain.
#
# One statement stays: `Conflicts.pending`'s read, which joins the conflict
# queue to the notes and lines each row names in one statement. The queue
# is `Conflicts`' own table, and the guard holds the join, as it holds
# `Attribution.line_author`'s for the identity kind.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/notes_checkout_by_verbs_baseline.txt`): rows as
# `DrainCanon` digests, and the answers the readers give. The full-text
# index is left out, as derived. Helpers are prefixed `ncv_`, since every
# backend spec shares one binary.

# The files this part moves, as compiled.
NCV_SOURCES = {
  "checkout.cr"              => {{ read_file("#{__DIR__}/../src/burl/checkout.cr") }},
  "conflicts.cr"             => {{ read_file("#{__DIR__}/../src/burl/conflicts.cr") }},
  "conflicts_cell_column.cr" => {{ read_file("#{__DIR__}/../src/burl/conflicts_cell_column.cr") }},
  "conflicts_held_cell.cr"   => {{ read_file("#{__DIR__}/../src/burl/conflicts_held_cell.cr") }},
  "conflicts_lane.cr"        => {{ read_file("#{__DIR__}/../src/burl/conflicts_lane.cr") }},
  "drain_audit.cr"           => {{ read_file("#{__DIR__}/../src/burl/drain_audit.cr") }},
  "guidance_repair.cr"       => {{ read_file("#{__DIR__}/../src/burl/guidance_repair.cr") }},
}

NCV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?(?:notes|blocks|blocks_deferred|links|guidance_blocks)\b/

# The conflict queue's join, held in `Conflicts`.
NCV_HELD = {"conflicts.cr" => [
  "LEFT JOIN notes n ON n.stable_id = c.note_stable_id",
  "LEFT JOIN blocks b ON b.stable_id = c.block_stable_id AND c.block_set = 'body'",
  "LEFT JOIN guidance_blocks g ON g.stable_id = c.block_stable_id AND c.block_set = 'guidance'",
]}

private NCV_BASELINE = "#{__DIR__}/fixtures/notes_checkout_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private NCV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def ncv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = NCV_PINNED_DEVICE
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
private def ncv_tick : Nil
  sleep 2.milliseconds
end

private def ncv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def ncv_open(path : String, & : Burl::Database ->) : Nil
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

private def ncv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  rows = DrainCanon.rows(db, "#{prefix}.").reject(&.table.starts_with?("#{prefix}.notes_fts"))
  # A drained line's author is "copy " and 8 digits of the copy's id,
  # which the canon cannot label, so the 8 digits are written out of it.
  rows = rows.map do |r|
    r.table.ends_with?(".attribution_writes") ? DrainCanon::Row.new(r.table, r.parts.map(&.gsub(/\bcopy [0-9a-f]{8}\b/, "copy <short id>")), r.ids) : r
  end
  all = rows + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["NCV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(NCV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

describe "a checkout and the drain's helpers reach the notes layer through their owners (plan 2184, RECORDS-9c)" do
  it "names the notes layer only in the conflict queue's join" do
    touches = {} of String => Array(String)
    NCV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ NCV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq(NCV_HELD)
  end

  # A revert across a new note, a delete, a move, a rename, a body edit
  # and a guidance edit rebuilds every note, line and guidance line the
  # target holds.
  it "round-trips a revert of every kind of note change" do
    ncv_pinned do
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        alpha = notes.create(nil, "Alpha", body: "a1\na2")
        ncv_tick
        beta = notes.create(nil, "Beta", body: "b1")
        ncv_tick
        gone = notes.create(nil, "Gone", body: "g1")
        ncv_tick
        Burl::Guidance.new(home.db).set(alpha.id, ["alpha's rule"])
        ncv_tick
        home.save
        ncv_tick
        notes.delete(gone.id)
        ncv_tick
        retained = home.merkle.roots("history").find! { |r| r.reason == "delete #{gone.stable_id}" }
        notes.create(nil, "Added later", body: "l1")
        ncv_tick
        notes.set_body(alpha.id, "a1\na2, changed\na3")
        ncv_tick
        notes.rename(beta.id, "Beta renamed")
        ncv_tick
        notes.move(beta.id, alpha.id, "zz")
        ncv_tick
        Burl::Guidance.new(home.db).set(alpha.id, ["alpha's rule", "a later rule"])
        ncv_tick
        home.save
        ncv_tick
        home.revert_to!(retained.name)
        titles = Burl::Notes.new(home.db).all.map(&.title).sort.inspect
        ncv_baseline("revert", home, "home", [{"titles", titles}])
      end
    end
  end

  # Both sides change one cell of a table row; the drain queues the cell,
  # the conflict list shows it with the row's live text, and answering
  # theirs writes theirs' cell into the live row. The audit and the
  # guidance repair read the drained file.
  it "round-trips a table cell conflict, the audit and the repair scan" do
    ncv_pinned do
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        table = notes.create(nil, "Table", body: "| h1 | h2 |\n|---|---|\n| a | b |")
        ncv_tick
        Burl::Guidance.new(home.db).set(table.id, ["a table rule"])
        ncv_tick
        home.save
        ncv_tick
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          ncv_tick
          ncv_open(copy_path) do |copy|
            Burl::Blocks.new(copy.db).set_text(Burl::Blocks.new(copy.db).of(ncv_note(copy, "Table").id)[2].stable_id, "| copy | b |")
          end
          ncv_tick
          Burl::Blocks.new(home.db).set_text(Burl::Blocks.new(home.db).of(table.id)[2].stable_id, "| home | b |")
          ncv_tick
          home.save
          ncv_tick
          home.import_from!(copy_path)
          ncv_tick
          pending = Burl::Conflicts.pending(home)
          listed = pending.map { |p| {p.cell, p.mine_text, p.theirs_text} }.inspect
          pending.each { |p| Burl::Conflicts.resolve!(home, p.id, Burl::Conflicts::Resolution::Theirs) }
          ncv_tick
          audit = Burl::DrainAudit.run(home).map { |f| {f.state.to_s, f.lost.size, f.missing.size} }.inspect
          scan = Burl::GuidanceRepair.scan(home)
          answers = [{"listed", listed}, {"body", ncv_note(home, "Table").body}, {"audit", audit},
                     {"scan", {scan.carriers, scan.doubled.size, scan.ambiguous.size}.inspect}]
          ncv_baseline("cell", home, "home", answers)
        end
      end
    end
  end
end

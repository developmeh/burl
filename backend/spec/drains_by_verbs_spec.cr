require "./spec_helper"
require "./support/drain_canon"
require "../src/burl/cli"

# Plan 2184 RECORDS-2 (ADR-0069, records decided R1): the record of each
# drain, the `imports` table, is reached through `Drains`'s methods, never
# by table name from the code that uses it.
#
# `migrate.cr` keeps its SQL, as the interface's implementation does.
# `Attribution.line_author`'s join, which read a line's author with its
# drain and its conflicts in one statement, was held here until the
# identity kind moved (RECORDS-10): it now asks `Drains.origin_of`.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/drains_by_verbs_baseline.txt`): rows as `DrainCanon`
# digests, which label ids by the rows they sit in and blank clock times,
# and the answers the readers of the record give. Helpers are prefixed
# `drv_`, since every backend spec shares one binary.

# The files that named `imports` on the base, as compiled.
DRV_SOURCES = {
  "attribution.cr"           => {{ read_file("#{__DIR__}/../src/burl/attribution.cr") }},
  "checkout.cr"              => {{ read_file("#{__DIR__}/../src/burl/checkout.cr") }},
  "conflicts_cell_column.cr" => {{ read_file("#{__DIR__}/../src/burl/conflicts_cell_column.cr") }},
  "conflicts_lane.cr"        => {{ read_file("#{__DIR__}/../src/burl/conflicts_lane.cr") }},
  "drain_audit.cr"           => {{ read_file("#{__DIR__}/../src/burl/drain_audit.cr") }},
  "guidance_repair.cr"       => {{ read_file("#{__DIR__}/../src/burl/guidance_repair.cr") }},
  "import.cr"                => {{ read_file("#{__DIR__}/../src/burl/import.cr") }},
  "import_attachments.cr"    => {{ read_file("#{__DIR__}/../src/burl/import_attachments.cr") }},
}

DRV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?imports\b/

# Nothing left: the identity kind's statement moved (RECORDS-10).
DRV_HELD = {} of String => Array(String)

private DRV_BASELINE = "#{__DIR__}/fixtures/drains_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private DRV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def drv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = DRV_PINNED_DEVICE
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

private def drv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def drv_line(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(drv_note(db, title).id)[index].stable_id
end

private def drv_open(path : String, & : Burl::Database ->) : Nil
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

# What the readers of the record answer, as `{name, text}`.
private def drv_answers(home : Burl::Database) : Array({String, String})
  answers = [] of {String, String}
  answers << {"audit", Burl::DrainAudit.run(home).inspect}
  answers << {"guidance_repair", Burl::GuidanceRepair.scan(home).inspect}
  answers << {"pending", Burl::Conflicts.pending(home).inspect}
  home.db.using_connection do |conn|
    home.db.query_all("SELECT import_id, copy_id, theirs_root FROM imports ORDER BY rowid",
      as: {String, String?, Bytes}).each_with_index do |(id, copy_id, theirs), i|
      # "copy " and 8 digits of the copy id, or of the root drained:
      # written out in full, so the digest labels it as the id it is.
      named = copy_id || theirs.hexstring
      author = Burl::Attribution.import_author(conn, id)
      answers << {"author#{i}", author == "copy #{named[0, 8]}" ? "copy #{named}" : author}
      answers << {"skips#{i}", Burl::Import.recorded_skips(conn, "main", id).inspect}
      answers << {"unsettled#{i}", Burl::Import.unsettled_old_drains(conn, "main", id).inspect}
    end
  end
  answers
end

# `rows`, and the answers, as digests held to the record under `key`, or
# appended to the path in `DRV_RECORD`.
private def drv_baseline(key : String, home : Burl::Database,
                         answers : Array({String, String}) = drv_answers(home)) : Nil
  all = DrainCanon.rows(home, "home.") + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["DRV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(DRV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  drv_print_rows(key, all, want.keys.reject { |table| got[table] == want[table] })
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

# On a miss, every row as the digest read it, each id as its label: a
# digest says only that something moved, and the labels move together, so
# what moved is read by diffing these against a passing run's.
private def drv_print_rows(key : String, all : Array(DrainCanon::Row), moved : Array(String)) : Nil
  return if moved.empty?
  labels = DrainCanon.refine(all)
  STDERR.puts "drv_baseline #{key}: #{moved.sort.join(", ")} moved; the rows it read:"
  all.map { |r| DrainCanon.write(r, labels) }.sort!.each { |text| STDERR.puts "  #{key} #{text}" }
end

# Alpha and Beta are minted a millisecond apart, so Alpha's stable id
# (a UUID v7) sorts first. Minted in one millisecond, their order was
# the random tail's: a drain rewrites its notes' lines in stable-id
# order, so Beta's line took rowid 1, and every digest moved: 12 of 1,200
# local runs (MR-HOLD, 2026-12-07).
private def drv_tick : Nil
  sleep 2.milliseconds
end

private def drv_home(&)
  drv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      drv_tick
      notes.create(nil, "Beta", body: "untouched")
      home.save
      yield home
    end
  end
end

describe "the record of each drain reached through Drains (plan 2184, RECORDS-2)" do
  it "names imports nowhere outside Drains" do
    touches = {} of String => Array(String)
    DRV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ DRV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq(DRV_HELD)
  end

  # A stamped copy's drain that conflicts with home, its dry run, and its
  # revert: the record is started, finished with its merged tree and
  # state, read by the audit, the conflicts list and the author of an
  # imported line, and the revert finds the drains it undoes.
  it "round-trips a conflicted drain, its dry run and its revert" do
    drv_home do |home|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        drv_open(copy_path) do |copy|
          Burl::Blocks.new(copy.db).set_text(drv_line(copy, "Alpha", 1), "two, on the copy")
          Burl::Blocks.new(copy.db).set_text(drv_line(copy, "Beta", 0), "touched on the copy")
        end
        Burl::Blocks.new(home.db).set_text(drv_line(home, "Alpha", 1), "two, at home")
        home.save
        result = home.import_from!(copy_path)
        result.nothing_to_do.should be_false
        drv_baseline("conflicted", home)

        drv_open(copy_path) { |copy| Burl::Blocks.new(copy.db).set_text(drv_line(copy, "Alpha", 2), "three, later") }
        report = Burl::Import.report(home, copy_path, DRV_PINNED_DEVICE)
        drv_baseline("dry-run", home, [{"report", {report.nothing_to_do, report.conflict_count}.inspect}])

        retained = home.merkle.roots("history").find! { |r| r.reason == "import #{result.import_id.not_nil!}" }
        home.revert_to!(retained.name)
        drv_baseline("reverted", home)
      end
    end
  end

  # A discovered copy, drained twice and both reverted: the second
  # revert's rewind asks whether an earlier drain of the source consumed
  # the base (`Checkout.unwind_imports`).
  it "round-trips a discovered copy's two drains and their reverts" do
    drv_home do |home|
      with_scratch_path do |raw_path|
        File.copy(home.path, raw_path)
        sid = drv_line(home, "Alpha", 0)
        ids = (0..1).map do |round|
          drv_open(raw_path) { |copy| Burl::Blocks.new(copy.db).set_text(sid, "on the train, round #{round}") }
          Burl::Blocks.new(home.db).set_text(drv_line(home, "Beta", 0), "at the desk #{round}")
          home.save
          home.import_from!(raw_path).import_id.not_nil!
        end
        drv_baseline("discovered", home)
        ids.reverse.each_with_index do |id, i|
          home.revert_to!(home.merkle.roots("history").find! { |r| r.reason == "import #{id}" }.name)
          drv_baseline("discovered-revert#{i}", home)
        end
      end
    end
  end

  # An old drain that skipped an attachment, settled by the next drain
  # with what it skipped, which the next drain records too (ADR-0055).
  it "round-trips an old drain's skipped attachment, settled and recorded" do
    drv_home do |home|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        drv_open(copy_path) do |copy|
          Burl::Attachments.new(copy.db).add(drv_note(copy, "Alpha").id, "x.bin", "only on the copy".to_slice)
        end
        home.import_from!(copy_path)
        home.db.exec "DELETE FROM sqlar"
        home.merkle.touch!(drv_note(home, "Alpha").id)
        home.db.exec "UPDATE imports SET carried_attachments = 0"
        home.save
        drv_open(copy_path) { |copy| Burl::Notes.new(copy.db).set_body(drv_note(copy, "Beta").id, "copy moved on") }
        home.import_from!(copy_path)
        home.db.query_all("SELECT skipped_attachments FROM imports ORDER BY rowid", as: String?)
          .should eq([[[drv_note(home, "Alpha").stable_id, "x.bin"]].to_json] * 2)
        drv_baseline("skips", home)
      end
    end
  end
end

require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 CHECKOUT-ROOTS (ADR-0069, option A): a revert's unwinding of
# the imports it undoes (`Checkout.unwind_imports`) and the drain's base
# checks reach roots and held objects only through `Merkle`'s methods.
# The record rows beside them (`imports`, `merge_conflicts`,
# `published_copies`) are not part of this.
#
# Every round trip here was recorded before the move, and is held to
# that record (`fixtures/checkout_by_verbs_baseline.txt`): home's rows as
# `DrainCanon` digests, which label ids by the rows they sit in and blank
# clock times. Helpers are prefixed `cbv_`, since every backend spec
# shares one binary.

# The two files as compiled, read at compile time.
CBV_SOURCES = {
  "checkout.cr" => {{ read_file("#{__DIR__}/../src/burl/checkout.cr") }},
  "import.cr"   => {{ read_file("#{__DIR__}/../src/burl/import.cr") }},
}

CBV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE|DELETE\s+FROM)\s+(?:#\{[a-z]+\}\.)?(objects|object_edges|edge_copies|merkle_roots)\b/

private CBV_BASELINE = "#{__DIR__}/fixtures/checkout_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private CBV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def cbv_home(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = CBV_PINNED_DEVICE
  begin
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      cbv_tick
      notes.create(nil, "Beta", body: "(A) task")
      cbv_tick
      parent = notes.create(nil, "Parent")
      cbv_tick
      notes.create(parent.id, "Child", body: "leaf")
      home.save
      yield home
    end
  ensure
    if previous
      ENV[Burl::DeviceId::ENV_VAR] = previous
    else
      ENV.delete(Burl::DeviceId::ENV_VAR)
    end
  end
end

# Home's rows, and every root's name with its kind and reason, as
# digests held to the record under `key`, or appended to the path in
# `CBV_RECORD`.
private def cbv_baseline(key : String, home : Burl::Database) : Nil
  rows = DrainCanon.rows(home, "home.")
  got = DrainCanon.digest(rows)
  if path = ENV["CBV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(CBV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def cbv_change(path : String, & : Burl::Database ->) : Nil
  copy = Burl::Database.open(path)
  begin
    yield copy
  ensure
    copy.save
    copy.close
  end
end

private def cbv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def cbv_line(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(cbv_note(db, title).id)[index].stable_id
end

# The history root a drain retained, the one a revert of it names.
private def cbv_snapshot(home : Burl::Database, import_id : String) : String
  home.merkle.roots("history").find! { |r| r.reason == "import #{import_id}" }.name
end

# MINT-TIE (plan 2184): notes made back to back are minted a millisecond
# apart, so their UUID v7 stable ids sort in the order they were made.
# Two minted in one millisecond sort by their random tail, and a drain
# writes its notes' lines in stable-id order, so `blocks.id` -- which
# DrainCanon reads as text -- would follow a coin flip
# (`drains_by_verbs`' `drv_tick`, MR-HOLD).
private def cbv_tick : Nil
  sleep 2.milliseconds
end

describe "checkout and the drain reaching roots through Merkle's methods (plan 2184, CHECKOUT-ROOTS)" do
  it "names no object, edge or root table in checkout.cr or import.cr" do
    touches = {} of String => Array(String)
    CBV_SOURCES.each do |file, source|
      touches[file] = source.lines.select { |line| line =~ CBV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
    end
    touches.should eq({"checkout.cr" => [] of String, "import.cr" => [] of String})
  end

  # A stamped copy: the drain advances `fork:<copy_id>`, and a revert of
  # the drain rewinds the pin to the base and drops the drain's base and
  # theirs pins.
  it "round-trips a stamped copy's drain and its revert" do
    cbv_home do |home|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        cbv_change(copy_path) { |copy| Burl::Notes.new(copy.db).delete(cbv_note(copy, "Child").id) }
        Burl::Blocks.new(home.db).set_text(cbv_line(home, "Beta", 0), "(A) task, at home")
        home.save
        result = home.import_from!(copy_path)
        result.nothing_to_do.should be_false
        cbv_baseline("stamped-drain", home)
        home.revert_to!(cbv_snapshot(home, result.import_id.not_nil!))
        cbv_baseline("stamped-revert", home)
      end
    end
  end

  # A discovered copy, drained twice: the second drain's consumed record
  # supersedes the first's. Reverting the second rewinds its record to
  # the first's tree; reverting the first then deletes its record, since
  # nothing was drained before it.
  it "round-trips a discovered copy's two drains and their reverts" do
    cbv_home do |home|
      with_scratch_path do |raw_path|
        home.save
        File.copy(home.path, raw_path)
        sid = cbv_line(home, "Alpha", 1)
        ids = (0..1).map do |round|
          cbv_change(raw_path) { |copy| Burl::Blocks.new(copy.db).set_text(sid, "on the train, round #{round}") }
          Burl::Blocks.new(home.db).set_text(cbv_line(home, "Beta", 0), "(A) task, at the desk #{round}")
          home.save
          result = home.import_from!(raw_path)
          result.nothing_to_do.should be_false
          result.import_id.not_nil!
        end
        # The fixture fired: one consumed record, the second drain's.
        home.merkle.roots.count { |r| r.name.starts_with?("import:") && r.name.ends_with?(":consumed") }.should eq(1)
        cbv_baseline("discovered-drains", home)
        home.revert_to!(cbv_snapshot(home, ids[1]))
        cbv_baseline("discovered-revert-second", home)
        home.revert_to!(cbv_snapshot(home, ids[0]))
        cbv_baseline("discovered-revert-first", home)
      end
    end
  end
end

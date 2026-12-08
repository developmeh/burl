require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 RECORDS-3 (ADR-0069, records decided R1): the two conflict
# queues are reached through the modules that own them, `Conflicts` for a
# drain's `merge_conflicts` and `WriteConflicts` for `write_conflicts`,
# never by table name from the code that uses them. `Fork.held`, which
# read the queue beside the object tables, moves into `Merkle` with it,
# as ADR-0069 says it would once every kind it reads had methods.
#
# `merkle.cr` (whose reachable set keeps the open rows' trees) and
# `migrate.cr` keep their SQL. `Attribution.line_author`'s join was held
# here until the identity kind moved (RECORDS-10): it now asks
# `Conflicts.kept_theirs?`.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/conflicts_by_verbs_baseline.txt`): rows as `DrainCanon`
# digests, and the answers the readers give. Helpers are prefixed `cfv_`,
# since every backend spec shares one binary.

# The files that named either queue on the base, as compiled.
CFV_SOURCES = {
  "attribution.cr"        => {{ read_file("#{__DIR__}/../src/burl/attribution.cr") }},
  "checkout.cr"           => {{ read_file("#{__DIR__}/../src/burl/checkout.cr") }},
  "drains.cr"             => {{ read_file("#{__DIR__}/../src/burl/drains.cr") }},
  "fork.cr"               => {{ read_file("#{__DIR__}/../src/burl/fork.cr") }},
  "import.cr"             => {{ read_file("#{__DIR__}/../src/burl/import.cr") }},
  "import_attachments.cr" => {{ read_file("#{__DIR__}/../src/burl/import_attachments.cr") }},
  "sync_exchange.cr"      => {{ read_file("#{__DIR__}/../src/burl/sync_exchange.cr") }},
}

CFV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?(merge_conflicts|write_conflicts)\b/

# Nothing left: the identity kind's statement moved (RECORDS-10).
CFV_HELD = {} of String => Array(String)

private CFV_BASELINE = "#{__DIR__}/fixtures/conflicts_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private CFV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def cfv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = CFV_PINNED_DEVICE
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

private def cfv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def cfv_line(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(cfv_note(db, title).id)[index].stable_id
end

private def cfv_open(path : String, & : Burl::Database ->) : Nil
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

# One write conflict on line `row` of note `id`, the shape that always
# collides (`write_conflicts_spec.cr`'s `collide!` says why).
private def cfv_collide!(notes : Burl::Notes, id : Int64, row : Int32, mine : String, theirs : String) : Nil
  base = notes.blocks.of(id)
  buffer = base.map { |block| {block.stable_id.as(String?), block.text} }
  buffer[row] = {buffer[row][0], mine}
  notes.blocks.set_text(base[row].stable_id, theirs)
  notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
end

# `db`'s rows, and any answers given as `{name, text}`, as digests held to
# the record under `key`, or appended to the path in `CFV_RECORD`.
private def cfv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  all = DrainCanon.rows(db, "#{prefix}.") + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["CFV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(CFV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

# Home's note "Review" with write conflicts on two of its lines, and a
# note left out of every fork.
private def cfv_home(&)
  cfv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      review = notes.create(nil, "Review", body: "zero\none\ntwo")
      cfv_tick
      other = notes.create(nil, "Other", body: "kept home")
      cfv_collide!(notes, review.id, 1, "one, mine", "one, theirs")
      cfv_collide!(notes, review.id, 2, "two, mine", "two, theirs")
      cfv_collide!(notes, other.id, 0, "kept home, mine", "kept home, theirs")
      home.save
      yield home
    end
  end
end

# MINT-TIE (plan 2184): notes made back to back are minted a millisecond
# apart, so their UUID v7 stable ids sort in the order they were made.
# Two minted in one millisecond sort by their random tail, and a drain
# writes its notes' lines in stable-id order, so `blocks.id` -- which
# DrainCanon reads as text -- would follow a coin flip
# (`drains_by_verbs`' `drv_tick`, MR-HOLD).
private def cfv_tick : Nil
  sleep 2.milliseconds
end

describe "the conflict queues reached through their modules (plan 2184, RECORDS-3)" do
  it "names neither queue outside its modules" do
    touches = {} of String => Array(String)
    CFV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ CFV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq(CFV_HELD)
  end

  # A phone's fork carries the note's unanswered write conflicts; a pull
  # onto it replaces them with home's queue as it is now. What the fork's
  # pin alone holds is read at both points (`Fork.held`).
  it "round-trips a fork's write conflicts, a pull's replacement, and what the pin holds" do
    cfv_home do |home|
      review = cfv_note(home, "Review")
      with_scratch_path do |phone_path|
        first = Burl::Fork.write!(home, review.id, phone_path)
        phone = Burl::Database.open(phone_path)
        begin
          cfv_baseline("phone", phone, "phone", [{"held", Burl::Fork.held(home, first.copy_id).inspect}])

          notes = Burl::Notes.new(home.db)
          cfv_collide!(notes, review.id, 0, "zero, mine", "zero, theirs")
          home.save
          with_scratch_path do |fresh_path|
            result = Burl::Fork.write!(home, review.id, fresh_path)
            fresh = Burl::Database.open(fresh_path)
            begin
              payload = Burl::SyncExchange.down(home, "SHA256:phone", review.stable_id,
                held_roots: [phone.merkle.root_hash], fork: fresh, copy_id: result.copy_id)
              Burl::SyncExchange.apply!(phone, payload)
              Burl::SyncExchange.switch!(phone, payload.live.not_nil!) { |hash| raise "no bytes asked for, got #{hash}" }
            ensure
              fresh.close
            end
            cfv_baseline("phone-pull", phone, "phone",
              [{"held", Burl::Fork.held(home, result.copy_id).inspect}, {"held-first", Burl::Fork.held(home, first.copy_id).inspect}])
          end
        ensure
          phone.close
        end
      end
    end
  end

  # A drain that conflicts queues its rows and finishes open; what the
  # pin of the copy holds then counts the open rows' trees as held
  # elsewhere. The revert drops the queue with the drain.
  it "round-trips a conflicted drain's queue and its revert" do
    cfv_home do |home|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        cfv_open(copy_path) do |copy|
          Burl::Blocks.new(copy.db).set_text(cfv_line(copy, "Other", 0), "other, on the copy")
        end
        Burl::Blocks.new(home.db).set_text(cfv_line(home, "Other", 0), "other, at home")
        home.save
        result = home.import_from!(copy_path)
        result.conflict_count.should be > 0
        copy_id = home.db.query_one("SELECT copy_id FROM published_copies LIMIT 1", as: String)
        cfv_baseline("drain", home, "home", [{"pending", Burl::Conflicts.pending(home).inspect},
                                             {"held", Burl::Fork.held(home, copy_id).inspect}])
        retained = home.merkle.roots("history").find! { |r| r.reason == "import #{result.import_id.not_nil!}" }
        home.revert_to!(retained.name)
        cfv_baseline("drain-revert", home, "home", [{"pending", Burl::Conflicts.pending(home).inspect}])
      end
    end
  end

  # An attachment both sides replaced queues one row; drained again, the
  # same pair of files is not asked again (Paul, 2026-11-05, "Always ask,
  # never replace").
  it "round-trips an attachment conflict asked once" do
    cfv_home do |home|
      Burl::Attachments.new(home.db).add(cfv_note(home, "Other").id, "x.bin", "base bytes".to_slice)
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        cfv_open(copy_path) do |copy|
          files = Burl::Attachments.new(copy.db)
          files.replace(files.list(cfv_note(copy, "Other").id).find! { |a| a.filename == "x.bin" }, "copy bytes".to_slice)
        end
        files = Burl::Attachments.new(home.db)
        files.replace(files.list(cfv_note(home, "Other").id).find! { |a| a.filename == "x.bin" }, "home bytes".to_slice)
        home.save
        home.import_from!(copy_path)
        cfv_open(copy_path) { |copy| Burl::Notes.new(copy.db).set_body(cfv_note(copy, "Review").id, "copy moved on") }
        home.import_from!(copy_path)
        # Asked once: one row waits. The first arrival keeps its own row,
        # closed (MR-PANE part 2; Paul, REVIEW 2332 Q1).
        home.db.scalar("SELECT count(*) FROM merge_conflicts WHERE kind = 'attachment' AND resolved_at IS NULL").should eq(1)
        home.db.scalar("SELECT count(*) FROM merge_conflicts WHERE kind = 'attachment' AND resolution = 'superseded'").should eq(1)
        cfv_baseline("attachment", home, "home", [{"pending", Burl::Conflicts.pending(home).inspect}])
      end
    end
  end
end

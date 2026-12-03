require "./spec_helper"
require "../src/burl/phone_engine"
require "../src/burl/phone_conflicts"

# Plan 2052 PHONEQUEUE P3: a write conflict answered on the phone goes
# home as an answer, and home stamps its own row with it, by file and by
# objects. Helpers are prefixed `pqa_`, since every backend spec shares
# one binary; the phone and the two drains are `sync_up_spec.cr`'s.

# One collision on line `row` of note `id`, the shape that always collides
# (`write_conflicts_spec.cr`'s `collide!` says why).
private def pqa_collide!(notes : Burl::Notes, id : Int64, row : Int32, mine : String, theirs : String) : Nil
  base = notes.blocks.of(id)
  buffer = base.map { |block| {block.stable_id.as(String?), block.text} }
  buffer[row] = {buffer[row][0], mine}
  notes.blocks.set_text(base[row].stable_id, theirs)
  notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
end

# Home's note "Review", its two lines each in conflict, and the phone's
# copy of it, open in an engine. Yields home, the engine, the copy's path
# and the two lines' stable ids. With `second`, line 1 was sent a second
# version too (mine edited again meanwhile, or it would not collide), so
# it carries "two, theirs" and then `second`.
private def pqa_phone(second : String? = nil, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    review = notes.create(nil, "Review", body: "one\ntwo")
    notes.create(nil, "Elsewhere", body: "untouched")
    pqa_collide!(notes, review.id, 0, "one, mine", "one, theirs")
    pqa_collide!(notes, review.id, 1, "two, mine", "two, theirs")
    pqa_collide!(notes, review.id, 1, "two, mine again", second) if second
    home.save
    lines = notes.blocks.of(review.id).map(&.stable_id)
    with_scratch_path do |path|
      Burl::Fork.write!(home, review.id, path)
      with_scratch_path(".pages") do |pages|
        previous_process = Burl::Attribution.process
        previous_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
        engine = Burl::PhoneEngine.open(path, "SM-S921U")
        begin
          engine.publish(pages)
          yield home, engine, path, lines
        ensure
          engine.close unless engine.closed?
          Burl::Attribution.process = previous_process
          if previous_host
            ENV[Burl::Attribution::HOST_ENV_VAR] = previous_host
          else
            ENV.delete(Burl::Attribution::HOST_ENV_VAR)
          end
        end
      end
    end
  end
end

private def pqa_held(phone : Burl::Database) : Array(String)
  [Burl::Merkle.hex(phone.db.query_one("SELECT fork_root FROM published_copies WHERE is_copy = 1", as: Bytes))]
end

# What the phone sends by objects, drained into `home` as the route does.
# `older` sends the answers as a phone built before 2085 did, without
# the line's text.
private def pqa_up!(phone : Burl::Database, home : Burl::Database, older : Bool = false) : Burl::Import::Result
  up = Burl::SyncExchange.up(phone, pqa_held(phone), true)
  if older
    up = up.copy_with(conflict_answers: up.conflict_answers.map(&.copy_with(text: nil)))
    up.conflict_answers.should_not be_empty
  end
  Burl::SyncExchange.lacking(home, up).should eq([] of String)
  pin = Burl::SyncExchange.ingest_up!(home, up)
  begin
    Burl::Import.apply_objects!(home, up, "sender")
  ensure
    Burl::SyncExchange.release_up!(home, pin)
    home.save
  end
end

# The phone drained into two snapshots of `home`, once as its lean copy
# (a file) and once from objects.
private def pqa_both_ways(home : Burl::Database, phone : Burl::Database, &)
  with_scratch_path do |by_file_path|
    with_scratch_path do |by_objects_path|
      home.publish_snapshot_to(by_file_path)
      home.publish_snapshot_to(by_objects_path)
      by_file = Burl::Database.open(by_file_path)
      by_objects = Burl::Database.open(by_objects_path)
      begin
        with_scratch_path do |lean|
          Burl::PhoneEngine.lean_copy(phone, lean)
          Burl::Import.apply!(by_file, lean, origin: "sender")
          by_file.save
        end
        pqa_up!(phone, by_objects)
        yield by_file, by_objects
      ensure
        by_file.close
        by_objects.close
      end
    end
  end
end

# Each of the note's rows on `line`, as {theirs_text, resolution}.
private def pqa_rows(db : Burl::Database, line : String) : Array({String, String?})
  db.db.query_all("SELECT theirs_text, resolution FROM write_conflicts WHERE block_stable_id = ? ORDER BY id",
    line, as: {String, String?})
end

private def pqa_line(db : Burl::Database, line : String) : String
  db.db.query_one("SELECT text FROM blocks WHERE stable_id = ?", line, as: String)
end

# The pending rows on `line`, as {base_text, theirs_text, origin}.
private def pqa_pending(db : Burl::Database, line : String) : Array({String?, String, String})
  db.db.query_all(<<-SQL, line, as: {String?, String, String})
    SELECT base_text, theirs_text, origin FROM write_conflicts
    WHERE block_stable_id = ? AND resolved_at IS NULL ORDER BY id
    SQL
end

# The drain conflicts queued on `line`: the desk's Resolve conflicts queue.
private def pqa_drain_conflicts(db : Burl::Database, line : String) : Int64
  db.db.scalar("SELECT count(*) FROM merge_conflicts WHERE block_stable_id = ?", line).as(Int64)
end

# Each row's stamp on `line`, as {resolution, resolved_at}.
private def pqa_stamps(db : Burl::Database, line : String) : Array({String?, String?})
  db.db.query_all("SELECT resolution, resolved_at FROM write_conflicts WHERE block_stable_id = ? ORDER BY id",
    line, as: {String?, String?})
end

# Home builds a fresh fork of "Review" and the phone switches onto it, as
# the diff pull right after the send does (`sync_write_conflicts_spec.cr`).
private def pqa_pull!(home : Burl::Database, phone : Burl::Database) : Nil
  home.save
  review = Burl::Notes.new(home.db).find(home.db.query_one("SELECT id FROM notes WHERE title = 'Review'", as: Int64)).not_nil!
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
  end
end

describe "write conflicts answered on the phone" do
  it "counts a keep-mine as unsent, so a pull waits for it" do
    pqa_phone do |_home, engine, path, lines|
      Burl::PhoneEngine.pending_at(path).should eq(0)
      Burl::WriteConflicts.resolve_line!(engine.db, lines[0], Burl::WriteConflicts::Resolution::Mine)
      engine.db.save
      Burl::PhoneEngine.pending_at(path).should eq(1)
      with_scratch_path do |fresh|
        File.write(fresh, "")
        expect_raises(Burl::PhoneEngine::Waiting) { Burl::PhoneEngine.replace!(fresh, path) }
        File.exists?(fresh).should be_false
      end
      Burl::WriteConflicts.answers(engine.db.db).map(&.resolution).should eq(["mine"])
    end
  end

  it "stamps home's rows with the phone's answers, by file and by objects" do
    pqa_phone do |home, engine, _path, lines|
      Burl::WriteConflicts.resolve_line!(engine.db, lines[0], Burl::WriteConflicts::Resolution::Mine)
      Burl::WriteConflicts.resolve_line!(engine.db, lines[1], Burl::WriteConflicts::Resolution::Theirs, version: 1)
      engine.db.save
      pqa_both_ways(home, engine.db) do |by_file, by_objects|
        {by_file, by_objects}.each do |drained|
          pqa_rows(drained, lines[0]).should eq([{"one, theirs", "mine"}])
          pqa_rows(drained, lines[1]).should eq([{"two, theirs", "theirs"}])
          pqa_line(drained, lines[0]).should eq("one, mine")
          pqa_line(drained, lines[1]).should eq("two, theirs")
          Burl::WriteConflicts.pending(drained).should be_empty
        end
      end
    end
  end

  it "stamps a keep-mine alone, which moves no line, and says the drain did something" do
    pqa_phone do |home, engine, _path, lines|
      Burl::WriteConflicts.resolve_line!(engine.db, lines[0], Burl::WriteConflicts::Resolution::Mine)
      engine.db.save
      result = pqa_up!(engine.db, home)
      result.answers_stamped.should eq(1)
      result.nothing_to_do.should be_false
      pqa_rows(home, lines[0]).should eq([{"one, theirs", "mine"}])
      pqa_rows(home, lines[1]).should eq([{"two, theirs", nil}])
    end
  end

  # Plan 2052, DESIGN 2085 (Paul, REVIEW 2080 item 1): when the desk and
  # the phone both answer one line, the first answer to reach home stays
  # in the note, and a second that differs waits as a write conflict,
  # sent, on both machines. The four pairs of answers, then the older
  # phone, then the pull that carries it back.
  it "keeps the desk's keep-mine and queues the phone's version as a conflict" do
    pqa_phone do |home, engine, _path, lines|
      Burl::WriteConflicts.resolve_line!(home, lines[1], Burl::WriteConflicts::Resolution::Mine)
      home.save
      Burl::WriteConflicts.resolve_line!(engine.db, lines[1], Burl::WriteConflicts::Resolution::Theirs, version: 1)
      engine.db.save
      pqa_both_ways(home, engine.db) do |by_file, by_objects|
        {by_file, by_objects}.each do |drained|
          pqa_line(drained, lines[1]).should eq("two, mine")
          pqa_rows(drained, lines[1]).should eq([{"two, theirs", "mine"}, {"two, theirs", nil}])
          pqa_pending(drained, lines[1]).should eq([{"two", "two, theirs", "submitted"}])
          pqa_drain_conflicts(drained, lines[1]).should eq(0)
        end
      end
    end
  end

  it "keeps the desk's version and queues the phone's keep-mine as a conflict" do
    pqa_phone do |home, engine, _path, lines|
      Burl::WriteConflicts.resolve_line!(home, lines[1], Burl::WriteConflicts::Resolution::Theirs, version: 1)
      home.save
      Burl::WriteConflicts.resolve_line!(engine.db, lines[1], Burl::WriteConflicts::Resolution::Mine)
      engine.db.save
      pqa_both_ways(home, engine.db) do |by_file, by_objects|
        {by_file, by_objects}.each do |drained|
          pqa_line(drained, lines[1]).should eq("two, theirs")
          pqa_rows(drained, lines[1]).should eq([{"two, theirs", "theirs"}, {"two, mine", nil}])
          pqa_pending(drained, lines[1]).should eq([{"two", "two, mine", "submitted"}])
        end
      end
    end
  end

  it "keeps the desk's version and queues the phone's other version, with no drain conflict" do
    pqa_phone(second: "two, second") do |home, engine, _path, lines|
      Burl::WriteConflicts.resolve_line!(home, lines[1], Burl::WriteConflicts::Resolution::Theirs, version: 1)
      home.save
      Burl::WriteConflicts.resolve_line!(engine.db, lines[1], Burl::WriteConflicts::Resolution::Theirs, version: 2)
      engine.db.save
      pqa_both_ways(home, engine.db) do |by_file, by_objects|
        {by_file, by_objects}.each do |drained|
          pqa_line(drained, lines[1]).should eq("two, theirs")
          pqa_pending(drained, lines[1]).should eq([{"two", "two, second", "submitted"}])
          pqa_drain_conflicts(drained, lines[1]).should eq(0)
        end
      end
    end
  end

  it "queues nothing when the desk and the phone gave the same answer" do
    pqa_phone do |home, engine, _path, lines|
      Burl::WriteConflicts.resolve_line!(home, lines[1], Burl::WriteConflicts::Resolution::Theirs, version: 1)
      home.save
      stamped = pqa_stamps(home, lines[1])
      Burl::WriteConflicts.resolve_line!(engine.db, lines[1], Burl::WriteConflicts::Resolution::Theirs, version: 1)
      engine.db.save
      pqa_both_ways(home, engine.db) do |by_file, by_objects|
        {by_file, by_objects}.each do |drained|
          pqa_line(drained, lines[1]).should eq("two, theirs")
          pqa_stamps(drained, lines[1]).should eq(stamped)
          pqa_pending(drained, lines[1]).should be_empty
          pqa_drain_conflicts(drained, lines[1]).should eq(0)
        end
      end
    end
  end

  it "does as before for an answer from an older phone, which sends no text" do
    pqa_phone do |home, engine, _path, lines|
      Burl::WriteConflicts.resolve_line!(home, lines[1], Burl::WriteConflicts::Resolution::Mine)
      home.save
      Burl::WriteConflicts.resolve_line!(engine.db, lines[1], Burl::WriteConflicts::Resolution::Theirs, version: 1)
      engine.db.save
      result = pqa_up!(engine.db, home, older: true)
      result.answers_stamped.should eq(0)
      result.answers_conflicted.should eq(0)
      pqa_rows(home, lines[1]).should eq([{"two, theirs", "mine"}])
      pqa_line(home, lines[1]).should eq("two, theirs")
    end
  end

  it "says so in the drain's result, and the same sync's pull carries it to the phone" do
    pqa_phone do |home, engine, _path, lines|
      Burl::WriteConflicts.resolve_line!(home, lines[1], Burl::WriteConflicts::Resolution::Mine)
      home.save
      Burl::WriteConflicts.resolve_line!(engine.db, lines[1], Burl::WriteConflicts::Resolution::Theirs, version: 1)
      engine.db.save
      covered = Burl::WriteConflicts.last_answer(engine.db.db)
      result = pqa_up!(engine.db, home)
      result.answers_conflicted.should eq(1)
      result.nothing_to_do.should be_false
      Burl::WriteConflicts.confirm_answers!(engine.db.db, covered)
      engine.db.save
      pqa_pull!(home, engine.db)
      id = engine.db.db.query_one("SELECT id FROM notes WHERE title = 'Review'", as: Int64)
      owed = engine.conflicts(id)
      # Line 0 was never answered anywhere, so it is still owed too.
      owed.map(&.line).should eq([lines[0], lines[1]])
      owed[1].mine.should eq("two, mine")
      owed[1].versions.map { |v| {v.number, v.text, v.origin} }.should eq([{1, "two, theirs", "sent"}])
    end
  end

  it "forgets the answers a send covered, and keeps one given after it" do
    pqa_phone do |_home, engine, path, lines|
      Burl::WriteConflicts.resolve_line!(engine.db, lines[0], Burl::WriteConflicts::Resolution::Mine)
      covered = Burl::WriteConflicts.last_answer(engine.db.db)
      Burl::WriteConflicts.resolve_line!(engine.db, lines[1], Burl::WriteConflicts::Resolution::Mine)
      Burl::WriteConflicts.confirm_answers!(engine.db.db, covered)
      engine.db.save
      Burl::WriteConflicts.answers(engine.db.db).map(&.block_stable_id).should eq([lines[1]])
      Burl::PhoneEngine.pending_at(path).should eq(1)
    end
  end

  it "reads an upload from a sender without the field as no answers" do
    up = Burl::SyncExchange::Up.from_json(%({"root":"r","objects":[],"claims":[],"roots":[],"notes":[],) +
                                          %("ordinals":[],"retired":[],"identity":[],"settings":[],"skips":[],"drains":[]}))
    up.conflict_answers.should be_empty
  end
end

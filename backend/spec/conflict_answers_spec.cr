require "./spec_helper"
require "../src/burl/phone_engine"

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
# and the two lines' stable ids.
private def pqa_phone(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    review = notes.create(nil, "Review", body: "one\ntwo")
    notes.create(nil, "Elsewhere", body: "untouched")
    pqa_collide!(notes, review.id, 0, "one, mine", "one, theirs")
    pqa_collide!(notes, review.id, 1, "two, mine", "two, theirs")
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
private def pqa_up!(phone : Burl::Database, home : Burl::Database) : Burl::Import::Result
  up = Burl::SyncExchange.up(phone, pqa_held(phone), true)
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

  # SEAM (REVIEW 2080 item 1): until Paul answers, a line home answered
  # first keeps home's stamp, and the phone's version lands as the text it
  # wrote, as before this slice. Paul's answer changes this example.
  it "leaves a row home answered first as home answered it" do
    pqa_phone do |home, engine, _path, lines|
      Burl::WriteConflicts.resolve_line!(home, lines[1], Burl::WriteConflicts::Resolution::Mine)
      home.save
      Burl::WriteConflicts.resolve_line!(engine.db, lines[1], Burl::WriteConflicts::Resolution::Theirs, version: 1)
      engine.db.save
      result = pqa_up!(engine.db, home)
      result.answers_stamped.should eq(0)
      pqa_rows(home, lines[1]).should eq([{"two, theirs", "mine"}])
      pqa_line(home, lines[1]).should eq("two, theirs")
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

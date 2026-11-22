require "./spec_helper"

# v36 (plan 1509; Paul, 2026-11-20): `notes_fts_au` fires only on the
# columns it reads, and `notes` gains `notes_updated_at_idx` and
# `notes_archived_idx`. Helpers are prefixed `v36_`, since every backend
# spec shares one binary.

# The trigger as v35 and every build before it wrote it.
private V36_OLD_FTS_AU = <<-SQL
  CREATE TRIGGER notes_fts_au AFTER UPDATE ON notes BEGIN
      INSERT INTO notes_fts(notes_fts, rowid, title, body)
      SELECT 'delete', old.id, old.title, old.body WHERE old.format != 'view';
      INSERT INTO notes_fts(rowid, title, body)
      SELECT new.id, new.title, new.body WHERE new.format != 'view';
  END
  SQL

private def v36_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# A v35 file: a fresh one with v36's three changes taken back out, which
# is exactly master's schema before v36.
private def v36_downgrade!(path : String) : Nil
  v36_raw(path) do |raw|
    raw.exec "DROP INDEX notes_updated_at_idx"
    raw.exec "DROP INDEX notes_archived_idx"
    raw.exec "DROP TRIGGER notes_fts_au"
    raw.exec V36_OLD_FTS_AU
    raw.exec "PRAGMA user_version = 35"
  end
end

private def v36_schema(db : DB::Database) : Array({String, String, String?})
  rows = [] of {String, String, String?}
  db.query("SELECT type, name, sql FROM sqlite_schema ORDER BY type, name") do |rs|
    rs.each { rows << {rs.read(String), rs.read(String), rs.read(String?).try(&.gsub(/\s+/, " ").strip)} }
  end
  rows
end

private def v36_plan(db : DB::Database | DB::Connection, sql : String) : String
  lines = [] of String
  db.query("EXPLAIN QUERY PLAN #{sql}") { |rs| rs.each { rs.read(Int64); rs.read(Int64); rs.read(Int64); lines << rs.read(String) } }
  lines.join(" | ")
end

private V36_WORDS = %w(alpha beta gamma delta epsilon zeta kappa lambda omega sigma)

# What the index SHOULD answer, read from the notes themselves: for each
# word, the notes that are not views and whose title or body holds it as a
# whole token. FTS5's own checks cannot stand in for this: without a rank,
# `integrity-check` checks only the index's structure and passes a stale
# one (burl-support2, measured with sqlite3 3.50.4), and with rank 1 it
# compares the index against every row of `notes`, so it fails on any
# view note, which the triggers leave out by design. The text is made of
# V36_WORDS and digits split by spaces and newlines, which is how both
# this and the index's tokenizer read it.
private def v36_expected(db : DB::Database) : Array(Array(Int64))
  V36_WORDS.map do |word|
    db.query_all(<<-SQL, " #{word} ", as: Int64)
      SELECT id FROM notes
      WHERE format != 'view'
        AND instr(' ' || replace(title || ' ' || body, char(10), ' ') || ' ', ?) > 0
      ORDER BY id
      SQL
  end
end

private def v36_text(rng : Random) : String
  (1..rng.rand(1..6)).map { (1..rng.rand(1..8)).map { V36_WORDS.sample(rng) }.join(' ') }.join('\n')
end

private def v36_answers(db : DB::Database) : Array(Array(Int64))
  V36_WORDS.map do |word|
    db.query_all("SELECT rowid FROM notes_fts WHERE notes_fts MATCH ? ORDER BY rowid", word, as: Int64)
  end
end

describe "migration v36 (plan 1509)" do
  it "takes a v35 file to v36: the trigger's column list and both indexes, the schema a fresh file has" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      v36_downgrade!(path)
      v36_raw(path) { |raw| raw.scalar("PRAGMA user_version").as(Int64).should eq 35 } # the fixture fired

      Burl::Database.open(path).close
      with_scratch_path do |fresh_path|
        fresh = Burl::Database.create(fresh_path)
        begin
          v36_raw(path) do |raw|
            raw.scalar("PRAGMA user_version").as(Int64).should eq Burl::Migrate::CURRENT_VERSION.to_i64 # past 36 since v37 (the step under test is v36's)
            v36_schema(raw).should eq(v36_schema(fresh.db))
            raw.scalar("SELECT sql FROM sqlite_schema WHERE name = 'notes_fts_au'").as(String)
              .should contain("AFTER UPDATE OF id, title, body, format ON notes")
          end
        ensure
          fresh.close
        end
      end
      # A second open finds nothing to do.
      before = v36_raw(path) { |raw| v36_schema(raw) }
      Burl::Database.open(path).close
      v36_raw(path) { |raw| v36_schema(raw).should eq(before) }
    end
  end

  it "plans the save's MAX(updated_at) and the bell's two reads on the new indexes, where v35 scans" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      v36_downgrade!(path)
      v36_raw(path) do |raw|
        # The control: v35 has no index to use.
        v36_plan(raw, Burl::RemarkNews::LIVE_SQL).should contain("SCAN notes")
        v36_plan(raw, Burl::Database::TAIL_TIMESTAMP_SQL).should_not contain("notes_updated_at_idx")
      end
      Burl::Database.open(path).close
      v36_raw(path) do |raw|
        v36_plan(raw, Burl::Database::TAIL_TIMESTAMP_SQL).should contain("notes_updated_at_idx")
        v36_plan(raw, Burl::RemarkNews::LIVE_SQL).should contain("USING COVERING INDEX notes_archived_idx")
        v36_plan(raw, Burl::Bell::OPEN_QUESTIONS_SQL).should contain("USING COVERING INDEX notes_archived_idx")
      end
    end
  end

  # The trigger change must leave the index exactly as complete: the same
  # seeded edits on a v36 file and on one carrying the old trigger, and
  # after every edit each file's index answers what its notes say it
  # should (`v36_expected`) and the two agree.
  it "keeps the FTS index identical to the old trigger's over 300 seeded edits" do
    with_scratch_path do |new_path|
      with_scratch_path do |old_path|
        a = Burl::Database.create(new_path)
        b = Burl::Database.create(old_path)
        begin
          b.db.exec "DROP TRIGGER notes_fts_au"
          b.db.exec V36_OLD_FTS_AU
          rng_a = Random.new(1509)
          rng_b = Random.new(1509)
          ids = [] of Int64
          views = 0
          300.times do |step|
            pick = rng_a.rand(100)
            rng_b.rand(100)
            {a, b}.each_with_index do |db, side|
              rng = side.zero? ? rng_a : rng_b
              notes = Burl::Notes.new(db.db)
              case pick
              when 0...25
                id = notes.create(nil, "n#{step} #{V36_WORDS.sample(rng)}", body: v36_text(rng)).id
                ids << id if side.zero?
              when 25...55
                notes.set_body(ids.sample(rng), v36_text(rng)) unless ids.empty?
              when 55...65
                notes.rename(ids.sample(rng), "t#{step} #{V36_WORDS.sample(rng)}") unless ids.empty?
              when 65...75
                # `view` too, and often enough to leave it again: a
                # conversion to a view must take the note out of the index,
                # and it is the only reason `format` is in the trigger's
                # list (burl-support2: without it a mutant dropping
                # `format` survived).
                notes.set_format(ids.sample(rng), %w(markdown plain todotxt code view view).sample(rng)) unless ids.empty?
              when 75...85
                notes.set_icon(ids.sample(rng), %w(⭐ 📝).sample(rng)) unless ids.empty?
              else
                unless ids.empty?
                  gone = ids.sample(rng)
                  notes.delete(gone)
                  ids.reject! { |id| Burl::Notes.new(a.db).find(id).nil? } if side == 1
                end
              end
            end
            # Each file's index answers what its notes say it should, and
            # the two files agree with each other.
            v36_answers(a.db).should eq(v36_expected(a.db))
            v36_answers(b.db).should eq(v36_expected(b.db))
            v36_answers(a.db).should eq(v36_answers(b.db))
            views += 1 if pick.in?(65...75) && a.db.scalar("SELECT COUNT(*) FROM notes WHERE format = 'view'").as(Int64) > 0
          end
          ids.size.should be > 10 # the sequence built something to search
          views.should be > 0     # and some of it was a view, out of the index
        ensure
          a.close
          b.close
        end
      end
    end
  end

  # The migration runs on every open, whatever the stamp (ADR-0025), so
  # it must not rewrite a newer build's trigger: only the old shape, an
  # AFTER UPDATE with no column list, is replaced (burl-support2).
  it "leaves a newer build's trigger alone, whatever list it names" do
    with_test_db do |db|
      newer = V36_OLD_FTS_AU.sub("AFTER UPDATE ON notes", "AFTER UPDATE OF id, title, body, format, extension ON notes")
      newer.should contain("extension") # the fixture fired
      db.db.exec "DROP TRIGGER notes_fts_au"
      db.db.exec newer
      Burl::Migrate.run(db.db)
      db.db.scalar("SELECT sql FROM sqlite_schema WHERE name = 'notes_fts_au'").as(String)
        .should contain("OF id, title, body, format, extension ON notes")
    end
  end
end

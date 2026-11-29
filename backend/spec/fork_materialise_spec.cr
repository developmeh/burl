require "./spec_helper"

# A fork build copies each note's blocks inside the `blocks_deferred`
# window and materializes the body once, so the fork's full-text index is
# written once per note. Outside the window every block insert
# re-materializes the whole body and `notes_fts_au` re-indexes it:
# quadratic in the note's length, and a fork is every phone's first sync.
# A fork of a 96 MB home with two 2.65 MB notes ran over 12 minutes, 93%
# of it here (measured 2026-11-28 with perf on a copy, phonecompact's
# fixture). The drain's twin is `import_materialise_spec.cr`. Helpers are
# prefixed `fmt_`, since every backend spec shares one binary.

# How many times the fork's `notes.body` for a note of `lines` lines is
# written while `Fork.build_only!` builds it. The build writes a file of
# its own, so `Fork.on_create` hands the spec that file's connection: a
# temporary trigger there records each body write in an attached counter
# file, which outlives the build's connection.
private def fmt_body_writes(lines : Int32) : Int64
  with_test_db do |home|
    with_scratch_path do |dest|
      with_scratch_path do |counter|
        notes = Burl::Notes.new(home.db)
        note = notes.create(nil, "Long", body: (1..lines).map { |i| "line #{i}" }.join('\n'))
        home.save
        DB.open("sqlite3:#{counter}") { |raw| raw.exec "CREATE TABLE writes (title TEXT)" }
        Burl::Fork.on_create = ->(conn : DB::Connection) do
          conn.exec "ATTACH DATABASE ? AS fmt", counter
          conn.exec <<-SQL
            CREATE TEMP TRIGGER fmt_count AFTER UPDATE OF body ON main.notes
            BEGIN INSERT INTO fmt.writes VALUES (NEW.title); END
            SQL
          nil
        end
        begin
          Burl::Fork.build_only!(home, note.id, dest)
        ensure
          Burl::Fork.on_create = nil
        end
        # The fixture fired: the fork holds the whole note, and the
        # counter saw the build.
        DB.open("sqlite3:#{dest}") do |raw|
          raw.scalar("SELECT count(*) FROM blocks").as(Int64).should eq(lines)
          raw.query_one("SELECT body FROM notes WHERE title = 'Long'", as: String).lines.size.should eq(lines)
        end
        DB.open("sqlite3:#{counter}") do |raw|
          raw.scalar("SELECT count(*) FROM writes WHERE title = 'Long'").as(Int64)
        end
      end
    end
  end
end

describe "Burl::Fork's block copy" do
  # Predicted: the same number of body writes at 50 lines as at 400, so
  # the index work grows with the note, not with its square.
  it "materializes a copied note's body once, whatever its length" do
    small = fmt_body_writes(50)
    large = fmt_body_writes(400)
    small.should be >= 1
    large.should eq(small)
    large.should be <= 2
  end
end

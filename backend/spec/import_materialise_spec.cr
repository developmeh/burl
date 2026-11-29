require "./spec_helper"

# A drain rewrites a note's blocks inside the `blocks_deferred` window and
# materializes the body once, so the full-text index is rewritten once per
# note. Outside the window every block delete and insert re-materializes
# the whole body, and `notes_fts_au` re-indexes it each time: quadratic in
# the note's length. A report or merge of two lines in a 3,647-line note
# spent about two thirds of 100-135 s there (plan 247; measured 2026-11-28
# on `.backup` copies of burl.burl, release build, laptop). The checkout's
# twin is `checkout_materialise_spec.cr`. Helpers are prefixed `imt_`,
# since every backend spec shares one binary.

# How many times home's `notes.body` for a long note is written while a
# drain of a copy runs, counted by a temporary trigger. Both sides added
# one line to the note, so the drain merges and rewrites it.
private def imt_body_writes(lines : Int32) : Int64
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      note = notes.create(nil, "Long", body: (1..lines).map { |i| "line #{i}" }.join('\n'))
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        long = copy_notes.all.find! { |n| n.title == "Long" }
        copy_notes.append_body(long.id, "added in the copy")
      ensure
        copy.save
        copy.close
      end
      notes.set_body(note.id, "added at home\n" + notes.find(note.id).not_nil!.body)
      home.save
      home.db.using_connection do |conn|
        conn.exec "CREATE TEMP TABLE imt_writes (note_id INTEGER)"
        conn.exec <<-SQL
          CREATE TEMP TRIGGER imt_count AFTER UPDATE OF body ON main.notes
          BEGIN INSERT INTO imt_writes VALUES (NEW.id); END
          SQL
      end
      # A notebook holds one connection (`max_pool_size=1`), so the
      # temporary trigger sees the drain's writes.
      home.import_from!(copy_path)
      # The fixture fired: the drain merged both sides' lines.
      body = Burl::Notes.new(home.db).find(note.id).not_nil!.body
      body.should contain("added at home")
      body.should contain("added in the copy")
      body.lines.count(&.starts_with?("line ")).should eq(lines)
      home.db.scalar("SELECT count(*) FROM temp.imt_writes WHERE note_id = ?", note.id).as(Int64)
    end
  end
end

describe "Burl::Import's block rewrite" do
  # Predicted: the same number of body writes at 50 lines as at 400, so
  # the index work grows with the note, not with its square.
  it "materializes a rewritten note's body once, whatever its length" do
    small = imt_body_writes(50)
    large = imt_body_writes(400)
    small.should be >= 1
    large.should eq(small)
    large.should be <= 2
  end
end

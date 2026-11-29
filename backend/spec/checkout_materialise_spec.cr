require "./spec_helper"

# A checkout rewrites a note's blocks inside the `blocks_deferred` window
# and materializes the body once, so the full-text index is rewritten once
# per note. Outside the window every block insert and delete
# re-materializes the whole body, and `notes_fts_au` re-indexes it each
# time: quadratic in the note's length. On a 3,591-line note that cost a
# diff pull about 85 s (plan 247 slice B, design note 1930; measured
# 2026-11-28 on a `.backup` copy of burl.burl). Helpers are prefixed
# `cm_`, since every backend spec shares one binary.

# How many times `notes.body` of `note_id` is written while `revert!` runs,
# counted by a temporary trigger. Each write is one `notes_fts_au`
# re-index of the whole body.
private def cm_body_writes(lines : Int32) : Int64
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Long", body: (1..lines).map { |i| "line #{i}" }.join('\n'))
    db.save
    before = db.merkle.roots("checkpoint").first.name
    notes.append_body(note.id, "one more line")
    db.save
    db.db.using_connection do |conn|
      conn.exec "CREATE TEMP TABLE cm_writes (note_id INTEGER)"
      conn.exec <<-SQL
        CREATE TEMP TRIGGER cm_count AFTER UPDATE OF body ON main.notes
        BEGIN INSERT INTO cm_writes VALUES (NEW.id); END
        SQL
    end
    # A notebook holds one connection (`max_pool_size=1`), so the
    # temporary trigger sees the checkout's writes.
    Burl::Checkout.revert!(db, before)
    # The fixture fired: the checkout really did rewrite the note.
    Burl::Notes.new(db.db).find(note.id).not_nil!.body.should_not contain("one more line")
    db.db.scalar("SELECT count(*) FROM temp.cm_writes WHERE note_id = ?", note.id).as(Int64)
  end
end

describe Burl::Checkout do
  # Predicted: the same number of body writes at 50 lines as at 400, so
  # the index work grows with the note, not with its square.
  it "materializes a rewritten note's body once, whatever its length" do
    small = cm_body_writes(50)
    large = cm_body_writes(400)
    small.should be >= 1
    large.should eq(small)
    large.should be <= 2
  end
end

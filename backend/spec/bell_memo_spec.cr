require "./spec_helper"

# Plan 1509 item (i): `Bell::Memo` reuses the bell's last summary while
# nothing it reads has changed. It must be exact, so the memoised summary
# is compared with a fresh engine's after every step of a seeded random
# sequence of writes: this process's own (notes, archives, remarks, seen
# marks) and another connection's (burl-mcp's kind: a handle outside this
# pool, whose commits this handle's commit hook never sees).

private OTHER_DEVICE = "other-device-for-the-bell-memo-spec"
private QUESTION     = "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No"

private def fresh_summary(db : Burl::Database, notes : Burl::Notes) : Burl::Bell::Summary
  seen = Burl::Seen.new(db.db, notes)
  Burl::Bell.new(db.db, notes).summary(seen, seen.unseen_ids, nil, Burl::RemarkNews.new(db.db))
end

private def memo_summary(memo : Burl::Bell::Memo, db : Burl::Database, notes : Burl::Notes) : Burl::Bell::Summary
  seen = Burl::Seen.new(db.db, notes)
  memo.summary(seen, seen.unseen_ids, nil, Burl::RemarkNews.new(db.db))
end

describe Burl::Bell::Memo do
  it "answers what a fresh bell answers after every step of a random write sequence, ours and another connection's" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      Burl::Seen.new(db.db, notes).enable!
      ids = (1..6).map { |i| notes.create(nil, "Note #{i}", body: "line one of #{i}\nline two").id }
      other = Burl::Database.open(db.path)
      begin
        other_notes = Burl::Notes.new(other.db)
        memo = Burl::Bell::Memo.new(db, Burl::Bell.new(db.db, notes))
        rng = Random::PCG32.new(2026_11_20)
        steps = Hash(String, Int32).new(0)
        200.times do |step|
          kind = %w[create edit question archive remark read seen outside outside_question nothing][rng.rand(10)]
          id = ids[rng.rand(ids.size)]
          case kind
          when "create"
            ids << notes.create(nil, "Made #{step}", body: "made at step #{step}").id
          when "edit"
            notes.set_body(id, "edited at step #{step}\nsecond line #{rng.rand(1000)}") unless notes.find(id).try(&.archived?)
          when "question"
            notes.set_body(id, QUESTION) unless notes.find(id).try(&.archived?)
          when "archive"
            note = notes.find(id).not_nil!
            notes.set_archived(id, !note.archived?)
          when "remark"
            unless notes.find(id).try(&.archived?)
              line = notes.blocks.of(id).first.stable_id
              notes.annotate(id, line, "remark #{step}", author: OTHER_DEVICE)
            end
          when "read"
            news = Burl::RemarkNews.new(db.db)
            news.lines.first?.try { |l| news.read_line!(l.line_stable_id) }
          when "seen"
            Burl::Seen.new(db.db, notes).mark!(id)
          when "outside"
            if rng.rand(2) == 0
              ids << other_notes.create(nil, "Outside #{step}", body: "written by another connection").id
            else
              other_notes.set_body(id, "outside edit #{step}") unless other_notes.find(id).try(&.archived?)
            end
          when "outside_question"
            other_notes.set_body(id, QUESTION) unless other_notes.find(id).try(&.archived?)
          end
          steps[kind] += 1
          got = memo_summary(memo, db, notes)
          want = fresh_summary(db, notes)
          unless got == want
            fail "step #{step} (#{kind}): the memo answered\n  #{got.inspect}\nwhere a fresh bell answers\n  #{want.inspect}"
          end
        end
        # The fixture fired: another connection wrote, a question and a
        # remark were counted at some point, and the memo did reuse answers.
        (steps["outside"] + steps["outside_question"]).should be > 10
        steps["nothing"].should be > 5
        memo.computed.should be < 200
      ensure
        other.close
      end
    end
  end

  # The other thing that changes the engine's answer without a commit: the
  # off-frame scan of the notes the inline budget left (`#absorb`).
  it "answers again once an off-frame scan lands" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      4.times { |i| notes.create(nil, "Q#{i}", body: QUESTION) }
      engine = Burl::Bell.new(db.db, notes)
      memo = Burl::Bell::Memo.new(db, engine)
      seen = Burl::Seen.new(db.db, notes)
      partial = memo.summary(seen, nil, 1, nil) # one note scanned inline, three left for the job
      partial.open.should eq(1)                 # the fixture fired: the budget left work
      engine.unscanned.size.should eq(3)
      engine.absorb(Burl::Bell.scan_notes(db.db, engine.unscanned))
      memo.summary(seen, nil, 1, nil).open.should eq(4) # all four, once the scan landed
    end
  end

  # An in-memory notebook runs no commit hook, so the memo cannot see its
  # writes there, and computes every time.
  it "computes every time for an in-memory notebook" do
    db = Burl::Database.in_memory(File.tempname("bell-memo", ".burl"))
    begin
      notes = Burl::Notes.new(db.db)
      memo = Burl::Bell::Memo.new(db, Burl::Bell.new(db.db, notes))
      seen = Burl::Seen.new(db.db, notes)
      memo.summary(seen)
      id = notes.create(nil, "Q", body: QUESTION).id
      memo.summary(seen).open.should eq(1)
      notes.set_body(id, "plain")
      memo.summary(seen).open.should eq(0)
      memo.computed.should eq(3)
    ensure
      db.close
    end
  end
end

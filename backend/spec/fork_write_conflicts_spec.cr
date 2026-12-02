require "./spec_helper"

# Plan 2052 PHONEQUEUE P1: a fork carries its notes' unanswered write
# conflicts, so the phone answers what home owes. Answered rows, and rows
# on notes the fork leaves out, stay home's.

# One collision on line `row` of note `id`: both sides add something after
# a shared prefix, the shape that always collides
# (`write_conflicts_spec.cr`'s `collide!` says why).
private def fwc_collide!(notes : Burl::Notes, id : Int64, row : Int32, mine : String, theirs : String) : Nil
  base = notes.blocks.of(id)
  buffer = base.map { |block| {block.stable_id.as(String?), block.text} }
  buffer[row] = {buffer[row][0], mine}
  notes.blocks.set_text(base[row].stable_id, theirs)
  notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
end

private def fwc_reading(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

describe "Burl::Fork and write conflicts" do
  it "carries each carried line's unanswered conflicts, and nothing answered or left out" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      plan = notes.create(nil, "Plan", body: "one\ntwo\nthree").id
      other = notes.create(nil, "Other", body: "kept home").id
      fwc_collide!(notes, plan, 0, "one, mine", "one, theirs")
      fwc_collide!(notes, plan, 1, "two, mine", "two, theirs")
      fwc_collide!(notes, plan, 2, "three, mine", "three, theirs")
      fwc_collide!(notes, other, 0, "kept home, mine", "kept home, theirs")
      # The third line answered at home: its row is home's record.
      Burl::WriteConflicts.resolve_line!(home, notes.blocks.of(plan)[2].stable_id,
        Burl::WriteConflicts::Resolution::Mine)
      home.save
      home_rows = Burl::WriteConflicts.pending(home).select { |r| r.note_title == "Plan" }
      home_rows.size.should eq(2)
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, plan, fork_path)
        fwc_reading(fork_path) do |fork|
          carried = Burl::WriteConflicts.pending(fork)
          carried.map { |r| {r.block_stable_id, r.base_text, r.mine_text, r.theirs_text, r.origin, r.created_at} }
            .should eq(home_rows.map { |r| {r.block_stable_id, r.base_text, r.mine_text, r.theirs_text, r.origin, r.created_at} })
          fork.db.scalar("SELECT count(*) FROM write_conflicts").as(Int64).should eq(2)
          fork.merkle.consistent?.should be_true
        end
      end
    end
  end
end

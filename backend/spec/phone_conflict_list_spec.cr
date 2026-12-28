require "./spec_helper"
require "../src/burl/phone_views"

# SLICE DROID-CONFLICT-BADGE: the conflicts the phone counts and lists, the
# desktop's set of them (`WriteConflicts.pending_count`). Helpers are
# prefixed `pcl_`, since every backend spec shares one binary.

# One collision on line `row` of note `id` (`write_conflicts_spec.cr`'s
# `collide!` says why this shape always collides).
private def pcl_collide!(notes : Burl::Notes, id : Int64, row : Int32) : Nil
  base = notes.blocks.of(id)
  buffer = base.map { |block| {block.stable_id.as(String?), block.text} }
  buffer[row] = {buffer[row][0], "#{base[row].text}, mine"}
  notes.blocks.set_text(base[row].stable_id, "#{base[row].text}, theirs")
  notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
end

# A copy holding a live note with two conflicts and an archived note with
# one, published. Yields the engine, the copy's path and the two ids.
private def pcl_phone(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    root = notes.create(nil, "Root", body: "")
    live = notes.create(root.id, "Live", body: "zero\none")
    old = notes.create(root.id, "Old", body: "aaa")
    pcl_collide!(notes, live.id, 1)
    pcl_collide!(notes, live.id, 0)
    pcl_collide!(notes, old.id, 0)
    notes.set_archived(old.id, true)
    home.save
    with_scratch_path do |path|
      Burl::Fork.write!(home, root.id, path)
      with_scratch_path(".pages") do |pages|
        previous_process = Burl::Attribution.process
        previous_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
        engine = Burl::PhoneEngine.open(path, "SM-S921U")
        begin
          engine.publish(pages)
          ids = [live, old].map do |n|
            engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", n.stable_id, as: Int64)
          end
          yield engine, path, ids[0], ids[1]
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

describe "the phone's conflicts (DROID-CONFLICT-BADGE)" do
  it "lists every note that owes an answer, the live one before the archived one" do
    pcl_phone do |engine, _path, _live, _old|
      listed = engine.conflicted
      listed.map { |n| {n.title, n.put_away, n.path} }.should eq([{"Live", false, ["Root"]}, {"Old", true, ["Root"]}])
      listed[0].lines.map { |l| {l.row, l.mine} }.should eq([{0, "zero, mine"}, {1, "one, mine"}])
    end
  end

  it "counts by path what the desktop's chip counts, the archived note's line included" do
    pcl_phone do |engine, path, _live, _old|
      engine.db.write_conflict_count.should eq(3)
      Burl::PhoneEngine.conflicts_at(path).should eq(3)
    end
  end

  it "is 0 by path for a path with no copy, and makes none" do
    with_scratch_path do |path|
      Burl::PhoneEngine.conflicts_at(path).should eq(0)
      File.exists?(path).should be_false
    end
  end

  it "gives a row for the archived note, which the tree leaves out" do
    pcl_phone do |engine, _path, live, old|
      engine.tree.map(&.id).should_not contain(old)
      engine.off_tree.map { |r| {r.id, r.conflicts, r.open} }.should eq([{old, 1, 0}])
      engine.off_tree.map(&.id).should_not contain(live)
    end
  end

  it "lands on the archived note and answers its conflict there" do
    pcl_phone do |engine, path, _live, _old|
      gone = engine.conflicted[1]
      landing = engine.land(gone.note_sid, gone.lines[0].line_sid).not_nil!
      File.exists?(File.join(engine.pages_dir.not_nil!, landing.page)).should be_true
      engine.answer_conflict(landing.note_id, gone.lines[0].line_sid, 1)
      engine.conflicted.map(&.title).should eq(["Live"])
      Burl::PhoneEngine.conflicts_at(path).should eq(2)
    end
  end
end

require "./spec_helper"
require "../src/burl/phone_conflicts"
require "../src/burl/phone_views"

# Plan 2052 PHONEQUEUE P4: the write conflicts libburl hands the app, in
# the desktop card's shape and order, and the answer given on the phone.
# Helpers are prefixed `pcf_`, since every backend spec shares one binary.

# One collision on line `row` of note `id`, the shape that always collides
# (`write_conflicts_spec.cr`'s `collide!` says why).
private def pcf_collide!(notes : Burl::Notes, id : Int64, row : Int32, mine : String, theirs : String) : Nil
  base = notes.blocks.of(id)
  buffer = base.map { |block| {block.stable_id.as(String?), block.text} }
  buffer[row] = {buffer[row][0], mine}
  notes.blocks.set_text(base[row].stable_id, theirs)
  notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
end

# Home's note "Review": line 0 clean, line 1 sent one version, line 2
# sent two. The phone's copy of it is open and published. Yields the
# engine, the copy's path, the note's id in the copy and its lines.
private def pcf_phone(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    review = notes.create(nil, "Review", body: "zero\none\ntwo")
    pcf_collide!(notes, review.id, 2, "two, mine", "two, first")
    pcf_collide!(notes, review.id, 1, "one, mine", "one, theirs")
    pcf_collide!(notes, review.id, 2, "two, mine again", "two, second")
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
          id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", review.stable_id, as: Int64)
          yield engine, path, id, lines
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

describe "write conflicts on the phone (libburl's half)" do
  it "lists each line owed an answer in note order, as the card reads" do
    pcf_phone do |engine, _path, id, lines|
      owed = engine.conflicts(id)
      owed.map { |c| {c.line, c.row, c.mine} }.should eq([{lines[1], 1, "one, mine"}, {lines[2], 2, "two, mine again"}])
      owed[0].before.should eq("one")
      owed[0].versions.map { |v| {v.number, v.text, v.origin} }.should eq([{1, "one, theirs", "saved"}])
      owed[1].versions.map { |v| {v.number, v.text} }.should eq([{1, "two, first"}, {2, "two, second"}])
      engine.conflict_counts.should eq({id => 2})
      expect_raises(Burl::PhoneEngine::Refused, /not in this copy/) { engine.conflicts(id + 1000) }
    end
  end

  it "keeps mine or takes a version, and each waits to go home" do
    pcf_phone do |engine, path, id, lines|
      page = engine.answer_conflict(id, lines[1], 0)
      File.exists?(page).should be_true
      engine.conflicts(id).map(&.line).should eq([lines[2]])
      engine.lines(id)[1][1].should eq("one, mine")
      Burl::PhoneEngine.pending_at(path).should be >= 1
      engine.answer_conflict(id, lines[2], 2)
      engine.conflicts(id).should be_empty
      engine.conflict_counts.should be_empty
      engine.lines(id)[2][1].should eq("two, second")
      # In row order, as the copy holds home's rows: line 2's first
      # version, line 1's, line 2's second. Taking version 2 supersedes 1.
      Burl::WriteConflicts.answers(engine.db.db).map { |a| {a.block_stable_id, a.resolution} }
        .should eq([{lines[2], "superseded"}, {lines[1], "mine"}, {lines[2], "theirs"}])
    end
  end

  # P5: the tree row carries the count the answers strip shows.
  it "counts each note's lines owed an answer in its tree row" do
    pcf_phone do |engine, _path, id, lines|
      engine.tree.find! { |r| r.id == id }.conflicts.should eq(2)
      engine.answer_conflict(id, lines[1], 0)
      engine.tree.find! { |r| r.id == id }.conflicts.should eq(1)
    end
  end

  it "refuses a line with nothing owed and a version not sent, writing nothing" do
    pcf_phone do |engine, path, id, lines|
      before = Burl::PhoneEngine.pending_at(path)
      expect_raises(Burl::PhoneEngine::Refused, /no write conflict waiting/) { engine.answer_conflict(id, lines[0], 0) }
      expect_raises(Burl::PhoneEngine::Refused, /not sent a version 2/) { engine.answer_conflict(id, lines[1], 2) }
      Burl::PhoneEngine.pending_at(path).should eq(before)
      engine.conflicts(id).size.should eq(2)
    end
  end

  it "writes nothing and keeps the line owed when the copy may not be written" do
    pcf_phone do |engine, _path, id, lines|
      engine.db.db.exec("CREATE TABLE intruder (x)")
      {0, 1}.each do |version|
        expect_raises(Burl::UnknownSchemaRefused) { engine.answer_conflict(id, lines[1], version) }
      end
      engine.conflicts(id).map(&.line).should eq([lines[1], lines[2]])
      engine.lines(id)[1][1].should eq("one, mine")
    end
  end
end

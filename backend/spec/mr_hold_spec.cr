require "./spec_helper"
require "../src/burl/cli"

# Plan 280, SLICE MR-HOLD (note 1065, Revision 1 of 2026-12-07): a drain
# becomes a proposal. Clean items land on arrival; contested ones wait as
# rows of one open proposal, which closes when its last row is answered.
# Helpers are prefixed `mrh_`, since every backend spec shares one binary.

private def mrh_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } || raise "no note titled #{title.inspect}"
end

private def mrh_lines(db : Burl::Database, title : String) : Array(String)
  Burl::Blocks.new(db.db).of(mrh_note(db, title).id).map(&.text)
end

private def mrh_line(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(mrh_note(db, title).id)[index].stable_id
end

private def mrh_set(db : Burl::Database, title : String, index : Int32, text : String) : Nil
  Burl::Blocks.new(db.db).set_text(mrh_line(db, title, index), text)
end

private def mrh_move(db : Burl::Database, title : String, from : Int32, to : Int32) : Nil
  blocks = Burl::Blocks.new(db.db)
  rows = blocks.of(mrh_note(db, title).id)
  moving = rows[from]
  rest = rows.reject { |row| row.stable_id == moving.stable_id }
  blocks.reorder(moving.stable_id, after: to.zero? ? nil : rest[to - 1].ordinal, before: rest[to]?.try(&.ordinal))
end

# Home with Alpha ("one", "two", "three") and Beta, and one published copy.
private def mrh_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "untouched")
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def mrh_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy
  ensure
    copy.save
    copy.close
  end
end

private def mrh_pinned?(db : Burl::Database, name : String) : Bool
  !db.merkle.root_hash_named(name).nil?
end

describe "MR-HOLD: a drain is a proposal (plan 280, note 1065)" do
  it "leaves nothing open for a drain with nothing contested, and says so" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 0, "one, on the road") }
      result = home.import_from!(copy_path)
      result.conflict_count.should eq(0)
      id = result.import_id.not_nil!
      Burl::Drains.state_of(home.db, id).should eq("accepted")
      Burl::Proposals.open(home).should be_empty
      result.reply.should eq("accepted #{result.note_count}, waiting 0 (proposal #{id})")
      mrh_lines(home, "Alpha").first.should eq("one, on the road")
    end
  end

  it "keeps a contested line home's, applies the rest, and holds one open proposal with one row" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) do |copy|
        mrh_set(copy, "Alpha", 0, "one, the copy's")
        mrh_set(copy, "Beta", 0, "clean change")
      end
      mrh_set(home, "Alpha", 0, "one, home's")
      result = home.import_from!(copy_path)
      id = result.import_id.not_nil!
      result.conflict_count.should eq(1)
      mrh_lines(home, "Alpha").first.should eq("one, home's")
      mrh_lines(home, "Beta").first.should eq("clean change")
      open = Burl::Proposals.open(home)
      open.map(&.import_id).should eq([id])
      open.first.waiting.should eq(1)
      Burl::Drains.state_of(home.db, id).should eq("open")
      result.reply.should eq("accepted #{result.note_count}, waiting 1 (proposal #{id})")
    end
  end

  it "lands the copy's line on accept, and closes the proposal and drops its two pins" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 0, "one, the copy's") }
      mrh_set(home, "Alpha", 0, "one, home's")
      id = home.import_from!(copy_path).import_id.not_nil!
      mrh_pinned?(home, "import:#{id}:base").should be_true
      mrh_pinned?(home, "import:#{id}:theirs").should be_true
      row = Burl::Conflicts.pending(home).first
      Burl::Proposals.accept!(home, row.id)
      mrh_lines(home, "Alpha").first.should eq("one, the copy's")
      Burl::Drains.state_of(home.db, id).should eq("accepted")
      Burl::Proposals.open(home).should be_empty
      mrh_pinned?(home, "import:#{id}:base").should be_false
      mrh_pinned?(home, "import:#{id}:theirs").should be_false
    end
  end

  it "keeps home's line on decline, records it, and never offers it again" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 0, "one, the copy's") }
      mrh_set(home, "Alpha", 0, "one, home's")
      id = home.import_from!(copy_path).import_id.not_nil!
      Burl::Proposals.decline!(home, Burl::Conflicts.pending(home).first.id)
      mrh_lines(home, "Alpha").first.should eq("one, home's")
      Burl::Conflicts.pending(home).should be_empty
      Burl::Drains.state_of(home.db, id).should eq("accepted")
      home.import_report(copy_path).conflict_count.should eq(0)
    end
  end

  # MR-PANE (note 1068) inverted this on purpose: I3 now waits as one
  # `order` row. Theirs takes the copy's order, Mine keeps home's.
  it "asks lines both sides reordered as one order row, home's order kept until it is answered (I3)" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_move(copy, "Alpha", 2, 0) } # three one two
      mrh_move(home, "Alpha", 1, 0)                                # two one three
      result = home.import_from!(copy_path)
      result.reorders_declined.should eq(0)
      result.conflict_count.should eq(1)
      mrh_lines(home, "Alpha").should eq(%w[two one three])
      row = Burl::Conflicts.pending(home).first
      {row.order?, row.mine_text, row.theirs_text}.should eq({true, "two\none\nthree", "three\none\ntwo"})
      Burl::Proposals.accept!(home, row.id)
      mrh_lines(home, "Alpha").should eq(%w[three one two])
    end
  end

  it "reads an order row, refuses Edited on it, and takes the copy's order on accept" do
    with_test_db do |home|
      sid = Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo\nthree").stable_id
      home.save
      base = home.merkle.note_object_hashes(sid)
      mrh_move(home, "Alpha", 2, 0) # three one two: the copy's
      home.save
      theirs = (home.merkle.note_object_hashes(sid) - base).first
      mrh_move(home, "Alpha", 1, 0) # one three two
      mrh_move(home, "Alpha", 0, 2) # three two one ... then home's own
      home.save
      mine = (home.merkle.note_object_hashes(sid) - base - [theirs]).last
      live = home.merkle.root_hash_named("live").not_nil!
      home.db.using_connection do |conn|
        Burl::Drains.start!(conn, "order-drain", nil, live, live, live, carries_attachments: false)
        Burl::Conflicts.queue!(conn, "order-drain", [Burl::Import::Conflict.new(sid,
          "#{Burl::Conflicts::ORDER_PREFIX}#{sid}", base.first, mine, theirs, "order", kind: Burl::Conflicts::ORDER_KIND)])
      end
      row = Burl::Conflicts.pending(home).first
      row.order?.should be_true
      row.theirs_text.should eq("three\none\ntwo")
      expect_raises(Burl::Conflicts::Error, /order conflict/) do
        Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Edited, "anything")
      end
      Burl::Proposals.accept!(home, row.id)
      mrh_lines(home, "Alpha").should eq(%w[three one two])
    end
  end

  it "queues an edit to a note archived at home (#538) instead of applying it" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 1, "two, edited on the road") }
      Burl::Archive.archive!(Burl::Notes.new(home.db), mrh_note(home, "Alpha").id)
      mrh_note(home, "Alpha").archived?.should be_true
      result = home.import_from!(copy_path)
      result.conflict_count.should eq(1)
      mrh_lines(home, "Alpha")[1].should eq("two")
      row = Burl::Conflicts.pending(home).first
      row.kind.should eq("archived_edit")
      Burl::Proposals.accept!(home, row.id)
      mrh_lines(home, "Alpha")[1].should eq("two, edited on the road")
      mrh_note(home, "Alpha").archived?.should be_true
    end
  end

  it "queues an edit to a note in Deleted at home the same way" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 1, "two, edited on the road") }
      Burl::Notes.new(home.db).mark_deleted!(mrh_note(home, "Alpha").id)
      result = home.import_from!(copy_path)
      result.conflict_count.should eq(1)
      Burl::Conflicts.pending(home).first.kind.should eq("archived_edit")
      mrh_lines(home, "Alpha")[1].should eq("two")
    end
  end

  # Paul, REVIEW 2332 Q3 (2026-12-07): taking the copy's edit to a held
  # note writes the line and leaves the note where you put it. Theirs does
  # not bring it back out of Deleted, or out of the archive.
  it "writes Theirs into a note in Deleted and leaves it in Deleted (2332 Q3)" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 1, "two, edited on the road") }
      notes = Burl::Notes.new(home.db)
      Burl::Deleted.trash!(notes, mrh_note(home, "Alpha").id)
      section = notes.deleted_section!.id
      home.import_from!(copy_path)
      row = Burl::Conflicts.pending(home).first
      row.kind.should eq("archived_edit")
      Burl::Proposals.accept!(home, row.id)
      mrh_lines(home, "Alpha")[1].should eq("two, edited on the road")
      alpha = mrh_note(home, "Alpha")
      {alpha.deleted?, alpha.archived?, alpha.parent_id}.should eq({true, false, section})
    end
  end

  it "leaves a note archived and then deleted both, when Theirs is taken (2332 Q3)" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 1, "two, edited on the road") }
      notes = Burl::Notes.new(home.db)
      Burl::Archive.archive!(notes, mrh_note(home, "Alpha").id)
      Burl::Deleted.trash!(notes, mrh_note(home, "Alpha").id)
      home.import_from!(copy_path)
      Burl::Proposals.accept!(home, Burl::Conflicts.pending(home).first.id)
      mrh_lines(home, "Alpha")[1].should eq("two, edited on the road")
      alpha = mrh_note(home, "Alpha")
      {alpha.deleted?, alpha.archived?}.should eq({true, true})
    end
  end

  it "names the other open proposal when two change the same line" do
    with_test_db do |home|
      with_scratch_path do |first_path|
        with_scratch_path do |second_path|
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo\nthree")
          home.save
          home.publish_copy_to(first_path)
          home.publish_copy_to(second_path)
          mrh_copy(first_path) { |copy| mrh_set(copy, "Alpha", 0, "one, first copy") }
          mrh_copy(second_path) { |copy| mrh_set(copy, "Alpha", 0, "one, second copy") }
          mrh_set(home, "Alpha", 0, "one, home's")
          first = home.import_from!(first_path).import_id.not_nil!
          second = home.import_from!(second_path).import_id.not_nil!
          open = Burl::Proposals.open(home).to_h { |p| {p.import_id, p} }
          open[first].overlaps.should eq([second])
          open[second].overlaps.should eq([first])
        end
      end
    end
  end

  it "supersedes an open proposal with the same copy's next drain, planned from its base, keeping a decided item" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) do |copy|
        mrh_set(copy, "Alpha", 0, "one, the copy's")
        mrh_set(copy, "Alpha", 2, "three, the copy's")
      end
      mrh_set(home, "Alpha", 0, "one, home's")
      mrh_set(home, "Alpha", 2, "three, home's")
      first = home.import_from!(copy_path).import_id.not_nil!
      declined = Burl::Conflicts.pending(home).find { |row| row.theirs_text == "one, the copy's" }.not_nil!
      Burl::Proposals.decline!(home, declined.id)

      mrh_copy(copy_path) { |copy| mrh_set(copy, "Beta", 0, "later") }
      second = home.import_from!(copy_path).import_id.not_nil!
      Burl::Drains.state_of(home.db, first).should eq("superseded")
      Burl::Drains.superseded_by(home.db, first).should eq(second)
      waiting = Burl::Conflicts.pending(home)
      waiting.map(&.theirs_text).should eq(["three, the copy's"])
      waiting.first.import_id.should eq(second)
      mrh_lines(home, "Alpha").should eq(["one, home's", "two", "three, home's"])
      mrh_lines(home, "Beta").first.should eq("later")
    end
  end

  # Paul, REVIEW 2332 Q1 and its redrawn frames (2026-12-07): the earlier
  # arrival stays listed, closed, and opens read-only with what it still
  # had waiting and what was answered on it. The copy edits line 2 again
  # before it arrives again, so each arrival asks a different text.
  it "keeps the earlier arrival closed, with what it had waiting and what was answered on it (2332 Q1)" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) do |copy|
        mrh_set(copy, "Alpha", 0, "one, the copy's")
        mrh_set(copy, "Alpha", 2, "three, at 10:51")
      end
      mrh_set(home, "Alpha", 0, "one, home's")
      mrh_set(home, "Alpha", 2, "three, home's")
      first = home.import_from!(copy_path).import_id.not_nil!
      declined = Burl::Conflicts.pending(home).find! { |row| row.theirs_text == "one, the copy's" }
      Burl::Proposals.decline!(home, declined.id)
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 2, "three, at 11:20") }
      second = home.import_from!(copy_path).import_id.not_nil!

      closed = Burl::Proposals.closed(home)
      closed.map { |c| {c.import_id, c.replaced_by} }.should eq([{first, second}])
      started = Burl::Drains.all(home.db).to_h { |d| {d.import_id, d.started_at} }
      {closed.first.arrived_at, closed.first.replaced_at}.should eq({started[first], started[second]})

      kept = Burl::Conflicts.closed(home, first)
      kept.map { |row| {row.theirs_text, row.mine_text} }.should eq([{"three, at 10:51", "three, home's"}])
      Burl::Conflicts.decided(home, first).map { |d| {d.note_title, d.resolution} }.should eq([{"Alpha", "mine"}])
      Burl::Conflicts.decided(home, second).map(&.resolution).should eq(["mine"])

      Burl::Conflicts.pending(home).map { |row| {row.import_id, row.theirs_text} }.should eq([{second, "three, at 11:20"}])
      Burl::Conflicts.pending_count(home).should eq(1)
      Burl::Proposals.open(home).map(&.import_id).should eq([second])
      expect_raises(Burl::Conflicts::Error, /no unresolved conflict/) { Burl::Proposals.accept!(home, kept.first.id) }
    end
  end

  it "shows a closed row's mine as it was when the arrival asked, not as home is now (2332 Q1)" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 2, "three, at 10:51") }
      mrh_set(home, "Alpha", 2, "three, home's")
      first = home.import_from!(copy_path).import_id.not_nil!
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 2, "three, at 11:20") }
      home.import_from!(copy_path)
      mrh_set(home, "Alpha", 2, "three, home's, later")
      Burl::Conflicts.closed(home, first).map(&.mine_text).should eq(["three, home's"])
      Burl::Conflicts.pending(home).map(&.mine_text).should eq(["three, home's, later"])
    end
  end

  it "still reads a closed row after a compaction (2332 Q1)" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 2, "three, at 10:51") }
      mrh_set(home, "Alpha", 2, "three, home's")
      first = home.import_from!(copy_path).import_id.not_nil!
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 2, "three, at 11:20") }
      home.import_from!(copy_path)
      home.compact!(history_keep: 0, history_max_age_days: 0, consumed_keep_days: 0)
      Burl::Conflicts.closed(home, first).map { |row| {row.base_text, row.theirs_text} }.should eq([{"three", "three, at 10:51"}])
    end
  end

  it "lists a NULL-state row an older build left, once the file is reopened" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 0, "one, the copy's") }
      mrh_set(home, "Alpha", 0, "one, home's")
      id = home.import_from!(copy_path).import_id.not_nil!
      home.db.exec("UPDATE imports SET state = NULL WHERE import_id = ?", id)
      path = home.path
      home.save
      reopened = Burl::Database.open(path)
      begin
        Burl::Proposals.open(reopened).map(&.import_id).should eq([id])
      ensure
        reopened.close
      end
    end
  end
end

describe "MR-HOLD on the command line (plan 280, note 1065)" do
  it "says what arrived and what waits on merge, and lists the open proposal" do
    mrh_fork do |home, copy_path|
      mrh_copy(copy_path) { |copy| mrh_set(copy, "Alpha", 0, "one, the copy's") }
      mrh_set(home, "Alpha", 0, "one, home's")
      home.save
      path = home.path
      home.close
      merged = IO::Memory.new
      Burl::CLI.run(["merge", path, copy_path], merged, IO::Memory.new).should eq(Burl::CLI::CONFLICTS)
      reply = merged.to_s.lines.find! { |line| line.starts_with?("accepted ") }
      id = reply.match(/\(proposal ([0-9a-f]+)\)\z/).not_nil![1]
      reply.should match(/\Aaccepted \d+, waiting 1 \(proposal #{id}\)\z/)
      listed = IO::Memory.new
      Burl::CLI.run(["proposals", path], listed, IO::Memory.new).should eq(Burl::CLI::OK)
      reopened = Burl::Database.open(path)
      copy_id = begin
        Burl::Drains.open(reopened.db).first[1].not_nil!
      ensure
        reopened.close
      end
      listed.to_s.should eq("#{id}  copy #{copy_id}  waiting 1\n")
    end
  end
end

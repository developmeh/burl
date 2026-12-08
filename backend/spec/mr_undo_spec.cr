require "./spec_helper"
require "../src/burl/cli"

# Plan 280, SLICE MR-UNDO (note 1066; ADR-0071): Undo on one answered
# item puts back what that answer changed and nothing else (Paul, REVIEW
# 2339 Q1), and Undo them takes the whole arrival back (2339 Q2). Helpers
# are prefixed `mru_`, since every backend spec shares one binary.

private def mru_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } || raise "no note titled #{title.inspect}"
end

private def mru_lines(db : Burl::Database, title : String) : Array(String)
  Burl::Blocks.new(db.db).of(mru_note(db, title).id).map(&.text)
end

private def mru_set(db : Burl::Database, title : String, index : Int32, text : String) : Nil
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(mru_note(db, title).id)[index].stable_id, text)
end

# Home with Alpha ("one", "two", "three") and Beta, and one published copy.
private def mru_fork(&)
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

# Home with Alpha holding x.bin, published after it was attached.
private def mru_attached(bytes : Bytes, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      alpha = Burl::Notes.new(home.db).create(nil, "Alpha", body: "one").id
      files = Burl::Attachments.new(home.db)
      files.add(alpha, "x.bin", bytes)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path, files, alpha
    end
  end
end

private def mru_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy
  ensure
    copy.save
    copy.close
  end
end

# Both sides edit Alpha's first and last lines, so two items wait.
private def mru_two_waiting(home : Burl::Database, copy_path : String) : String
  mru_copy(copy_path) do |copy|
    mru_set(copy, "Alpha", 0, "one, the copy's")
    mru_set(copy, "Alpha", 2, "three, the copy's")
  end
  mru_set(home, "Alpha", 0, "one, home's")
  mru_set(home, "Alpha", 2, "three, home's")
  home.import_from!(copy_path).import_id.not_nil!
end

private def mru_row(home : Burl::Database, theirs : String) : Burl::Conflicts::Pending
  Burl::Conflicts.pending(home).find! { |row| row.theirs_text == theirs }
end

private MRU_HOME = Burl::Attribution::Writer.new("paul", "ui", "laptop")
private MRU_COPY = Burl::Attribution::Writer.new("paul", "ui", "phone")

# Sets line 0 of `note` to `text` as `writer`, through an attributed
# write that keeps the line's id (`mru_set` records no writer).
private def mru_edit_as(db : Burl::Database, writer : Burl::Attribution::Writer, note : Int64, text : String) : Nil
  notes = Burl::Notes.new(db.db, writer: writer)
  base = notes.blocks.of(note)
  lines = base.map { |block| {block.stable_id.as(String?), block.text} }
  lines[0] = {lines[0][0], text}
  notes.merge_body_lines(note, lines, base, Burl::Blocks::Side::Mine)
end

# The host line 0's author card names, or nil for no card.
private def mru_card_host(db : Burl::Database, note : Int64) : String?
  block = Burl::Blocks.new(db.db).of(note)[0]
  Burl::Attribution.line_author(db.db, block.stable_id, block.text, block.rich_spans).try(&.host)
end

describe "Undo on one answered item (MR-UNDO, ADR-0071; Paul, 2339 Q1)" do
  it "puts back the line, asks again, and leaves the rest of the notebook alone" do
    mru_fork do |home, copy_path|
      id = mru_two_waiting(home, copy_path)
      row = mru_row(home, "one, the copy's")
      Burl::Proposals.accept!(home, row.id)
      mru_set(home, "Beta", 0, "written after the answer")
      mru_set(home, "Alpha", 1, "two, written after the answer")

      Burl::Proposals.undo!(home, row.id)
      mru_lines(home, "Alpha").should eq(["one, home's", "two, written after the answer", "three, home's"])
      mru_lines(home, "Beta").should eq(["written after the answer"])
      Burl::Conflicts.pending(home).map(&.theirs_text).sort.should eq(["one, the copy's", "three, the copy's"])
      Burl::Proposals.open(home).map(&.import_id).should eq([id])
    end
  end

  it "leaves a later answer standing when an earlier one is undone" do
    mru_fork do |home, copy_path|
      mru_two_waiting(home, copy_path)
      first = mru_row(home, "one, the copy's")
      later = mru_row(home, "three, the copy's")
      Burl::Proposals.accept!(home, first.id)
      Burl::Proposals.accept!(home, later.id)
      Burl::Proposals.undo!(home, first.id)
      mru_lines(home, "Alpha").should eq(["one, home's", "two", "three, the copy's"])
      Burl::Conflicts.pending(home).map(&.id).should eq([first.id])
    end
  end

  it "opens the proposal again when the undone answer had closed it, and clears who answered" do
    mru_fork do |home, copy_path|
      id = mru_two_waiting(home, copy_path)
      rows = Burl::Conflicts.pending(home)
      rows.each { |row| Burl::Proposals.decline!(home, row.id) }
      Burl::Drains.state_of(home.db, id).should eq("accepted")
      Burl::Proposals.undo!(home, rows.first.id)
      Burl::Drains.state_of(home.db, id).should eq("open")
      home.merkle.root_hash_named("import:#{id}:base").should_not be_nil
      decided = home.db.query_one("SELECT decided_by IS NULL AND resolution IS NULL FROM merge_conflicts WHERE id = ?",
        rows.first.id, as: Bool)
      decided.should be_true
      mru_lines(home, "Alpha").should eq(["one, home's", "two", "three, home's"])
    end
  end

  it "puts back a line someone typed in Edit..." do
    mru_fork do |home, copy_path|
      mru_two_waiting(home, copy_path)
      row = mru_row(home, "three, the copy's")
      Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Edited, "three, typed")
      mru_lines(home, "Alpha")[2].should eq("three, typed")
      Burl::Proposals.undo!(home, row.id)
      mru_lines(home, "Alpha")[2].should eq("three, home's")
    end
  end

  # Plan 2184, DRAIN-AUTHOR (closed 2026-12-08): Undo writes the old text
  # back through `Blocks#set_text` and records no writer, so the card it
  # shows is the old text's own row, still there. Nothing else pins it.
  it "puts back the author card with the line" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        alpha = Burl::Notes.new(home.db, writer: MRU_HOME).create(nil, "Alpha", body: "one\ntwo").id
        home.save
        home.publish_copy_to(copy_path)
        mru_copy(copy_path) { |copy| mru_edit_as(copy, MRU_COPY, alpha, "one, the copy's") }
        mru_edit_as(home, MRU_HOME, alpha, "one, home's")
        home.import_from!(copy_path)
        row = mru_row(home, "one, the copy's")
        mru_card_host(home, alpha).should eq("laptop")
        Burl::Proposals.accept!(home, row.id)
        mru_card_host(home, alpha).should_not eq("laptop")
        Burl::Proposals.undo!(home, row.id)
        mru_lines(home, "Alpha")[0].should eq("one, home's")
        mru_card_host(home, alpha).should eq("laptop")
      end
    end
  end

  it "is not allowed once the line changed after the answer, and changes nothing" do
    mru_fork do |home, copy_path|
      mru_two_waiting(home, copy_path)
      row = mru_row(home, "one, the copy's")
      Burl::Proposals.accept!(home, row.id)
      mru_set(home, "Alpha", 0, "one, changed since")
      ex = expect_raises(Burl::Conflicts::UndoNotAllowed) { Burl::Proposals.undo!(home, row.id) }
      ex.reason.should eq("Alpha changed after your answer. Undo is not allowed.")
      mru_lines(home, "Alpha")[0].should eq("one, changed since")
      Burl::Conflicts.pending(home).map(&.id).should_not contain(row.id)
    end
  end

  it "puts back a title the copy's answer changed" do
    mru_fork do |home, copy_path|
      mru_copy(copy_path) { |copy| Burl::Notes.new(copy.db).rename(mru_note(copy, "Beta").id, "Beta, the copy's") }
      Burl::Notes.new(home.db).rename(mru_note(home, "Beta").id, "Beta, home's")
      home.import_from!(copy_path)
      row = Burl::Conflicts.pending(home).find!(&.scalar?)
      Burl::Proposals.accept!(home, row.id)
      mru_note(home, "Beta, the copy's")
      Burl::Proposals.undo!(home, row.id)
      mru_note(home, "Beta, home's")
    end
  end

  # MR-PANE part 2: an answer carried to the copy's newer arrival is a
  # copied row; its Undo finds the original answer's pins by its marker.
  it "undoes an answer carried to the copy's newer arrival" do
    mru_fork do |home, copy_path|
      first = mru_two_waiting(home, copy_path)
      row = mru_row(home, "one, the copy's")
      Burl::Proposals.accept!(home, row.id)
      mru_copy(copy_path) { |copy| mru_set(copy, "Alpha", 2, "three, again") }
      second = home.import_from!(copy_path).import_id.not_nil!
      Burl::Drains.state_of(home.db, first).should eq("superseded")
      carried = Burl::Conflicts.decided(home, second).find! { |d| d.resolution == "theirs" }
      carried.id.should_not eq(row.id)
      Burl::Proposals.undo!(home, carried.id)
      mru_lines(home, "Alpha")[0].should eq("one, home's")
      Burl::Conflicts.pending(home).map { |p| {p.import_id, p.theirs_text} }.sort.should eq(
        [{second, "one, the copy's"}, {second, "three, again"}].sort)
    end
  end

  it "is not allowed once the answer's history is no longer kept" do
    mru_fork do |home, copy_path|
      mru_two_waiting(home, copy_path)
      row = mru_row(home, "one, the copy's")
      Burl::Proposals.accept!(home, row.id)
      sleep 2.milliseconds
      Burl::Conflicts.prune_undo!(home, 0).should eq(1)
      ex = expect_raises(Burl::Conflicts::UndoNotAllowed) { Burl::Proposals.undo!(home, row.id) }
      ex.reason.should eq("This answer's history is no longer kept. Undo is not allowed.")
      mru_lines(home, "Alpha")[0].should eq("one, the copy's")
    end
  end

  # burl-coordinator, 2026-12-07: an attachment answer keeps the bytes an
  # undo needs while its pins last, so attachments have no reason of their
  # own for an undo to be not allowed. One file small enough to embed, one
  # chunked.
  {16, Burl::Attachments::SQLAR_MAX_BYTES + 16}.each do |size|
    it "puts back home's file of #{size} bytes after Theirs, and Theirs can be taken again" do
      mru_attached(Bytes.new(size, 1_u8)) do |home, copy_path, files, alpha|
        mru_copy(copy_path) do |copy|
          theirs = Burl::Attachments.new(copy.db)
          theirs.replace(theirs.list(mru_note(copy, "Alpha").id).find! { |a| a.filename == "x.bin" }, Bytes.new(size, 3_u8))
        end
        files.replace(files.list(alpha).find! { |a| a.filename == "x.bin" }, Bytes.new(size, 2_u8))
        home.save
        home.import_from!(copy_path)
        row = Burl::Conflicts.pending(home).find! { |p| p.attachment == "x.bin" }
        read = -> { files.open_bytes(files.list(alpha).find! { |a| a.filename == "x.bin" }) }

        Burl::Proposals.accept!(home, row.id)
        read.call.should eq(Bytes.new(size, 3_u8))
        Burl::Proposals.undo!(home, row.id)
        read.call.should eq(Bytes.new(size, 2_u8))
        Burl::Proposals.accept!(home, row.id)
        read.call.should eq(Bytes.new(size, 3_u8))
        Burl::Proposals.undo!(home, row.id)
        Burl::Proposals.decline!(home, row.id)
        Burl::Proposals.undo!(home, row.id)
        Burl::Conflicts.pending(home).find! { |p| p.attachment == "x.bin" }.attachment_theirs.not_nil!.present.should be_true
        read.call.should eq(Bytes.new(size, 2_u8))
      end
    end
  end

  it "drops the kept bytes with the pins, once nothing else needs them" do
    mru_attached("base".to_slice) do |home, copy_path, files, alpha|
      mru_copy(copy_path) do |copy|
        theirs = Burl::Attachments.new(copy.db)
        theirs.replace(theirs.list(mru_note(copy, "Alpha").id).find! { |a| a.filename == "x.bin" }, "the copy's".to_slice)
      end
      files.replace(files.list(alpha).find! { |a| a.filename == "x.bin" }, "home's".to_slice)
      home.save
      home.import_from!(copy_path)
      Burl::Proposals.accept!(home, Burl::Conflicts.pending(home).first.id)
      kept = Burl::Attachments.file_count(home.db)
      sleep 2.milliseconds
      Burl::Conflicts.prune_undo!(home, 0)
      # The copy's bytes, parked, and home's, kept when Theirs replaced them.
      (kept - Burl::Attachments.file_count(home.db)).should eq(2)
    end
  end

  it "puts back the order of a note's lines after Theirs on an order row" do
    mru_fork do |home, _copy_path|
      sid = mru_note(home, "Alpha").stable_id
      before = home.merkle.root_hash_named("live").not_nil!
      home.db.using_connection do |conn|
        blocks = Burl::Blocks.new(conn)
        ids = blocks.of(mru_note(home, "Alpha").id).map(&.stable_id)
        mine = home.merkle.note_object_hashes(sid).last
        blocks.order!(mru_note(home, "Alpha").id, [ids[2], ids[0], ids[1]])
        theirs = home.merkle.note_object_hashes(sid).last
        blocks.order!(mru_note(home, "Alpha").id, ids)
        Burl::Drains.start!(conn, "order-drain", nil, before, before, before, carries_attachments: false)
        Burl::Conflicts.queue!(conn, "order-drain", [Burl::Import::Conflict.new(sid,
          "#{Burl::Conflicts::ORDER_PREFIX}#{sid}", mine, mine, theirs, "order", kind: Burl::Conflicts::ORDER_KIND)])
      end
      row = Burl::Conflicts.pending(home).first
      Burl::Proposals.accept!(home, row.id)
      mru_lines(home, "Alpha").should eq(%w[three one two])
      Burl::Proposals.undo!(home, row.id)
      mru_lines(home, "Alpha").should eq(%w[one two three])
    end
  end

  # burl-coordinator, 2026-12-07: answers must not crowd History, which
  # keeps its newest 200 points.
  it "answers 120 items and compacts without changing History" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        lines = (1..120).map { |i| "line #{i}" }
        Burl::Notes.new(home.db).create(nil, "Many", body: lines.join("\n"))
        home.save
        home.publish_copy_to(copy_path)
        mru_copy(copy_path) { |copy| 120.times { |i| mru_set(copy, "Many", i, "copy #{i}") } }
        120.times { |i| mru_set(home, "Many", i, "home #{i}") }
        home.save
        before = home.merkle.roots("history").map(&.name)
        home.import_from!(copy_path)
        during = home.merkle.roots("history").map(&.name)
        Burl::Conflicts.pending(home).size.should eq(120)
        Burl::Conflicts.pending(home).each { |row| Burl::Proposals.accept!(home, row.id) }
        home.merkle.roots("history").map(&.name).should eq(during)
        home.compact!
        home.merkle.roots("history").map(&.name).should eq(during)
        (during - before).size.should be <= 2
        home.merkle.roots("pin").count(&.name.starts_with?("undo:")).should eq(240)
      end
    end
  end
end

describe "Undo them, on a whole arrival (MR-UNDO, ADR-0071; Paul, 2339 Q2)" do
  it "takes the arrival back, the proposal leaves the list, and the copy's next arrival asks again" do
    mru_fork do |home, copy_path|
      mru_copy(copy_path) { |copy| mru_set(copy, "Beta", 0, "clean, the copy's") }
      id = mru_two_waiting(home, copy_path)
      mru_lines(home, "Beta").should eq(["clean, the copy's"])
      Burl::Proposals.undo_arrival!(home, id)
      mru_lines(home, "Beta").should eq(["untouched"])
      mru_lines(home, "Alpha").should eq(["one, home's", "two", "three, home's"])
      Burl::Proposals.open(home).should be_empty
      Burl::Drains.state_of(home.db, id).should eq("declined")
      Burl::Conflicts.pending(home).should be_empty

      home.import_from!(copy_path)
      mru_lines(home, "Beta").should eq(["clean, the copy's"])
      Burl::Conflicts.pending(home).size.should eq(2)
    end
  end

  it "is not allowed once another copy arrived after it, and changes nothing" do
    mru_fork do |home, copy_path|
      with_scratch_path do |other_path|
        home.publish_copy_to(other_path)
        id = mru_two_waiting(home, copy_path)
        mru_copy(other_path) { |copy| mru_set(copy, "Beta", 0, "from the other copy") }
        home.import_from!(other_path)
        live = home.merkle.root_hash_named("live")
        ex = expect_raises(Burl::Conflicts::UndoNotAllowed) { Burl::Proposals.undo_arrival!(home, id) }
        ex.reason.should eq("Another copy arrived after this one. Undo is not allowed.")
        home.merkle.root_hash_named("live").should eq(live)
        Burl::Drains.state_of(home.db, id).should eq("open")
      end
    end
  end
end

describe "MR-UNDO on the command line (ADR-0071)" do
  it "undoes an answer, and says why when it is not allowed" do
    mru_fork do |home, copy_path|
      mru_two_waiting(home, copy_path)
      row = mru_row(home, "one, the copy's")
      Burl::Proposals.accept!(home, row.id)
      mru_set(home, "Alpha", 0, "one, changed since")
      path = home.path
      home.save
      home.close
      err = IO::Memory.new
      Burl::CLI.run(["undo", path, row.id.to_s], IO::Memory.new, err).should eq(Burl::CLI::REFUSED)
      err.to_s.should eq("Alpha changed after your answer. Undo is not allowed.\n")
    end
  end
end

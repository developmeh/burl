require "./spec_helper"
require "../src/burl/mcp"

# Plan 1303, slice 2b (STALE-ARCHIVE): archiving a note closes its
# unanswered questions as stale (Paul, 2026-11-16: "Write stale at
# archive time"). The marks are written before the flag, in the same
# window; undoing the archive takes them back (coordinator, *Slice 2b
# readings ruled*); a note moved back out keeps them.
#
# Every fixture holds an answered and an invalid question beside the
# unanswered one, so a rule that marked every question would fail too.
#
# Each example's comment says what was predicted before it first ran.

private AS_BODY = <<-MD
  ## Open one? {single}

  - [ ] Yes
  - [ ] No

  ## Answered one? {single}

  - [x] Yes
  - [ ] No

  ## Invalid one? {single}

  - [x] Yes
  - [x] No
  MD

private def as_states(notes : Burl::Notes, id : Int64) : Array({String, BurlMd::State})
  BurlMd.questions(notes.find(id).not_nil!.body).map { |q| {q.title, q.state} }
end

describe "archiving closes open questions as stale (plan 1303, slice 2b)" do
  it "marks the unanswered question and leaves the answered and invalid ones word for word" do
    # Predicted: one heading gains " stale"; the other two headings and
    # every option line are unchanged.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Asks", format: "markdown", body: AS_BODY)
      archived = Burl::Archive.archive!(notes, note.id)

      notes.find(note.id).not_nil!.body.should eq(AS_BODY.sub("## Open one? {single}", "## Open one? {single stale}"))
      as_states(notes, note.id).should eq([
        {"Open one?", BurlMd::State::Stale},
        {"Answered one?", BurlMd::State::Answered},
        {"Invalid one?", BurlMd::State::Invalid},
      ])
      archived.marked.map { |m| {m.note_id, m.before, m.after} }
        .should eq([{note.id, "## Open one? {single}", "## Open one? {single stale}"}])
    end
  end

  it "keeps the heading's identity, so the line is the one an asker holds" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Asks", format: "markdown", body: AS_BODY)
      before = notes.blocks.of(note.id).map(&.stable_id)
      archived = Burl::Archive.archive!(notes, note.id)
      notes.blocks.of(note.id).map(&.stable_id).should eq(before)
      archived.marked.first.line.should eq(before.first)
    end
  end

  it "marks the questions of a folder's live descendants too" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder = notes.create(nil, "Folder", format: "markdown", body: "No questions here.")
      child = notes.create(folder.id, "Child", format: "markdown", body: AS_BODY)
      grandchild = notes.create(child.id, "Grandchild", format: "markdown", body: "## Deep? {multi}\n\n- [ ] a\n- [ ] b")
      archived = Burl::Archive.archive!(notes, folder.id)
      as_states(notes, child.id).first.should eq({"Open one?", BurlMd::State::Stale})
      as_states(notes, grandchild.id).should eq([{"Deep?", BurlMd::State::Stale}])
      archived.marked.map(&.note_id).sort.should eq([child.id, grandchild.id].sort)
      notes.find(folder.id).not_nil!.body.should eq("No questions here.")
    end
  end

  it "writes the marks before the flag" do
    # Predicted: a flagged note refuses a body write (ReadOnly), so an
    # archive that wrote its marks after the flag would raise rather than
    # succeed. It succeeds with the mark in the body, and the control
    # below shows the same write refused once the flag is set.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Asks", format: "markdown", body: AS_BODY)
      Burl::Archive.archive!(notes, note.id)
      notes.find(note.id).not_nil!.archived?.should be_true
      notes.find(note.id).not_nil!.body.should contain("{single stale}")
      # The control: a write after the flag is refused.
      expect_raises(Burl::ReadOnly::Refused) do
        notes.set_body(note.id, "after the flag")
      end
    end
  end

  it "writes nothing to a note with no unanswered question, nor to a non-markdown note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      done = notes.create(nil, "Done", format: "markdown", body: "## Answered? {single}\n\n- [x] Yes\n- [ ] No")
      todo = notes.create(nil, "Todo", format: "todotxt", body: "## Looks? {single}\n- [ ] Yes\n- [ ] No")
      [done, todo].each do |n|
        body = notes.find(n.id).not_nil!.body
        Burl::Archive.archive!(notes, n.id).marked.should be_empty
        notes.find(n.id).not_nil!.body.should eq(body)
      end
    end
  end

  it "is undone with the archive: Archive.reopen_marked! puts the lines back" do
    # The undo's half (coordinator, Slice 2b readings ruled). The UI's
    # undo calls this after it clears the flag.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Asks", format: "markdown", body: AS_BODY)
      archived = Burl::Archive.archive!(notes, note.id)
      notes.atomically do
        archived.flagged.each { |f| notes.set_archived(f, false) }
        Burl::Archive.reopen_marked!(notes, archived.marked)
      end
      notes.find(note.id).not_nil!.body.should eq(AS_BODY)
      as_states(notes, note.id).first.should eq({"Open one?", BurlMd::State::Unanswered})
    end
  end

  it "leaves a line alone on undo when it has changed since the archive" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Asks", format: "markdown", body: AS_BODY)
      archived = Burl::Archive.archive!(notes, note.id)
      notes.atomically do
        archived.flagged.each { |f| notes.set_archived(f, false) }
      end
      line = archived.marked.first.line
      notes.blocks.set_text(line, "## Open one, renamed? {single stale}")
      Burl::Archive.reopen_marked!(notes, archived.marked)
      notes.blocks.of(note.id).find! { |b| b.stable_id == line }.text.should eq("## Open one, renamed? {single stale}")
    end
  end

  it "keeps the marks when the note is moved back out of the Archive" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Asks", format: "markdown", body: AS_BODY)
      Burl::Archive.archive!(notes, note.id)
      notes.atomically do
        notes.move(note.id, nil, notes.next_sort_key(nil))
        notes.set_archived(note.id, false)
      end
      as_states(notes, note.id).first.should eq({"Open one?", BurlMd::State::Stale})
    end
  end

  it "lists the marked question under ?stale only when archived results are shown" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Asks", format: "markdown", body: AS_BODY)
      Burl::Archive.archive!(notes, note.id)
      stale = Burl::Search::Query.questions(Burl::Search::QuestionState::Stale)
      Burl::Search.run(notes, stale).sections.should be_empty
      shown = Burl::Search.run(notes, stale.copy_with(include_archived: true))
      shown.sections.flat_map(&.hit_lines).map(&.number).should eq([0])
    end
  end

  it "does the same through burl_note_archive" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Asks", format: "markdown", body: AS_BODY)
      tools = Burl::MCP::Tools.new(notes, db)
      tools.call("burl_note_archive", JSON.parse(%({"id":#{note.id}})))
      as_states(notes, note.id).first.should eq({"Open one?", BurlMd::State::Stale})
    end
  end
end

describe "archiving on one copy, drained into another (plan 1303, slice 2b)" do
  it "arrives with the note archived and its question stale, with no conflict" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        note = notes.create(nil, "Asks", format: "markdown", body: AS_BODY)
        home.save
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          cnotes = Burl::Notes.new(copy.db)
          Burl::Archive.archive!(cnotes, cnotes.all.find! { |n| n.stable_id == note.stable_id }.id)
        ensure
          copy.save
          copy.close
        end
        as_states(notes, note.id).first.should eq({"Open one?", BurlMd::State::Unanswered}) # the control

        home.import_from!(copy_path).conflict_count.should eq(0)
        notes.find(note.id).not_nil!.archived?.should be_true
        as_states(notes, note.id).first.should eq({"Open one?", BurlMd::State::Stale})
      end
    end
  end
end

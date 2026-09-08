require "./spec_helper"
require "../src/burl_ui/note_ref"

# The clipboard payload behind the tree menu's "Copy reference" entry
# (ticket #154), asserted byte for byte.
#
# This file is not a convenience: it is the *only* place the whole
# payload can be checked. The render harness gives every scenario a
# fresh `mktemp -d` for its `.burl` (see `ui/spec/render/harness.sh`),
# so `database:` carries a different path on every single run -- no
# golden PNG and no `.rules` line can ever state it.
# `context-menu-copy-reference` pastes the payload's *first* line into
# the rename field and asserts that, which proves the wiring end to end
# and covers exactly one of the three fields. The other two are here.
describe Burl::UI::NoteRef do
  describe ".clipboard_text" do
    it "names the tool namespace, the id, the database and the stable_id" do
      Burl::UI::NoteRef.clipboard_text(
        db_path: "/home/paul/Documents/untitled.burl",
        id: 6_i64,
        stable_id: "0de00000000000000000000000000006",
        title: "Second root note").should eq(<<-REF)
        burl note id 6 "Second root note"
        database: /home/paul/Documents/untitled.burl
        stable_id: 0de00000000000000000000000000006
        REF
    end

    # The property `App#clipboard_single_line` turns into a testable
    # one: a paste into a one-line field takes everything up to the
    # first newline, so the headline is what a rename field or a find
    # box receives. It has to be the line carrying the identifiers, or
    # the render scenario asserting it would be asserting a constant.
    it "puts the id and the title on the first line" do
      text = Burl::UI::NoteRef.clipboard_text(
        db_path: "/tmp/x.burl", id: 2_i64,
        stable_id: "0de00000000000000000000000000002", title: "Getting started")
      text.lines.first.should eq(%(burl note id 2 "Getting started"))
    end

    # No trailing newline, so pasting the block into a chat message does
    # not leave a blank line behind it -- and so `.lines` has exactly
    # the three entries the format promises rather than a fourth empty
    # one waiting to surprise whatever parses it.
    it "is exactly three lines, with no trailing newline" do
      text = Burl::UI::NoteRef.clipboard_text(
        db_path: "/tmp/x.burl", id: 1_i64,
        stable_id: "0de00000000000000000000000000001", title: "Welcome")
      text.ends_with?("\n").should be_false
      text.lines.size.should eq(3)
    end

    # A path with spaces in it needs no quoting and gets none: it runs
    # to the end of its own line, which is the whole reason the payload
    # is line-oriented rather than a single line of key=value pairs.
    it "leaves a path with spaces alone" do
      text = Burl::UI::NoteRef.clipboard_text(
        db_path: "/home/paul/My Notes/second brain.burl", id: 3_i64,
        stable_id: "0de00000000000000000000000000003", title: "Examples")
      text.lines[1].should eq("database: /home/paul/My Notes/second brain.burl")
    end

    # The identity every `burl_*` tool takes today, against a real row
    # rather than against numbers this spec chose: `Notes#create`
    # generates the `stable_id` itself and is the only thing that knows
    # its shape, so a change to `Notes.new_stable_id` should show up
    # here rather than only in a comment.
    it "describes a note the backend actually made" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(parent_id: nil, title: "Real note")
        text = Burl::UI::NoteRef.clipboard_text(
          db_path: db.path, id: note.id, stable_id: note.stable_id, title: note.title)
        text.lines[0].should eq(%(burl note id #{note.id} "Real note"))
        text.lines[1].should eq("database: #{db.path}")
        text.lines[2].should eq("stable_id: #{note.stable_id}")
        note.stable_id.should match(/\A[0-9a-f]{32}\z/)
      end
    end
  end

  # #481/#458's address half, which is the part that outlives the menu
  # it is reached from -- a link gets pasted into other people's notes
  # and read back months later, and that is what "semi perm" asks of it.
  describe ".link" do
    it "addresses the note by its stable_id" do
      Burl::UI::NoteRef.link("0de00000000000000000000000000002")
        .should eq("burl://note/0de00000000000000000000000000002")
    end

    # **The integer id must not appear**, and this is the assertion that
    # says why the two clipboard shapes are different functions rather
    # than one with a flag. `.clipboard_text` above carries the id, the
    # database path and the title on purpose, for a reader who wants to
    # check which note this is. A *link* carrying any of them breaks the
    # moment it leaves this machine -- the id is per-file, the path is
    # per-machine -- which is exactly when a link is worth having.
    it "carries neither the integer id nor a database path" do
      link = Burl::UI::NoteRef.link("0de00000000000000000000000000002")
      link.should_not contain("id 2")
      link.should_not contain(".burl")
      link.should_not contain("database")
    end

    # A real identity rather than the fixture's, so the shape is not
    # asserted only against a hand-written constant that happens to be
    # 32 characters.
    it "builds a followable link for a freshly created note" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(parent_id: nil, title: "Real note")
        Burl::UI::NoteRef.link(note.stable_id)
          .should eq("burl://note/#{note.stable_id}")
        note.stable_id.should match(/\A[0-9a-f]{32}\z/)
      end
    end
  end
end

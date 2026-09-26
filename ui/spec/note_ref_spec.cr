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

  # #458's reader. The writer above and this have to agree or a link
  # burl produced is a link burl cannot follow, which is the one bug
  # neither side can find alone.
  describe ".parse" do
    it "reads the note-level link the writer produces" do
      target = Burl::UI::NoteRef.parse(
        Burl::UI::NoteRef.link("0de00000000000000000000000000002")).should_not be_nil
      target.note_stable_id.should eq("0de00000000000000000000000000002")
      target.note_id.should be_nil
      target.line?.should be_false
    end

    it "reads a note addressed by its integer id" do
      target = Burl::UI::NoteRef.parse("burl://note/2").should_not be_nil
      target.note_id.should eq(2_i64)
      target.note_stable_id.should be_nil
    end

    it "reads a line addressed by number" do
      target = Burl::UI::NoteRef.parse("burl://note/2#L12").should_not be_nil
      target.line_number.should eq(12)
      target.line_stable_id.should be_nil
      target.line?.should be_true
    end

    it "reads a line addressed by block hash" do
      target = Burl::UI::NoteRef.parse(
        "burl://note/2#0de00000000000000000000000000004").should_not be_nil
      target.line_stable_id.should eq("0de00000000000000000000000000004")
      target.line_number.should be_nil
    end

    # Both ends take either spelling, which is the whole of what Paul
    # specified: "a note and a line number or line hash and a note hash
    # either one". All four combinations, because a grammar with two
    # independent choices is exactly where one combination gets missed.
    it "accepts every combination of the two spellings" do
      [
        "burl://note/0de00000000000000000000000000002",
        "burl://note/2",
        "burl://note/0de00000000000000000000000000002#L3",
        "burl://note/2#L3",
        "burl://note/0de00000000000000000000000000002#0de00000000000000000000000000004",
        "burl://note/2#0de00000000000000000000000000004",
      ].each do |url|
        Burl::UI::NoteRef.parse(url).should_not be_nil
      end
    end

    # **The formal ambiguity, pinned.** 32 decimal digits are also 32
    # hex characters. Hex wins, because every `stable_id` is 32 hex by
    # construction while a note id that large cannot be issued at all
    # (SQLite tops out nineteen digits short of it) -- so the integer
    # reading of this string has no instances and the hex reading always
    # does.
    it "reads 32 digits as an identity rather than as a number" do
      target = Burl::UI::NoteRef.parse(
        "burl://note/11111111111111111111111111111111").should_not be_nil
      target.note_stable_id.should eq("11111111111111111111111111111111")
      target.note_id.should be_nil
    end

    # Everything below returns nil rather than a partial answer. A
    # half-recognised link that resolved to *some* note is worse than
    # one that does nothing, because a jump to the wrong place looks
    # like a jump that worked.
    it "refuses anything that is not one of ours" do
      [
        "https://example.com",
        "burl://",
        "burl://note/",
        "burl://other/2",
        "burl:note/2",
        "x burl://note/2",
        "",
      ].each { |url| Burl::UI::NoteRef.parse(url).should be_nil }
    end

    # A spelling somebody will reasonably try, refused rather than
    # half-honoured: accepting it by ignoring the tail would resolve the
    # note and silently drop the line.
    it "refuses a path-shaped line address instead of dropping the line" do
      Burl::UI::NoteRef.parse("burl://note/2/line/4").should be_nil
    end

    # An unreadable fragment fails the whole address for the same
    # reason. "Take me to line 40" must not quietly become "take me to
    # the top of the note".
    it "refuses a fragment it cannot read rather than falling back to the note" do
      Burl::UI::NoteRef.parse("burl://note/2#nonsense").should be_nil
      Burl::UI::NoteRef.parse("burl://note/2#L").should be_nil
      Burl::UI::NoteRef.parse("burl://note/2#12").should be_nil
    end

    # 1-based on the way in, because that is what a person counting
    # lines means. `L0` says something impossible, so it fails rather
    # than meaning line 1.
    it "refuses line zero rather than clamping it" do
      Burl::UI::NoteRef.parse("burl://note/2#L0").should be_nil
      Burl::UI::NoteRef.parse("burl://note/2#L1").try(&.line_number).should eq(1)
    end

    # Uppercase hex is not a `stable_id`: `Notes.new_stable_id` produces
    # lowercase, so accepting both would mean two spellings of one
    # identity and a link that compares unequal to itself.
    it "does not accept uppercase hex as an identity" do
      Burl::UI::NoteRef.parse("burl://note/0DE00000000000000000000000000002").should be_nil
    end
  end

  # #458's line resolution, and the only place the **hash** spelling is
  # executed rather than merely parsed.
  #
  # A block `stable_id` is generated, so no render scenario can ever
  # contain one -- the demo fixture's note identities are literal
  # exactly so goldens can name them, and blocks have no equivalent.
  # That is why this arithmetic lives in a raylib-free module instead of
  # in `App`: here it can be resolved against identities a real `Blocks`
  # actually produced.
  describe ".line_index" do
    it "reads a line number as a 0-based index" do
      target = Burl::UI::NoteRef.parse("burl://note/2#L3").should_not be_nil
      Burl::UI::NoteRef.line_index(target, [] of String).should eq(2)
    end

    it "says nothing about a line for a note-level address" do
      target = Burl::UI::NoteRef.parse("burl://note/2").should_not be_nil
      Burl::UI::NoteRef.line_index(target, ["a", "b"]).should be_nil
    end

    # **The hash spelling, against identities the backend generated.**
    # A block is a line (`Blocks.split` is `body.split('\n')`), so a
    # block's position in `Blocks#of` is its line index -- asserted here
    # against a real four-line note rather than against a list this spec
    # invented.
    it "finds the line a real block stable_id names" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(parent_id: nil, title: "Linked")
        notes.set_body(note.id, "first\nsecond\nthird\nfourth")

        ids = Burl::Blocks.new(db.db).of(note.id).map(&.stable_id)
        ids.size.should eq(4)

        ids.each_with_index do |stable_id, i|
          target = Burl::UI::NoteRef.parse(
            "burl://note/#{note.stable_id}##{stable_id}").should_not be_nil
          # Every one of them, not just the first: an index that came
          # from `#index` on the wrong collection, or an off-by-one,
          # agrees with a single-row assertion at row 0.
          Burl::UI::NoteRef.line_index(target, ids).should eq(i)
        end
      end
    end

    # **The line the hash names does not move when one is inserted above
    # it, and the number's does.** This is the entire reason both
    # spellings exist, so it is asserted rather than described.
    #
    # Through `#set_body_lines`, and the choice of write path **is** the
    # boundary of the claim rather than a detail of the spec. A line
    # address survives any write that carries block identities -- burl's
    # editor since #46, and an MCP `burl_note_set_body` passing `lines`,
    # whose ids are checked against the note's real blocks first. It is
    # stranded by a write that replaces the body as one opaque string:
    # `#set_body` and `#merge_body` both match a line to a block **by
    # index**, so inserting one shifts every identity below it onto
    # different text.
    #
    # The first version of this spec asserted the durable half *through
    # the opaque path* and failed with `got: nil`. The claim had been
    # reasoned out first and was wrong; only the spec said so. See
    # `NoteRef.link` for why the identity-carrying/opaque split is the
    # useful way to state it -- it is a choice the assistant issuing
    # these links makes on its own next write.
    it "survives an insertion above it, where a line number does not" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(parent_id: nil, title: "Linked")
        notes.set_body(note.id, "first\nsecond\nthird")

        ids = Burl::Blocks.new(db.db).of(note.id).map(&.stable_id)
        by_hash = Burl::UI::NoteRef.parse(
          "burl://note/#{note.stable_id}##{ids[2]}").should_not be_nil
        by_number = Burl::UI::NoteRef.parse("burl://note/#{note.stable_id}#L3").should_not be_nil

        Burl::UI::NoteRef.line_index(by_hash, ids).should eq(2)
        Burl::UI::NoteRef.line_index(by_number, ids).should eq(2)

        # An insertion made the way the editor makes one: every existing
        # line keeps its id, the new line has none yet.
        notes.set_body_lines(note.id, [
          {nil, "inserted"},
          {ids[0], "first"},
          {ids[1], "second"},
          {ids[2], "third"},
        ] of {String?, String})
        after = Burl::Blocks.new(db.db).of(note.id).map(&.stable_id)
        after.size.should eq(4)

        # The hash still names the same text, one line further down...
        Burl::UI::NoteRef.line_index(by_hash, after).should eq(3)
        # ...and the number still names the same *position*, which is
        # now a different line. Neither is wrong; they answer different
        # questions, and #458 offers both because Paul asked for both.
        Burl::UI::NoteRef.line_index(by_number, after).should eq(2)
      end
    end

    # A hash this note does not have resolves to nothing rather than to
    # a plausible position, matching `.parse`'s refusal to half-read an
    # address.
    it "refuses a block identity the note does not hold" do
      target = Burl::UI::NoteRef.parse(
        "burl://note/2#0de00000000000000000000000000009").should_not be_nil
      Burl::UI::NoteRef.line_index(target, ["aaa", "bbb"]).should be_nil
    end
  end
end

# #520: the handoff vet. A running burl takes a `note` link only when its
# open notebook holds the note, so a click lands on the holder rather
# than on whichever burl opened last.
describe "Burl::UI::NoteRef.handoff_accepts?" do
  it "takes a note link its notebook holds and declines one it does not" do
    directory = File.tempname("note-ref-vet-spec", "")
    Dir.mkdir_p(directory)
    db = Burl::Database.create(File.join(directory, "book.burl"))
    begin
      note = Burl::Notes.new(db.db).create(nil, "Held here")
      held = db.db.query_one("SELECT stable_id FROM notes WHERE id = ?", note.id, as: String)
      # Both arms, so the answer cannot be a constant.
      Burl::UI::NoteRef.handoff_accepts?("note burl://note/#{held}", db.db).should be_true
      Burl::UI::NoteRef.handoff_accepts?("note burl://note/#{"f" * 32}", db.db).should be_false
      # The integer form names no notebook: any burl takes it, and the
      # sender asks the most recent first.
      Burl::UI::NoteRef.handoff_accepts?("note burl://note/999", db.db).should be_true
      # A note line that does not parse is declined, not taken.
      Burl::UI::NoteRef.handoff_accepts?("note burl://nonsense", db.db).should be_false
      # Every other verb is taken, exactly as before the vet existed.
      Burl::UI::NoteRef.handoff_accepts?("open /some/file.burl", db.db).should be_true
      Burl::UI::NoteRef.handoff_accepts?("import burl://import/h:1/t", db.db).should be_true
    ensure
      db.close
      FileUtils.rm_rf(directory)
    end
  end
end

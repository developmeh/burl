require "./spec_helper"
require "../src/burl/mcp"

# Plan 285, BUG NULTITLE: a note title never carries a control character.
# Before the fold, "a\nb\u0000c\td" was stored as 7 bytes and read back
# as "a\nb", cut at the NUL. Every writer of a title now goes through
# `Notes.fold_title` (create, rename, restore, import and checkout), so
# the stored title is the one every reader gets.
CONTROL_TITLE = "a\nb\u0000c\td"
FOLDED_TITLE  = "a b c d"
# For a title written before the fold: no NUL, because a stored NUL is
# read back cut at it, and the example would test the cut, not the fold.
PREFOLD_TITLE  = "a\tb\r\nc"
PREFOLD_FOLDED = "a b c"
# Folds to nothing at all: stored as "" by import, restore and checkout.
EMPTYING_TITLE = " \t\r\n"

# Read straight off the row, past `Note.from_result_set`, so the example
# sees what SQLite holds rather than what a reader made of it.
private def stored_title(db, id : Int64) : String
  db.db.query_one("SELECT title FROM notes WHERE id = ?", id, as: String)
end

describe "Notes title fold" do
  it "stores and reads back a created title with its control characters folded" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, CONTROL_TITLE)

      note.title.should eq(FOLDED_TITLE)
      stored_title(db, note.id).should eq(FOLDED_TITLE)
      notes.find(note.id).not_nil!.title.should eq(FOLDED_TITLE)
    end
  end

  it "stores and returns a renamed title with its control characters folded" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Before")
      # The control: the row really held the old title before the rename.
      stored_title(db, note.id).should eq("Before")

      notes.rename(note.id, CONTROL_TITLE).should eq(FOLDED_TITLE)
      stored_title(db, note.id).should eq(FOLDED_TITLE)
      notes.find(note.id).not_nil!.title.should eq(FOLDED_TITLE)
    end
  end

  it "folds a run of control characters to one space, not one per character" do
    Burl::Notes.fold_title("a\r\nb\u007F\u0085c").should eq("a b c")
  end

  it "leaves a title without control characters exactly as it was" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      # Doubled spaces inside, a no-break space at the end, and text outside
      # ASCII: none of it may move. Only ASCII spaces at the ends are
      # stripped, and that has an example of its own.
      plain = "Plain  title — ünïcode\u00A0"
      note = notes.create(nil, plain)
      stored_title(db, note.id).should eq(plain)

      other = notes.create(nil, "Other")
      notes.rename(other.id, plain).should eq(plain)
      stored_title(db, other.id).should eq(plain)
    end
  end

  it "returns the folded title through burl-mcp's create and rename" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      tools = Burl::MCP::Tools.new(notes, db)

      created = JSON.parse(tools.call("burl_note_create", JSON.parse({"title" => CONTROL_TITLE}.to_json)))
      created["title"].as_s.should eq(FOLDED_TITLE)
      id = created["id"].as_i64
      stored_title(db, id).should eq(FOLDED_TITLE)

      notes.rename(id, "Between")
      renamed = JSON.parse(tools.call("burl_note_rename",
        JSON.parse({"id" => id, "title" => "x\u0000y"}.to_json)))
      renamed["title"].as_s.should eq("x y")
      stored_title(db, id).should eq("x y")
    end
  end

  it "resolves a wiki link to the folded title, after a create and after a rename" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      source = notes.create(nil, "Source", body: "see [[#{FOLDED_TITLE}]]")
      notes.links_out(source.id).should be_empty

      created = notes.create(nil, CONTROL_TITLE)
      notes.backlinks(created.id).map(&.title).should eq(["Source"])

      # A second link and title of its own: the first link is now bound to
      # `created` by its stable id, so it cannot also show a rename.
      waiting = notes.create(nil, "Waiting", body: "see [[x y]]")
      renamed = notes.create(nil, "Not yet")
      notes.backlinks(renamed.id).should be_empty
      notes.rename(renamed.id, "x\u0000y")
      notes.backlinks(renamed.id).map(&.title).should eq(["Waiting"])
      notes.links_out(waiting.id).map(&.id).should eq([renamed.id])
    end
  end

  # Which way the pre-fold spelling goes: a link written with the control
  # character names a title no note can now have, so it stays unresolved.
  # The link text is the writer's and is not folded or rewritten.
  it "leaves a link written with the pre-fold spelling unresolved" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      source = notes.create(nil, "Source", body: "see [[a\tb]]")
      target = notes.create(nil, "a\tb")

      target.title.should eq("a b")
      notes.links_out(source.id).should be_empty
      notes.backlinks(target.id).should be_empty
      notes.find(source.id).not_nil!.body.should eq("see [[a\tb]]")
      # The control: the same link spelled with the space resolves.
      notes.set_body(source.id, "see [[a b]]")
      notes.links_out(source.id).map(&.id).should eq([target.id])
    end
  end

  # Plan 285, REVIEW 1604 Q22 (Paul, 2026-11-22: "Strip them"): a title
  # never carries a bidi control or a zero-width character. They are
  # dropped, not folded to a space: they have no width, so a space would
  # put a gap in a title that showed none. Each class has its own example
  # so a mutant that forgets one goes red by name.
  invisible_classes = {
    "embedding and override (U+202A to U+202E)"       => "\u202A\u202B\u202C\u202D\u202E",
    "isolate (U+2066 to U+2069)"                      => "\u2066\u2067\u2068\u2069",
    "mark (U+200E, U+200F, U+061C)"                   => "\u200E\u200F\u061C",
    "zero-width space and joiners (U+200B to U+200D)" => "\u200B\u200C\u200D",
    "word joiner and BOM (U+2060, U+FEFF)"            => "\u2060\uFEFF",
  }

  invisible_classes.each do |name, chars|
    it "strips the #{name} from a title, leaving no space where it was" do
      title = "ab#{chars}cd"
      # The fixture fired: the input really carries the characters.
      title.size.should eq(4 + chars.size)

      Burl::Notes.fold_title(title).should eq("abcd")
      # At either end and beside a space too, not only inside a word.
      Burl::Notes.fold_title("#{chars}Title#{chars}").should eq("Title")
      Burl::Notes.fold_title("a #{chars}b").should eq("a b")
    end
  end

  it "stores a title with a right-to-left override as the title it reads as, and a link to it resolves" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      source = notes.create(nil, "Source", body: "see [[Invoice]]")
      # Reads as "Invoice" with a zero-width space and an override in it;
      # no link would have found it before the strip.
      note = notes.create(nil, "In\u200Bvoice\u202E")

      stored_title(db, note.id).should eq("Invoice")
      notes.links_out(source.id).map(&.id).should eq([note.id])
      notes.rename(note.id, "\u202Egnp.exe").should eq("gnp.exe")
    end
  end

  # The absence control for the strip: text that is not one of those
  # characters is untouched, right-to-left scripts included. Only the
  # controls that steer their direction go.
  it "leaves Hebrew and Arabic letters, and a combining mark exactly as they were" do
    plain = "שלום مرحبا é"
    Burl::Notes.fold_title(plain).should eq(plain)
  end

  it "refuses a title that is only bidi controls and zero-width characters, and stores nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      before = notes.count
      expect_raises(Burl::Notes::TitleFoldsEmptyError) { notes.create(nil, "\u200B\u202E ") }
      notes.count.should eq(before)

      note = notes.create(nil, "Kept")
      expect_raises(Burl::Notes::TitleFoldsEmptyError) { notes.rename(note.id, "\uFEFF") }
      stored_title(db, note.id).should eq("Kept")
    end
  end

  it "still reads a title stored with control characters before the fold" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Old")
      db.db.exec("UPDATE notes SET title = ? WHERE id = ?", "a\tb", note.id)

      notes.find(note.id).not_nil!.title.should eq("a\tb")
      notes.rename(note.id, "Fixed").should eq("Fixed")
    end
  end

  it "scrubs invalid UTF-8 before folding, so a bad byte or a lone surrogate never survives" do
    bad_byte = String.new(Bytes[0x61, 0xFF, 0x62])
    surrogate = String.new(Bytes[0x61, 0xED, 0xA0, 0x80, 0x62])
    # The fixture fired: both really are invalid as given.
    {bad_byte.valid_encoding?, surrogate.valid_encoding?}.should eq({false, false})

    Burl::Notes.fold_title(bad_byte).should eq("a�b")
    Burl::Notes.fold_title(surrogate).should eq("a���b")
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, surrogate)
      stored_title(db, note.id).valid_encoding?.should be_true
    end
  end

  it "folds the line and paragraph separators U+2028 and U+2029 with the control characters" do
    Burl::Notes.fold_title("a b  c\n d").should eq("a b c d")
  end

  it "strips spaces at either end after the fold, so [[Title]] names a title typed with a newline" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      source = notes.create(nil, "Source", body: "see [[Title]]")
      note = notes.create(nil, "\tTitle\n")

      stored_title(db, note.id).should eq("Title")
      notes.links_out(source.id).map(&.id).should eq([note.id])
      notes.rename(note.id, "  Other \r\n").should eq("Other")
    end
  end

  # `#create` has no rule for an empty title: "" is stored as "". A title
  # that held something and folds to nothing is refused instead, and the
  # refusal writes nothing.
  it "refuses a title that folds to empty, and leaves an empty title as create always took it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      before = notes.count
      expect_raises(Burl::Notes::TitleFoldsEmptyError, /must keep some text/) do
        notes.create(nil, "\n\t ")
      end
      notes.count.should eq(before)

      note = notes.create(nil, "Kept")
      expect_raises(Burl::Notes::TitleFoldsEmptyError) { notes.rename(note.id, "  ") }
      stored_title(db, note.id).should eq("Kept")

      # The control: the refusal is about folding, not about "" itself.
      stored_title(db, notes.create(nil, "").id).should eq("")
    end
  end

  # Undo of a delete, and `burl_note_restore`, which takes any payload. A
  # title that folds to nothing is stored as "": an undo is never refused
  # over one title.
  it "folds the title Notes#restore writes, and stores one that folds to nothing as empty" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Gone")
      blank = notes.create(nil, "Blank")
      db.db.exec("UPDATE notes SET title = ? WHERE id = ?", PREFOLD_TITLE, note.id)
      db.db.exec("UPDATE notes SET title = ? WHERE id = ?", EMPTYING_TITLE, blank.id)
      held = notes.find(note.id).not_nil!
      held_blank = notes.find(blank.id).not_nil!
      {held.title, held_blank.title}.should eq({PREFOLD_TITLE, EMPTYING_TITLE})
      notes.delete(note.id)
      notes.delete(blank.id)

      notes.restore(held).title.should eq(PREFOLD_FOLDED)
      notes.restore(held_blank).title.should eq("")

      stored_title(db, note.id).should eq(PREFOLD_FOLDED)
      stored_title(db, blank.id).should eq("")
    end
  end

  # A peer on v1.65, or a crafted `.burl`: the title arrives in the
  # store's note object, written there by a build that did not fold.
  it "folds a title that arrives by import, on a new note and on a renamed one, and never refuses the pull" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        kept = notes.create(nil, "Kept")
        blank = notes.create(nil, "Blank")
        home.save
        home.publish_copy_to(copy_path)

        copy = Burl::Database.open(copy_path)
        new_sid = ""
        begin
          copy_notes = Burl::Notes.new(copy.db)
          arrived = copy_notes.create(nil, "Arrives")
          new_sid = arrived.stable_id
          {arrived.id, copy_notes.resolve_stable_id(kept.stable_id).not_nil!}.each do |id|
            copy.db.exec("UPDATE notes SET title = ? WHERE id = ?", PREFOLD_TITLE, id)
            copy_notes.merkle.touch!(id)
          end
          blank_there = copy_notes.resolve_stable_id(blank.stable_id).not_nil!
          copy.db.exec("UPDATE notes SET title = ? WHERE id = ?", EMPTYING_TITLE, blank_there)
          copy_notes.merkle.touch!(blank_there)
        ensure
          copy.save
          copy.close
        end

        home.import_from!(copy_path)

        stored_title(home, kept.id).should eq(PREFOLD_FOLDED)
        new_id = notes.resolve_stable_id(new_sid).not_nil!
        stored_title(home, new_id).should eq(PREFOLD_FOLDED)
        stored_title(home, blank.id).should eq("")
      end
    end
  end

  # The fold runs after the equality gate, as an edit on top of the
  # revert: inside `.upsert`, the rebuilt tree could not equal the target
  # and the gate refused the revert outright.
  it "reverts to a tree holding pre-fold titles, then folds them as an edit on top" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Before")
      blank = notes.create(nil, "Blank")
      db.db.exec("UPDATE notes SET title = ? WHERE id = ?", PREFOLD_TITLE, note.id)
      db.db.exec("UPDATE notes SET title = ? WHERE id = ?", EMPTYING_TITLE, blank.id)
      notes.merkle.touch!(note.id)
      notes.merkle.touch!(blank.id)
      db.save
      target = db.merkle.retain!("pre-fold title")
      target_hash = db.merkle.root_hash_named(target)
      notes.rename(note.id, "After")
      notes.rename(blank.id, "Named")
      db.save

      Burl::Checkout.revert!(db, target)

      stored_title(db, note.id).should eq(PREFOLD_FOLDED)
      stored_title(db, blank.id).should eq("")
      # The target still names the pre-fold tree, and the live tree is that
      # tree with the fold on top: different, and consistent with its rows.
      db.merkle.root_hash_named(target).should eq(target_hash)
      db.merkle.root_hash_named(Burl::Merkle::LIVE_ROOT).should_not eq(target_hash)
      db.merkle.consistent?.should be_true
    end
  end

  # The control for the arm above: a tree with nothing to fold reverts to
  # exactly the target, so the fold is not what made the roots differ.
  it "reverts a tree with no title to fold to exactly its target" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Before")
      db.save
      target = db.merkle.retain!("plain title")
      target_hash = db.merkle.root_hash_named(target)
      notes.rename(note.id, "After")
      db.save

      Burl::Checkout.revert!(db, target)

      stored_title(db, note.id).should eq("Before")
      db.merkle.root_hash_named(Burl::Merkle::LIVE_ROOT).should eq(target_hash)
    end
  end

  # Taking theirs' title in a conflict is chosen by a person, so it refuses
  # a title that folds to nothing, as `#rename` does. The refusal is a
  # `Conflicts::Refused`, which the panel shows under the row, and the row
  # stays open. The control: a theirs title that only needs folding is
  # taken, folded.
  {EMPTYING_TITLE, PREFOLD_TITLE}.each do |theirs_title|
    it "takes theirs' title #{theirs_title.inspect} in a conflict only if it keeps some text" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          notes = Burl::Notes.new(home.db)
          note = notes.create(nil, "Alpha")
          home.save
          home.publish_copy_to(copy_path)

          copy = Burl::Database.open(copy_path)
          begin
            copy_notes = Burl::Notes.new(copy.db)
            there = copy_notes.resolve_stable_id(note.stable_id).not_nil!
            copy.db.exec("UPDATE notes SET title = ? WHERE id = ?", theirs_title, there)
            copy_notes.merkle.touch!(there)
          ensure
            copy.save
            copy.close
          end
          notes.rename(note.id, "Mine")
          home.save
          home.import_from!(copy_path).conflict_count.should eq(1)
          row = home.pending_conflicts.first

          if theirs_title == EMPTYING_TITLE
            expect_raises(Burl::Conflicts::Refused, /only control characters and spaces/) do
              home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
            end
            home.pending_conflicts.map(&.id).should eq([row.id])
            stored_title(home, note.id).should eq("Mine")
          else
            home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
            home.pending_conflicts.should be_empty
            stored_title(home, note.id).should eq(PREFOLD_FOLDED)
          end
        end
      end
    end
  end
end

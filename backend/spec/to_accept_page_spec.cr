require "./spec_helper"
require "../src/burl/to_accept_page"

# The To accept page from one read (REVIEW 3101): each text a press can
# accept, with the lines an opened row shows. Helpers are prefixed `tpg_`,
# since every backend spec shares one binary.

private TPG_TODAY  = "2099-01-05"
private TPG_VERB   = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"
private TPG_CALLER = "Recipe: r\n  Schedule: every day at 07:00\n  Archive both [[X]] and [[Y]]"
private TPG_FINDER = "Recipe: r\n  Schedule: every day at 07:00\n  Find note linking to [[Inbox]] as pages"
private TPG_PLAIN  = "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]"

private def with_tpg(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox")
    yield db, notes
  end
end

private def tpg_list(db : Burl::Database, notes : Burl::Notes, guided : Set(Int64)) : Burl::ToAccept::List
  waiting = Burl::ToAccept.unaccepted_guidance(notes, Burl::Guidance.new(db.db), guided)
  Burl::ToAccept.read(notes, waiting, Burl::Recipe::Acceptance.new(db.db, notes), TPG_TODAY)
end

private def tpg_page(db : Burl::Database, notes : Burl::Notes, guided : Set(Int64) = Set(Int64).new) : Burl::ToAccept::Page
  Burl::ToAccept::PageRead.new(db.db, notes).read(tpg_list(db, notes, guided))
end

# Notes that do not find one note by its stable id, as when it went
# between the read of what a recipe reaches and the read of its lines.
private class TpgLostNotes < Burl::Notes
  property lost : String? = nil

  def resolve_stable_id(stable_id : String) : Int64?
    stable_id == lost ? nil : super
  end
end

describe "Burl::ToAccept::PageRead (REVIEW 3101)" do
  it "reads each text with its lines and what a press would accept for it" do
    with_tpg do |db, notes|
      work = notes.create(nil, "Work")
      Burl::Guidance.new(db.db).set(work.id, ["Ask before you push.", "Then push."])
      tidy = notes.create(nil, "Tidy", body: TPG_PLAIN, format: "recipe")
      list = tpg_list(db, notes, Set{work.id})
      page = Burl::ToAccept::PageRead.new(db.db, notes).read(list)
      page.entries.map(&.row.note).should eq([work.id, tidy.id])
      press = Burl::ToAccept::Press.new(db.db, notes)
      page.entries.map(&.shown).should eq((list.guidance + list.recipes).map { |row| press.shown(row) })
      page.entries[0].lines.should eq(["Ask before you push.", "Then push."])
      page.entries[0].about.lines.should eq(2)
      page.entries[1].lines.should eq(TPG_PLAIN.lines)
      page.entries[1].verbs.should be_empty
      page.entries[1].reads.should be_false
      page.unknown.should eq(2)
      page.removed.should eq(0)
      page.dated.should eq(0)
    end
  end

  it "accepts at a press what the page read" do
    with_tpg do |db, notes|
      work = notes.create(nil, "Work")
      Burl::Guidance.new(db.db).set(work.id, ["Ask before you push."])
      notes.create(nil, "Tidy", body: TPG_PLAIN, format: "recipe")
      page = tpg_page(db, notes, Set{work.id})
      pressed = Burl::ToAccept::Press.new(db.db, notes).accept!(page.entries.map(&.shown))
      pressed.left.should be_empty
      tpg_page(db, notes, Set{work.id}).entries.should be_empty
    end
  end

  it "shows every verb note a recipe reaches in full" do
    with_tpg do |db, notes|
      notes.create(nil, "X")
      notes.create(nil, "Y")
      notes.create(nil, "Archive both", body: TPG_VERB, format: "recipe")
      notes.create(nil, "Tidy", body: TPG_CALLER, format: "recipe")
      entry = tpg_page(db, notes).entries.first
      entry.about.verbs.should eq(1)
      entry.reads.should be_false
      entry.verbs.map(&.title).should eq(["Archive both"])
      entry.verbs.first.lines.should eq(TPG_VERB.lines)
      entry.verbs.first.about.should eq(Burl::ToAccept::About.new(6, "not signed", false))
    end
  end

  it "has no entry for a recipe when a verb note it reaches cannot be read, so no press accepts it" do
    with_tpg do |db, notes|
      notes.create(nil, "X")
      notes.create(nil, "Y")
      verb = notes.create(nil, "Archive both", body: TPG_VERB, format: "recipe")
      caller = notes.create(nil, "Tidy", body: TPG_CALLER, format: "recipe")
      plain = notes.create(nil, "Plain", body: TPG_PLAIN, format: "recipe")
      losing = TpgLostNotes.new(db.db)
      losing.lost = verb.stable_id
      page = Burl::ToAccept::PageRead.new(db.db, losing).read(tpg_list(db, notes, Set(Int64).new))
      page.entries.map(&.row.title).should eq(["Plain"])
      Burl::ToAccept::Press.new(db.db, notes).accept!(page.entries.map(&.shown))
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      acceptance.accepted?(plain.id).should be_true
      acceptance.accepted?(caller.id).should be_false
    end
  end

  it "says when a recipe finds across the notebook, and counts no verb note for that" do
    with_tpg do |db, notes|
      notes.create(nil, "Sweep", body: TPG_FINDER, format: "recipe")
      entry = tpg_page(db, notes).entries.first
      entry.reads.should be_true
      entry.verbs.should be_empty
      entry.about.verbs.should eq(0)
      entry.about.size.should eq("3 lines")
    end
  end

  it "counts a note whose guidance was removed, and has no entry for it" do
    with_tpg do |db, notes|
      work = notes.create(nil, "Work")
      gone = notes.create(nil, "Gone")
      guidance = Burl::Guidance.new(db.db)
      guidance.set(work.id, ["Ask before you push."])
      page = tpg_page(db, notes, Set{work.id, gone.id})
      page.entries.map(&.row.note).should eq([work.id])
      page.removed.should eq(1)
    end
  end

  it "counts the dated lines that wait" do
    with_tpg do |db, notes|
      tidy = notes.create(nil, "Tidy", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(tidy.id).should be_true
      notes.create(nil, "Two", body: "Run [[Tidy]] due:2099-01-04\nRun [[Tidy]] due:2099-01-05", format: "todotxt")
      page = tpg_page(db, notes)
      page.entries.should be_empty
      page.dated.should eq(2)
    end
  end

  it "draws ? for each control or format character of a line, keeps its indent, and says so on the line" do
    note = Burl::ToAccept::PageRead::HIDDEN
    note.should eq("(this line has characters burl cannot draw)")
    Burl::ToAccept::PageRead.clean("  Archive\u{202E} a\u{0007} ").should eq("  Archive? a?   #{note}")
    Burl::ToAccept::PageRead.clean("\u{200B}\u{2060}").should eq("??   #{note}")
    Burl::ToAccept::PageRead.clean("\u{200D}").should eq("?   #{note}")
    Burl::ToAccept::PageRead.clean("\tArchive a  ").should eq(" Archive a")
    Burl::ToAccept::PageRead.clean("Archive a").should eq("Archive a")
    Burl::ToAccept::PageRead.lines_of("a\r\nb").should eq(["a", "b"])
    # The line as written, for a caller that says so beside it: a tab stays.
    Burl::ToAccept::PageRead.drawn("a\u{202E}\tb ").should eq("a?\tb ")
    Burl::ToAccept::PageRead.marked?("a\u{202E}b").should be_true
    Burl::ToAccept::PageRead.marked?("\ta b").should be_false
  end

  it "draws ? for a character its caller cannot draw and marks the line, a tab aside" do
    note = Burl::ToAccept::PageRead::HIDDEN
    ascii = ->(char : Char) { char.ascii? && !char.ascii_control? }
    Burl::ToAccept::PageRead.clean("Push \u{0434}\u{0430}", ascii).should eq("Push ??   #{note}")
    Burl::ToAccept::PageRead.clean("\tPush now?", ascii).should eq(" Push now?")
    Burl::ToAccept::PageRead.lines_of("a\n\u{00E9}", ascii).should eq(["a", "?   #{note}"])
    Burl::ToAccept::PageRead.clean("Push \u{0434}\u{0430}").should eq("Push \u{0434}\u{0430}")
  end
end

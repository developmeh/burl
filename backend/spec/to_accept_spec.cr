require "./spec_helper"
require "../src/burl/to_accept"

# What waits for an accept on this machine, as the bell lists it: guidance,
# then recipes that start by themselves, then dated todo lines, each in
# the tree's order. Each example says what was predicted.

private TA_SCHEDULED = "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]"
private TA_TRIGGERED = "Recipe: r\n  Trigger: the notes under [[Inbox]] change\n  Archive [[Inbox]]"
private TA_BOTH      = "Recipe: r\n  Schedule: every day at 07:00\n  Trigger: the notes under [[Inbox]] change\n  Archive [[Inbox]]"
private TA_BY_HAND   = "Recipe: r\n  Archive [[Inbox]]"
private TA_TODAY     = "2099-01-05"

private def ta_notebook(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox")
      yield db, notes, Burl::Recipe::Acceptance.new(db.db, notes)
    ensure
      db.close
    end
  end
end

private def ta_read(notes, acceptance, guided = Set(Int64).new)
  Burl::ToAccept.read(notes, guided, acceptance, TA_TODAY)
end

private def ta_rows(rows : Array(Burl::ToAccept::Row)) : Array({String, String})
  rows.map { |row| {row.title, row.word} }
end

describe Burl::ToAccept do
  it "lists a recipe with a schedule or a trigger that is not accepted, with its word" do
    ta_notebook do |_, notes, acceptance|
      notes.create(nil, "Tidy", body: TA_SCHEDULED, format: "recipe")
      notes.create(nil, "Watch", body: TA_TRIGGERED, format: "recipe")
      notes.create(nil, "Both", body: TA_BOTH, format: "recipe")
      list = ta_read(notes, acceptance)
      ta_rows(list.recipes).should eq([{"Tidy", "schedule"}, {"Watch", "trigger"}, {"Both", "schedule"}])
      list.guidance.should be_empty
      list.lines.should be_empty
      list.count.should eq(3)
    end
  end

  it "leaves out a recipe that only runs by hand" do
    ta_notebook do |_, notes, acceptance|
      notes.create(nil, "Tidy", body: TA_BY_HAND, format: "recipe")
      ta_read(notes, acceptance).count.should eq(0)
    end
  end

  it "leaves out an accepted recipe, one in Archive and one in Deleted" do
    ta_notebook do |_, notes, acceptance|
      accepted = notes.create(nil, "Accepted", body: TA_SCHEDULED, format: "recipe")
      acceptance.accept!(accepted.id).should be_true
      archived = notes.create(nil, "Archived", body: TA_SCHEDULED, format: "recipe")
      Burl::Archive.archive!(notes, archived.id)
      deleted = notes.create(nil, "Deleted one", body: TA_SCHEDULED, format: "recipe")
      Burl::Deleted.trash!(notes, deleted.id)
      notes.create(nil, "Waits", body: TA_SCHEDULED, format: "recipe")
      ta_rows(ta_read(notes, acceptance).recipes).should eq([{"Waits", "schedule"}])
    end
  end

  it "lists a recipe whose only accept row carries no signature, or is another machine's" do
    ta_notebook do |db, notes, acceptance|
      mine = notes.create(nil, "Mine", body: TA_SCHEDULED, format: "recipe")
      theirs = notes.create(nil, "Theirs", body: TA_SCHEDULED, format: "recipe")
      acceptance.accept!(mine.id).should be_true
      acceptance.accept!(theirs.id).should be_true
      db.db.exec "UPDATE recipe_acceptance SET signature = NULL WHERE note_stable_id = ?", mine.stable_id
      db.db.exec "UPDATE recipe_acceptance SET device = 'other' WHERE note_stable_id = ?", theirs.stable_id
      ta_rows(ta_read(notes, acceptance).recipes).should eq([{"Mine", "schedule"}, {"Theirs", "schedule"}])
    end
  end

  it "lists the notes it is given as guidance, less one in Archive, and reads no acceptance for them" do
    ta_notebook do |_, notes, acceptance|
      work = notes.create(nil, "Work")
      gone = notes.create(nil, "Gone")
      Burl::Archive.archive!(notes, gone.id)
      list = ta_read(notes, acceptance, Set{work.id, gone.id, 999_999_i64})
      ta_rows(list.guidance).should eq([{"Work", ""}])
      list.guidance.first.open.should eq(work.id)
    end
  end

  it "counts the due lines that wait under their recipe, and opens the note that holds them" do
    ta_notebook do |_, notes, acceptance|
      tidy = notes.create(nil, "Tidy", body: TA_BY_HAND, format: "recipe")
      acceptance.accept!(tidy.id).should be_true
      one = notes.create(nil, "One", body: "Run [[Tidy]] due:2099-01-05", format: "todotxt")
      list = ta_read(notes, acceptance)
      ta_rows(list.lines).should eq([{"Tidy", "1 line waits"}])
      list.lines.first.open.should eq(one.id)
      notes.create(nil, "Two", body: "Run [[Tidy]] due:2099-01-04\nx Run [[Tidy]] due:2099-01-04\nRun [[Tidy]] due:2099-02-01", format: "todotxt")
      list = ta_read(notes, acceptance)
      ta_rows(list.lines).should eq([{"Tidy", "2 lines wait"}])
      list.count.should eq(1)
    end
  end

  it "leaves out a line this machine typed and a line under a recipe that is not accepted" do
    ta_notebook do |_, notes, acceptance|
      tidy = notes.create(nil, "Tidy", body: TA_BY_HAND, format: "recipe")
      acceptance.accept!(tidy.id).should be_true
      notes.create(nil, "Sweep", body: TA_BY_HAND, format: "recipe")
      typed = notes.create(nil, "Typed", body: "Run [[Tidy]] due:2099-01-05", format: "todotxt")
      spec_typed!(notes, acceptance, typed.id)
      notes.create(nil, "Other", body: "Run [[Sweep]] due:2099-01-05", format: "todotxt")
      ta_read(notes, acceptance).count.should eq(0)
    end
  end

  it "orders each kind as the tree does: a parent, its children by their place, then the next root" do
    ta_notebook do |_, notes, acceptance|
      zed = notes.create(nil, "Zed", body: TA_SCHEDULED, format: "recipe")
      alpha = notes.create(nil, "Alpha", body: TA_SCHEDULED, format: "recipe")
      notes.create(zed.id, "Child of Zed", body: TA_SCHEDULED, format: "recipe")
      notes.create(alpha.id, "Child of Alpha", body: TA_SCHEDULED, format: "recipe")
      list = ta_read(notes, acceptance, Set{alpha.id, zed.id})
      list.recipes.map(&.title).should eq(["Zed", "Child of Zed", "Alpha", "Child of Alpha"])
      list.guidance.map(&.title).should eq(["Zed", "Alpha"])
    end
  end

  it "draws ? for each control, format and separator character of a row's title, cuts a long one and names an empty one" do
    ta_notebook do |db, notes, acceptance|
      a = notes.create(nil, "a", body: TA_SCHEDULED, format: "recipe")
      b = notes.create(nil, "b", body: TA_SCHEDULED, format: "recipe")
      c = notes.create(nil, "c", body: TA_SCHEDULED, format: "recipe")
      d = notes.create(nil, "d", body: TA_SCHEDULED, format: "recipe")
      db.db.exec "UPDATE notes SET title = ? WHERE id = ?", "Ti\e[2Jdy\u202Eup\u2028x", a.id
      db.db.exec "UPDATE notes SET title = ? WHERE id = ?", "T" * 61, b.id
      db.db.exec "UPDATE notes SET title = ? WHERE id = ?", " \t ", c.id
      db.db.exec "UPDATE notes SET title = ? WHERE id = ?", "and 40 more", d.id
      ta_rows(ta_read(Burl::Notes.new(db.db), acceptance).recipes).should eq([
        {"Ti?[2Jdy?up?x", "schedule"}, {"#{"T" * 57}...", "schedule"}, {"(untitled)", "schedule"}, {"and 40 more", "schedule"},
      ])
    end
  end

  it "draws ? in a row's title for a character its caller cannot draw, and the title that names a scheduled run keeps its spaces" do
    ta_notebook do |db, notes, acceptance|
      a = notes.create(nil, "a", body: TA_SCHEDULED, format: "recipe")
      db.db.exec "UPDATE notes SET title = ? WHERE id = ?", "Push \u{0434}\u{0430}\u{200D} now", a.id
      ascii = ->(char : Char) { char.ascii? && !char.ascii_control? }
      fresh = Burl::Notes.new(db.db)
      list = Burl::ToAccept.read(fresh, Set(Int64).new, acceptance, TA_TODAY, ascii)
      list.recipes.map(&.title).should eq(["Push ??? now"])
      ta_read(fresh, acceptance).recipes.map(&.title).should eq(["Push \u{0434}\u{0430}? now"])
    end
    Burl::ToAccept.row_title(" \t ").should eq("(untitled)")
    Burl::ToAccept.row_title("\u{202E}").should eq("?")
    Burl::ToAccept.title("Ti\e[2Jdy\u202Eup").should eq("Ti [2Jdy up")
  end

  it "writes nothing" do
    ta_notebook do |db, notes, acceptance|
      notes.create(nil, "Tidy", body: TA_SCHEDULED, format: "recipe")
      before = db.db.scalar("SELECT total_changes()").as(Int64)
      ta_read(notes, acceptance)
      db.db.scalar("SELECT total_changes()").as(Int64).should eq(before)
    end
  end
end

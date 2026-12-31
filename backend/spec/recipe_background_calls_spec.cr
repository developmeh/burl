require "./spec_helper"

# REVIEW 3201, "Also with no preview, read in the background":
# `NamePass.calls` reads the first call of each of the note's verbs without a
# preview or a run, and goes into each verb once. Helpers are prefixed `bg_`.
private BG_DAY = Time.utc(2026, 8, 23)

private def bg_notes(db : Burl::Database, pages = 2) : Burl::Notes
  notes = Burl::Notes.new(db.db)
  burl = notes.create(nil, "Burl")
  notes.create(burl.id, "Index")
  alpha = notes.create(burl.id, "Alpha")
  notes.create(alpha.id, "Alpha child")
  (pages - 1).times { |i| notes.create(burl.id, "Page #{i}") }
  notes.create(nil, "Today", "", format: "todotxt")
  notes
end

private BG_INDEX = <<-RECIPE
  Recipe: Index the devlog
    Notes of [[Burl]] without title "Index" as entries
    List entries

  Verb: List {t: notes}
    Doc: Writes a line for each note.
    t: the notes to list
    Decompose t as page and others
    Notes of page as kids
    Add text "- {page.link}" to [[Index]]
    List others

  Verb: List {t: no notes}
    Doc: Nothing is left.
    t: the empty list
  RECIPE

private def bg_read(notes : Burl::Notes, body : String,
                    before : Proc(Nil)? = nil) : Burl::Recipe::NamePass::Calls
  id = notes.create(nil, "R", body, format: "recipe").id
  Burl::Recipe::NamePass.calls(notes, body, "recipe", id, BG_DAY, before)
end

private def bg_of(read : Burl::Recipe::NamePass::Calls, name : String) : BurlRecipe::Run::FirstCall
  read.calls.find! { |call| call.known.name == name }
end

private def bg_line(body : String, text : String) : Int32
  body.lines.index! { |line| line.strip == text } + 1
end

private def bg_count(value : BurlRecipe::Run::Value?) : Int32
  value.as(BurlRecipe::SetValue).count
end

# How many times the read asked whether to go on, one for each step it read.
private def bg_steps(body : String, pages : Int32) : Int32
  steps = 0
  with_test_db do |db|
    bg_read(bg_notes(db, pages), body, -> { steps += 1; nil })
  end
  steps
end

describe "Burl::Recipe::NamePass.calls" do
  it "reads the first item of a list, and counts the items" do
    with_test_db do |db|
      kids = bg_of(bg_read(bg_notes(db), BG_INDEX), "kids")
      kids.known.line.should eq bg_line(BG_INDEX, "Notes of page as kids")
      bg_count(kids.known.value).should eq 1
      {kids.call, kids.calls, kids.given}.should eq({1, 2, {"page", "Alpha"}})
    end
  end

  it "reads no more steps for a longer list" do
    bg_steps(BG_INDEX, 40).should eq bg_steps(BG_INDEX, 2)
  end

  it "goes into a verb once, however often the recipe calls it" do
    body = <<-RECIPE
      Recipe: R
        Look [[Alpha]]
        Look [[Burl]]

      Verb: Look {n: note}
        Doc: d
        n: the note
        Notes of n as kids
      RECIPE
    with_test_db do |db|
      read = bg_read(bg_notes(db), body)
      read.calls.size.should eq 1
      kids = bg_of(read, "kids")
      bg_count(kids.known.value).should eq 1
      {kids.call, kids.calls, kids.given}.should eq({1, 2, {"n", "Alpha"}})
    end
  end

  # What a verb inside a verb is called with differs from one call of the
  # outer verb to the next, so how often it runs is not counted.
  it "goes into a verb inside a verb, and gives no count for it" do
    body = <<-RECIPE
      Recipe: R
        Outer [[Alpha]]

      Verb: Outer {o: note}
        Doc: d
        o: the note
        Inner o

      Verb: Inner {n: note}
        Doc: d
        n: the note
        Notes of n as kids
      RECIPE
    with_test_db do |db|
      kids = bg_of(bg_read(bg_notes(db), body), "kids")
      bg_count(kids.known.value).should eq 1
      {kids.call, kids.calls, kids.given}.should eq({1, 0, {"n", "Alpha"}})
    end
  end

  it "guesses no value that needs a write in the verb first" do
    body = <<-RECIPE
      Recipe: R
        Sweep [[Today]]

      Verb: Sweep {n: note}
        Doc: d
        n: the note
        Add text "x" to n
        Tasks of n with status "open" as now
      RECIPE
    with_test_db do |db|
      now = bg_of(bg_read(bg_notes(db), body), "now")
      now.known.value.should be_nil
      now.known.waits_on.should eq bg_line(body, %(Add text "x" to n))
    end
  end

  # What the call on the rest writes is not known without reading it.
  it "guesses no value read after the call on the rest" do
    body = BG_INDEX.sub("  List others\n", "  List others\n  Notes of page as later\n")
    with_test_db do |db|
      later = bg_of(bg_read(bg_notes(db), body), "later")
      later.known.value.should be_nil
      later.known.waits_on.should eq bg_line(body, "List others")
    end
  end

  # With the call on the rest written first, the last item's steps run
  # first, and those are not read.
  it "guesses no value in a clause that goes on with the rest first" do
    body = BG_INDEX.sub("  Notes of page as kids\n", "  List others\n  Decompose t as head and tail\n  Notes of page as kids\n")
      .sub("to [[Index]]\n  List others\n", "to [[Index]]\n")
    with_test_db do |db|
      read = bg_read(bg_notes(db), body)
      kids = bg_of(read, "kids")
      kids.known.value.should be_nil
      kids.known.waits_on.should eq bg_line(body, "List others")
      head = bg_of(read, "head")
      head.known.value.should be_nil
      head.known.waits_on.should eq bg_line(body, "List others")
    end
  end

  it "gives the condition that stops the run" do
    with_test_db do |db|
      body = BG_INDEX.sub("devlog\n", "devlog\n  Only if [[Burl]] has 9 open tasks\n")
      read = bg_read(bg_notes(db), body)
      read.stopped.not_nil!.condition.line.should eq 2
      read.calls.should be_empty
    end
  end

  it "goes on past a condition that is met" do
    with_test_db do |db|
      body = BG_INDEX.sub("devlog\n", "devlog\n  Skip if [[Today]] has 9 open tasks\n")
      read = bg_read(bg_notes(db), body)
      read.stopped.should be_nil
      read.calls.should_not be_empty
    end
  end

  it "shows no value for a call below a step that would fail" do
    body = <<-RECIPE
      Recipe: R
        Notes of [[Today]] as none
        Decompose none as one and more
        Look [[Burl]]

      Verb: Look {n: note}
        Doc: d
        n: the note
        Notes of n as kids
      RECIPE
    with_test_db do |db|
      kids = bg_of(bg_read(bg_notes(db), body), "kids")
      kids.known.value.should be_nil
      kids.known.reason.should eq "not run: line 3 would fail"
    end
  end

  # As the recipe's own names are read: nothing at or below a marked line.
  it "reads no call at or below a marked line" do
    body = BG_INDEX.sub("  List entries\n", "  Frobnicate entries\n  List entries\n")
    with_test_db do |db|
      bg_read(bg_notes(db), body).calls.should be_empty
    end
  end

  it "writes nothing" do
    with_test_db do |db|
      notes = bg_notes(db)
      id = notes.create(nil, "R", BG_INDEX, format: "recipe").id
      before = db.db.scalar("SELECT total_changes()").as(Int64)
      Burl::Recipe::NamePass.calls(notes, BG_INDEX, "recipe", id, BG_DAY)
      db.db.scalar("SELECT total_changes()").as(Int64).should eq before
    end
  end

  it "reads a note's fields as a preview would after the lines before" do
    body = BG_INDEX.sub("  Notes of [[Burl]]", "  Add text \"more\" to [[Alpha]]\n  Notes of [[Burl]]")
    with_test_db do |db|
      notes = bg_notes(db)
      db.db.exec("UPDATE notes SET updated_at = '2020-05-05T12:00:00.000Z' WHERE title = 'Alpha'")
      page = bg_of(bg_read(notes, body), "page")
      page.known.fields.to_h["updated"].should eq Time.local.to_s("%Y-%m-%d")
    end
  end
end

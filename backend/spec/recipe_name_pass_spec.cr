require "./spec_helper"

# Plan 430, slice NAMES (note 2884): what the open recipe's names hold,
# read from a notebook for the value card. It takes the steps above the
# first marked line, so a recipe still being written shows what is known
# so far, and it writes nothing.
private NP_DAY = Time.utc(2026, 8, 23)

private NP_LATE = "  Tasks of [[Inbox]] with status \"open\" as late\n"

private def np_notes(db : Burl::Database) : Burl::Notes
  notes = Burl::Notes.new(db.db)
  notes.create(nil, "Inbox", "Buy stamps\nx Water plants\nRead a book", format: "todotxt")
  notes.create(nil, "Today", "", format: "todotxt")
  notes
end

private def np_known(notes : Burl::Notes, body : String, format = "recipe") : Array(BurlRecipe::Run::Known)
  id = notes.create(nil, "R", body, format: format).id
  Burl::Recipe::NamePass.known(notes, body, format, id, NP_DAY).reject(&.line.zero?)
end

describe Burl::Recipe::NamePass do
  it "gives each name's value from the notebook as it is now" do
    with_test_db do |db|
      known = np_known(np_notes(db), "Recipe: R\n#{NP_LATE}")
      known.map(&.name).should eq ["late"]
      known[0].value.as(BurlRecipe::Tasks).items.map(&.text).should eq ["Buy stamps", "Read a book"]
    end
  end

  # `Run.plan` answers "1 problem" for this recipe and plans nothing.
  it "reads the steps above the first marked line" do
    with_test_db do |db|
      body = "Recipe: R\n#{NP_LATE}  Frobnicate late\n" + NP_LATE.sub("late", "below")
      np_known(np_notes(db), body).map(&.name).should eq ["late"]
    end
  end

  # The gray note on a step that archives is no problem (REVIEW 2194), so
  # the names under it are read.
  it "reads past an information mark" do
    with_test_db do |db|
      body = "Recipe: R\n  Archive [[Today]]\n#{NP_LATE}"
      np_known(np_notes(db), body).map(&.name).should eq ["late"]
    end
  end

  # Predicted: the name waits on the Delete, which takes Plan with Old when a
  # person presses Run. Held to a schedule's rules the Delete stops for the
  # open question, Plan counts as untouched, and the card shows a value.
  it "says of a note what Run would do with it, not a schedule" do
    with_test_db do |db|
      notes = np_notes(db)
      old = notes.create(nil, "Old").id
      notes.create(old, "Plan", "## Which color? {single}\n\n- [ ] Red\n- [ ] Blue", format: "markdown")
      known = np_known(notes, "Recipe: R\n  Delete [[Old]]\n  Find heading in [[Plan]] as left\n")
      known.map { |name| {name.name, name.waits_on} }.should eq [{"left", 2}]
    end
  end

  # Two fences are two recipes: each binds its own `late`, and a mark in
  # the first does not hide the second.
  it "reads each fence of a markdown note on its own" do
    with_test_db do |db|
      body = "```recipe\n#{NP_LATE.strip}\nFrobnicate late\n```\n\n```recipe\n" \
             "Tasks of [[Today]] with status \"open\" as late\n```"
      known = np_known(np_notes(db), body, "markdown")
      known.map { |k| {k.name, k.line} }.should eq [{"late", 2}, {"late", 7}]
      known.map(&.value.as(BurlRecipe::Tasks).count).should eq [2, 0]
    end
  end

  # A verb's own names are known only once a step calls it. A date word is
  # no name of the verb's, and has its day without a call.
  it "gives a verb note its date words and nothing else" do
    with_test_db do |db|
      body = "Verb: Count up {x: note}\n  Doc: d\n  x: it\n  Tasks of x with status \"open\" as late"
      notes = np_notes(db)
      id = notes.create(nil, "Count up", body, format: "recipe").id
      known = Burl::Recipe::NamePass.known(notes, body, "recipe", id, NP_DAY)
      known.map(&.line).uniq!.should eq [0]
      known.map(&.name).should contain "today"
    end
  end

  # Predicted: the rename is planned and not made.
  it "writes nothing" do
    with_test_db do |db|
      notes = np_notes(db)
      known = np_known(notes, "Recipe: R\n  Rename [[Today]] to \"Done\" as box")
      known[0].waits_on.should eq 2
      notes.all.map(&.title).should contain "Today"
      notes.all.map(&.title).should_not contain "Done"
    end
  end

  it "leaves when it is asked to give way" do
    with_test_db do |db|
      notes = np_notes(db)
      body = "Recipe: R\n#{NP_LATE}"
      id = notes.create(nil, "R", body, format: "recipe").id
      expect_raises(BurlRecipe::Run::GaveWay) do
        Burl::Recipe::NamePass.known(notes, body, "recipe", id, NP_DAY, -> : Nil { raise BurlRecipe::Run::GaveWay.new })
      end
    end
  end

  # burl's own Move, on the list that overflowed the stack (measured
  # 2026-12-22 with 10000 open tasks).
  it "does not go through a long list" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox", Array.new(12_000) { |i| "Task #{i}" }.join('\n'), format: "todotxt")
      notes.create(nil, "Today", "", format: "todotxt")
      known = np_known(notes, "Recipe: R\n#{NP_LATE}  Move late to [[Today]]\n" + NP_LATE.sub("late", "after"))
      known.map(&.name).should eq ["late", "after"]
      known[0].value.as(BurlRecipe::Tasks).count.should eq 12_000
      known[1].waits_on.should eq 3
    end
  end

  # Planning a call plans every call under it, so ten verbs that each call
  # the next eight times are 8**9 steps. Predicted: the pass plans none of
  # them. Before the change this example does not end.
  it "plans no verb's steps, so verbs that call many others cost nothing" do
    with_test_db do |db|
      verbs = (1..10).map do |k|
        steps = k == 10 ? "  Rename x to \"Done\"" : Array.new(8, "  Wide#{k + 1} x").join('\n')
        "Verb: Wide#{k} {x: note}\n  Doc: D\n  x: the note\n#{steps}"
      end
      known = np_known(np_notes(db), "Recipe: R\n  Wide1 [[Today]]\n#{NP_LATE}\n" + verbs.join("\n\n"))
      known.map { |name| {name.name, name.waits_on} }.should eq [{"late", 2}]
    end
  end
end

# The gray note on a Find that finds nothing now (burl-coordinator,
# 2026-12-21), as the pass gives it from a real notebook.
describe "Burl::Recipe::NamePass.read" do
  it "gives each Find of a recipe note that finds nothing, and the names as before" do
    with_test_db do |db|
      notes = np_notes(db)
      notes.create(nil, "Plan", "## Log\n\none", format: "markdown")
      body = "Recipe: R\n  Find heading named \"Log\" in [[Plan]] as logs\n  Find heading named \"Gone\" in [[Plan]] as gone\n" \
             "  Find task like \"Call *\" in [[Inbox]] as next and rest"
      id = notes.create(nil, "R", body, format: "recipe").id
      read = Burl::Recipe::NamePass.read(notes, body, "recipe", id, NP_DAY)
      read.nothing.map { |found| {found.line, found.message} }.should eq [
        {3, "This finds nothing now."}, {4, "This finds nothing now, so a run would stop here."},
      ]
      read.names.should eq Burl::Recipe::NamePass.known(notes, body, "recipe", id, NP_DAY)
    end
  end

  # A verb may write any note, so a Find below a call waits on it.
  it "gives none below a call to a verb" do
    with_test_db do |db|
      body = "Recipe: R\n  Tidy [[Today]]\n  Find task like \"Call *\" in [[Inbox]] as calls\n\n" \
             "Verb: Tidy {x: note}\n  Doc: Tidies.\n  x: the note\n  Rename x to \"Done\""
      notes = np_notes(db)
      id = notes.create(nil, "R", body, format: "recipe").id
      Burl::Recipe::NamePass.read(notes, body, "recipe", id, NP_DAY).nothing.should be_empty
    end
  end

  it "gives none for a fence" do
    with_test_db do |db|
      notes = np_notes(db)
      body = "```recipe\nFind task like \"Call *\" in [[Inbox]] as calls\n```"
      id = notes.create(nil, "R", body, format: "markdown").id
      Burl::Recipe::NamePass.read(notes, body, "markdown", id, NP_DAY).nothing.should be_empty
    end
  end
end

require "./spec_helper"

# Epic RECIPES 2, slice 3 (note 2892; burl-coordinator, 2026-12-23): a name a
# recipe makes itself, by a step of its own or of a verb it calls, gets no id
# in that note. Such a recipe says what the thing is called, so there is
# nothing to follow. Each example says what was predicted.

private MN_PLAN = "## Costs\n\n| A |\n|---|\n| 1 |\n\n## Log\n\nText"

private def mn_notes(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Plan", MN_PLAN, format: "markdown")
    notes.create(nil, "Other", MN_PLAN, format: "markdown")
    yield notes
  end
end

# `steps` as the editor saves them as recipe lines, `saved` the text the edit
# began from.
private def mn_save(notes : Burl::Notes, steps : Array(String), saved : String? = nil) : String
  body = "Recipe: R\n#{steps.map { |step| "  #{step}" }.join('\n')}"
  body = Burl::Recipe::TableRefs.bind(notes, body, saved: saved) || body
  Burl::Recipe::PlaceRefs.bind(notes, body, saved: saved) || body
end

# The quotes of `body` that hold ids, by their words.
private def mn_pinned(body : String) : Array(String)
  body.scan(/"([^"]*?)(?:::[0-9a-f]{32})+"/).map(&.[1])
end

private def mn_pins(steps : Array(String)) : Array(String)
  pins = [] of String
  mn_notes { |notes| pins = mn_pinned(mn_save(notes, steps)) }
  pins
end

private MN_FINDS = [%(Find heading named "costs" in [[Plan]] as a), %(Find table named "Costs" in [[Plan]] as b),
                    %(Find "h2[Costs] > table" in [[Plan]] as c), %(Find heading named "Log" in [[Plan]] as d)]

describe "a name the recipe makes itself" do
  # Predicted: all four are remembered where nothing makes a name.
  it "is remembered where no step makes it" do
    mn_pins(MN_FINDS).should eq ["costs", "Costs", "h2[Costs] > table", "Log"]
  end

  # Predicted: a table added, in the same note, takes the ids from all three
  # that name it, and from none that names another heading.
  it "gets no id when a step adds a table of that name to the note" do
    mn_pins(MN_FINDS + [%(Add table "Costs" to [[Plan]] with columns "a")]).should eq ["Log"]
  end

  # Predicted: the same for a heading that comes in with text: added, put in
  # place of another, or typed over a heading's words. The last two steps name
  # Log in a place of their own, which they only replace, so it is remembered.
  it "gets no id when a step writes a heading of that name" do
    [%(Add text "## Costs" to [[Plan]]), %(Replace heading named "Log" in [[Plan]] with "## Costs"),
     %(Replace text of heading named "Log" in [[Plan]] with "Costs")].each do |step|
      mn_pins(MN_FINDS.first(3) + [step]).reject("Log").should eq([] of String), step
    end
  end

  # Predicted: text with no heading in it makes no name, and neither does a
  # table added to another note.
  it "keeps its id when the step makes nothing of that name there" do
    [%(Add text "Costs" to [[Plan]]), %(Add table "Costs" to [[Other]] with columns "a")].each do |step|
      mn_pins(MN_FINDS + [step]).should eq(["costs", "Costs", "h2[Costs] > table", "Log"]), step
    end
  end

  # Predicted: the making step is in a verb the recipe calls, through a second
  # verb, and names its note by a slot, so it may be any: no id.
  it "gets no id when a verb it calls makes it" do
    mn_notes do |notes|
      notes.create(nil, "Rebuild", "Verb: Rebuild {n: note}\n  Doc: Makes it.\n  n: The note.\n  Add table \"Costs\" to n with columns \"a\"", format: "recipe")
      notes.create(nil, "Tidy up", "Verb: Tidy up\n  Doc: Calls the other.\n  Rebuild [[Other]]", format: "recipe")
      mn_pinned(mn_save(notes, MN_FINDS + ["Tidy up"])).should eq ["Log"]
    end
  end

  # Predicted: the recipe only reads Log, so its place follows a rename.
  it "still follows a heading it only reads" do
    mn_notes do |notes|
      plan = notes.all.find!(&.title.== "Plan")
      body = mn_save(notes, MN_FINDS.last(1) + [%(Add table "Sums" to [[Plan]] with columns "a")])
      recipe = notes.create(nil, "R", body, format: "recipe")
      notes.set_body_lines(plan.id, notes.blocks.of(plan.id).map { |b| {b.stable_id.as(String?), b.text == "## Log" ? "## Diary" : b.text} })
      notes.find(recipe.id).not_nil!.body.should contain %(heading named "Diary::)
    end
  end

  # Predicted: ids written before the making step was there come off when a
  # person saves it with the step, and the words stay.
  it "loses the ids it had at the next save by a person" do
    mn_notes do |notes|
      before = mn_save(notes, MN_FINDS)
      mn_pinned(before).size.should eq 4
      after = "#{before}\n  Add table \"Costs\" to [[Plan]] with columns \"a\""
      saved = Burl::Recipe::TableRefs.bind(notes, after, saved: before) || after
      saved = Burl::Recipe::PlaceRefs.bind(notes, saved, saved: before) || saved
      mn_pinned(saved).should eq ["Log"]
      saved.should contain %(Find table named "Costs" in [[Plan]] as b)
    end
  end
end

require "./spec_helper"

# Epic RECIPES 2, slice 3: a recipe stays accepted when burl itself writes a
# renamed heading into its step (note 2892, *Acceptance follows burl's own
# rewrite*; burl-coordinator and security-coordinator, 2026-12-22). Each
# example is a row of that note's table, with what it predicts.

private AC_PLAN = "## Costs\n\n| A |\n|---|\n| 1 |\n\n## Log\n\nText"

private record AcceptCase, notes : Burl::Notes, plan : Burl::Note, recipe : Burl::Note, acceptance : Burl::Recipe::Acceptance do
  def accepted? : Bool
    acceptance.accepted?(recipe.id)
  end

  def body : String
    notes.find(recipe.id).not_nil!.body
  end

  # `lines` typed over the note's lines that read as their keys.
  def retype!(lines : Hash(String, String)) : Nil
    notes.set_body_lines(plan.id, notes.blocks.of(plan.id).map { |b| {b.stable_id.as(String?), lines[b.text]? || b.text} })
  end
end

# A recipe with `step`, its ids written, accepted on this computer.
private def ac_case(db, step : String = %(Find "h2[Costs] > table" in [[Plan]] as got), more : String = "") : AcceptCase
  notes = Burl::Notes.new(db.db)
  plan = notes.create(nil, "Plan", AC_PLAN, format: "markdown")
  body = "Recipe: R\n  #{step}#{more}"
  body = Burl::Recipe::TableRefs.bind(notes, body) || body
  body = Burl::Recipe::PlaceRefs.bind(notes, body) || body
  recipe = notes.create(nil, "R", body, format: "recipe")
  acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
  acceptance.accept!(recipe.id).should be_true
  AcceptCase.new(notes, plan, recipe, acceptance)
end

describe "an accept carried over burl's own rewrite of a step" do
  # Predicted: still accepted, at the time it was, with the new name in the
  # step: a place, and a table's name as well.
  it "stays when a heading is renamed, and keeps its time" do
    [%(Find "h2[Costs] > table" in [[Plan]] as got), %(Find table named "Costs" in [[Plan]] as got),
     %(Add text "New" to heading named "Costs" in [[Plan]])].each do |step|
      with_test_db do |db|
        a = ac_case(db, step)
        db.db.exec("UPDATE recipe_acceptance SET accepted_at = '2026-01-02T03:04:05.000Z'")
        a.retype!({"## Costs" => "## Spend"})
        a.body.should contain "Spend"
        a.accepted?.should be_true
        db.db.query_one("SELECT accepted_at FROM recipe_acceptance", as: String).should eq "2026-01-02T03:04:05.000Z"
      end
    end
  end

  # Predicted: the query decides what is found, so the words are as accepted.
  it "stays when a second table is found and its id is added" do
    with_test_db do |db|
      a = ac_case(db)
      lines = a.notes.blocks.of(a.plan.id).map { |b| {b.stable_id.as(String?), b.text} }
      ["", "| B |", "|---|", "| 2 |"].reverse_each { |text| lines.insert(5, {nil, text}) }
      before = a.body
      a.notes.set_body_lines(a.plan.id, lines)
      a.body.should_not eq before
      a.accepted?.should be_true
    end
  end

  # Predicted: burl writes the new name, and the accept that was not there
  # does not come back with it.
  it "is not given to a recipe that was edited since it was accepted" do
    with_test_db do |db|
      a = ac_case(db)
      a.notes.set_body(a.recipe.id, a.body + "\n  Delete [[Plan]]")
      a.retype!({"## Costs" => "## Spend"})
      a.body.should contain "Spend"
      a.accepted?.should be_false
    end
  end

  # Predicted: the words a person sees are the same and the accept is gone; a
  # rename after it does not bring it back.
  it "is not given to a recipe whose hidden id somebody changed" do
    with_test_db do |db|
      a = ac_case(db)
      id = a.notes.blocks.of(a.plan.id).find!(&.text.== "| A |").stable_id
      other = a.notes.blocks.of(a.plan.id).find!(&.text.== "Text").stable_id
      a.notes.set_body(a.recipe.id, a.body.sub(id, other))
      a.accepted?.should be_false
      a.retype!({"## Costs" => "## Spend"})
      a.accepted?.should be_false
    end
  end

  # Predicted: a verb it calls was edited, so it was not accepted just before.
  it "is not given to a recipe whose verb was edited since" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      verb = notes.create(nil, "Tidy", "Verb: Tidy {n: note}\n  Doc: Tidies.\n  n: The note.\n  Archive n", format: "recipe")
      notes.create(nil, "Old", "Old")
      a = ac_case(db, more: "\n  Tidy [[Old]]")
      a.accepted?.should be_true
      a.notes.set_body(verb.id, "Verb: Tidy {n: note}\n  Doc: Tidies.\n  n: The note.\n  Delete n")
      a.retype!({"## Costs" => "## Spend"})
      a.body.should contain "Spend"
      a.accepted?.should be_false
    end
  end

  # Predicted: the step takes the heading made again under its name, which is
  # not what it was accepted with: another id.
  it "is not carried to another heading with the same name" do
    with_test_db do |db|
      a = ac_case(db, %(Find table named "Costs" in [[Plan]] as got))
      before = a.body
      a.notes.set_body_lines(a.plan.id, a.notes.blocks.of(a.plan.id).map { |b| {b.text == "## Costs" ? nil : b.stable_id.as(String?), b.text} })
      a.body.should_not eq before
      a.accepted?.should be_false
    end
  end
end

describe Burl::Recipe::Carry do
  id, other, heading = "a" * 32, "b" * 32, "c" * 32
  step = ->(place : String) { "Recipe: R\n  Find #{place} in [[Plan]] as got\n  Archive [[Old]]" }
  was = step.call(%("h2[Costs] > table::#{id}::#{heading}"))

  # Predicted: true for a name and for an id more; false when anything outside
  # the quote is another byte, a thing found is gone or another, the ids are
  # taken out, or a quote ends elsewhere.
  it "allows only what burl's own rewrite changes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      {"Plan", "Old", "New"}.each { |title| notes.create(nil, title) }
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      carried = ->(after : String) { Burl::Recipe::Carry.same?(was, after, "recipe", vocabulary, nil) }
      carried.call(step.call(%("h2[Spend] > table::#{id}::#{heading}"))).should be_true
      carried.call(step.call(%("h2[Costs] > table::#{id}::#{other}::#{heading}"))).should be_true
      bare = step.call(%("h2[Costs] > table"))
      Burl::Recipe::Carry.same?(bare, was, "recipe", vocabulary, nil).should be_true
      Burl::Recipe::Carry.same?(bare, was.sub("Costs", "Spend"), "recipe", vocabulary, nil).should be_false
      [step.call(%("h2[Spend] > table::#{other}::#{heading}")), bare, was.sub("[[Old]]", "[[New]]"), was + " ",
       was.sub("  Archive", "   Archive"), was.sub(%(" in [[Plan]] as got), %( in [[Plan]] as got")),
       was.sub("Find ", "Find  ")].each { |after| carried.call(after).should be_false }
    end
  end
end

require "./spec_helper"

# Epic RECIPES 2, slice 3, unit B4 (note 2892; 2861, *Design of the binding*,
# "Two computers"): one computer renames a heading, so burl rewrites the step
# that names it, and a person edits that step on another. What the person typed
# is never lost, and their words take the new name where both changes fit.
# Each example says what was predicted.

private TC_PLAN = "## Costs\n\n| A |\n|---|\n| 1 |\n\n## Log\n\n| B |\n|---|\n| 2 |"

private TC_RECIPE = %(Recipe: R\n  Find "h2[Costs] > table" in [[Plan]] as got\n  Count got as n)

private def tc_rename(notes : Burl::Notes, plan : Burl::Note) : Nil
  notes.set_body_lines(plan.id, notes.blocks.of(plan.id).map { |b| {b.stable_id.as(String?), b.text == "## Costs" ? "## Spend" : b.text} })
end

# The recipe saved with `from` typed over as `to`, as the editor saves it: each
# line keeps its id, and a quote the person changed gets the ids of what it
# finds now.
private def tc_edit(notes : Burl::Notes, recipe : Burl::Note, from : String, to : String) : Nil
  was = notes.find(recipe.id).not_nil!.body
  body = was.sub(from, to)
  lines = (Burl::Recipe::PlaceRefs.bind(notes, body, saved: was) || body).split('\n')
  notes.set_body_lines(recipe.id, notes.blocks.of(recipe.id).map_with_index { |b, i| {b.stable_id.as(String?), lines[i]} })
end

# The recipe at home after the copy's changes are merged in, its ids taken
# out, and the lines that wait there for an answer. `renames` says which side
# renames the heading; the other edits the step.
private def tc_merge(renames : Symbol, from : String, to : String) : {String, Array({String?, String})}
  body, waiting = "", [] of {String?, String}
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    plan = notes.create(nil, "Plan", TC_PLAN, format: "markdown")
    recipe = notes.create(nil, "R", Burl::Recipe::PlaceRefs.bind(notes, TC_RECIPE).not_nil!, format: "recipe")
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        there = Burl::Notes.new(copy.db)
        plan_there = there.all.find!(&.stable_id.== plan.stable_id)
        recipe_there = there.all.find!(&.stable_id.== recipe.stable_id)
        renames == :copy ? tc_rename(there, plan_there) : tc_edit(there, recipe_there, from, to)
      ensure
        copy.save
        copy.close
      end
      renames == :copy ? tc_edit(notes, recipe, from, to) : tc_rename(notes, plan)
      home.save
      home.import_from!(copy_path)
      body = notes.find(recipe.id).not_nil!.body.gsub(/(?:::[0-9a-f]{32})+/, "")
      waiting = Burl::Conflicts.pending(home).map { |row| {row.mine_text, row.theirs_text} }
      STDERR.puts "two copies, #{renames} renames, #{from.inspect} to #{to.inspect}:\n#{notes.find(recipe.id).not_nil!.body}\nwaiting #{waiting}"
    end
  end
  {body, waiting}
end

describe "a heading renamed on one computer and its step edited on another" do
  # Predicted: two lines of the recipe changed, so both go in and nothing is
  # asked. The control: it shows the rename does arrive.
  it "takes both when the person edited another line" do
    {:home, :copy}.each do |renames|
      body, waiting = tc_merge(renames, "Count got as n", "Count got as total")
      body.should eq TC_RECIPE.sub("Costs", "Spend").sub("as n", "as total")
      waiting.should be_empty
    end
  end

  # Predicted: the design's rule, and likely not what happens today: burl's
  # rewrite and the person's words meet on one line, which may be asked about.
  it "keeps the person's words, with the new name, when both changed the step's line" do
    {:home, :copy}.each do |renames|
      body, waiting = tc_merge(renames, "as got", "as costs")
      body.should eq TC_RECIPE.sub("Costs", "Spend").sub("as got", "as costs")
      waiting.should be_empty
    end
  end

  # Predicted: burl's rewrite and the person's new query meet on one line, which
  # is asked about as any line two computers changed is. The computer that
  # merges keeps its own, and the other line waits (burl-coordinator,
  # 2026-12-23). Nothing is lost.
  it "asks when the person changed what the step looks for, and loses neither line" do
    renamed, edited = TC_RECIPE.sub("Costs", "Spend"), TC_RECIPE.sub("h2[Costs]", "h2[Log]")
    step = ->(body : String) { body.lines[1] }
    {:home => {renamed, edited}, :copy => {edited, renamed}}.each do |renames, (kept, other)|
      body, waiting = tc_merge(renames, "h2[Costs]", "h2[Log]")
      body.should eq kept
      waiting.map { |pair| pair.map { |line| line.try(&.gsub(/(?:::[0-9a-f]{32})+/, "")) } }.should eq [{step.call(kept), step.call(other)}]
    end
  end
end

# Whether home's accept of the recipe holds after a copy's changes are merged
# in, and what waits for an answer there. Each block edits one side.
private def tc_accept(there_edit : (Burl::Notes, Burl::Note, Burl::Note) -> Nil,
                      home_edit : (Burl::Notes, Burl::Note) -> Nil = ->(_notes : Burl::Notes, _plan : Burl::Note) { nil }) : {Bool, Int32}
  held = {false, 0}
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    plan = notes.create(nil, "Plan", TC_PLAN, format: "markdown")
    notes.create(nil, "Tidy", "Verb: Tidy\n  Doc: Looks.\n  Find task in [[Plan]] as got", format: "recipe")
    body = Burl::Recipe::PlaceRefs.bind(notes, "#{TC_RECIPE}\n  Tidy").not_nil!
    recipe = notes.create(nil, "R", body, format: "recipe")
    acceptance = Burl::Recipe::Acceptance.new(home.db, notes)
    acceptance.accept!(recipe.id).should be_true
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        there = Burl::Notes.new(copy.db)
        all = there.all
        there_edit.call(there, all.find!(&.stable_id.== plan.stable_id), all.find!(&.stable_id.== recipe.stable_id))
      ensure
        copy.save
        copy.close
      end
      home_edit.call(notes, plan)
      home.save
      home.import_from!(copy_path)
      held = {acceptance.accepted?(recipe.id), Burl::Conflicts.pending(home).size}
    end
  end
  held
end

# The cases security-coordinator named (2026-12-23), from the accept's side.
describe "an accept when a rename comes from another computer" do
  # Predicted: the copy changes the heading's line alone, as a computer with no
  # rewrite of its own would, so this computer writes the step and carries the
  # accept; and so it does when both computers renamed it.
  it "stays when this computer writes the step itself, and nobody is asked" do
    line_only = ->(notes : Burl::Notes, plan : Burl::Note, _recipe : Burl::Note) do
      notes.blocks.set_text(notes.blocks.of(plan.id).find!(&.text.== "## Costs").stable_id, "## Spend")
    end
    rename = ->(notes : Burl::Notes, plan : Burl::Note, _recipe : Burl::Note) { tc_rename(notes, plan) }
    tc_accept(line_only).should eq({true, 0})
    tc_accept(rename, ->(notes : Burl::Notes, plan : Burl::Note) { tc_rename(notes, plan) }).should eq({true, 0})
  end

  # Predicted: the rewritten step arrives from the other computer, and home
  # never makes it, so home asks to accept it, and asks nothing else.
  it "asks when the rewritten step arrives from the other computer" do
    tc_accept(->(notes : Burl::Notes, plan : Burl::Note, _recipe : Burl::Note) { tc_rename(notes, plan) }).should eq({false, 0})
  end

  # Predicted: what came with the rename is somebody else's text, so it asks.
  it "is not carried when another change to the recipe or to its verb comes too" do
    tc_accept(->(notes : Burl::Notes, plan : Burl::Note, recipe : Burl::Note) do
      tc_rename(notes, plan)
      tc_edit(notes, recipe, "Count got as n", "Count got as total")
    end).first.should be_false
    tc_accept(->(notes : Burl::Notes, plan : Burl::Note, _recipe : Burl::Note) do
      tc_rename(notes, plan)
      verb = notes.all.find!(&.title.== "Tidy")
      notes.set_body(verb.id, "#{verb.body}\n  Find task in [[Plan]] as more")
    end).first.should be_false
  end
end

# A choice out of the conflict views is a person's, so it keeps no accept:
# only the text that was accepted stays accepted (security-coordinator,
# 2026-12-23).
describe "an accept when the waiting line of a step is chosen" do
  # Predicted: home renames and stays accepted; the copy's line waits. Keeping
  # home's line changes nothing. Taking the copy's, or saving any other text,
  # one with every id in it too, asks again.
  it "is kept only when the accepted text stays" do
    {Burl::Conflicts::Resolution::Mine, Burl::Conflicts::Resolution::Theirs, Burl::Conflicts::Resolution::Edited}.each do |choice|
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        plan = notes.create(nil, "Plan", TC_PLAN, format: "markdown")
        recipe = notes.create(nil, "R", Burl::Recipe::PlaceRefs.bind(notes, TC_RECIPE).not_nil!, format: "recipe")
        acceptance = Burl::Recipe::Acceptance.new(home.db, notes)
        acceptance.accept!(recipe.id).should be_true
        home.save
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            there = Burl::Notes.new(copy.db)
            tc_edit(there, there.all.find!(&.stable_id.== recipe.stable_id), "h2[Costs]", "h2[Log]")
          ensure
            copy.save
            copy.close
          end
          tc_rename(notes, plan)
          home.save
          home.import_from!(copy_path)
          acceptance.accepted?(recipe.id).should be_true
          row = Burl::Conflicts.pending(home).first
          typed = choice.edited? ? row.theirs_text.sub("as got", "as costs") : nil
          Burl::Conflicts.resolve!(home, row.id, choice, typed)
          acceptance.accepted?(recipe.id).should eq(choice.mine?), choice.to_s
        end
      end
    end
  end
end

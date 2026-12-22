require "./spec_helper"
require "./support/app_helpers"

# What the RUN panel says a finished write step did (epic RECIPES 2; frames
# rl5-02, rl4-04 and rl8-12). Each step runs three ways: on one item, on a
# list through burl's own list step, and on a list through a verb of the
# notebook. The three have their own words, so a change to one step can be
# wrong in one way only: `Move` over a verb's list named the note it moved
# to where it should name the task. Every `ww_` helper is this file's own:
# every ui spec compiles into one binary.
class Burl::UI::App
  # Accepts recipe `id`, steps `count` times and gives the lines under the
  # last step's heading that say what it did: an item's name or its change.
  def ww_said(id : Int64, count : Int32) : Array(String)
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_accept!
    recipe_accept_confirm!
    count.times { recipe_step! }
    state = recipe_run_state.not_nil!
    lines = recipe_detail_lines(state, state.run.not_nil!)
    at = lines.index! { |text, _| text.in?("CHANGES", "THIS STEP'S CHANGE") }
    lines[at..].select { |_, ink| ink.in?(:bold, :ok, :fail, :fail_bold) }.map(&.[0].strip)
  end

  # How many tasks the last step's line counts, and what the panel says an
  # undo does.
  def ww_count : {String?, String?}
    state = recipe_run_state.not_nil!
    run = state.run.not_nil!
    lines = recipe_detail_lines(state, run)
    {recipe_task_count(run.records.last), lines.map(&.[0]).find(&.starts_with?("Undo puts"))}
  end
end

private WW_READS = {
  "task" => "Tasks of [[Inbox]] with project \"home\" as all",
  "row"  => "Find table in [[Stock]] as all",
  "note" => "Notes of [[Box]] as all",
  "card" => "Find task in [[Board]] as all",
}

private def ww_notes(db : Burl::Database) : Burl::Notes
  notes = Burl::Notes.new(db.db)
  notes.create(nil, "Inbox", "Buy stamps +home\nCall Mom +home\nWalk the dog", format: "todotxt")
  notes.create(nil, "Today", "Water the plants", format: "todotxt")
  notes.create(nil, "Board", "## Next\n- [ ] Paint\n- [ ] Sand\n\n## Done", format: "markdown")
  notes.create(nil, "Filed", "| Item |\n| --- |", format: "markdown")
  notes.create(nil, "Kept", "| Item | Due |\n| --- | --- |", format: "markdown")
  notes.create(nil, "Stock", "| Item | Due |\n| --- | --- |\n| Pens | May |\n| Ink | June |", format: "markdown")
  box = notes.create(nil, "Box")
  {"Trip", "Garden"}.each { |title| notes.create(box.id, title) }
  # The Archive section, which the first note archived makes.
  old = notes.create(nil, "Old").id
  Burl::Verbs.find("note.archive").not_nil!.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"id":#{old}}))))
  notes
end

# What the panel says after `step`, with `lines` before it.
private def ww_says(kind : String, lines : Array(String), step : String, verb : String? = nil) : Array(String)
  ww_panel(kind, lines, step, verb)[0]
end

# The same, with the count and the undo line (`ww_count`).
private def ww_panel(kind : String, lines : Array(String), step : String, verb : String? = nil) : {Array(String), {String?, String?}}
  said = {[] of String, {nil.as(String?), nil.as(String?)}}
  with_test_db do |db|
    notes = ww_notes(db)
    notes.create(nil, "Each", verb, format: "recipe") if verb
    steps = [WW_READS[kind]] + lines + [step]
    recipe = notes.create(nil, "Go", "Recipe: Go\n#{steps.map { |s| "  #{s}" }.join('\n')}", format: "recipe")
    db.save
    app = Burl::UI::App.new(notes, db)
    said = {app.ww_said(recipe.id, steps.size), app.ww_count}
  end
  said
end

# On one item: the first of the list.
private def ww_one(kind : String, step : String) : Array(String)
  ww_says(kind, ["Decompose all as item and others"], step.sub("IT", "item"))
end

private def ww_own(kind : String, step : String) : Array(String)
  ww_says(kind, [] of String, step.sub("IT", "all"))
end

# Through a verb note that takes the step on each item of a list.
private def ww_verb(kind : String, step : String) : Array(String)
  ww_says(kind, [] of String, "Do it to each of all", <<-TEXT)
    Verb: Do it to each of {items: #{kind}s}
      Doc: Takes the first, then the rest.
      items: the ones to take
      Decompose items as item and others
      #{step.sub("IT", "item")}
      Do it to each of others

    Verb: Do it to each of {items: no #{kind}s}
      Doc: Nothing is left.
      items: the ones to take
    TEXT
end

private def ww_body(title : String, added : Int32, removed : Int32) : String
  "+ rewrite the body of #{title} (+#{added} -#{removed} lines)"
end

describe "what the run panel says a finished write step did" do
  # Predicted: a move of one task is the two notes it changed; over a list
  # each task is named, with where it went, and never as the note it went to.
  it "says each task a Move moved" do
    step = "Move IT to [[Today]]"
    ww_one("task", step).should eq [ww_body("Inbox", 0, 1), ww_body("Today", 1, 0)]
    ww_own("task", step).should eq ["Buy stamps +home", "moved from Inbox to Today", "Call Mom +home", "moved from Inbox to Today"]
    ww_verb("task", step).should eq ["+ move Buy stamps +home to Today", "+ move Call Mom +home to Today"]
  end

  # Predicted: a row is named by what it was made from: a task's text, a
  # row's first cell or a note's title. A note already in the table adds no row, and
  # is still named.
  it "says what each row was made from" do
    named = {"task" => {"Buy stamps +home", "Call Mom +home"}, "row" => {"Pens", "Ink"}, "note" => {"Trip", "Garden"}}
    named.each do |kind, (first, second)|
      # A row goes to a table with its own columns.
      to = kind == "row" ? "Kept" : "Filed"
      ww_one(kind, "Add a row to [[#{to}]] from IT").should eq [ww_body(to, 1, 0)]
      ww_verb(kind, "Add a row to [[#{to}]] from IT")
        .should eq ["+ add a row to #{to}: #{first}", "+ add a row to #{to}: #{second}"]
    end
    ww_own("task", "Add rows to [[Filed]] from IT").should eq ["Buy stamps +home", "added to Filed", "Call Mom +home", "added to Filed"]
    ww_own("row", "Add rows to [[Kept]] from IT")
      .should eq ["row 1   Pens", ww_body("Kept", 1, 0), "row 2   Ink", ww_body("Kept", 1, 0)]
    ww_own("note", "Add rows to [[Filed]] from IT").should eq ["Trip", "added to Filed", "Garden", "added to Filed"]
    ww_says("note", ["Add rows to [[Filed]] from all"], "Add rows to [[Filed]] from all")
      .should eq ["Trip", "already in Filed", "Garden", "already in Filed"]
  end

  # Predicted: Delete and the two moves to a place take a list whole and
  # write each note once, so each task is named with where it was or went,
  # and is counted. A move that has nothing to do says so of each task.
  it "says each task of a list that a step took whole" do
    ww_panel("task", [] of String, "Delete all").should eq({
      ["Buy stamps +home", "deleted from Inbox", "Call Mom +home", "deleted from Inbox"], {"2 tasks", "Undo puts both back."},
    })
    ww_panel("card", [] of String, "Move all to heading named \"Done\" in [[Board]]").should eq({
      ["Paint", "moved to Done in Board", "Sand", "moved to Done in Board"], {"2 tasks", "Undo puts both back."},
    })
    ww_panel("task", [] of String, "Move all before task like \"Water*\" in [[Today]]").should eq({
      ["Buy stamps +home", "moved before Water the plants in Today", "Call Mom +home", "moved before Water the plants in Today"],
      {"2 tasks", "Undo puts both back."},
    })
    ww_panel("task", [] of String, "Move all before task like \"Walk*\" in [[Inbox]]").should eq({
      ["Buy stamps +home", "already there", "Call Mom +home", "already there"], {"2 tasks", nil},
    })
  end

  # Predicted: a step that changes a task or a row where it is names the
  # note it is in; burl's own list step names each item above that, and
  # Delete, which takes the list whole, says it of each task (above).
  {"Set due of IT to \"2026-12-24\""     => {"task", 1},
   "Set priority of IT to \"A\""         => {"task", 1},
   "Set status of IT to \"done\""        => {"task", 1},
   "Delete IT"                           => {"task", 0},
   "Set \"Due\" of IT to \"2026-12-24\"" => {"row", 1},
   "Clear \"Due\" of IT"                 => {"row", 1}}.each do |step, (kind, added)|
    it "says the note #{step.sub("IT", "a #{kind}")} changed, for one and for a list" do
      note = kind == "task" ? "Inbox" : "Stock"
      line = ww_body(note, added, 1)
      ww_one(kind, step).should eq [line]
      ww_verb(kind, step).should eq [line, line]
      own = kind == "task" ? {"Buy stamps +home", line.lchop("+ "), "Call Mom +home", line.lchop("+ ")} : {"row 1   Pens", line, "row 2   Ink", line}
      ww_own(kind, step).should eq own.to_a unless step == "Delete IT"
    end
  end

  # Predicted: a note that is archived or deleted is named itself, and so is
  # each of a list.
  it "says each note that was put away" do
    {"Archive IT" => "Archive", "Delete IT" => "Deleted"}.each do |step, section|
      ww_one("note", step).first.should eq "+ move Trip under #{section}"
      said = ww_verb("note", step)
      said.should contain "+ move Trip under #{section}"
      said.should contain "+ move Garden under #{section}"
    end
    ww_own("note", "Delete IT").should eq ["+ move Trip under Deleted", "+ move Garden under Deleted"]
  end
end

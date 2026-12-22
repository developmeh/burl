require "./spec_helper"

# Plan 430, RL9b (slice 2478, *Ruled*; burl-coordinator, 2026-12-21): a
# recipe pinned to a {table} heading follows the heading. After a save of
# the table's note, a renamed heading's name is written into the step (AC
# 5a) and a re-made heading's id is (AC 2), in place and invisibly; a save
# of a note with no {table} looks for nothing. Each example says what was
# predicted.

private RS_LOG = "## Filed calls {table}\n| Task | Date |\n|---|---|\n| Call the bank @calls | 2026-12-08 |"

private def rs_setup(db) : {Burl::Notes, Burl::Note, Burl::Note, String}
  notes = Burl::Notes.new(db.db)
  log = notes.create(nil, "Calls log", format: "markdown", body: RS_LOG)
  heading = notes.blocks.of(log.id).first.stable_id
  recipe = notes.create(nil, "Calls this week", format: "recipe",
    body: %(Recipe: Calls this week\n  Rows of [[Calls log]] with table "Filed calls::#{heading}" as filed))
  {notes, log, recipe, heading}
end

# The note's lines, the heading's text changed and its id kept, as the
# editor's save sends them (`BodyBlocks.flush!`).
private def rs_rename(notes : Burl::Notes, log : Burl::Note, to : String) : Nil
  lines = notes.blocks.of(log.id).map { |b| {b.stable_id.as(String?), b.text.starts_with?("## ") ? "## #{to} {table}" : b.text} }
  notes.set_body_lines(log.id, lines)
end

private def rs_reads(notes : Burl::Notes, recipe : Burl::Note) : Array(String)
  body = notes.find(recipe.id).not_nil!.body
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  run = Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 21))
  run.run!
  run.bindings["filed"].as(BurlRecipe::Rows).item_labels
end

private def rs_marks(notes : Burl::Notes, recipe : Burl::Note) : Array(String)
  Burl::Recipe.lint(notes.find(recipe.id).not_nil!.body, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id).map(&.message)
end

describe "a recipe's pinned table following its heading (plan 430, RL9b)" do
  # Predicted (AC 5a): a rename in the editor keeps the heading's id, and
  # the step is rewritten to the new name with the same id; the recipe's
  # updated_at stays, and it still reads the table.
  it "rewrites the step's name when the heading is renamed in the editor" do
    with_test_db do |db|
      notes, log, recipe, heading = rs_setup(db)
      updated = notes.find(recipe.id).not_nil!.updated_at
      rs_rename(notes, log, "Calls filed")
      notes.find(recipe.id).not_nil!.body.should contain %(with table "Calls filed::#{heading}")
      notes.find(recipe.id).not_nil!.updated_at.should eq updated
      rs_reads(notes, recipe).should eq ["Call the bank @calls"]
      rs_marks(notes, recipe).should be_empty
    end
  end

  # Predicted (AC 5a, as an assistant renames a heading): MCP's
  # burl_note_set_line merges the one line by its stable id, keeping it, so
  # the step takes the new name with the same id.
  it "rewrites the step's name when an assistant renames the heading with set_line" do
    with_test_db do |db|
      notes, log, recipe, heading = rs_setup(db)
      tools = Burl::MCP::Tools.new(notes, db)
      base = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{log.id}}))))["hash"].as_s
      tools.call("burl_note_set_line", JSON.parse(%({"id":#{log.id},"stable_id":#{heading.to_json},"text":"## Calls filed {table}","base":#{base.to_json}})))
      notes.blocks.of(log.id).first.stable_id.should eq heading
      notes.find(recipe.id).not_nil!.body.should contain %(with table "Calls filed::#{heading}")
      rs_reads(notes, recipe).should eq ["Call the bank @calls"]
    end
  end

  # Predicted: a whole-body write gives a renamed heading a new id, so the
  # step is left as written and marked gone (AC 5a, finding (a)).
  it "leaves the step, marked gone, when a whole-body write renames the heading" do
    with_test_db do |db|
      notes, log, recipe, heading = rs_setup(db)
      notes.set_body(log.id, RS_LOG.sub("Filed calls", "Calls filed"))
      notes.find(recipe.id).not_nil!.body.should contain %(with table "Filed calls::#{heading}")
      rs_marks(notes, recipe).should eq ["Calls this week reads the table Filed calls in Calls log, which is gone."]
    end
  end

  # Predicted (AC 2): the heading made again with a new id and the same
  # name, as a paste from elsewhere makes it, gives the step that id.
  it "rebinds the step to a heading made again under the same name" do
    with_test_db do |db|
      notes, log, recipe, heading = rs_setup(db)
      lines = notes.blocks.of(log.id).map { |b| {b.text.starts_with?("## ") ? nil : b.stable_id.as(String?), b.text} }
      notes.set_body_lines(log.id, lines)
      fresh = notes.blocks.of(log.id).first.stable_id
      fresh.should_not eq heading
      notes.find(recipe.id).not_nil!.body.should contain %(with table "Filed calls::#{fresh}")
      rs_reads(notes, recipe).should eq ["Call the bank @calls"]
    end
  end

  # Predicted (AC 2): a second copy pasted while the original stands
  # changes nothing, the id still finding the original, and the step is
  # marked for the two names.
  it "keeps reading the original when a copy is pasted, and marks the step" do
    with_test_db do |db|
      notes, log, recipe, heading = rs_setup(db)
      lines = notes.blocks.of(log.id).map { |b| {b.stable_id.as(String?), b.text} }
      lines += [{nil.as(String?), ""}] + RS_LOG.sub("Call the bank", "Call the shop").split('\n').map { |t| {nil.as(String?), t} }
      notes.set_body_lines(log.id, lines)
      notes.find(recipe.id).not_nil!.body.should contain %(with table "Filed calls::#{heading}")
      # A marked step runs nothing (item 8), so what it reads is what its
      # pinned id finds: the original, the first of the note's tables.
      found = Burl::TableNames.find(Burl::TableNames.lines_of(notes, log.id), "Filed calls::#{heading}")
      found.heading.try(&.line).should eq 0
      found.index.should eq 0
      rs_marks(notes, recipe).should eq [%(Two tables in Calls log are named "Filed calls". Rename one.)]
    end
  end

  # Predicted: a recipe in a markdown note's fence follows the heading as a
  # recipe note does, its other lines and its updated_at kept; so does one
  # in the table's own note. Before, only recipe notes were looked at.
  it "rewrites a step in a recipe fence, in another note and in the table's own" do
    with_test_db do |db|
      notes, log, _, heading = rs_setup(db)
      fence = %(```recipe\nRecipe: Read the calls\n  Rows of [[Calls log]] with table "Filed calls::#{heading}" as filed\n```)
      other = notes.create(nil, "How we file", format: "markdown", body: "Some words.\n\n#{fence}\n\nMore words.")
      before = notes.find(other.id).not_nil!
      lines = notes.blocks.of(log.id).map { |b| {b.stable_id.as(String?), b.text} }
      notes.set_body_lines(log.id, lines + [{nil.as(String?), ""}] + fence.split('\n').map { |t| {nil.as(String?), t} })
      rs_rename(notes, log, "Calls filed")
      after = notes.find(other.id).not_nil!
      after.body.should eq before.body.sub("Filed calls::", "Calls filed::")
      after.updated_at.should eq before.updated_at
      own = notes.find(log.id).not_nil!.body
      own.should contain %(with table "Calls filed::#{heading}")
      own.should start_with "## Calls filed {table}"
    end
  end

  # Predicted: the same words outside a fence are text, and stay.
  it "leaves a step written as plain text in a markdown note" do
    with_test_db do |db|
      notes, log, _, heading = rs_setup(db)
      text = %(  Rows of [[Calls log]] with table "Filed calls::#{heading}" as filed)
      other = notes.create(nil, "How we file", format: "markdown", body: "Some words.\n#{text}")
      rs_rename(notes, log, "Calls filed")
      notes.find(other.id).not_nil!.body.should contain text
    end
  end

  # Predicted: a tree move of the table's note changes no line and no
  # link, so the recipe is untouched and reads the table.
  it "follows a tree move of the note with nothing rewritten" do
    with_test_db do |db|
      notes, log, recipe, _ = rs_setup(db)
      before = notes.find(recipe.id).not_nil!.body
      archive = notes.create(nil, "Archive of calls")
      notes.move(log.id, archive.id, "A0")
      notes.find(recipe.id).not_nil!.body.should eq before
      rs_reads(notes, recipe).should eq ["Call the bank @calls"]
    end
  end

  # Predicted (burl-coordinator's gate): a save of a markdown note with no
  # {table} looks for no recipe; one with a {table} heading looks once.
  it "looks for recipes only after a save of a note holding a {table} heading" do
    with_test_db do |db|
      notes, log, _, _ = rs_setup(db)
      plain = notes.create(nil, "Plain", format: "markdown", body: "Some text.")
      before = notes.table_resync_queries
      notes.set_body(plain.id, "Other text.")
      notes.table_resync_queries.should eq before
      rs_rename(notes, log, "Calls filed")
      notes.table_resync_queries.should eq before + 1
    end
  end
end

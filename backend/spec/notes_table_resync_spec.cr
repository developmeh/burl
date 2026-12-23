require "./spec_helper"

# Plan 430, RL9b (slice 2478, *Ruled*; burl-coordinator, 2026-12-21): a
# recipe pinned to a table's heading follows the heading. After a save of
# the table's note, a renamed heading's name is written into the step (AC
# 5a) and a re-made heading's id is (AC 2), in place and invisibly; a save
# of a note no recipe pins looks no further than its links. Each example says what was
# predicted.

private RS_LOG = "## Filed calls\n| Task | Date |\n|---|---|\n| Call the bank @calls | 2026-12-08 |"

private def rs_setup(db) : {Burl::Notes, Burl::Note, Burl::Note, String}
  notes = Burl::Notes.new(db.db)
  log = notes.create(nil, "Calls log", format: "markdown", body: RS_LOG)
  heading = notes.blocks.of(log.id).first.stable_id
  recipe = notes.create(nil, "Calls this week", format: "recipe",
    body: %(Recipe: Calls this week\n  Find table named "Filed calls::#{heading}" in [[Calls log]] as filed))
  {notes, log, recipe, heading}
end

# The note's lines, the heading's text changed and its id kept, as the
# editor's save sends them (`BodyBlocks.flush!`).
private def rs_rename(notes : Burl::Notes, log : Burl::Note, to : String) : Nil
  lines = notes.blocks.of(log.id).map { |b| {b.stable_id.as(String?), b.text.starts_with?("## ") ? "## #{to}" : b.text} }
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
  # Predicted: of two recipes pinned to one table, the one in Deleted keeps
  # its bytes and the live one, read after it, still follows the heading.
  # Before, the write to the first was refused and the second was not reached.
  it "passes over a recipe in Deleted, and rewrites the next one" do
    with_test_db do |db|
      notes, log, put_away, heading = rs_setup(db)
      body = notes.find(put_away.id).not_nil!.body
      live = notes.create(nil, "Calls again", format: "recipe", body: body)
      Burl::Deleted.trash!(notes, put_away.id)
      rs_rename(notes, log, "Calls filed")
      notes.find(put_away.id).not_nil!.body.should eq body
      notes.find(live.id).not_nil!.body.should eq body.sub("Filed calls::", "Calls filed::")
      body.should contain "Filed calls::#{heading}"
    end
  end

  # Predicted (AC 5a): a rename in the editor keeps the heading's id, and
  # the step is rewritten to the new name with the same id; the recipe's
  # updated_at stays, and it still reads the table.
  it "rewrites the step's name when the heading is renamed in the editor" do
    with_test_db do |db|
      notes, log, recipe, heading = rs_setup(db)
      updated = notes.find(recipe.id).not_nil!.updated_at
      rs_rename(notes, log, "Calls filed")
      notes.find(recipe.id).not_nil!.body.should contain %(table named "Calls filed::#{heading}")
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
      tools.call("burl_note_set_line", JSON.parse(%({"id":#{log.id},"stable_id":#{heading.to_json},"text":"## Calls filed","base":#{base.to_json}})))
      notes.blocks.of(log.id).first.stable_id.should eq heading
      notes.find(recipe.id).not_nil!.body.should contain %(table named "Calls filed::#{heading}")
      rs_reads(notes, recipe).should eq ["Call the bank @calls"]
    end
  end

  # Predicted: a whole-body write gives a renamed heading a new id, so the
  # step is left as written and marked gone (AC 5a, finding (a)).
  it "leaves the step, marked gone, when a whole-body write renames the heading" do
    with_test_db do |db|
      notes, log, recipe, heading = rs_setup(db)
      notes.set_body(log.id, RS_LOG.sub("Filed calls", "Calls filed"))
      notes.find(recipe.id).not_nil!.body.should contain %(table named "Filed calls::#{heading}")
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
      notes.find(recipe.id).not_nil!.body.should contain %(table named "Filed calls::#{fresh}")
      rs_reads(notes, recipe).should eq ["Call the bank @calls"]
    end
  end

  # Predicted (SPEC 1, *How a table is named*): the save that takes the
  # heading out brings no other, so the step keeps its id and is marked, though
  # another table with the name was there all along. A heading that a later save
  # makes is taken.
  it "takes no heading that was there before the first one went" do
    with_test_db do |db|
      notes, log, recipe, heading = rs_setup(db)
      lines = notes.blocks.of(log.id).map { |b| {b.stable_id.as(String?), b.text} }
      other = [{nil.as(String?), ""}] + RS_LOG.sub("Call the bank", "Call the shop").split('\n').map { |t| {nil.as(String?), t} }
      notes.set_body_lines(log.id, lines + other)
      kept = notes.blocks.of(log.id).map { |b| {b.stable_id.as(String?), b.text} }[lines.size + 1..]
      notes.set_body_lines(log.id, kept)
      notes.find(recipe.id).not_nil!.body.should contain "Filed calls::#{heading}"
      rs_marks(notes, recipe).should eq [%(The table Filed calls this step used is gone from Calls log, and another has its name.)]
      Burl::Recipe.lint(notes.find(recipe.id).not_nil!.body, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id)[0].fix.not_nil!.lines
        .should eq [%(  Find table named "Filed calls" in [[Calls log]] as filed)]
      verb = notes.create(nil, "Read it", notes.find(recipe.id).not_nil!.body.sub("Recipe: Calls this week", "Verb: Read it\n  Doc: Reads."), format: "recipe")
      verb.body.should contain heading
      caller = notes.create(nil, "C", "Recipe: C\n  Read it", format: "recipe")
      rs_marks(notes, caller).should eq ["Read it has 1 problem, so this step cannot run."]
      notes.set_body_lines(log.id, [{nil.as(String?), "Nothing"}])
      notes.set_body(log.id, RS_LOG)
      fresh = notes.blocks.of(log.id).first.stable_id
      notes.find(recipe.id).not_nil!.body.should contain "Filed calls::#{fresh}"
    end
  end

  # Predicted: an id made well before the save is new to the note all the same.
  # A step in a list gives its lines their ids at once, and the note is written
  # when the list is over (burl-recipeiter, note 2897). A list run off
  # the window lands as a merge into what the person wrote meanwhile.
  it "takes a heading whose id was made before the save that brings it" do
    [false, true].each do |merged|
      with_test_db do |db|
        notes, log, recipe, heading = rs_setup(db)
        made = "01900000000070008000000000000001"
        lines = notes.blocks.of(log.id).map { |b| {b.stable_id == heading ? made.as(String?) : b.stable_id.as(String?), b.text} }
        base = notes.blocks.of(log.id)
        merged ? notes.merge_body_lines(log.id, lines, base, Burl::Blocks::Side::Theirs) : notes.set_body_lines(log.id, lines)
        notes.find(recipe.id).not_nil!.body.should contain "Filed calls::#{made}"
      end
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
      notes.find(recipe.id).not_nil!.body.should contain %(table named "Filed calls::#{heading}")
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
      fence = %(```recipe\nRecipe: Read the calls\n  Find table named "Filed calls::#{heading}" in [[Calls log]] as filed\n```)
      other = notes.create(nil, "How we file", format: "markdown", body: "Some words.\n\n#{fence}\n\nMore words.")
      before = notes.find(other.id).not_nil!
      lines = notes.blocks.of(log.id).map { |b| {b.stable_id.as(String?), b.text} }
      notes.set_body_lines(log.id, lines + [{nil.as(String?), ""}] + fence.split('\n').map { |t| {nil.as(String?), t} })
      rs_rename(notes, log, "Calls filed")
      after = notes.find(other.id).not_nil!
      after.body.should eq before.body.sub("Filed calls::", "Calls filed::")
      after.updated_at.should eq before.updated_at
      own = notes.find(log.id).not_nil!.body
      own.should contain %(table named "Calls filed::#{heading}")
      own.should start_with "## Calls filed"
    end
  end

  # Predicted: the same words outside a fence are text, and stay.
  it "leaves a step written as plain text in a markdown note" do
    with_test_db do |db|
      notes, log, _, heading = rs_setup(db)
      text = %(  Find table named "Filed calls::#{heading}" in [[Calls log]] as filed)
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

  # Predicted (burl-coordinator's gate, 2026-12-21, REVIEW 2867 Q6): a save
  # of a note no pinned recipe links stops at that read, a table in it or
  # not; one a recipe pins goes on, once.
  it "looks for recipes only after a save of a note a pinned recipe links" do
    with_test_db do |db|
      notes, log, _, _ = rs_setup(db)
      other = notes.create(nil, "Other log", format: "markdown", body: RS_LOG)
      notes.create(nil, "Reads the first", format: "recipe", body: "Recipe: Reads the first\n  Rows of [[Other log]] as r")
      before = notes.table_resync_queries
      notes.set_body(other.id, RS_LOG + "\n| Call the shop | 2026-12-09 |")
      notes.table_resync_queries.should eq before
      rs_rename(notes, log, "Calls filed")
      notes.table_resync_queries.should eq before + 1
    end
  end

  # Predicted: a heading renamed to words a quote cannot hold leaves the
  # step as it was, readable, and its id still finds the table.
  it "leaves the step when a quote cannot hold the heading's new name" do
    with_test_db do |db|
      notes, log, recipe, heading = rs_setup(db)
      [%(The "late" calls), "Calls {today}", "Calls of [[Ana]]"].each do |name|
        rs_rename(notes, log, name)
        notes.find(recipe.id).not_nil!.body.should contain %(table named "Filed calls::#{heading}")
        rs_reads(notes, recipe).should eq ["Call the bank @calls"]
        rs_marks(notes, recipe).should be_empty
      end
    end
  end

  # Predicted: an id this burl does not know, before the heading's, is kept
  # when the name is rewritten, and the table is found by the last.
  it "keeps an id it does not know in front of the heading's" do
    with_test_db do |db|
      notes, log, recipe, heading = rs_setup(db)
      unknown = "0" * 32
      notes.set_body(recipe.id, notes.find(recipe.id).not_nil!.body.sub("::#{heading}", "::#{unknown}::#{heading}"))
      rs_reads(notes, recipe).should eq ["Call the bank @calls"]
      rs_rename(notes, log, "Calls filed")
      notes.find(recipe.id).not_nil!.body.should contain %(table named "Calls filed::#{unknown}::#{heading}")
      rs_reads(notes, recipe).should eq ["Call the bank @calls"]
    end
  end

  # Predicted: where many notes are linked again at once, as after a merge,
  # a recipe whose own link is written after its table's note still follows
  # a heading renamed meanwhile. The control: with no link, the rename alone
  # does not reach it.
  it "follows a rename once every link is in, when notes are linked again" do
    with_test_db do |db|
      notes, log, recipe, heading = rs_setup(db)
      db.db.exec "DELETE FROM links"
      rs_rename(notes, log, "Calls filed")
      notes.find(recipe.id).not_nil!.body.should contain %("Filed calls::#{heading}")
      notes.relinking do
        [log, recipe].each { |note| notes.sync_links!(note.id, notes.find(note.id).not_nil!.body) }
      end
      notes.find(recipe.id).not_nil!.body.should contain %("Calls filed::#{heading}")
    end
  end
end

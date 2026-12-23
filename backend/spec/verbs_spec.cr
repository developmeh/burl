require "./spec_helper"
require "../src/burl/mcp"

# Plan 430, slice 0: one declaration per primitive. Every verb in
# `Burl::Verbs::REGISTRY` is an MCP tool built from its spec, carries its
# doc, previews without writing, and is found by `Verbs.matching`.
#
# Each example's comment says what was predicted before it first ran.

# The two tools as master `d6ea61d9` declared them by hand, dumped from
# `DEFINITIONS` there (name, title, description, compact schema). The
# registry has to reproduce them byte for byte: a moved tool is not a
# changed tool.
#
# One change since, made on purpose (plan 430 backlog (c)): the rename's
# description said "no other note's text is rewritten", which was false.
# A rename writes the note's hidden id into links elsewhere that name the
# old or the new title (`Notes#bind_link_ids!`), and its preview lists
# those bodies. The title and schema are still master's.
private VERBS_MASTER_TOOLS = {
  "burl_note_rename" => {
    "Rename a note",
    "Change a note's title. Links elsewhere that name the old or the new title " \
    "gain the note's hidden id, so they keep pointing at it; no character a reader sees changes.",
    %({"type":"object","properties":{"id":{"type":"integer","description":"Note id"},) +
    %("title":{"type":"string","description":"The new title"}},"required":["id","title"]}),
  },
  "burl_note_archive" => {
    "Archive a note",
    "Archive a note AND EVERY NOTE UNDER IT: the note moves into the root Archive section " \
    "with its descendants still under it, all of them become READ-ONLY to every other tool " \
    "here, and each one's collapsed version history is dropped except for versions another " \
    "file still needs. IT IS ONE-WAY FROM HERE. There is no tool that un-archives -- a person " \
    "moves the note back out of the Archive section in burl itself, and what they get back is " \
    "the note and everything under it, editable, with the collapsed history GONE and not " \
    "restored. Archiving is for a note somebody has finished with; ask before archiving " \
    "anything you were not asked to archive. The note stays searchable, and burl_note_read " \
    "still reads it.",
    %({"type":"object","properties":{"id":{"type":"integer","description":"The note to archive"}},) +
    %("required":["id"]}),
  },
}

# Every note as the fields a preview predicts: title, body, parent,
# archived and its attachments' filenames, by id.
private alias VerbsRow = {String, String, Int64?, Bool, Array(String)}

private def verbs_snapshot(notes : Burl::Notes) : Hash(Int64, VerbsRow)
  attachments = notes.attachments
  notes.all.to_h do |n|
    {n.id, {n.title, n.body, n.parent_id, n.archived?, attachments.list(n.id).map(&.filename).sort!}}
  end
end

# `body` with a change's runs of lines put in it. An empty note has no line.
private def verbs_with_runs(body : String, runs : Array(BurlRecipe::LineRun)) : String
  lines = body.empty? ? [] of String : body.split('\n')
  runs.reverse_each { |run| lines[run.line, run.went.size] = run.came }
  lines.join('\n')
end

# `before` with a preview's changes applied: what the run should leave.
private def verbs_apply(before : Hash(Int64, VerbsRow), preview : Burl::Verbs::Preview) : Hash(Int64, VerbsRow)
  after = before.dup
  preview.changes.each do |change|
    title, body, parent, archived, files = after[change.note_id]
    case change.field
    when "title"      then title = change.after.not_nil!
    when "body"       then body = change.runs.try { |runs| verbs_with_runs(body, runs) } || change.after.not_nil!
    when "parent"     then parent = change.after.not_nil!.to_i64?
    when "archived"   then archived = change.after == "true"
    when "attachment" then files = (files - [change.before].compact + [change.after].compact).sort
    when "line"       then nil # one line of a body change given whole beside it
    else                   raise "unknown field #{change.field}"
    end
    after[change.note_id] = {title, body, parent, archived, files}
  end
  after
end

private def verbs_args(json : String) : Burl::Verbs::Args
  Burl::Verbs::Args.new(JSON.parse(json))
end

# Previews `verb` with `json`, checks the preview wrote nothing, runs it
# for real, and returns what the preview predicted beside what the run did.
private def verbs_preview_and_run(db : Burl::Database, notes : Burl::Notes, name : String, json : String)
  verb = Burl::Verbs.find(name).not_nil!
  before = verbs_snapshot(notes)
  commits = db.commits
  preview = verb.preview(notes, verbs_args(json))
  db.commits.should eq(commits)
  verbs_snapshot(notes).should eq(before)
  verb.call(notes, verbs_args(json))
  # Every note a verb changed is rehashed: a missed `touch!` (one of a
  # move's two notes, say) is a tree two devices would disagree about.
  db.merkle.consistent?.should be_true
  {verbs_apply(before, preview), verbs_snapshot(notes), preview}
end

describe "the verb registry (plan 430, slice 0)" do
  it "holds note.retitle and note.archive, each named once, with a doc" do
    # Predicted: green; the two names and tools are unique.
    specs = Burl::Verbs::REGISTRY.map(&.verb_spec)
    specs.map(&.name).should eq(["note.retitle", "note.archive", "task.move", "attachment.rename", "attachment.move", "note.from_template", "note.from_template_one", "seen.clear_all", "tasks.move", "rows.add", "tasks.move_one", "rows.add_one", "rows.add_one_in", "table.add", "note.make_markdown", "note.make_todotxt", "note.make_plain", "note.make_richtext", "note.make_code", "text.add_note", "text.add_note_literal", "text.add_note_below", "text.add_note_literal_below", "text.add_place", "text.add_place_literal", "text.add_place_below", "text.add_place_literal_below", "text.add_before", "text.add_before_literal", "text.add_before_below", "text.add_before_literal_below", "text.add_after", "text.add_after_literal", "text.add_after_below", "text.add_after_literal_below", "rows.add_row", "rows.add_row_in", "rows.add_note", "rows.add_note_in", "task.set_due", "task.set_priority", "task.set_status", "task.clear_due", "task.clear_priority", "delete.place", "delete.text", "delete.text_note", "delete.note", "text.replace_place", "text.replace_place_literal", "text.replace_text", "text.replace_text_literal", "text.replace_note", "text.replace_note_literal", "text.replace_rows", "table.set_cell", "table.clear_cell", "note.move", "remark.add", "tasks.move_in", "tasks.move_in_one", "tasks.move_before", "tasks.move_before_one", "delete.codes", "delete.headings", "delete.lines", "delete.tasks"])
    specs.map(&.tool).uniq.size.should eq(specs.size)
    specs.each do |spec|
      {spec.doc.summary, spec.doc.writes, spec.doc.preview, spec.title, spec.description}
        .each { |text| text.strip.should_not be_empty }
      spec.params.each { |param| param.description.strip.should_not be_empty }
    end
  end

  it "gives every verb a pattern whose slots are exactly its parameters, by name and kind" do
    # Predicted: green for both; the refusal cases below each raise.
    Burl::Verbs::REGISTRY.map(&.verb_spec).each do |spec|
      Burl::Verbs.slots(spec.pattern).map { |s| {s.name, s.kind} }
        .should eq(spec.params.map { |p| {p.name, p.kind} })
    end
    Burl::Verbs.slots("Rename {id: note} to {title: text}").map(&.name).should eq(["id", "title"])
  end

  # Plan 430, RL8 unit 4b1 (was RL4's set pattern). Predicted: the step for
  # one row is note.from_template's pattern with one row slot after it, and
  # the verbs that go through a list are no recipe's: burl's own verb text
  # reaches them instead. task.move is none either since RL8 unit 4b2: a
  # recipe's Move open tasks of is burl's own text, and the MCP tool keeps it.
  it "gives the step for one row the verb's slots and one row slot after them" do
    base = Burl::Verbs.find("note.from_template").not_nil!.verb_spec
    one = Burl::Verbs.find("note.from_template_one").not_nil!.verb_spec
    one.pattern.starts_with?(base.pattern).should be_true
    one.params[0...-1].map { |p| {p.name, p.kind} }.should eq(base.params.map { |p| {p.name, p.kind} })
    one.params[-1].kind.row?.should be_true
    Burl::Verbs::REGISTRY.map(&.verb_spec).reject(&.recipe).map(&.name).should eq(["task.move", "tasks.move", "rows.add"])
  end

  it "refuses a pattern that does not read" do
    {"Archive {id: note", "Archive {id}", "Archive {: note}", "Archive {id: colour}", "Archive id: note}"}
      .each { |bad| expect_raises(Burl::Verbs::BadPattern) { Burl::Verbs.slots(bad) } }
    # A leading _ is burl's, for run context like _run_today (plan 430
    # slice 6), so no slot may be named with one.
    expect_raises(Burl::Verbs::BadPattern, "names starting with _ are burl's") { Burl::Verbs.slots("Log {_run_today: date}") }
  end

  it "gives every attachment slot a note slot beside it, since an attachment is named by its note" do
    # Predicted: green; no verb has an attachment slot yet, and the
    # counter-example below would break the rule.
    Burl::Verbs::REGISTRY.map(&.verb_spec).each do |spec|
      kinds = spec.params.map(&.kind)
      next unless kinds.includes?(Burl::Verbs::Kind::Attachment)
      kinds.should contain(Burl::Verbs::Kind::Note)
    end
  end

  it "has every writing verb name the note an archived note refuses, or say why it does not" do
    # Predicted: retitle guards "id"; archive has a reason and no guard.
    Burl::Verbs::REGISTRY.map(&.verb_spec).select(&.writes).each do |spec|
      if key = spec.guards
        spec.guards_reason.should be_nil
        spec.params.find { |p| p.name == key }.not_nil!.kind.should eq(Burl::Verbs::Kind::Note)
      else
        spec.guards_reason.not_nil!.strip.should_not be_empty
      end
    end
  end

  it "offers every MCP verb as one MCP tool, and every write as MUTATING" do
    # Predicted: green. A verb missing from REGISTRY offers no tool.
    names = Burl::MCP::Tools::DEFINITIONS.map(&.name)
    Burl::Verbs::REGISTRY.map(&.verb_spec).select(&.mcp).each do |spec|
      names.count(spec.tool).should eq(1)
      Burl::MCP::Tools::MUTATING.includes?(spec.tool).should eq(spec.writes)
      Burl::Verbs.by_tool(spec.tool).not_nil!.verb_spec.name.should eq(spec.name)
    end
    names.uniq.size.should eq(names.size)
  end

  # Paul, 2026-11-18 (REVIEW 1522 S4): "seen.clear_all is NOT an MCP tool".
  # It is a verb the app, a `verb:` step and the search find, and no tool:
  # not listed, not MUTATING, and not reachable by its tool's name.
  it "keeps seen.clear_all out of the MCP tools while it stays a verb" do
    spec = Burl::Verbs.find("seen.clear_all").not_nil!.verb_spec
    spec.mcp.should be_false
    Burl::MCP::Tools::DEFINITIONS.map(&.name).includes?(spec.tool).should be_false
    Burl::MCP::Tools::MUTATING.includes?(spec.tool).should be_false
    Burl::Verbs.by_tool(spec.tool).should be_nil
    Burl::Verbs.matching("clear all").map(&.verb.verb_spec.name).should contain("seen.clear_all")
    # The control: every other verb is a tool, but tasks.move and rows.add
    # and their one-item forms, which take a recipe's tasks that no tool
    # can name (plan 430, RL5 and RL8), and Add text, since an agent has
    # burl_note_append and burl_note_insert_lines (epic RECIPES 2).
    (Burl::Verbs::REGISTRY.map(&.verb_spec).reject(&.mcp).map(&.name)).should eq(["note.from_template_one", "seen.clear_all", "tasks.move", "rows.add", "tasks.move_one", "rows.add_one", "rows.add_one_in", "table.add", "note.make_markdown", "note.make_todotxt", "note.make_plain", "note.make_richtext", "note.make_code", "text.add_note", "text.add_note_literal", "text.add_note_below", "text.add_note_literal_below", "text.add_place", "text.add_place_literal", "text.add_place_below", "text.add_place_literal_below", "text.add_before", "text.add_before_literal", "text.add_before_below", "text.add_before_literal_below", "text.add_after", "text.add_after_literal", "text.add_after_below", "text.add_after_literal_below", "rows.add_row", "rows.add_row_in", "rows.add_note", "rows.add_note_in", "task.set_due", "task.set_priority", "task.set_status", "task.clear_due", "task.clear_priority", "delete.place", "delete.text", "delete.text_note", "delete.note", "text.replace_place", "text.replace_place_literal", "text.replace_text", "text.replace_text_literal", "text.replace_note", "text.replace_note_literal", "text.replace_rows", "table.set_cell", "table.clear_cell", "note.move", "remark.add", "tasks.move_in", "tasks.move_in_one", "tasks.move_before", "tasks.move_before_one", "delete.codes", "delete.headings", "delete.lines", "delete.tasks"])
  end

  # burl-support2's F2: an agent's verb search must not offer it either,
  # or the agent reads a tool the server then refuses.
  it "leaves seen.clear_all out of the MCP's verb search, which still finds the others" do
    with_test_db do |db|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      found = JSON.parse(tools.call("burl_verb_search", JSON.parse(%({"query":"clear all"}))))
      found["verbs"].as_a.map(&.["name"].as_s).includes?("seen.clear_all").should be_false
      every = JSON.parse(tools.call("burl_verb_search", JSON.parse(%({}))))["verbs"].as_a.map(&.["name"].as_s)
      every.includes?("note.retitle").should be_true
      every.includes?("seen.clear_all").should be_false
    end
  end

  it "builds each verb's tool byte for byte as master declared it by hand" do
    # Predicted: green, from the dump at d6ea61d9 that the branch's dump
    # matched before this spec was written.
    VERBS_MASTER_TOOLS.each do |tool, (title, description, schema)|
      definition = Burl::MCP::Tools::DEFINITIONS.find! { |d| d.name == tool }
      definition.title.should eq(title)
      definition.description.should eq(description)
      definition.input_schema.should eq(schema)
    end
  end
end

describe "a verb's arguments (plan 430, slice 0)" do
  it "refuses as the hand-written MCP handlers did" do
    # Predicted: the three messages `#arg_i64` and `#fetch` gave.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      retitle = Burl::Verbs.find("note.retitle").not_nil!
      expect_raises(Burl::Verbs::Refused, "Missing required argument: id") do
        retitle.call(notes, verbs_args(%({"title":"x"})))
      end
      expect_raises(Burl::Verbs::Refused, "id must be an integer") do
        retitle.call(notes, verbs_args(%({"id":"7","title":"x"})))
      end
      expect_raises(Burl::Verbs::Refused, "No note with id 999") do
        retitle.call(notes, verbs_args(%({"id":999,"title":"x"})))
      end
      note = notes.create(nil, "Kept")
      expect_raises(Burl::Verbs::Refused, "Missing required argument: title") do
        retitle.call(notes, verbs_args(%({"id":#{note.id}})))
      end
    end
  end

  it "reaches an agent as the same tool failure" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Done")
      tools = Burl::MCP::Tools.new(notes, db)
      tools.call("burl_note_archive", JSON.parse(%({"id":#{note.id}})))
      expect_raises(Burl::MCP::Tools::ToolFailure, %(note #{note.id} ("Done") is already archived)) do
        tools.call("burl_note_archive", JSON.parse(%({"id":#{note.id}})))
      end
    end
  end
end

describe "a verb's preview (plan 430, slice 0)" do
  it "predicts every title and body a rename writes, and writes none of them" do
    # Predicted: the title, B's [[Old]] bound to the renamed note while
    # "Old" still resolves, C's waiting [[Fresh]] bound to it after; D,
    # which links a title nobody holds, untouched.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      renamed = notes.create(nil, "Old")
      b = notes.create(nil, "B", body: "see [[Old]] here")
      c = notes.create(nil, "C", body: "waiting for [[Fresh]]")
      d = notes.create(nil, "D", body: "[[Nobody]]")
      predicted, observed, preview = verbs_preview_and_run(db, notes, "note.retitle",
        %({"id":#{renamed.id},"title":"Fresh"}))
      observed.should eq(predicted)
      preview.changes.map { |ch| {ch.note_id, ch.field} }
        .should eq([{renamed.id, "title"}, {b.id, "body"}, {c.id, "body"}])
      observed[d.id][1].should eq("[[Nobody]]")
      observed[c.id][1].should_not eq("waiting for [[Fresh]]")
    end
  end

  it "resolves the new title as it will be after the rename, lowest id first" do
    # Predicted: an older note already titled "Fresh" keeps [[Fresh]], so
    # C binds to it and not to the renamed note; the preview agrees.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      older = notes.create(nil, "Fresh")
      renamed = notes.create(nil, "Old")
      c = notes.create(nil, "C", body: "waiting for [[Fresh]]")
      predicted, observed, _ = verbs_preview_and_run(db, notes, "note.retitle",
        %({"id":#{renamed.id},"title":"Fresh"}))
      observed.should eq(predicted)
      observed[c.id][1].should contain(older.stable_id)
    end
  end

  it "predicts what archiving a folder flags, moves and closes, and names the squash it cannot count" do
    # Predicted: the folder moves under the existing section, it and its
    # live child are flagged, the child's open question is closed stale.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      section = notes.archive_section!
      folder = notes.create(nil, "Folder", format: "markdown", body: "No questions.")
      child = notes.create(folder.id, "Child", format: "markdown",
        body: "## Ship? {single}\n\n- [ ] Yes\n- [ ] No")
      predicted, observed, preview = verbs_preview_and_run(db, notes, "note.archive", %({"id":#{folder.id}}))
      observed.should eq(predicted)
      observed[folder.id][2].should eq(section.id)
      observed[child.id][1].should contain("{single stale}")
      preview.unpredicted.join(' ').should contain("squash")
    end
  end

  it "says when archiving would make the Archive section, rather than naming an id it cannot know" do
    # Predicted: the parent change reads "a new Archive section"; every
    # other prediction holds, and the new section is named as unpredicted.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Alone")
      predicted, observed, preview = verbs_preview_and_run(db, notes, "note.archive", %({"id":#{note.id}}))
      preview.changes.first.after.should eq("a new Archive section")
      section = notes.resolve_stable_id(Burl::Archive::SECTION_STABLE_ID).not_nil!
      observed.delete(section)
      observed.keys.sort.should eq(predicted.keys.sort)
      observed.each { |id, row| row.should eq(predicted[id]) unless id == note.id }
      title, body, parent, archived, _ = observed[note.id]
      {title, body, parent, archived}.should eq({"Alone", "", section, true})
      predicted[note.id][3].should be_true
      preview.unpredicted.join(' ').should contain("Archive section note")
    end
  end

  it "predicts the [[Archive]] links a new section binds, beside the questions it closes in the same note" do
    # Predicted (burl-support's F1): with no section yet, D's unbound
    # [[Archive]] is bound to the new section's well-known id, and the
    # archived child's body both gains that binding and has its open
    # question closed; every pre-existing note's prediction holds.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      d = notes.create(nil, "D", body: "filed under [[Archive]]")
      folder = notes.create(nil, "Folder")
      child = notes.create(folder.id, "Child", format: "markdown",
        body: "## Ship? {single}\n\n- [ ] Yes\n- [ ] No\n\nsee [[Archive]]")
      predicted, observed, preview = verbs_preview_and_run(db, notes, "note.archive", %({"id":#{folder.id}}))
      section = notes.resolve_stable_id(Burl::Archive::SECTION_STABLE_ID).not_nil!
      observed.delete(section)
      observed.each { |id, row| row.should eq(predicted[id]) unless id == folder.id }
      observed[d.id][1].should contain(Burl::Archive::SECTION_STABLE_ID)
      observed[child.id][1].should contain("{single stale}")
      observed[child.id][1].should contain(Burl::Archive::SECTION_STABLE_ID)
      preview.changes.map { |ch| {ch.note_id, ch.field} }.should contain({d.id, "body"})
    end
  end

  it "leaves [[Archive]] links to a note already titled Archive where they resolve" do
    # Predicted: an older ordinary note titled "Archive" keeps the link
    # (lowest id), so D binds to it, not to the section; the preview agrees.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      plain = notes.create(nil, "Archive")
      d = notes.create(nil, "D", body: "filed under [[Archive]]")
      note = notes.create(nil, "Done")
      predicted, observed, _ = verbs_preview_and_run(db, notes, "note.archive", %({"id":#{note.id}}))
      section = notes.resolve_stable_id(Burl::Archive::SECTION_STABLE_ID).not_nil!
      observed.delete(section)
      observed.each { |id, row| row.should eq(predicted[id]) unless id == note.id }
      observed[d.id][1].should_not contain(Burl::Archive::SECTION_STABLE_ID)
      predicted[d.id][1].should eq(observed[d.id][1])
      plain.id.should be < section
    end
  end
end

# A verb as a notebook's verb note will be (slice 4), registered only by
# the example that needs one: it ranks worse on the query than both
# built-ins, so only its source can put it first.
private class VerbsNotebookVerb
  include Burl::Verbs::VerbForward

  SPEC = Burl::Verbs::Spec.new(
    name: "zz.mine", pattern: "Tidy {folder: note}", tool: "burl_zz_mine", title: "Tidy",
    description: "Spec only.", params: [Burl::Verbs::Param.new("folder", Burl::Verbs::Kind::Note, "Folder")],
    writes: false, sent: true, source: Burl::Verbs::Source::Notebook, result: nil,
    doc: Burl::Verbs::Doc.new(summary: "Spec only, mentions note.", writes: "Nothing.", preview: "Nothing."))

  def verb_spec : Burl::Verbs::Spec
    SPEC
  end

  def run(notes : Burl::Notes, args : Burl::Verbs::Args) : Burl::Verbs::Done
    id = args.note(notes, "folder")
    Burl::Verbs.done(notes, id, [] of Int64, nil)
  end

  def undo(notes : Burl::Notes, undo : JSON::Any) : Nil
  end

  def preview(notes : Burl::Notes, args : Burl::Verbs::Args) : Burl::Verbs::Preview
    Burl::Verbs::Preview.new([] of Burl::Verbs::Change, [] of String)
  end
end

describe "searching the verbs (plan 430, slice 0)" do
  it "finds by prefix of the name or the pattern, as a completer asks while a step is typed" do
    # Predicted: "note." both, by name; "note.r" retitle only; "Ren" and
    # "archive {" by their patterns; "retitle" nothing, since no name or
    # pattern starts with it.
    prefix = Burl::Verbs::SearchMode::Prefix
    Burl::Verbs.matching("note.", prefix).map(&.verb.verb_spec.name).should eq(["note.archive", "note.from_template", "note.from_template_one", "note.make_code", "note.make_markdown", "note.make_plain", "note.make_richtext", "note.make_todotxt", "note.move", "note.retitle"])
    Burl::Verbs.matching("NOTE.R", prefix).map(&.verb.verb_spec.name).should eq(["note.retitle"])
    Burl::Verbs.matching("Ren", prefix).map(&.verb.verb_spec.name).should eq(["attachment.rename", "note.retitle"])
    Burl::Verbs.matching("archive {", prefix).map(&.verb.verb_spec.name).should eq(["note.archive"])
    Burl::Verbs.matching("retitle", prefix).should be_empty
  end

  it "orders by how a name or pattern matched before it orders by name" do
    # Predicted: "re" starts note.retitle's pattern (rank 0) and is only
    # in order in note.archive (rank 2), so retitle comes first though
    # archive sorts first by name. "ret" is inside retitle's name (rank 1);
    # its letters are in order in archive's pattern, "archive {id: note}".
    matches = Burl::Verbs.matching("re")
    matches.map { |m| {m.verb.verb_spec.name, m.rank} }.should eq([{"attachment.rename", 0}, {"note.retitle", 0}, {"remark.add", 0}, {"text.replace_note", 0}, {"text.replace_note_literal", 0}, {"text.replace_place", 0}, {"text.replace_place_literal", 0}, {"text.replace_rows", 0}, {"text.replace_text", 0}, {"text.replace_text_literal", 0}, {"note.from_template", 1}, {"note.from_template_one", 1}, {"note.make_code", 1}, {"note.make_markdown", 1}, {"note.make_plain", 1}, {"note.make_richtext", 1}, {"note.make_todotxt", 1}, {"note.move", 1}, {"tasks.move_before", 1}, {"tasks.move_before_one", 1}, {"text.add_before", 1}, {"text.add_before_below", 1}, {"text.add_before_literal", 1}, {"text.add_before_literal_below", 1}, {"note.archive", 2}, {"rows.add", 2}, {"rows.add_note", 2}, {"rows.add_note_in", 2}, {"rows.add_one", 2}, {"rows.add_one_in", 2}, {"rows.add_row", 2}, {"rows.add_row_in", 2}, {"seen.clear_all", 2}, {"table.clear_cell", 2}, {"table.set_cell", 2}, {"task.clear_due", 2}, {"task.move", 2}, {"task.set_priority", 2}, {"text.add_after", 2}, {"text.add_after_below", 2}, {"text.add_after_literal", 2}, {"text.add_after_literal_below", 2}, {"text.add_note_literal_below", 2}, {"text.add_place_literal_below", 2}, {"attachment.move", 3}, {"tasks.move", 3}, {"tasks.move_one", 3}])
    Burl::Verbs.matching("ret").map { |m| {m.verb.verb_spec.name, m.rank} }.should eq([{"note.retitle", 1}, {"attachment.rename", 2}, {"note.archive", 2}, {"note.from_template", 2}, {"note.from_template_one", 2}, {"note.make_code", 2}, {"note.make_markdown", 2}, {"note.make_plain", 2}, {"note.make_richtext", 2}, {"note.make_todotxt", 2}, {"note.move", 2}, {"remark.add", 2}, {"rows.add", 2}, {"rows.add_note", 2}, {"rows.add_note_in", 2}, {"rows.add_one", 2}, {"rows.add_one_in", 2}, {"rows.add_row_in", 2}, {"seen.clear_all", 2}, {"table.clear_cell", 2}, {"table.set_cell", 2}, {"task.clear_due", 2}, {"task.move", 2}, {"task.set_priority", 2}, {"tasks.move_before", 2}, {"tasks.move_before_one", 2}, {"text.add_after", 2}, {"text.add_after_below", 2}, {"text.add_after_literal", 2}, {"text.add_after_literal_below", 2}, {"text.add_before", 2}, {"text.add_before_below", 2}, {"text.add_before_literal", 2}, {"text.add_before_literal_below", 2}, {"text.add_note_literal_below", 2}, {"text.add_place_literal_below", 2}, {"text.replace_note", 2}, {"text.replace_note_literal", 2}, {"text.replace_place", 2}, {"text.replace_place_literal", 2}, {"text.replace_rows", 2}, {"text.replace_text", 2}, {"text.replace_text_literal", 2}])
    Burl::Verbs.matching("rtit").map(&.verb.verb_spec.name).should eq(["attachment.rename", "note.from_template_one", "note.make_markdown", "note.make_richtext", "note.retitle", "rows.add_note_in", "rows.add_one_in", "rows.add_row_in", "text.add_after_literal", "text.add_after_literal_below", "text.add_before_literal", "text.add_before_literal_below", "text.replace_note", "text.replace_note_literal", "text.replace_place", "text.replace_place_literal", "text.replace_rows", "text.replace_text", "text.replace_text_literal"])
    Burl::Verbs.matching("flag").map { |m| {m.verb.verb_spec.name, m.rank} }.should eq([{"note.archive", 3}])
    Burl::Verbs.matching("").map(&.verb.verb_spec.name).should eq(["attachment.move", "attachment.rename", "delete.codes", "delete.headings", "delete.lines", "delete.note", "delete.place", "delete.tasks", "delete.text", "delete.text_note", "note.archive", "note.from_template", "note.from_template_one", "note.make_code", "note.make_markdown", "note.make_plain", "note.make_richtext", "note.make_todotxt", "note.move", "note.retitle", "remark.add", "rows.add", "rows.add_note", "rows.add_note_in", "rows.add_one", "rows.add_one_in", "rows.add_row", "rows.add_row_in", "seen.clear_all", "table.add", "table.clear_cell", "table.set_cell", "task.clear_due", "task.clear_priority", "task.move", "task.set_due", "task.set_priority", "task.set_status", "tasks.move", "tasks.move_before", "tasks.move_before_one", "tasks.move_in", "tasks.move_in_one", "tasks.move_one", "text.add_after", "text.add_after_below", "text.add_after_literal", "text.add_after_literal_below", "text.add_before", "text.add_before_below", "text.add_before_literal", "text.add_before_literal_below", "text.add_note", "text.add_note_below", "text.add_note_literal", "text.add_note_literal_below", "text.add_place", "text.add_place_below", "text.add_place_literal", "text.add_place_literal_below", "text.replace_note", "text.replace_note_literal", "text.replace_place", "text.replace_place_literal", "text.replace_rows", "text.replace_text", "text.replace_text_literal"])
  end

  it "puts this notebook's verbs before built-ins, whatever their rank" do
    # Predicted: "note." starts both built-ins' names (rank 0) and only
    # reaches zz.mine through its doc (rank 3), yet zz.mine comes first;
    # the built-ins keep their own order after it. (attachment.move left
    # this list when S1-1 rewrote its summary, which no longer says
    # "another note.": the match was incidental. text.replace_note answers
    # by its doc too.)
    Burl::Verbs::REGISTRY << VerbsNotebookVerb.new
    begin
      Burl::Verbs.matching("note.").map { |m| {m.verb.verb_spec.name, m.rank} }
        .should eq([{"zz.mine", 3}, {"note.archive", 0}, {"note.from_template", 0}, {"note.from_template_one", 0}, {"note.make_code", 0}, {"note.make_markdown", 0}, {"note.make_plain", 0}, {"note.make_richtext", 0}, {"note.make_todotxt", 0}, {"note.move", 0}, {"note.retitle", 0}, {"text.replace_note", 3}])
    ensure
      Burl::Verbs::REGISTRY.pop
    end
  end

  it "answers burl_verb_search with each verb's parameters, kinds and doc" do
    with_test_db do |db|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      answer = JSON.parse(tools.call("burl_verb_search", JSON.parse(%({"query":"note.r","mode":"prefix"}))))
      answer["count"].as_i.should eq(1)
      verb = answer["verbs"][0]
      verb["name"].as_s.should eq("note.retitle")
      verb["tool"].as_s.should eq("burl_note_rename")
      verb["pattern"].as_s.should eq("Rename {id: note} to {title: text}")
      verb["writes"].as_bool.should be_true
      verb["source"].as_s.should eq("built-in")
      verb["params"].as_a.map { |p| {p["name"].as_s, p["kind"].as_s} }.should eq([{"id", "note"}, {"title", "text"}])
      verb["summary"].as_s.should_not be_empty
      verb["doc_preview"].as_s.should_not be_empty
      Burl::MCP::Tools::MUTATING.includes?("burl_verb_search").should be_false
      expect_raises(Burl::MCP::Tools::ToolFailure, "mode must be") do
        tools.call("burl_verb_search", JSON.parse(%({"mode":"fuzzy"})))
      end
    end
  end
end

describe "the verb vocabulary (plan 430, slice 0)" do
  it "is the committed golden, line for line" do
    # Predicted: green against the file written beside this example.
    golden = File.read_lines(File.join(__DIR__, "fixtures", "verbs_vocabulary.tsv")).reject(&.starts_with?('#'))
    Burl::Verbs.matching("").map do |match|
      spec = match.verb.verb_spec
      # A verb that is no MCP tool says so where its tool would be (S4).
      [spec.name, spec.pattern, spec.mcp ? spec.tool : "(no tool)", spec.writes ? "writes" : "reads",
       spec.params.map { |p| "#{p.name}:#{p.kind.to_s.downcase}" }.join(' ')].join('\t')
    end.should eq(golden)
  end
end

private VB_TASKS = <<-TXT
  (A) Ship report +work
    draft intro
    x 2026-11-17 outline
  Buy milk +home
  x 2026-11-17 Filed taxes +work
  Plan offsite
    Book room +work
  Call Ana +work
  TXT

describe "task.move (plan 430, slice 1b)" do
  it "moves top-level open +project tasks with their subtrees, and the preview says exactly that" do
    # Predicted: lines 0-2 (the open task and its two subtasks, one done)
    # and line 7 leave, in order, for the end of Today; the done task
    # (line 4) and the matching task under "Plan offsite" (line 6) stay,
    # each named in `kept`. The preview's bodies equal the run's.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from = notes.create(nil, "Yesterday", format: "todotxt", body: VB_TASKS)
      to = notes.create(nil, "Today", format: "todotxt", body: "Water plants")
      predicted, observed, preview = verbs_preview_and_run(db, notes, "task.move",
        %({"project":"work","from":#{from.id},"to":#{to.id}}))
      observed.should eq(predicted)
      observed[from.id][1].should eq("Buy milk +home\nx 2026-11-17 Filed taxes +work\nPlan offsite\n  Book room +work")
      observed[to.id][1].should eq("Water plants\n(A) Ship report +work\n  draft intro\n  x 2026-11-17 outline\nCall Ana +work")
      preview.kept.size.should eq(2)
      preview.kept[0].should contain("line 4 is done")
      preview.kept[1].should contain("line 6 sits under line 5")
    end
  end

  it "moves nothing, and is no refusal, when nothing matches" do
    # Predicted: an empty preview and a run that writes nothing.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from = notes.create(nil, "Yesterday", format: "todotxt", body: VB_TASKS)
      to = notes.create(nil, "Today", format: "todotxt", body: "Water plants")
      commits = db.commits
      predicted, observed, preview = verbs_preview_and_run(db, notes, "task.move",
        %({"project":"garden","from":#{from.id},"to":#{to.id}}))
      preview.changes.should be_empty
      observed.should eq(predicted)
      db.commits.should eq(commits)
    end
  end

  it "fills an empty target rather than leaving a blank line above the tasks" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from = notes.create(nil, "Yesterday", format: "todotxt", body: "Call Ana +work\nBuy milk")
      to = notes.create(nil, "Today", format: "todotxt", body: "")
      predicted, observed, _ = verbs_preview_and_run(db, notes, "task.move",
        %({"project":"+work","from":#{from.id},"to":#{to.id}}))
      observed.should eq(predicted)
      observed[to.id][1].should eq("Call Ana +work")
      observed[from.id][1].should eq("Buy milk")
    end
  end

  it "refuses the same note twice, a markdown note and an archived target, writing nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from = notes.create(nil, "Yesterday", format: "todotxt", body: VB_TASKS)
      md = notes.create(nil, "Prose", format: "markdown", body: "- [ ] Call Ana +work")
      gone = notes.create(nil, "Old", format: "todotxt", body: "")
      Burl::Archive.archive!(notes, gone.id)
      verb = Burl::Verbs.find("task.move").not_nil!
      before = verbs_snapshot(notes)
      expect_raises(Burl::Verbs::Refused, "both note #{from.id}") do
        verb.call(notes, verbs_args(%({"project":"work","from":#{from.id},"to":#{from.id}})))
      end
      expect_raises(Burl::Verbs::Refused, "todotxt notes only") do
        verb.call(notes, verbs_args(%({"project":"work","from":#{from.id},"to":#{md.id}})))
      end
      expect_raises(Burl::Verbs::Refused, "is archived") do
        verb.preview(notes, verbs_args(%({"project":"work","from":#{from.id},"to":#{gone.id}})))
      end
      verbs_snapshot(notes).should eq(before)
    end
  end

  it "runs as burl_task_move_to_note, answering with the target note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from = notes.create(nil, "Yesterday", format: "todotxt", body: "Call Ana +work")
      to = notes.create(nil, "Today", format: "todotxt", body: "Water plants")
      tools = Burl::MCP::Tools.new(notes, db)
      answer = JSON.parse(tools.call("burl_task_move_to_note",
        JSON.parse(%({"project":"work","from":#{from.id},"to":#{to.id}}))))
      answer["id"].as_i64.should eq(to.id)
      notes.find(to.id).not_nil!.body.should eq("Water plants\nCall Ana +work")
      Burl::MCP::Tools::MUTATING.includes?("burl_task_move_to_note").should be_true
    end
  end
end

# A small file (tier 1), a large one (tier 2) and a link, one of each on
# `note`, for the attachment verbs.
private def vb_attach_three(notes : Burl::Notes, note : Burl::Note) : Nil
  attachments = notes.attachments
  attachments.add_sqlar(note.id, "shot.png", "png bytes".to_slice)
  attachments.add_chunked(note.id, "talk.pdf", "pdf bytes".to_slice)
  attachments.add_shortcut(note.id, "/tmp/burl-spec-elsewhere.mov", "clip.mov")
end

describe "attachment.rename and attachment.move (plan 430, slice 1a)" do
  it "renames each tier, the preview predicting it and the body line it rewrites" do
    # Predicted: each rename's preview changes the note's attachment list,
    # and for shot.png, which the body names, the body and that one line
    # too (S1-1, Paul: rewrite the references); the run matches it.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "A day out.\n\n![](shot.png)")
      vb_attach_three(notes, note)
      {"shot.png" => "beach.png", "talk.pdf" => "keynote.pdf", "clip.mov" => "wave.mov"}.each do |old, name|
        predicted, observed, preview = verbs_preview_and_run(db, notes, "attachment.rename",
          %({"note":#{note.id},"file":#{old.to_json},"name":#{name.to_json}}))
        observed.should eq(predicted)
        expected = [{"attachment", old, name}]
        if old == "shot.png"
          expected << {"body", "A day out.\n\n![](shot.png)", "A day out.\n\n![](beach.png)"}
          expected << {"line", "![](shot.png)", "![](beach.png)"}
        end
        preview.changes.map { |c| {c.field, c.before, c.after} }.should eq(expected)
        preview.kept.should be_empty
      end
      notes.attachments.list(note.id).map(&.filename).sort.should eq(["beach.png", "keynote.pdf", "wave.mov"])
      notes.find(note.id).not_nil!.body.should eq("A day out.\n\n![](beach.png)")
      notes.attachments.open_bytes(notes.attachments.list(note.id).find! { |a| a.filename == "beach.png" })
        .should eq("png bytes".to_slice)
    end
  end

  it "refuses a rename whose rewrite would leave a link unsafe, writing nothing (F4)" do
    # Predicted: [c](beach.png) names nothing now and would name the
    # renamed file, so preview and run both refuse by that link, and the
    # notebook is as it was.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "![](shot.png)\n\n[c](beach.png)")
      notes.attachments.add_sqlar(note.id, "shot.png", "png".to_slice)
      verb = Burl::Verbs.find("attachment.rename").not_nil!
      before = verbs_snapshot(notes)
      json = %({"note":#{note.id},"file":"shot.png","name":"beach.png"})
      expect_raises(Burl::Verbs::Refused, "cannot rewrite safely, so nothing was renamed: link 2") { verb.preview(notes, verbs_args(json)) }
      expect_raises(Burl::Verbs::Refused, "cannot rewrite safely, so nothing was renamed: link 2") { verb.call(notes, verbs_args(json)) }
      verbs_snapshot(notes).should eq(before)
    end
  end

  it "names an SVG attachment of the note, whose hrefs the rewrite cannot see, in the preview" do
    # Predicted: one unpredicted line naming diagram.svg; none for a note
    # without an SVG.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "![](shot.png)")
      notes.attachments.add_sqlar(note.id, "shot.png", "png".to_slice)
      verb = Burl::Verbs.find("attachment.rename").not_nil!
      json = %({"note":#{note.id},"file":"shot.png","name":"beach.png"})
      verb.preview(notes, verbs_args(json)).unpredicted.should be_empty
      notes.attachments.add_sqlar(note.id, "diagram.svg", "<svg/>".to_slice)
      unpredicted = verb.preview(notes, verbs_args(json)).unpredicted
      unpredicted.size.should eq(1)
      unpredicted.first.should contain("\"diagram.svg\", an SVG, is not rewritten")
    end
  end

  it "renames a large file the body links to, rewriting the link, now its name drains (ADR-0056 lifts option B)" do
    # Predicted: talk.pdf is tier 2 and the body links to it; with its name
    # hashed the rename is no longer held, so it renames and the link is
    # rewritten; the run matches the preview.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "Slides: [talk](talk.pdf)")
      notes.attachments.add_chunked(note.id, "talk.pdf", "pdf bytes".to_slice)
      predicted, observed, _ = verbs_preview_and_run(db, notes, "attachment.rename",
        %({"note":#{note.id},"file":"talk.pdf","name":"deck.pdf"}))
      observed.should eq(predicted)
      notes.attachments.list(note.id).map(&.filename).should eq(["deck.pdf"])
      notes.find(note.id).not_nil!.body.should eq("Slides: [talk](deck.pdf)")
    end
  end

  it "leaves the text of a note that is not markdown, which draws no attachment references" do
    # Predicted: a plain note's `![](shot.png)` is only text, so the
    # rename changes the attachment and nothing in the body.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Log", format: "plain", body: "![](shot.png)")
      notes.attachments.add_sqlar(note.id, "shot.png", "png".to_slice)
      predicted, observed, preview = verbs_preview_and_run(db, notes, "attachment.rename",
        %({"note":#{note.id},"file":"shot.png","name":"beach.png"}))
      observed.should eq(predicted)
      preview.changes.map(&.field).should eq(["attachment"])
      notes.find(note.id).not_nil!.body.should eq("![](shot.png)")
    end
  end

  it "refuses a taken name, its own name, no name, an archived note, and a bad filename" do
    # Predicted: each refused by message, and nothing renamed.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip")
      other = notes.create(nil, "Talk notes")
      vb_attach_three(notes, note)
      notes.attachments.add_chunked(other.id, "talk.pdf", "pdf bytes".to_slice)
      gone = notes.create(nil, "Old")
      notes.attachments.add_sqlar(gone.id, "a.png", "a".to_slice)
      Burl::Archive.archive!(notes, gone.id)
      verb = Burl::Verbs.find("attachment.rename").not_nil!
      before = verbs_snapshot(notes)
      {
        %({"note":#{note.id},"file":"shot.png","name":"talk.pdf"}) => "already has an attachment named",
        %({"note":#{note.id},"file":"shot.png","name":"shot.png"}) => "already called that",
        %({"note":#{note.id},"file":"shot.png","name":"  "})       => "needs a name",
        %({"note":#{gone.id},"file":"a.png","name":"b.png"})       => "is archived",
        %({"note":#{note.id},"file":"nope.png","name":"x.png"})    => "has no attachment named \"nope.png\"",
        %({"note":#{note.id},"file":"shot.png","name":"../../x"})  => "is not a filename",
        %({"note":#{note.id},"file":"shot.png","name":".."})       => "is not a filename",
      }.each do |json, message|
        expect_raises(Burl::Verbs::Refused, message) { verb.preview(notes, verbs_args(json)) }
        expect_raises(Burl::Verbs::Refused, message) { verb.call(notes, verbs_args(json)) }
      end
      verbs_snapshot(notes).should eq(before)
    end
  end

  it "renames a shared large file that no link names for every note that shares it (S1-2)" do
    # Predicted: one rename changes the name on both notes, the preview
    # lists the attachment change on each and no body, and the run
    # matches it.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "Slides are attached.")
      other = notes.create(nil, "Talk notes", format: "markdown", body: "Intro")
      notes.attachments.add_chunked(note.id, "talk.pdf", "pdf bytes".to_slice)
      notes.attachments.add_chunked(other.id, "talk.pdf", "pdf bytes".to_slice)
      predicted, observed, preview = verbs_preview_and_run(db, notes, "attachment.rename",
        %({"note":#{note.id},"file":"talk.pdf","name":"keynote.pdf"}))
      observed.should eq(predicted)
      preview.changes.map { |c| {c.note_id, c.field} }.should eq([{note.id, "attachment"}, {other.id, "attachment"}])
      {note.id, other.id}.each do |id|
        notes.attachments.list(id).map(&.filename).should eq(["keynote.pdf"])
      end
    end
  end

  # v44 (#418-b, plan 280): each note keeps its own name for shared bytes,
  # so "everywhere" is every note showing them under the name renamed. A
  # note that attached the same bytes under another name keeps it, is not
  # in the preview, and, archived, does not block the rename (S1-2b asks
  # only of the notes a rename reaches).
  it "renames a shared large file only where it shows that name, and leaves another name alone (S1-2, #418-b)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "Slides are attached.")
      other = notes.create(nil, "Talk notes", format: "markdown", body: "Intro")
      own = notes.create(nil, "Archive copy", format: "markdown", body: "Kept")
      notes.attachments.add_chunked(note.id, "talk.pdf", "pdf bytes".to_slice)
      notes.attachments.add_chunked(other.id, "talk.pdf", "pdf bytes".to_slice)
      notes.attachments.add_chunked(own.id, "kept.pdf", "pdf bytes".to_slice)
      Burl::Archive.archive!(notes, own.id)
      own_hash = db.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?", own.id, as: Bytes)
      predicted, observed, preview = verbs_preview_and_run(db, notes, "attachment.rename",
        %({"note":#{note.id},"file":"talk.pdf","name":"keynote.pdf"}))
      observed.should eq(predicted)
      preview.changes.map { |c| {c.note_id, c.field} }.should eq([{note.id, "attachment"}, {other.id, "attachment"}])
      {note.id, other.id}.each do |id|
        notes.attachments.list(id).map(&.filename).should eq(["keynote.pdf"])
      end
      notes.attachments.list(own.id).map(&.filename).should eq(["kept.pdf"])
      db.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?", own.id, as: Bytes).should eq(own_hash)
    end
  end

  it "renames a large file for every note that shares it, rewriting each body (S1-2)" do
    # Predicted: Talk notes shares talk.pdf's bytes with Trip, so one
    # rename changes the name on both, rewrites the one line in each body
    # that names it, and the preview lists both notes; the run matches it.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "Slides: [talk](talk.pdf)")
      other = notes.create(nil, "Talk notes", format: "markdown", body: "Intro\n\n[deck](talk.pdf)")
      notes.attachments.add_chunked(note.id, "talk.pdf", "pdf bytes".to_slice)
      notes.attachments.add_chunked(other.id, "talk.pdf", "pdf bytes".to_slice)
      predicted, observed, preview = verbs_preview_and_run(db, notes, "attachment.rename",
        %({"note":#{note.id},"file":"talk.pdf","name":"keynote.pdf"}))
      observed.should eq(predicted)
      preview.changes.select { |c| c.field == "attachment" }.map(&.note_id).should eq([note.id, other.id])
      preview.changes.select { |c| c.field == "line" }.map { |c| {c.note_id, c.line, c.after} }
        .should eq([{note.id, 0, "Slides: [talk](keynote.pdf)"}, {other.id, 2, "[deck](keynote.pdf)"}])
      {note.id, other.id}.each do |id|
        notes.attachments.list(id).map(&.filename).should eq(["keynote.pdf"])
      end
      notes.find(other.id).not_nil!.body.should eq("Intro\n\n[deck](keynote.pdf)")
    end
  end

  it "refuses a shared large file's rename when a SHARER's body has a link it cannot rewrite safely" do
    # Predicted: Talk notes' [c](keynote.pdf) names nothing and would name
    # the renamed file, so the rename is refused naming that note, and
    # nothing changes on either note. The check reading a sharer's body is
    # what this pins.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "No links.")
      other = notes.create(nil, "Talk notes", format: "markdown", body: "[deck](talk.pdf)\n\n[c](keynote.pdf)")
      notes.attachments.add_chunked(note.id, "talk.pdf", "pdf bytes".to_slice)
      notes.attachments.add_chunked(other.id, "talk.pdf", "pdf bytes".to_slice)
      verb = Burl::Verbs.find("attachment.rename").not_nil!
      before = verbs_snapshot(notes)
      json = %({"note":#{note.id},"file":"talk.pdf","name":"keynote.pdf"})
      message = "would leave links in note #{other.id} that its rewrite cannot rewrite safely"
      expect_raises(Burl::Verbs::Refused, message) { verb.preview(notes, verbs_args(json)) }
      expect_raises(Burl::Verbs::Refused, message) { verb.call(notes, verbs_args(json)) }
      verbs_snapshot(notes).should eq(before)
    end
  end

  it "refuses a shared large file's rename when a sharer is archived or already uses the name" do
    # Predicted: two refusals naming the other note, and nothing renamed.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip")
      taken = notes.create(nil, "Talk notes")
      shelf = notes.create(nil, "Shelf")
      a = notes.attachments
      a.add_chunked(note.id, "talk.pdf", "pdf bytes".to_slice)
      a.add_chunked(taken.id, "talk.pdf", "pdf bytes".to_slice)
      a.add_sqlar(taken.id, "keynote.pdf", "other".to_slice)
      a.add_chunked(note.id, "deck.pdf", "deck bytes".to_slice)
      a.add_chunked(shelf.id, "deck.pdf", "deck bytes".to_slice)
      Burl::Archive.archive!(notes, shelf.id)
      verb = Burl::Verbs.find("attachment.rename").not_nil!
      before = verbs_snapshot(notes)
      {
        %({"note":#{note.id},"file":"talk.pdf","name":"keynote.pdf"}) => "note #{taken.id} already has an attachment named \"keynote.pdf\"",
        %({"note":#{note.id},"file":"deck.pdf","name":"slides.pdf"})  => "\"Shelf\" (note #{shelf.id}) is archived",
      }.each do |json, message|
        expect_raises(Burl::Verbs::Refused, message) { verb.preview(notes, verbs_args(json)) }
        expect_raises(Burl::Verbs::Refused, message) { verb.call(notes, verbs_args(json)) }
      end
      verbs_snapshot(notes).should eq(before)
    end
  end

  it "names every archived note that blocks a shared rename, says why, and how to unblock it (S1-2b, Paul's (d))" do
    # Predicted: the two earlier days made from the template, both
    # archived, named by title in one sentence; the template, which is
    # live, is not named; nothing renamed.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      template = notes.create(nil, "Journal template")
      days = ["Journal 2026-11-16", "Journal 2026-11-17", "Journal 2026-11-18"].map { |t| notes.create(nil, t) }
      a = notes.attachments
      ([template] + days).each { |n| a.add_chunked(n.id, "cover.png", "cover bytes".to_slice) }
      days[0, 2].each { |d| Burl::Archive.archive!(notes, d.id) }
      verb = Burl::Verbs.find("attachment.rename").not_nil!
      before = verbs_snapshot(notes)
      json = %({"note":#{days[2].id},"file":"cover.png","name":"banner.png"})
      error = expect_raises(Burl::Verbs::Refused) { verb.call(notes, verbs_args(json)) }
      error.message.should eq(
        "\"cover.png\" is one file shared by every note that attaches it, so renaming it renames it in all " \
        "of them, and \"Journal 2026-11-16\" (note #{days[0].id}) and \"Journal 2026-11-17\" (note #{days[1].id}) " \
        "are archived, so read-only. Move them out of the Archive to rename this file; nothing was renamed")
      verbs_snapshot(notes).should eq(before)
    end
  end

  it "moves each tier to another note, with its bytes, the preview predicting both notes" do
    # Predicted: each move takes the name off Trip and puts it on Album;
    # the run matches; the bytes open from Album.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip", format: "markdown", body: "No pictures named here.")
      album = notes.create(nil, "Album")
      vb_attach_three(notes, trip)
      {"shot.png", "talk.pdf", "clip.mov"}.each do |file|
        predicted, observed, preview = verbs_preview_and_run(db, notes, "attachment.move",
          %({"note":#{trip.id},"file":#{file.to_json},"to":#{album.id}}))
        observed.should eq(predicted)
        preview.changes.map { |c| {c.note_id, c.before, c.after} }.should eq([{trip.id, file, nil}, {album.id, nil, file}])
      end
      notes.attachments.list(trip.id).should be_empty
      moved = notes.attachments.list(album.id)
      moved.map(&.filename).sort.should eq(["clip.mov", "shot.png", "talk.pdf"])
      notes.attachments.open_bytes(moved.find! { |a| a.filename == "talk.pdf" }).should eq("pdf bytes".to_slice)
    end
  end

  it "refuses a move onto a taken name, onto its own note or into an archived note, and lets an archived note give one up" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip")
      album = notes.create(nil, "Album")
      vb_attach_three(notes, trip)
      notes.attachments.add_sqlar(album.id, "shot.png", "other".to_slice)
      gone = notes.create(nil, "Old")
      Burl::Archive.archive!(notes, gone.id)
      verb = Burl::Verbs.find("attachment.move").not_nil!
      before = verbs_snapshot(notes)
      {
        %({"note":#{trip.id},"file":"shot.png","to":#{album.id}}) => "already has an attachment named",
        %({"note":#{trip.id},"file":"shot.png","to":#{trip.id}})  => "already on note #{trip.id}",
        %({"note":#{trip.id},"file":"shot.png","to":#{gone.id}})  => "is archived",
      }.each do |json, message|
        expect_raises(Burl::Verbs::Refused, message) { verb.preview(notes, verbs_args(json)) }
        expect_raises(Burl::Verbs::Refused, message) { verb.call(notes, verbs_args(json)) }
      end
      verbs_snapshot(notes).should eq(before)
      archived = notes.create(nil, "Shelf")
      notes.attachments.add_sqlar(archived.id, "old.png", "o".to_slice)
      Burl::Archive.archive!(notes, archived.id)
      verb.call(notes, verbs_args(%({"note":#{archived.id},"file":"old.png","to":#{album.id}})))
      notes.attachments.list(album.id).map(&.filename).should contain("old.png")
    end
  end

  it "runs as burl_attachment_rename and burl_attachment_move" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip")
      album = notes.create(nil, "Album")
      notes.attachments.add_sqlar(trip.id, "shot.png", "png".to_slice)
      tools = Burl::MCP::Tools.new(notes, db)
      tools.call("burl_attachment_rename", JSON.parse(%({"note":#{trip.id},"file":"shot.png","name":"beach.png"})))
      tools.call("burl_attachment_move", JSON.parse(%({"note":#{trip.id},"file":"beach.png","to":#{album.id}})))
      notes.attachments.list(album.id).map(&.filename).should eq(["beach.png"])
      {"burl_attachment_rename", "burl_attachment_move"}.each { |t| Burl::MCP::Tools::MUTATING.includes?(t).should be_true }
    end
  end
end

describe "slice 1 after burl-support's break pass" do
  it "moves a done subtask with its open parent, and does not report it as staying (F1)" do
    # Predicted: both lines move; `kept` is empty. Before the fix the
    # done child was also listed as staying.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from = notes.create(nil, "Yesterday", format: "todotxt", body: "Ship +work\n  x 2026-11-17 Draft +work")
      to = notes.create(nil, "Today", format: "todotxt", body: "Water plants")
      predicted, observed, preview = verbs_preview_and_run(db, notes, "task.move",
        %({"project":"work","from":#{from.id},"to":#{to.id}}))
      observed.should eq(predicted)
      observed[to.id][1].should eq("Water plants\nShip +work\n  x 2026-11-17 Draft +work")
      preview.kept.should be_empty
    end
  end

  it "drains a rename and a move made on a copy into home, by name, with the bytes" do
    # Predicted: a drain matches attachments by note and filename, so the
    # copy's rename arrives as shot.png gone and beach.png added on Trip,
    # and its move as talk.pdf gone from Trip and added to Album; the
    # bytes come with both, and nothing is queued as a conflict.
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        trip = notes.create(nil, "Trip")
        album = notes.create(nil, "Album")
        notes.attachments.add_sqlar(trip.id, "shot.png", "png bytes".to_slice)
        notes.attachments.add_sqlar(trip.id, "talk.pdf", "pdf bytes".to_slice)
        home.save
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          theirs = Burl::Notes.new(copy.db)
          Burl::Verbs.find("attachment.rename").not_nil!.call(theirs,
            verbs_args(%({"note":#{trip.id},"file":"shot.png","name":"beach.png"})))
          Burl::Verbs.find("attachment.move").not_nil!.call(theirs,
            verbs_args(%({"note":#{trip.id},"file":"talk.pdf","to":#{album.id}})))
        ensure
          copy.save
          copy.close
        end
        home.import_from!(copy_path)
        attachments = notes.attachments
        attachments.list(trip.id).map(&.filename).should eq(["beach.png"])
        attachments.list(album.id).map(&.filename).should eq(["talk.pdf"])
        attachments.open_bytes(attachments.list(trip.id).first).should eq("png bytes".to_slice)
        attachments.open_bytes(attachments.list(album.id).first).should eq("pdf bytes".to_slice)
        home.merkle.consistent?.should be_true
      end
    end
  end
end

describe "Verbs::Spec#result_slot (plan 430 slice 3)" do
  # Predicted: every verb's result_slot names one of its own params and
  # comes with a result, so a typo fails here rather than a recipe at
  # run time (burl-tables' ask).
  it "names one of the verb's params, and only with a result" do
    Burl::Verbs::REGISTRY.each do |verb|
      spec = verb.verb_spec
      next unless slot = spec.result_slot
      spec.params.map(&.name).should contain(slot)
      spec.result.should_not be_nil
    end
    Burl::Verbs.find("attachment.rename").not_nil!.verb_spec.result_slot.should eq("name")
  end
end

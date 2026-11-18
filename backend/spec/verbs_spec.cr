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
private VERBS_MASTER_TOOLS = {
  "burl_note_rename" => {
    "Rename a note",
    "Change a note's title. [[Wiki links]] elsewhere are re-resolved in both directions, " \
    "but no other note's text is rewritten.",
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

# Every note as the fields a preview predicts: title, body, parent and
# archived, by id.
private alias VerbsRow = {String, String, Int64?, Bool}

private def verbs_snapshot(notes : Burl::Notes) : Hash(Int64, VerbsRow)
  notes.all.to_h { |n| {n.id, {n.title, n.body, n.parent_id, n.archived?}} }
end

# `before` with a preview's changes applied: what the run should leave.
private def verbs_apply(before : Hash(Int64, VerbsRow), preview : Burl::Verbs::Preview) : Hash(Int64, VerbsRow)
  after = before.dup
  preview.changes.each do |change|
    title, body, parent, archived = after[change.note_id]
    after[change.note_id] = case change.field
                            when "title"    then {change.after.not_nil!, body, parent, archived}
                            when "body"     then {title, change.after.not_nil!, parent, archived}
                            when "parent"   then {title, body, change.after.not_nil!.to_i64?, archived}
                            when "archived" then {title, body, parent, change.after == "true"}
                            else                 raise "unknown field #{change.field}"
                            end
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
  {verbs_apply(before, preview), verbs_snapshot(notes), preview}
end

describe "the verb registry (plan 430, slice 0)" do
  it "holds note.retitle and note.archive, each named once, with a doc" do
    # Predicted: green; the two names and tools are unique.
    specs = Burl::Verbs::REGISTRY.map(&.verb_spec)
    specs.map(&.name).should eq(["note.retitle", "note.archive"])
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
    {"Archive {id: note", "Archive {id}", "Archive {: note}", "Archive {id: colour}", "Archive id: note}"}
      .each { |bad| expect_raises(Burl::Verbs::BadPattern) { Burl::Verbs.slots(bad) } }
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

  it "offers every verb as one MCP tool, and every write as MUTATING" do
    # Predicted: green. A verb missing from REGISTRY offers no tool.
    names = Burl::MCP::Tools::DEFINITIONS.map(&.name)
    Burl::Verbs::REGISTRY.map(&.verb_spec).each do |spec|
      names.count(spec.tool).should eq(1)
      Burl::MCP::Tools::MUTATING.includes?(spec.tool).should eq(spec.writes)
      Burl::Verbs.by_tool(spec.tool).not_nil!.verb_spec.name.should eq(spec.name)
    end
    names.uniq.size.should eq(names.size)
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
      title, body, parent, archived = observed[note.id]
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
    writes: false, source: Burl::Verbs::Source::Notebook,
    doc: Burl::Verbs::Doc.new(summary: "Spec only, mentions note.", writes: "Nothing.", preview: "Nothing."))

  def verb_spec : Burl::Verbs::Spec
    SPEC
  end

  def call(notes : Burl::Notes, args : Burl::Verbs::Args) : Int64
    args.note(notes, "folder")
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
    Burl::Verbs.matching("note.", prefix).map(&.verb.verb_spec.name).should eq(["note.archive", "note.retitle"])
    Burl::Verbs.matching("NOTE.R", prefix).map(&.verb.verb_spec.name).should eq(["note.retitle"])
    Burl::Verbs.matching("Ren", prefix).map(&.verb.verb_spec.name).should eq(["note.retitle"])
    Burl::Verbs.matching("archive {", prefix).map(&.verb.verb_spec.name).should eq(["note.archive"])
    Burl::Verbs.matching("retitle", prefix).should be_empty
  end

  it "orders by how a name or pattern matched before it orders by name" do
    # Predicted: "re" starts note.retitle's pattern (rank 0) and is only
    # in order in note.archive (rank 2), so retitle comes first though
    # archive sorts first by name. "ret" is inside retitle's name (rank 1);
    # its letters are in order in archive's pattern, "archive {id: note}".
    matches = Burl::Verbs.matching("re")
    matches.map { |m| {m.verb.verb_spec.name, m.rank} }.should eq([{"note.retitle", 0}, {"note.archive", 2}])
    Burl::Verbs.matching("ret").map { |m| {m.verb.verb_spec.name, m.rank} }.should eq([{"note.retitle", 1}, {"note.archive", 2}])
    Burl::Verbs.matching("rtit").map(&.verb.verb_spec.name).should eq(["note.retitle"])
    Burl::Verbs.matching("flag").map { |m| {m.verb.verb_spec.name, m.rank} }.should eq([{"note.archive", 3}])
    Burl::Verbs.matching("").map(&.verb.verb_spec.name).should eq(["note.archive", "note.retitle"])
  end

  it "puts this notebook's verbs before built-ins, whatever their rank" do
    # Predicted: "note." starts both built-ins' names (rank 0) and only
    # reaches zz.mine through its doc (rank 3), yet zz.mine comes first;
    # the built-ins keep their own order after it.
    Burl::Verbs::REGISTRY << VerbsNotebookVerb.new
    begin
      Burl::Verbs.matching("note.").map { |m| {m.verb.verb_spec.name, m.rank} }
        .should eq([{"zz.mine", 3}, {"note.archive", 0}, {"note.retitle", 0}])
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
      [spec.name, spec.pattern, spec.tool, spec.writes ? "writes" : "reads",
       spec.params.map { |p| "#{p.name}:#{p.kind.to_s.downcase}" }.join(' ')].join('\t')
    end.should eq(golden)
  end
end

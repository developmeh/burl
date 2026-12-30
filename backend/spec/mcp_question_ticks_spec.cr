require "./spec_helper"
require "../src/burl/mcp"

# Note 2899 (Paul, 2026-12-22): "It can only mark them stale". No tool of
# `burl-mcp` ticks or unticks an option of a question, a filled `Other:`
# included. The person does, in burl, which these specs stand in for with
# `Notes` itself.

private OPEN_ASK = "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n- [ ] Other: ___"

private TICKED_ASK = "## Ship it? {single}\n\n- [x] Yes\n- [ ] No\n- [ ] Other: ___"

private def with_ticks(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db, recipes: true), notes
  end
end

private def tick_call(tools : Burl::MCP::Tools, name : String, args) : JSON::Any
  JSON.parse(tools.call(name, JSON.parse(args.to_json)))
end

private def body_of(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

private def ids_of(notes : Burl::Notes, id : Int64) : Array(String)
  notes.blocks.of(id).map(&.stable_id)
end

private def hash_of(tools : Burl::MCP::Tools, id : Int64) : String
  tick_call(tools, "burl_note_read", {id: id})["hash"].as_s
end

# The call is not allowed, says why, and writes no line of any note.
private def not_allowed(notes : Burl::Notes, title : String = "Ship it?", &)
  before = every_note(notes)
  error = expect_raises(Burl::MCP::Tools::ToolFailure) { yield }
  message = error.message.not_nil!
  message.should contain(title)
  message.should contain("only the person ticks")
  message.should contain("burl_question_stale")
  every_note(notes).should eq(before)
end

private def every_note(notes : Burl::Notes)
  notes.children(nil).flat_map { |root| [root] + notes.subtree(root.id, 100) }
    .map { |n| {n.title, n.format, n.body} }
end

describe "a question's ticks and burl-mcp's tools (note 2899)" do
  describe "not allowed" do
    it "set_line ticking an option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        args = {id: note.id, stable_id: ids_of(notes, note.id)[2], text: "- [x] Yes", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_line unticking an option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK)
        args = {id: note.id, stable_id: ids_of(notes, note.id)[2], text: "- [ ] Yes", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_line changing the words of a ticked option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK)
        args = {id: note.id, stable_id: ids_of(notes, note.id)[2], text: "- [x] No", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_line filling Other, with no box ticked" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        args = {id: note.id, stable_id: ids_of(notes, note.id)[4], text: "- [ ] Other: tomorrow", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_line filling a lone field" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "## When? {single}\n\n- [ ] ___")
        args = {id: note.id, stable_id: ids_of(notes, note.id)[2], text: "- [ ] tomorrow", base: hash_of(tools, note.id)}
        not_allowed(notes, "When?") { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_line marking a heading over a list that is ticked" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "## Ship it?\n\n- [x] Yes\n- [ ] No")
        args = {id: note.id, stable_id: ids_of(notes, note.id)[0], text: "## Ship it? {single}", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_body with lines" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        lines = notes.blocks.of(note.id).map { |b| {stable_id: b.stable_id, text: b.text.sub("[ ] No", "[x] No")} }
        args = {id: note.id, lines: lines, base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_body", args) }
      end
    end

    it "set_body dropping an answered question" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "Top\n\n#{TICKED_ASK}")
        lines = [{stable_id: ids_of(notes, note.id)[0], text: "Top"}]
        args = {id: note.id, lines: lines, base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_body", args) }
      end
    end

    it "insert_lines adding a ticked option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        args = {id: note.id, after: ids_of(notes, note.id)[3], lines: ["- [x] Later"], base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_insert_lines", args) }
      end
    end

    it "replace_lines ticking an option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        ids = ids_of(notes, note.id)
        args = {id: note.id, from: ids[2], to: ids[3], lines: ["- [x] Yes", "- [ ] No"], base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_replace_lines", args) }
      end
    end

    it "append of a ticked question" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "Top")
        not_allowed(notes) { tick_call(tools, "burl_note_append", {id: note.id, text: TICKED_ASK}) }
      end
    end

    it "note_create with a ticked question" do
      with_ticks do |tools, notes|
        notes.create(nil, "Other", "text")
        not_allowed(notes) { tick_call(tools, "burl_note_create", {title: "Asks", body: TICKED_ASK}) }
      end
    end

    it "note_from_template of a ticked template" do
      with_ticks do |tools, notes|
        top = notes.create(nil, "Top")
        template = notes.create(nil, "Template", TICKED_ASK)
        args = {title: "Copy", parent: top.id, template: template.id}
        not_allowed(notes) { tick_call(tools, "burl_note_from_template", args) }
      end
    end

    it "note_restore of a payload with a ticked question" do
      with_ticks do |tools, notes|
        notes.create(nil, "Other", "text")
        row = {id: 900, title: "Asks", body: TICKED_ASK, format: "markdown"}
        not_allowed(notes) { tick_call(tools, "burl_note_restore", {notes: [row]}) }
      end
    end

    it "task_complete on an option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        not_allowed(notes) { tick_call(tools, "burl_task_complete", {note_id: note.id, line: 2}) }
      end
    end

    it "task_complete reopening a ticked option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK)
        not_allowed(notes) { tick_call(tools, "burl_task_complete", {note_id: note.id, line: 2, done: false}) }
      end
    end

    # Neither takes a markdown note at all, so neither reaches an option.
    it "task_edit and task_delete, which take no markdown note" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK)
        before = every_note(notes)
        expect_raises(Burl::MCP::Tools::ToolFailure, /not "todotxt"/) do
          tick_call(tools, "burl_task_edit", {note_id: note.id, line: 2, done: true})
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /todotxt notes only/) do
          tick_call(tools, "burl_task_delete", {note_id: note.id, line: 2})
        end
        every_note(notes).should eq(before)
      end
    end

    it "set_format turning ticked plain text into an answered question" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK, format: "plain")
        not_allowed(notes) { tick_call(tools, "burl_note_set_format", {id: note.id, format: "markdown"}) }
      end
    end

    it "a recipe that adds a ticked question" do
      with_ticks do |tools, notes|
        notes.create(nil, "Log", "Top")
        recipe = "Recipe: r\n  Add text to [[Log]]:\n    \"\"\"\n" +
                 TICKED_ASK.lines.map { |l| "    #{l}" }.join('\n') + "\n    \"\"\""
        before = every_note(notes)
        expect_raises(Burl::MCP::Tools::ToolFailure, /answer a question/) do
          tools.call("burl_recipe_run", JSON.parse({recipe: recipe}.to_json))
        end
        every_note(notes).should eq(before)
      end
    end
  end

  describe "allowed as before" do
    it "asking a question" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK)
        tick_call(tools, "burl_question_ask",
          {note_id: note.id, title: "When?", kind: "single", options: ["Now", "Later"]})
        body_of(notes, note.id).should contain("## When? {single}")
      end
    end

    it "adding an option to a question nobody has answered" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        tick_call(tools, "burl_note_insert_lines",
          {id: note.id, after: ids_of(notes, note.id)[3], lines: ["- [ ] Later"], base: hash_of(tools, note.id)})
        body_of(notes, note.id).should contain("- [ ] Later")
      end
    end

    it "marking stale with question_stale and with set_line" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        heading = ids_of(notes, note.id)[0]
        tick_call(tools, "burl_question_stale", {note_id: note.id, stable_id: heading})
        body_of(notes, note.id).should start_with("## Ship it? {single stale}")
        tick_call(tools, "burl_note_set_line",
          {id: note.id, stable_id: heading, text: "## Ship it? {single}", base: hash_of(tools, note.id)})
        body_of(notes, note.id).should eq(OPEN_ASK)
      end
    end

    it "writing elsewhere in a note with an answered question" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "Top\n\n#{TICKED_ASK}")
        tick_call(tools, "burl_note_set_line",
          {id: note.id, stable_id: ids_of(notes, note.id)[0], text: "Changed", base: hash_of(tools, note.id)})
        tick_call(tools, "burl_note_append", {id: note.id, text: "After"})
        body_of(notes, note.id).should eq("Changed\n\n#{TICKED_ASK}\n\nAfter")
      end
    end

    it "moving an answered question whole, with its tick" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "#{TICKED_ASK}\n\n## Notes\n\ntext")
        blocks = notes.blocks.of(note.id)
        moved = blocks[6..] + [blocks[5]] + blocks[0..4]
        lines = moved.map { |b| {stable_id: b.stable_id, text: b.text} }
        tick_call(tools, "burl_note_set_body", {id: note.id, lines: lines, base: hash_of(tools, note.id)})
        body_of(notes, note.id).should eq("## Notes\n\ntext\n\n#{TICKED_ASK}")
      end
    end

    it "a base merge where the person ticked after the read" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "Top\n\n#{OPEN_ASK}")
        base = hash_of(tools, note.id)
        ids = ids_of(notes, note.id)
        notes.set_body(note.id, "Top\n\n#{TICKED_ASK}")
        tick_call(tools, "burl_note_set_line", {id: note.id, stable_id: ids[0], text: "Changed", base: base})
        body_of(notes, note.id).should eq("Changed\n\n#{TICKED_ASK}")
      end
    end

    it "renaming a note an answered question links to" do
      with_ticks do |tools, notes|
        other = notes.create(nil, "Plan", "p")
        note = notes.create(nil, "Asks", "## Ship it? {single}\n\n- [x] Yes, per [[Plan]]")
        tick_call(tools, "burl_note_rename", {id: other.id, title: "Road"})
        body_of(notes, note.id).should contain("- [x] Yes, per [[Plan::")
      end
    end

    it "the person's own write, after a tool call that was not allowed" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        args = {id: note.id, stable_id: ids_of(notes, note.id)[2], text: "- [x] Yes", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
        notes.set_body(note.id, TICKED_ASK)
        body_of(notes, note.id).should eq(TICKED_ASK)
      end
    end
  end
end

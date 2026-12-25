require "./spec_helper"
require "../src/burl/mcp"

# Texts that made an assistant act wrongly (the audit of 2026-12-25,
# beside note 2963). Each example pins what the tool does and then holds
# its words to it: the false phrase is gone, and the true one is there.

private def words_call(tools, name : String, arguments) : JSON::Any
  JSON.parse(tools.call(name, JSON.parse(arguments.to_json)))
end

private def words_tool(tools, name : String)
  tools.definitions.find! { |definition| definition.name == name }
end

private def with_words(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db, recipes: true), notes
  end
end

private def block_ids(tools, id) : Array(String)
  words_call(tools, "burl_note_read", {id: id})["blocks"].as_a.map(&.as_s)
end

describe "a tool's words, held to what it does" do
  it "a forced replace_lines removes nothing and files no proposal" do
    with_words do |tools, notes|
      note = notes.create(nil, "N", body: "one\ntwo\nthree")
      two = block_ids(tools, note.id)[1]
      reply = words_call(tools, "burl_note_replace_lines",
        {id: note.id, from: two, to: two, lines: ["TWO"], force: true})
      reply["merge"]["awaiting_resolution"].as_bool.should be_false
      body = notes.find(note.id).not_nil!.body
      body.should contain("two")
      body.should contain("TWO")
      tool = words_tool(tools, "burl_note_replace_lines")
      tool.input_schema.should contain("removes nothing")
      tool.description.should_not contain("throw away")
      Burl::MCP::Tools::HELP_TOPICS["tool-details"].should_not contain("throw away")
      Burl::MCP::Protocol::INSTRUCTIONS.should contain("proposed or added")
    end
  end

  it "a task's new text drops its key:value pairs" do
    with_words do |tools, notes|
      note = notes.create(nil, "T", body: "pay rent due:2026-01-01", format: Burl::Tasks::FORMAT)
      words_call(tools, "burl_task_edit", {note_id: note.id, line: 0, text: "pay the rent"})
      notes.find(note.id).not_nil!.body.should_not contain("due:")
      words_tool(tools, "burl_task_edit").description.should contain("DROPPING key:value pairs")
      Burl::MCP::Tools::HELP_TOPICS["task-writes"].should contain("key:value pairs too")
    end
  end

  it "archiving closes the open questions" do
    with_words do |tools, notes|
      note = notes.create(nil, "Q", body: "## Ship? {single}\n\n- [ ] yes")
      words_call(tools, "burl_note_archive", {id: note.id})
      notes.find(note.id).not_nil!.body.should contain("{single stale}")
      words_tool(tools, "burl_note_archive").description.should contain("close as stale")
    end
  end

  it "a question is one task, listed on its heading" do
    with_words do |tools, notes|
      notes.create(nil, "Q", body: "## Ship? {single}\n\n- [ ] yes\n- [ ] no")
      words_call(tools, "burl_task_list", NamedTuple.new)["open"]["tasks"].as_a.size.should eq(1)
      Burl::MCP::Tools::HELP_TOPICS["tasks"].should contain("a question is one read-only task")
    end
  end

  it "a card moved to its own lane goes to the lane's end" do
    with_words do |tools, notes|
      note = notes.create(nil, "B", body: "## B {board}\n\n### L1 {swimlane}\n\n- [ ] c1\n- [ ] c2")
      board = words_call(tools, "burl_board_read", {note_id: note.id})
      card = board["boards"][0]["columns"][0]["cards"][0]["stable_id"].as_s
      words_call(tools, "burl_board_move",
        {note_id: note.id, card: card, column: "L1", base: board["hash"].as_s})
      notes.find(note.id).not_nil!.body.should end_with("- [ ] c2\n- [ ] c1")
      text = words_tool(tools, "burl_board_move").description
      text.should_not contain("A card already in that column is not written")
      text.should contain("On a list board a card placed there stays")
    end
  end

  it "verb search lists the verbs that are tools, not every recipe step" do
    with_words do |tools, _notes|
      found = words_call(tools, "burl_verb_search", {query: "add text", mode: "prefix"})
      found["count"].as_i.should eq(0)
      words_tool(tools, "burl_verb_search").description.should contain("not every recipe step")
      text = words_tool(tools, "burl_recipe_lint").description
      text.should contain("burl_recipe_steps")
      text.should contain("lines moved or added")
    end
  end

  it "an archive runs without a base" do
    with_words do |tools, notes|
      note = notes.create(nil, "Arch", body: "x")
      words_call(tools, "burl_recipe_run", {recipe: "Recipe: r\n  Archive [[Arch]]"})["status"].should eq("ran")
      notes.find(note.id).not_nil!.archived?.should be_true
      words_tool(tools, "burl_recipe_run").description.should contain("archive and renames aside")
    end
  end

  it "the vocabulary has a sixth family, for groups" do
    with_words do |tools, notes|
      notes.create(nil, "Q", body: "## Ship? {single}\n\n- [ ] yes")
      terms = words_call(tools, "burl_search_vocabulary", NamedTuple.new)["terms"].as_a
      terms.map(&.["family"].as_s).should contain("question")
      tool = words_tool(tools, "burl_search_vocabulary")
      tool.description.should contain("prio or group")
      tool.input_schema.should contain("omit for all six")
      Burl::MCP::Tools::HELP_TOPICS["tool-details"].should contain("prio or group")
    end
  end

  it "a search's lines count includes the context lines" do
    with_words do |tools, notes|
      notes.create(nil, "N", body: "a\nfoo\nb")
      found = words_call(tools, "burl_search_query", {find: "foo", include_lines: true})
      found["lines"]["count"].as_i.should eq(3)
      Burl::MCP::Tools::HELP_TOPICS["search"].should contain("context too")
    end
  end

  it "a title search finds a saved view" do
    with_words do |tools, _notes|
      view = words_call(tools, "burl_view_create", {find: "zzz", title: "Kept"})
      found = words_call(tools, "burl_search", {query: "Kept", mode: "titles"})["results"].as_a
      found.map(&.["id"]).should contain(view["id"])
      words_tool(tools, "burl_view_run").description.should_not contain("from every search")
      Burl::MCP::Tools::HELP_TOPICS["tool-details"].should_not contain("will not find one")
    end
  end

  it "an archived note gives an attachment up and does not detach one" do
    with_words do |tools, notes|
      from = notes.create(nil, "A", body: "x")
      to = notes.create(nil, "B", body: "y")
      file = File.tempname("burl-words", ".txt")
      File.write(file, "hello")
      begin
        words_call(tools, "burl_attachment_add", {note_id: from.id, path: file})
        words_call(tools, "burl_note_archive", {id: from.id})
        name = File.basename(file)
        expect_raises(Burl::MCP::Tools::ToolFailure, /archived/) do
          words_call(tools, "burl_attachment_delete", {note_id: from.id, filename: name})
        end
        words_call(tools, "burl_attachment_move", {note: from.id, file: name, to: to.id})
        words_tool(tools, "burl_attachment_move").description.should_not contain("may detach")
      ensure
        File.delete(file)
      end
    end
  end

  it "says what an unbind and a new shader cost" do
    with_words do |tools, _notes|
      words_tool(tools, "burl_binding_delete").description.should contain("not a reach the person set")
      words_tool(tools, "burl_shader_set").description.should contain("A new or changed source")
    end
  end
end

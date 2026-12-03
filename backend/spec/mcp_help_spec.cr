require "./spec_helper"
require "../src/burl/mcp"

# Plan 1689: `burl_help` carries the long rules the tool descriptions used to
# carry, so the description a client reads every turn can be short.
private def with_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes
  end
end

describe "burl_help" do
  it "lists its topics when asked for none, and each listed topic answers" do
    with_tools do |tools, _notes|
      listing = tools.call("burl_help", JSON.parse("{}"))
      listing.should contain("reading")
      Burl::MCP::Tools::HELP_TOPICS.each_key do |topic|
        listing.should contain(topic)
        tools.call("burl_help", JSON.parse(%({"topic":"#{topic}"}))).should_not be_empty
      end
    end
  end

  it "keeps what burl_note_read's description gave up: pages, versions, the memo, damaged notes" do
    with_tools do |tools, _notes|
      text = tools.call("burl_help", JSON.parse(%({"topic":"reading"})))
      ["PREFIX that looks like a whole note", "current_hash", "memo", "new_answers", "unreadable", "write_conflicts",
       "section {heading, level"].each { |needle| text.should contain(needle) }
    end
  end

  it "keeps what burl_task_list, burl_task_create and burl_search_query gave up" do
    with_tools do |tools, _notes|
      tasks = tools.call("burl_help", JSON.parse(%({"topic":"tasks"})))
      ["Indentation is structure", "FOR AS LONG AS `fingerprint` IS UNCHANGED", "NOT the note hash burl_note_read returns",
       "never an unadopted item", "LINE NUMBERS", "PRIORITY ORDER THAT IS ALREADY THERE", "12:30"].each { |needle| tasks.should contain(needle) }
      search = tools.call("burl_help", JSON.parse(%({"topic":"search"})))
      ["EXECUTED, NEVER STORED", "EVERY FILTER VALUE IS A TOKEN", "HOW TERMS COMBINE", "QUESTIONS ARE A FIFTH KIND",
       "widenings", "heading_level"].each { |needle| search.should contain(needle) }
    end
  end

  it "keeps what the server instructions gave up: the editing rules, links, deletion and attachments" do
    with_tools do |tools, _notes|
      editing = tools.call("burl_help", JSON.parse(%({"topic":"editing"})))
      ["`body` with a `base` is rejected", "force: true", "keeps it", "burl_note_replace_lines", "write_conflicts",
       "the arguments that"].each { |needle| editing.should contain(needle) }
      notebook = tools.call("burl_help", JSON.parse(%({"topic":"notebook"})))
      ["burl://note/<stable_id>#<line stable_id>", "entire subtree", "burl_attachment_delete", "plain ASCII"].each { |needle| notebook.should contain(needle) }
    end
  end

  it "keeps what the four task write tools gave up, each as its description read" do
    with_tools do |tools, _notes|
      text = tools.call("burl_help", JSON.parse(%({"topic":"task-writes"}))).gsub(/\s+/, " ")
      ["burl_task_edit:", "burl_task_complete:", "burl_task_move:", "burl_task_delete:", "A priority change that would break an order", "IT REORDERS WITHIN ONE LEVEL AND NEVER RE-PARENTS",
       "Deleting a task does NOT delete the tasks indented under it", "Calling this twice is harmless"].each { |needle| text.should contain(needle) }
    end
  end

  it "keeps the long forms of the five tools trimmed last, and every description that names a topic names a real one" do
    with_tools do |tools, _notes|
      text = tools.call("burl_help", JSON.parse(%({"topic":"tool-details"}))).gsub(/\s+/, " ")
      ["burl_annotation_list:", "burl_view_run:", "burl_view_create:", "burl_board_read:", "burl_search_vocabulary:",
       "include_removed to FALSE", "READ unsupported BEFORE TRUSTING THE RESULT", "ONLY WHEN A PERSON HAS ASKED", "There is no unplaced field", "READ filter, NOT label"].each { |needle| text.should contain(needle) }
      editing = tools.call("burl_help", JSON.parse(%({"topic":"editing"}))).gsub(/\s+/, " ")
      ["burl_note_set_body, in full:", "burl_note_set_line, in full:", "using the same merge burl's own editor uses"].each { |needle| editing.should contain(needle) }
    end
    Burl::MCP::Tools::DEFINITIONS.each do |d|
      d.description.scan(/burl_help topic "([a-z-]+)"/).each { |m| Burl::MCP::Tools::HELP_TOPICS.has_key?(m[1]).should be_true }
    end
  end

  it "refuses an unknown topic and names the real ones" do
    with_tools do |tools, _notes|
      expect_raises(Burl::MCP::Tools::ToolFailure, /no help topic "nope".*reading/) do
        tools.call("burl_help", JSON.parse(%({"topic":"nope"})))
      end
    end
  end

  it "is the topic every trimmed description points at: the description names burl_help and a listed topic" do
    read = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_note_read" }.not_nil!
    read.description.should contain("burl_help topic \"reading\"")
    Burl::MCP::Tools::HELP_TOPICS.has_key?("reading").should be_true
  end
end

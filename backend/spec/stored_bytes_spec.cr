require "./spec_helper"
require "../src/burl/mcp"

# Every kind of stored text holding a line that is not UTF-8 is read by
# every reader of the whole notebook. Helpers are prefixed `sb_`.

private SB = "a\xFF"

private def sb_notes(notes : Burl::Notes) : Array(Burl::Note)
  made = [
    notes.create(nil, "Markdown", "#{SB}\n# #{SB}\n\n- [ ] #{SB}\n\nsee [[#{SB}]] [#{SB}](#{SB}) #{SB}\n", format: "markdown"),
    notes.create(nil, "Table", "## T #{SB}\n\n| h | #{SB} |\n| - | - |\n| 1 | #{SB} |\n", format: "markdown"),
    notes.create(nil, "Board", "## B {board: A}\n\n- [ ] #{SB} col:A\n- [ ] b col:A\n", format: "markdown"),
    notes.create(nil, "Question", "## Q #{SB} {single}\n\n- [ ] #{SB}\n- [ ] b\n", format: "markdown"),
    notes.create(nil, "Todo", "#{SB}\nbuy +#{SB} @#{SB} due:#{SB}\n(A) milk +home", format: "todotxt"),
    notes.create(nil, "Plain", "#{SB}\n[[#{SB}]]", format: "plain"),
    notes.create(nil, "Rich", "#{SB}\n**#{SB}**", format: "rich_text"),
    notes.create(nil, "Code", "#{SB}\n# #{SB}", format: "code"),
    notes.create(nil, "Recipe", "#{SB}\nTasks of [[#{SB}]] as t\n  #{SB}", format: "recipe"),
    notes.create(nil, SB, "a title", format: "markdown"),
  ]
  first = made.first
  notes.annotate(first.id, notes.blocks.of(first.id).first.stable_id, SB)
  notes.attachments.add(first.id, "#{SB}.txt", "hi".to_slice)
  made
end

# Runs *read*, noting its name and what went wrong.
private def sb_try(failed : Array(String), name : String, &) : Nil
  yield
rescue ex
  failed << "#{name}: #{ex.class} #{ex.message.to_s.scrub[0, 120]}"
end

describe "stored text that is not UTF-8" do
  it "is read by every reader of the whole notebook" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      failed = [] of String
      made = [] of Burl::Note
      sb_try(failed, "writing") { made = sb_notes(notes) }
      tools = Burl::MCP::Tools.new(notes, db)
      sb_try(failed, "guidance") do
        tools.call("burl_guidance_write", JSON.parse(%({"id":#{made.first.id},"lines":["#{SB}"]})))
        tools.call("burl_guidance_read", JSON.parse(%({"id":#{made.first.id}})))
      end
      sb_try(failed, "Tasks#all") { Burl::Tasks.new(db.db).all.each(&.done) }
      {"burl_task_list", "burl_search_vocabulary", "burl_tree", "burl_links_graph"}.each do |name|
        sb_try(failed, name) { tools.call(name, JSON.parse("{}")) }
      end
      sb_try(failed, "burl_search") { tools.call("burl_search", JSON.parse(%({"query":"milk"}))) }
      sb_try(failed, "burl_search_query") { tools.call("burl_search_query", JSON.parse(%({"find":"a"}))) }
      made.each do |note|
        {"burl_note_read", "burl_task_list", "burl_links_out", "burl_backlinks"}.each do |name|
          key = name == "burl_task_list" ? "note_id" : "id"
          sb_try(failed, "#{name} #{note.title.scrub}") { tools.call(name, JSON.parse(%({"#{key}":#{note.id}}))) }
        end
        sb_try(failed, "burl-md #{note.title.scrub}") do
          body = notes.find(note.id).not_nil!.body
          BurlMd.questions(body)
          BurlMd.tables(body)
          BurlMd.boards(body)
          BurlMd.outline(body)
          BurlMd::Boards.named_tables(body)
        end
      end
      with_test_dir do |dir|
        sb_try(failed, "html export") do
          Burl::HtmlExport.write(made.map { |n| notes.find(n.id).not_nil! }, File.join(dir, "site"), "Bytes")
        end
      end
      failed.should eq([] of String)
      # The bytes are as they were written.
      notes.find(made.first.id).not_nil!.body.should start_with("#{SB}\n")
    end
  end
end

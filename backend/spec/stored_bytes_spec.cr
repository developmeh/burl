require "./spec_helper"
require "../src/burl/mcp"
require "./support/bad_bytes"

# Every kind of stored text holding a line that is not UTF-8 is read by
# every reader of the whole notebook. Helpers are prefixed `sb_`.

private def sb_notes(notes : Burl::Notes, bad : String) : Array(Burl::Note)
  sb = "a#{bad}"
  lines = bad_lines(bad).join('\n')
  made = [
    notes.create(nil, "Markdown", "#{sb}\n# #{sb}\n\n- [ ] #{sb}\n\nsee [[#{sb}]] [#{sb}](#{sb}) #{sb}\n", format: "markdown"),
    notes.create(nil, "Table", "## T #{sb}\n\n| h | #{sb} |\n| - | - |\n| 1 | #{sb} |\n", format: "markdown"),
    notes.create(nil, "Board", "## B {board: A}\n\n- [ ] #{sb} col:A\n- [ ] b col:A\n", format: "markdown"),
    notes.create(nil, "Question", "## Q #{sb} {single}\n\n- [ ] #{sb}\n- [ ] b\n", format: "markdown"),
    notes.create(nil, "Todo", "#{sb}\nbuy +#{sb} @#{sb} due:#{sb}\n(A) milk +home", format: "todotxt"),
    notes.create(nil, "Plain", "#{sb}\n[[#{sb}]]", format: "plain"),
    notes.create(nil, "Rich", "#{sb}\n**#{sb}**", format: "richtext"),
    notes.create(nil, "Code", "#{sb}\n# #{sb}", format: "code"),
    notes.create(nil, "Recipe", "#{sb}\nTasks of [[#{sb}]] as t\n  #{sb}", format: "recipe"),
    notes.create(nil, sb, "a title", format: "markdown"),
    notes.create(nil, "Lines", lines, format: "markdown"),
    notes.create(nil, "Todo lines", lines, format: "todotxt"),
  ]
  first = made.first
  notes.annotate(first.id, notes.blocks.of(first.id).first.stable_id, sb)
  notes.attachments.add(first.id, "#{sb}.txt", "hi".to_slice)
  made
end

# Runs *read*, noting its name and what went wrong.
private def sb_try(failed : Array(String), name : String, &) : Nil
  yield
rescue ex
  failed << "#{name}: #{ex.class} #{ex.message.to_s.scrub[0, 120]}"
end

describe "stored text that is not UTF-8" do
  BAD_SEQUENCES.each do |bad|
    it "is read by every reader of the whole notebook, #{bad.to_slice}" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        failed = [] of String
        made = [] of Burl::Note
        sb_try(failed, "writing") { made = sb_notes(notes, bad) }
        written = made.map { |n| notes.find(n.id).not_nil!.body }
        tools = Burl::MCP::Tools.new(notes, db)
        sb_try(failed, "guidance") do
          tools.call("burl_guidance_write", JSON.parse(%({"id":#{made.first.id},"lines":["a#{bad}"]})))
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
            next if name == "burl_task_list" && !note.format.in?("markdown", "todotxt") # holds no tasks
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
        with_scratch_path(".bytes-export") do |dir|
          sb_try(failed, "html export") do
            Burl::HtmlExport.write(made.map { |n| notes.find(n.id).not_nil! }, dir, "Bytes")
          end
        end
        failed.should eq([] of String)
        made.map { |n| notes.find(n.id).not_nil!.body.to_slice }.should eq(written.map(&.to_slice))
      end
    end

    it "keeps its bytes when another line's task is ticked, #{bad.to_slice}" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        kept = bad_lines(bad)
        {"markdown" => "- [ ] milk", "todotxt" => "milk"}.each do |format, task|
          note = notes.create(nil, "Kept #{format}", ([task] + kept).join('\n'), format: format)
          Burl::MCP::Tools.new(notes, db).call("burl_task_complete", JSON.parse(%({"note_id":#{note.id},"line":0})))
          lines = notes.find(note.id).not_nil!.body.split('\n')
          lines[0].should contain(format == "markdown" ? "- [x] " : "x ")
          lines[1..].map(&.to_slice).should eq(kept.map(&.to_slice))
        end
      end
    end
  end
end

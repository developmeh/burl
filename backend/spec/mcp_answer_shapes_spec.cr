require "./spec_helper"
require "../src/burl/mcp"

# A tool's description is all a client has of its answer until it calls:
# six of the Python arm's scripts in the recipe trial looped over
# `burl_tree`'s answer because the description called it a flat array
# (note 2963). So each tool whose description names a shape is called
# here, and this pins the top-level keys of the answer. Where the words
# say where something sits, `at` holds them to it: the description has
# the phrase, and the answer has the path.

private def shape_args(value) : JSON::Any
  JSON.parse(value.to_json)
end

# A notebook with one of everything an answer can name.
private def with_shapes(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    tools = Burl::MCP::Tools.new(notes, db, recipes: true)
    todo = notes.create(nil, "Todo", body: "(A) one +p due:2026-12-30\ntwo", format: Burl::Tasks::FORMAT)
    doc = notes.create(nil, "Doc", body: "## Head\n\nsee [[Todo]] one\n\n" \
                                         "| a | b |\n|---|---|\n| 1 | 2 |\n\n" \
                                         "## B {board: Todo, Done}\n\n- [ ] card col:Todo")
    yield tools, todo.id, doc.id, notes, db
  end
end

private def shape_call(tools, name : String, arguments) : JSON::Any
  JSON.parse(tools.call(name, shape_args(arguments)))
end

private def says(tools, name : String) : String
  tools.definitions.find! { |definition| definition.name == name }.description
end

private def shaped(tools, name : String, arguments, keys : Array(String),
                   at = {} of String => String, file = __FILE__, line = __LINE__) : JSON::Any
  answer = shape_call(tools, name, arguments)
  answer.as_h.keys.sort!.should eq(keys.sort), file: file, line: line
  at.each do |phrase, path|
    says(tools, name).should contain(phrase), file: file, line: line
    found = path.split('.').reduce(answer.as(JSON::Any?)) do |value, step|
      next nil unless value
      (index = step.to_i?) ? value.as_a?.try(&.[index]?) : value.as_h?.try(&.[step]?)
    end
    found.should_not be_nil, file: file, line: line
  end
  answer
end

NOTE_KEYS = %w(id parent_id stable_id title format extension sort_key created_at updated_at archived)

describe "what a tool's description says its answer is" do
  it "holds for the tree" do
    with_shapes do |tools|
      shaped(tools, "burl_tree", NamedTuple.new, %w(count notes),
        at: {"{count, notes: [{id, parent_id, title, format" => "notes.0.parent_id"})
    end
  end

  it "holds for the searches" do
    with_shapes do |tools|
      shaped(tools, "burl_search", {query: "one"},
        %w(mode count truncated live_count archived_count results), at: {"ids and titles" => "results.0.title"})
      shaped(tools, "burl_search_vocabulary", NamedTuple.new, %w(count offset truncated terms),
        at: {"truncated" => "terms.0.filter"})
      ran = %w(query notes open done fingerprint lines searched total skipped widenings)
      shaped(tools, "burl_search_query", {find: "one"}, ran,
        at: {"notes.notes" => "notes.notes", "open.tasks" => "open.tasks", "done.tasks" => "done.tasks"})
      view = shaped(tools, "burl_view_create", {tag: ["+p"], title: "V"},
        %w(id title parent_id format query), at: {"query field" => "query"})
      shaped(tools, "burl_view_run", {id: view["id"].as_i64},
        %w(note_id title runnable query notes open done fingerprint lines searched total skipped widenings unsupported),
        at: {"notes.notes" => "notes.notes", "open.tasks" => "open.tasks", "done.tasks" => "done.tasks",
             "runnable" => "runnable"})
    end
  end

  it "holds for reading a note, its guidance and its places" do
    with_shapes do |tools, _todo, doc|
      shape_call(tools, "burl_guidance_write", {id: doc, lines: ["be kind"]})["accepted"].as_bool.should be_false
      shaped(tools, "burl_guidance_read", {id: doc}, %w(note_id trusted complete stopped_at blocked),
        at: {"complete:false" => "complete", "stopped_at" => "stopped_at"})
      shaped(tools, "burl_note_read", {id: doc},
        NOTE_KEYS + %w(body icon rich_spans link hash write_conflicts guidance merge blocks from line_count next current_hash),
        at: {"line ids (blocks)" => "blocks.0"})
      shaped(tools, "burl_note_grep", {id: doc, pattern: "see"},
        %w(id title format archived hash line_count match_count hunks next),
        at: {"each a list of {line, stable_id, text}" => "hunks.0.0.stable_id"})
      shaped(tools, "burl_links_graph", NamedTuple.new, %w(node_count edge_count truncated nodes edges),
        at: {"nodes plus labeled edges" => "edges.0.src"})
    end
  end

  it "holds for moving, deleting and attaching" do
    with_shapes do |tools, todo, doc, notes|
      child = notes.create(doc, "Child", body: "x")
      shape_call(tools, "burl_guidance_write", {id: doc, lines: ["be kind"]})
      shaped(tools, "burl_note_move", {id: child.id, parent_id: todo}, NOTE_KEYS + %w(guidance_left),
        at: {"guidance_left" => "guidance_left"})
      shaped(tools, "burl_note_delete", {id: child.id}, %w(deleted id notes restore),
        at: {"Returns restore" => "restore"})
      file = File.tempname("burl-shape", ".txt")
      File.write(file, "hello")
      begin
        shaped(tools, "burl_attachment_add", {note_id: doc, path: file},
          %w(source_path note_id filename kind embedded mime size created_at external_path presence content_hash),
          at: {"source_path" => "source_path"})
        shaped(tools, "burl_attachment_list", {note_id: doc}, %w(note_id count attachments),
          at: {"content_hash" => "attachments.0.content_hash"})
      ensure
        File.delete(file)
      end
    end
  end

  it "holds for the task tools" do
    with_shapes do |tools, todo|
      shaped(tools, "burl_task_list", NamedTuple.new, %w(open done fingerprint),
        at: {"open and done" => "done.truncated"})
      shaped(tools, "burl_task_create", {note_id: todo, text: "three"}, %w(task merge),
        at: {"{task, merge}" => "merge.awaiting_resolution"})
      shaped(tools, "burl_task_complete", {note_id: todo, line: 2}, %w(changed before task merge),
        at: {"changed false" => "changed"})
      shaped(tools, "burl_task_delete", {note_id: todo, line: 2}, %w(removed before lines merge),
        at: {"before in the result" => "before"})
    end
  end

  it "holds for a copy's report and the queues" do
    with_shapes do |tools, _todo, doc, _notes, db|
      copy = File.tempname("burl-shape", ".burl")
      begin
        db.save
        db.publish_copy_to(copy)
        shaped(tools, "burl_merge_report", {path: copy},
          %w(path copy_id base_root base_name base_kind base_created_at theirs_root nothing_to_do detail clean empty conflict_count attachment_count attachment_bytes settings_count decoration trust_asked trust trust_count trust_rows fork note_count block_count truncated notes blocks applied note),
          at: {"clean" => "clean", "settings_count" => "settings_count"})
      ensure
        File.delete(copy) if File.exists?(copy)
      end
      shaped(tools, "burl_conflict_list", NamedTuple.new, %w(count truncated conflicts resolvable_here note))
      shaped(tools, "burl_write_conflict_list", NamedTuple.new, %w(count lines truncated conflicts resolvable_here note))
      line = shape_call(tools, "burl_note_read", {id: doc})["blocks"][2].as_s
      shape_call(tools, "burl_annotation_add", {id: doc, line_stable_id: line, text: "r"})
      shaped(tools, "burl_annotation_list", NamedTuple.new,
        %w(count marked_seen offset truncated include_retired retired_count include_removed removed_count annotations note),
        at: {"retired_count" => "retired_count", "line_snapshot" => "annotations.0.line_snapshot"})
    end
  end

  it "holds for shaders and decorations" do
    with_shapes do |tools|
      shape_call(tools, "burl_shader_set", {name: "sh", source: "void main(){}"})
      shaped(tools, "burl_shader_list", {name: "sh"}, %w(count shaders),
        at: {"used_by" => "shaders.0.used_by"})
      shape_call(tools, "burl_binding_set", {region: "tree", shader: "sh"})
      shaped(tools, "burl_binding_list", NamedTuple.new, %w(count bindings),
        at: {"shader_missing" => "bindings.0.shader_missing"})
      shaped(tools, "burl_shader_delete", {name: "sh"}, %w(deleted used_by bound_regions name source),
        at: {"bound_regions" => "bound_regions"})
      shaped(tools, "burl_binding_delete", {region: "tree"},
        %w(deleted region shader shader_missing created_at updated_at), at: {"Returns the shader" => "shader"})
    end
  end

  it "holds for questions, tables and boards" do
    with_shapes do |tools, _todo, doc|
      asked = shaped(tools, "burl_question_ask", {note_id: doc, title: "Q", options: ["a", "b"], kind: "single"},
        NOTE_KEYS + %w(hash write_conflicts question ask announce),
        at: {"ask keys the question" => "ask.stable_id", "socket" => "announce.reason"})
      shaped(tools, "burl_question_answers", {note_id: doc},
        %w(note_id marked_seen title format count answered stale questions),
        at: {"marked_seen" => "marked_seen", "stable_id" => "questions.0.stable_id"})
      shaped(tools, "burl_question_stale", {note_id: doc, stable_id: asked["ask"]["stable_id"].as_s},
        %w(changed note_id question merge), at: {"changed false" => "changed"})
      shaped(tools, "burl_table_read", {note_id: doc}, %w(note_id title format hash write_conflicts count tables),
        at: {"by_column" => "tables.0.rows.0.by_column", "ambiguous_columns" => "tables.0.ambiguous_columns"})
      shaped(tools, "burl_board_read", {note_id: doc}, %w(note_id title format hash write_conflicts count boards),
        at: {"placed" => "boards.0.columns.0.cards.0.placed"})
    end
  end

  it "holds for verbs and recipes" do
    with_shapes do |tools, _todo, doc|
      shaped(tools, "burl_verb_search", {query: "set"}, %w(count verbs),
        at: {"params" => "verbs.0.params.0.description", "summary" => "verbs.0.summary",
             "doc_writes" => "verbs.0.doc_writes", "doc_preview" => "verbs.0.doc_preview"})
      shaped(tools, "burl_recipe_lint", {id: doc, body: "```recipe\nRecipe: r\n  Nope\n```"},
        %w(note_id format count fixable fixed_body issues), at: {"fixed_body" => "fixed_body"})
      shaped(tools, "burl_recipe_steps", NamedTuple.new, %w(steps patterns how), at: {"pattern" => "patterns.0"})
    end
  end
end

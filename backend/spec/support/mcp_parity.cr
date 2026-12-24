# What a recipe has for each MCP tool (`mcp_parity_spec.cr`). A verb is named
# as the registry names it, a step that is no verb by its pattern. From the
# inventory of 2026-12-21 (note 2876), each row read again at `e9c7d724`.
module MCPParity
  enum How
    Done  # verbs or steps do what the tool does
    Part  # they do part of it; `says` is what is missing
    Gap   # none yet; `says` is what one would do
    Never # none is wanted; `says` is why
  end

  record Row, tool : String, how : How, by : Array(String), says : String

  private def self.row(how : How, tool : String, by = [] of String, says = "") : Row
    Row.new(tool, how, by, says)
  end

  PARTS = 14
  GAPS  = 10

  ROWS = [
    row(:done, "burl_note_rename", ["note.retitle"]),
    row(:done, "burl_note_archive", ["note.archive"]),
    row(:done, "burl_note_delete", ["delete.note"]),
    row(:done, "burl_note_set_body", ["text.replace_note", "delete.text_note"]),
    row(:done, "burl_note_set_line", ["text.replace_place"]),
    row(:done, "burl_note_insert_lines", ["text.add_before", "text.add_after", "text.add_place"]),
    row(:done, "burl_note_append", ["text.add_note"]),
    row(:done, "burl_note_from_template", ["note.from_template", "note.from_template_one"]),
    row(:done, "burl_attachment_list", ["Attachments of {n: note}"]),
    row(:done, "burl_attachment_move", ["attachment.move"]),
    row(:done, "burl_task_delete", ["delete.tasks"]),
    row(:done, "burl_task_move", ["tasks.move_before_one"]),
    row(:done, "burl_task_move_to_note", ["task.move", "tasks.move_one", "tasks.move"]),
    row(:done, "burl_annotation_add", ["remark.add"]),
    row(:done, "burl_table_read", ["Rows of {n: note}", "Find table named {tb: text} in {n: note}"]),
    row(:done, "burl_table_set_cell", ["table.set_cell", "table.clear_cell"]),
    row(:done, "burl_table_add_row", ["rows.add_row", "rows.add_row_in", "rows.add_one", "rows.add_one_in"]),
    row(:part, "burl_note_create", ["note.make_markdown", "note.make_todotxt", "note.make_plain", "note.make_richtext", "note.make_code", "text.add_note"], "A root note, a recipe note, and a code note's extension"),
    row(:part, "burl_note_read", ["Find {what: text}", "Rows of {n: note}", "Tasks of {x: note}"], "The whole text of a note as it stands"),
    row(:part, "burl_note_grep", ["Find {what: text}"], "A regular expression, and the lines around a match"),
    row(:part, "burl_note_replace_lines", ["text.replace_place", "delete.place"], "A run of lines that is not one line, a heading's section, a table or a code block"),
    row(:part, "burl_note_move", ["note.move"], "Making a root note, and placing a note after a sibling"),
    row(:part, "burl_tree", ["Notes of {x: note}"], "Every note below a note, at any depth, in one step"),
    row(:part, "burl_ancestors", ["Find {what: text}"], "The chain above a note as notes: a found note has .parent and .path as text"),
    row(:part, "burl_search", ["Notes of {x: note}", "Find {what: text}"], "A search of the text of the whole notebook"),
    row(:done, "burl_attachment_rename", ["attachment.rename"]),
    row(:part, "burl_task_list", ["Tasks of {x: note}"], "The tasks of every note in the notebook, without naming the notes"),
    row(:part, "burl_task_create", ["text.add_note", "text.add_before", "text.add_after"], "A subtask, indented under a task"),
    row(:part, "burl_task_complete", ["task.set_status"], "Key and value pairs added with the tick"),
    row(:part, "burl_task_edit", ["task.set_due", "task.set_priority", "task.clear_due", "task.clear_priority", "task.set_status", "text.replace_place"], "Key and value pairs other than due and priority, without rewriting the line"),
    row(:part, "burl_board_read", ["Find {what: text}"], "The board's columns, and the column of a card on a list board"),
    row(:part, "burl_board_move", ["tasks.move_in_one"], "A list board, where the move changes the card's col: pair"),
    row(:gap, "burl_search_query", says: "Notes matching a query over the whole notebook"),
    row(:gap, "burl_view_run", says: "The notes a saved view lists"),
    row(:gap, "burl_backlinks", says: "The notes linking to a note"),
    row(:gap, "burl_links_out", says: "The links a note holds, as one more type for Find"),
    row(:gap, "burl_note_set_format", says: "Set a note's format"),
    row(:gap, "burl_annotation_list", says: "The remarks on a note"),
    row(:gap, "burl_annotation_remove", says: "Remove a remark"),
    row(:gap, "burl_question_ask", says: "Ask a question in a note"),
    row(:gap, "burl_question_answers", says: "The answers in a note"),
    row(:gap, "burl_attachment_delete", says: "Delete an attachment, once one can be put back: the tool cannot be undone"),
    row(:never, "burl_attachment_add", says: "It reaches outside the notebook: a recipe in a shared notebook could read files on this computer"),
    row(:never, "burl_database_create", says: "It reaches outside the notebook: a recipe in a shared notebook could make files on this computer"),
    row(:never, "burl_guidance_read", says: "Guidance is instructions to an assistant, and a recipe must not handle what an assistant then obeys"),
    row(:never, "burl_guidance_write", says: "A recipe must not write what an assistant then obeys"),
    row(:never, "burl_conflict_list", says: "It is the owner's to decide"),
    row(:never, "burl_write_conflict_list", says: "It is the owner's to decide"),
    row(:never, "burl_merge_report", says: "It is the owner's to decide"),
    row(:never, "burl_question_stale", says: "It is the owner's to decide"),
    row(:never, "burl_note_restore", says: "Undo of the run does it"),
    row(:never, "burl_annotation_restore", says: "Undo of the run does it"),
    row(:never, "burl_recipe_lint", says: "It is about writing a recipe"),
    row(:never, "burl_verb_search", says: "It is about writing a recipe"),
    row(:never, "burl_help", says: "It is about the tools"),
    row(:never, "burl_search_vocabulary", says: "It is about writing a search"),
    row(:never, "burl_shader_list", says: "It is how things look"),
    row(:never, "burl_shader_set", says: "It is how things look"),
    row(:never, "burl_shader_delete", says: "It is how things look"),
    row(:never, "burl_binding_list", says: "It is how things look"),
    row(:never, "burl_binding_set", says: "It is how things look"),
    row(:never, "burl_binding_delete", says: "It is how things look"),
    row(:never, "burl_links_graph", says: "Nothing in a recipe could use what it gives"),
    row(:never, "burl_view_create", says: "It keeps a search as a note only when a person asked for one"),
    row(:never, "burl_recipe_run", says: "It runs a sent recipe; a recipe reaches another by naming a verb note's step"),
    row(:never, "burl_recipe_steps", says: "It is about writing a recipe"),
    row(:never, "burl_recipe_undo", says: "It undoes a run from outside; a recipe does not undo a run"),
  ]
end

module BurlRecipe
  # burl's own verb text (plan 430, RL8 unit 4b1; ADR-0064 section 9,
  # *"recipe should land as its own stdlib used by backend"*). burl's steps
  # that go through a list are written here in form A, as a person writes
  # their own: a clause for a list and a clause for an empty list. Each
  # clause for a list calls burl's step for one item, which the host keeps
  # (`Move {t: task} to {n: note}` and the others), and then itself on the
  # rest. A recipe keeps its words: `Move new to [[Today]]` reads as before
  # and now runs the clause for a list here. `Move open tasks of` is here
  # too, as the reads and the Move it is (RL8 unit 4b2); the backend's
  # task.move stays for the MCP tool that moves a project's tasks.
  #
  # This text ships with burl and cannot be edited. It is no note: each verb
  # has a reserved id in `BAND`, below zero, which a step that calls it
  # carries as its verb note, and which never names a note in any notebook.
  # Nothing that persists may carry one (the undo stack, a run's record,
  # sync); the library spec `stdlib_spec.cr` and the backend's pin that.
  module Stdlib
    # The ids burl's own verbs may take: a band of their own, below zero and
    # well away from the other negative ids burl uses (-1 is "no note" in
    # the backend's vocabulary digest, and a write waiting in the window
    # takes an id below -1_000_000), so the three never meet
    # (burl-coordinator, 2026-12-19).
    BAND = -1999_i64..-1000_i64

    # The reserved ids, one per verb, each in `BAND`.
    MOVE      = -1001_i64
    ADD_ROWS  = -1002_i64
    MAKE_NOTE = -1003_i64
    MOVE_OPEN = -1004_i64
    # `Move tasks from`, without and with `matching` (RL8 unit 6): two
    # verbs, since a verb note keeps one public wording (ADR-0064 section
    # 1); the step list shows them as one row (`Complete`'s families).
    MOVE_FROM     = -1005_i64
    MOVE_MATCHING = -1006_i64
    # `Add rows to table named ...` (RL9a; Paul, REVIEW 2792 Q6): Add rows,
    # to the table a heading names, one step-list row with it.
    ADD_ROWS_IN = -1007_i64
    # `Add rows to` from rows and from notes, and the same to a named table
    # (epic RECIPES 2): a verb each, since a verb goes through one kind of
    # list. The step list shows all of `ADDS_ROWS` as one row.
    ADD_ROWS_ROWS     = -1008_i64
    ADD_ROWS_ROWS_IN  = -1009_i64
    ADD_ROWS_NOTES    = -1010_i64
    ADD_ROWS_NOTES_IN = -1011_i64
    # `Set` and `Clear` of a field, on each task of a list: a verb each,
    # since the field is a word of the pattern (epic RECIPES 2).
    SET_DUE        = -1012_i64
    SET_PRIORITY   = -1013_i64
    SET_STATUS     = -1014_i64
    CLEAR_DUE      = -1015_i64
    CLEAR_PRIORITY = -1016_i64

    # The same of a column, on each row of a list.
    SET_CELL   = -1022_i64
    CLEAR_CELL = -1023_i64
    # `Move` each note of a list under another.
    MOVE_UNDER = -1024_i64

    SETS   = {SET_DUE, SET_PRIORITY, SET_STATUS, SET_CELL}
    CLEARS = {CLEAR_DUE, CLEAR_PRIORITY, CLEAR_CELL}

    # `Delete` of each thing in a list, a verb for each kind.
    DELETES = {Kind::Tasks => -1017_i64, Kind::Headings => -1018_i64, Kind::Lines => -1019_i64,
               Kind::Codes => -1020_i64, Kind::Notes => -1021_i64}

    ADDS_ROWS = {ADD_ROWS, ADD_ROWS_IN, ADD_ROWS_ROWS, ADD_ROWS_ROWS_IN, ADD_ROWS_NOTES, ADD_ROWS_NOTES_IN}

    # Each verb's id, title and text, as `Vocabulary` reads a verb note's.
    VERBS = [
      {MOVE, "Move", <<-TEXT},
        Verb: Move {t: tasks} to {n: note}
          Doc: Moves each task, with the lines under it, to the end of a todo.txt note.
          t: the tasks to move
          n: the todo.txt note they go to
          Decompose t as task and others
          Move task to n
          Move others to n

        Verb: Move {t: no tasks} to {n: note}
          Doc: Nothing is left.
          t: the tasks to move
          n: the todo.txt note they go to
        TEXT
      {ADD_ROWS, "Add rows", <<-TEXT},
        Verb: Add rows to {n: note} from {t: tasks}
          Doc: Adds a row for each task to a note's first table.
          n: the note whose table gets the rows
          t: the tasks to add
          Decompose t as task and others
          Add a row to n from task
          Add rows to n from others

        Verb: Add rows to {n: note} from {t: no tasks}
          Doc: Nothing is left.
          n: the note whose table gets the rows
          t: the tasks to add
        TEXT
      {MAKE_NOTE, "Make note", <<-TEXT},
        Verb: Make note {title: text} under {parent: note} from template {template: note} with {rows: rows}
          Doc: Makes a note from the template for each row, filling its fields from the row.
          title: the new note's title, which may name a field as {field}
          parent: the note the new notes go under
          template: the note to copy
          rows: the rows, one note each
          Decompose rows as row and others
          Make note title under parent from template template with row
          Make note title under parent from template template with others

        Verb: Make note {title: text} under {parent: note} from template {template: note} with {rows: no rows}
          Doc: Nothing is left.
          title: the new note's title, which may name a field as {field}
          parent: the note the new notes go under
          template: the note to copy
          rows: the rows, one note each
        TEXT
      {MOVE_OPEN, "Move open tasks of", <<-TEXT},
        Verb: Move open tasks of {project: text} from {from: note} to {to: note}
          Doc: Moves a project's open tasks, each with the lines under it, from one todo.txt note to the end of another.
          project: the project, with or without its +
          from: the todo.txt note to take the tasks from
          to: the todo.txt note they go to
          Tasks of from with status "open" and project project as mine
          Move mine to to
        TEXT
      {MOVE_FROM, "Move tasks from", <<-TEXT},
        Verb: Move tasks from {from: note} to {to: note}
          Doc: Moves every task, open and done, each with the lines under it, from one todo.txt note to the end of another. With matching "..." it moves only the tasks the query matches.
          from: the todo.txt note to take the tasks from
          to: the todo.txt note they go to
          Tasks of from as mine
          Move mine to to
        TEXT
      {MOVE_MATCHING, "Move tasks from matching", <<-TEXT},
        Verb: Move tasks from {from: note} matching {q: text} to {to: note}
          Doc: Moves the tasks a search query matches, open and done, each with the lines under it, from one todo.txt note to the end of another.
          from: the todo.txt note to take the tasks from
          q: the search query
          to: the todo.txt note they go to
          Tasks of from matching q as mine
          Move mine to to
        TEXT
      {ADD_ROWS_IN, "Add rows to table named", <<-TEXT},
        Verb: Add rows to table named {tb: text} in {n: note} from {t: tasks}
          Doc: Adds a row for each task to the table under a note's heading of that name.
          n: the note whose table gets the rows
          tb: the table's name, its heading's text
          t: the tasks to add
          Decompose t as task and others
          Add a row to table named tb in n from task
          Add rows to table named tb in n from others

        Verb: Add rows to table named {tb: text} in {n: note} from {t: no tasks}
          Doc: Nothing is left.
          n: the note whose table gets the rows
          tb: the table's name, its heading's text
          t: the tasks to add
        TEXT
      {ADD_ROWS_ROWS, "Add rows", <<-TEXT},
        Verb: Add rows to {n: note} from {t: rows}
          Doc: Adds each row to a note's first table, by its columns' names, or from the left when its cells have none.
          n: the note whose table gets the rows
          t: the rows to add
          Decompose t as row and others
          Add a row to n from row
          Add rows to n from others

        Verb: Add rows to {n: note} from {t: no rows}
          Doc: Nothing is left.
          n: the note whose table gets the rows
          t: the rows to add
        TEXT
      {ADD_ROWS_ROWS_IN, "Add rows to table named", <<-TEXT},
        Verb: Add rows to table named {tb: text} in {n: note} from {t: rows}
          Doc: Adds each row to the table under a note's heading of that name, by its columns' names, or from the left when its cells have none.
          n: the note whose table gets the rows
          tb: the table's name, its heading's text
          t: the rows to add
          Decompose t as row and others
          Add a row to table named tb in n from row
          Add rows to table named tb in n from others

        Verb: Add rows to table named {tb: text} in {n: note} from {t: no rows}
          Doc: Nothing is left.
          n: the note whose table gets the rows
          tb: the table's name, its heading's text
          t: the rows to add
        TEXT
      {ADD_ROWS_NOTES, "Add rows", <<-TEXT},
        Verb: Add rows to {n: note} from {t: notes}
          Doc: Adds a row for each note to a note's first table, with a link to the note.
          n: the note whose table gets the rows
          t: the notes to link to
          Decompose t as page and others
          Add a row to n from page
          Add rows to n from others

        Verb: Add rows to {n: note} from {t: no notes}
          Doc: Nothing is left.
          n: the note whose table gets the rows
          t: the notes to link to
        TEXT
      {ADD_ROWS_NOTES_IN, "Add rows to table named", <<-TEXT},
        Verb: Add rows to table named {tb: text} in {n: note} from {t: notes}
          Doc: Adds a row for each note to the table under a note's heading of that name, with a link to the note.
          n: the note whose table gets the rows
          tb: the table's name, its heading's text
          t: the notes to link to
          Decompose t as page and others
          Add a row to table named tb in n from page
          Add rows to table named tb in n from others

        Verb: Add rows to table named {tb: text} in {n: note} from {t: no notes}
          Doc: Nothing is left.
          n: the note whose table gets the rows
          tb: the table's name, its heading's text
          t: the notes to link to
        TEXT
      {SET_DUE, "Set due", <<-TEXT},
        Verb: Set due of {t: tasks} to {v: date}
          Doc: Sets each task's due date.
          t: the tasks to change
          v: the date, as {today} or 2026-12-31
          Decompose t as task and others
          Set due of task to v
          Set due of others to v

        Verb: Set due of {t: no tasks} to {v: date}
          Doc: Nothing is left.
          t: the tasks to change
          v: the date, as {today} or 2026-12-31
        TEXT
      {SET_PRIORITY, "Set priority", <<-TEXT},
        Verb: Set priority of {t: tasks} to {v: text}
          Doc: Sets each task's priority.
          t: the tasks to change
          v: one letter, A to Z
          Decompose t as task and others
          Set priority of task to v
          Set priority of others to v

        Verb: Set priority of {t: no tasks} to {v: text}
          Doc: Nothing is left.
          t: the tasks to change
          v: one letter, A to Z
        TEXT
      {SET_STATUS, "Set status", <<-TEXT},
        Verb: Set status of {t: tasks} to {v: text}
          Doc: Sets each task's status, as a tick does.
          t: the tasks to change
          v: "done" or "open"
          Decompose t as task and others
          Set status of task to v
          Set status of others to v

        Verb: Set status of {t: no tasks} to {v: text}
          Doc: Nothing is left.
          t: the tasks to change
          v: "done" or "open"
        TEXT
      {CLEAR_DUE, "Clear due", <<-TEXT},
        Verb: Clear due of {t: tasks}
          Doc: Empties each task's due date.
          t: the tasks to change
          Decompose t as task and others
          Clear due of task
          Clear due of others

        Verb: Clear due of {t: no tasks}
          Doc: Nothing is left.
          t: the tasks to change
        TEXT
      {CLEAR_PRIORITY, "Clear priority", <<-TEXT},
        Verb: Clear priority of {t: tasks}
          Doc: Empties each task's priority.
          t: the tasks to change
          Decompose t as task and others
          Clear priority of task
          Clear priority of others

        Verb: Clear priority of {t: no tasks}
          Doc: Nothing is left.
          t: the tasks to change
        TEXT
      # The rest goes first, from the last item back: a list may hold a
      # heading and one inside it, or a task and its subtask, and the inner
      # one is there only until the outer one goes.
      {DELETES[Kind::Tasks], "Delete", <<-TEXT},
        Verb: Delete {t: tasks}
          Doc: Deletes each task, with its subtasks.
          t: the tasks to delete
          Decompose t as task and others
          Delete others
          Delete task

        Verb: Delete {t: no tasks}
          Doc: Nothing is left.
          t: the tasks to delete
        TEXT
      {DELETES[Kind::Headings], "Delete", <<-TEXT},
        Verb: Delete {t: headings}
          Doc: Deletes each heading, with its section.
          t: the headings to delete
          Decompose t as heading and others
          Delete others
          Delete heading

        Verb: Delete {t: no headings}
          Doc: Nothing is left.
          t: the headings to delete
        TEXT
      {DELETES[Kind::Lines], "Delete", <<-TEXT},
        Verb: Delete {t: lines}
          Doc: Deletes each line.
          t: the lines to delete
          Decompose t as line and others
          Delete others
          Delete line

        Verb: Delete {t: no lines}
          Doc: Nothing is left.
          t: the lines to delete
        TEXT
      {DELETES[Kind::Codes], "Delete", <<-TEXT},
        Verb: Delete {t: codes}
          Doc: Deletes each code block.
          t: the code blocks to delete
          Decompose t as code and others
          Delete others
          Delete code

        Verb: Delete {t: no codes}
          Doc: Nothing is left.
          t: the code blocks to delete
        TEXT
      # A note in Deleted is left there, so notes go in order: a parent
      # takes the notes under it along.
      {DELETES[Kind::Notes], "Delete", <<-TEXT},
        Verb: Delete {t: notes}
          Doc: Moves each note to Deleted, with the notes under it.
          t: the notes to delete
          Decompose t as page and others
          Delete page
          Delete others

        Verb: Delete {t: no notes}
          Doc: Nothing is left.
          t: the notes to delete
        TEXT
      {MOVE_UNDER, "Move under", <<-TEXT},
        Verb: Move {x: notes} under {parent: note}
          Doc: Moves each note, with the notes under it, to the end of the notes under another.
          x: the notes to move
          parent: the note they go under
          Decompose x as page and others
          Move page under parent
          Move others under parent

        Verb: Move {x: no notes} under {parent: note}
          Doc: Nothing is left.
          x: the notes to move
          parent: the note they go under
        TEXT
      {SET_CELL, "Set", <<-TEXT},
        Verb: Set {c: text} of {t: rows} to {v: text}
          Doc: Writes the same text in one column of each row, in the table the rows are from.
          c: the column, in quotes
          t: the rows to change
          v: the new text
          Decompose t as row and others
          Set c of row to v
          Set c of others to v

        Verb: Set {c: text} of {t: no rows} to {v: text}
          Doc: Nothing is left.
          c: the column, in quotes
          t: the rows to change
          v: the new text
        TEXT
      {CLEAR_CELL, "Clear", <<-TEXT},
        Verb: Clear {c: text} of {t: rows}
          Doc: Empties one column of each row, in the table the rows are from.
          c: the column, in quotes
          t: the rows to change
          Decompose t as row and others
          Clear c of row
          Clear c of others

        Verb: Clear {c: text} of {t: no rows}
          Doc: Nothing is left.
          c: the column, in quotes
          t: the rows to change
        TEXT
    ]

    # The verbs that go through a list, whose clause for a list calls
    # itself on the rest. `MOVE_OPEN` is none: it reads, then calls Move.
    LISTS = [MOVE, MOVE_UNDER, MAKE_NOTE] + ADDS_ROWS.to_a + SETS.to_a + CLEARS.to_a + DELETES.values

    # Whether `id` is in the band burl's own verbs' ids are taken from.
    def self.own?(id : Int64?) : Bool
      !id.nil? && BAND.includes?(id)
    end

    # Whether `id` is one of burl's own verbs that is no list step, such as
    # `MOVE_OPEN`: step into shows its steps read-only, and its preview and
    # failure read as one step's (plan 430, RL8 unit 4b2).
    def self.own_step?(id : Int64?) : Bool
      own?(id) && !LISTS.includes?(id)
    end

    # The text of verb `id`, or nil for an id that is not one.
    def self.text(id : Int64) : String?
      VERBS.find { |verb| verb[0] == id }.try(&.[2])
    end
  end
end

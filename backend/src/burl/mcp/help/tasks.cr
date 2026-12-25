# The tasks topic (plan 1689). Topic text for `burl_help`; see help_topics.cr.
module Burl
  module MCP
    module HelpText
      TASKS = {
        "tasks" => <<-TEXT,
          burl_task_list: what comes back, and how to page it.

          Addressing. Every task row has the note id and the line index that
          address it; burl_task_complete, burl_task_edit, burl_task_delete and
          burl_task_move take exactly that pair, and a `source` saying which
          grammar the row was read with. `line` counts every line of the note,
          blank ones included, so it is not a position in the list; a markdown
          item that wraps over several lines is addressed at the line carrying its
          checkbox. Paging does not change what `line` means.

          Grammars. Tasks live in two note formats: each non-blank todotxt line,
          and each markdown checkbox (- [ ], - [x], nested too); a question is one
          read-only task, its heading. A checkbox inside a code block is text,
          not a task. A todotxt task reports every key:value pair its line carries
          in `pairs`, one value per key (`due` included; it keeps its own field
          too). A markdown checkbox item reports those fields only once burl has
          written its line: such a line holds a whole todotxt line behind its
          "- [ ] ", creation date first (a ticked one: "- [x] <completed>
          <created> text", the box being its done mark in place of the "x "), and
          `adopted` true says so. An item burl has never written is prose with a
          box on it: adopted false, `pairs` empty, every todotxt field null,
          because +project, @context and due: are todotxt vocabulary and in
          markdown prose they are ordinary words.

          Indentation is structure. A task indented under another is its
          subtask, and burl preserves leading whitespace byte for byte, so never
          strip or normalise it. `depth` is how many tasks this one is nested
          under and `parent_line` is the line of the task it sits under (null at
          the top level), addressed exactly as `line` is. `children` and
          `open_children` count the tasks nested directly under this one and how
          many of those are not done, which is what makes a parent with unfinished
          subtasks visible: burl reports that and never declines to complete such a
          task. Read the structure from these fields rather than by measuring
          `raw`: `raw` carries the literal indent and `text` does not, and the rule
          for what an indent means differs per grammar (todotxt counts indent
          columns with tabs at every fourth, markdown uses the list nesting the
          markdown parser found).

          Filters. They combine, and matching is exact including case: `project`
          and `context` name the tag without its + or @ sigil. The project,
          context and due_before filters match todotxt tasks and adopted markdown
          ones, never an unadopted item. Filters never change the nesting fields:
          they are read from the whole note, so `parent_line` can name a task a
          filter dropped and `open_children` can count one.

          The answer is two lists, `open` and `done`, each an object with its own
          `count` (every matching task, not just the ones sent), `offset`, `tasks`
          and `truncated` (true when offset + tasks.size is less than count, so
          there is more to page through). By default the done list carries no
          rows: it reports `done.count` and `requested` false, so you always learn
          how many completed tasks matched even when you did not ask for them; pass
          include_done true to have it carry rows too. `done` is no longer a
          filter and is rejected if sent.

          Paging. Page with `offset` and `limit`: they apply to each list
          separately and identically, so offset 50 is the second page of each, and
          successive pages of one list partition it, no task twice and none
          missed, FOR AS LONG AS `fingerprint` IS UNCHANGED. `fingerprint` is a
          digest of the tasks this call matched, taken from the same read the page
          came from: offset counts positions, so a line inserted or removed above
          your cursor by somebody else between two pages shifts every later task
          and makes the pages repeat or skip one. Compare `fingerprint` across
          pages and start over if it moved. Every listing has one, including a
          listing over every note. It is comparable only between calls whose other
          arguments are identical: change note_id, a filter or include_done and you
          have asked about a different population, so a different fingerprint is
          correct and says nothing about whether anybody edited the file. It is
          also NOT the note hash burl_note_read returns: that one answers whether
          the NOTE changed, so renaming the note or changing its icon moves it
          while moving no task, and a listing over every note has no such hash at
          all. It guards the PARTITION and not the CONTENT of rows you already
          hold: `note_title` rides on every row, so a rename changes what a later
          page says while the fingerprint correctly reports that the pages still
          line up.

          Creating (burl_task_create). With neither parent_line nor before_line the
          task is appended as the last line: the note grows by exactly one line and
          nothing else moves, so every line index burl_task_list has already
          reported stays valid. Pass parent_line to place the task as a SUBTASK of
          the task on that line instead: burl indents the new line one level in
          (copying the indent style the note already uses) and inserts it after
          that task's existing subtasks, which is the only way to nest a task
          through this surface. Pass before_line to insert the task IN FRONT OF
          the task on that line, at that task's own indent and therefore at its
          depth, which is how a line is added to a note whose ORDER means
          something, a priority-sorted list included; burl_task_move repositions a
          line that already exists. parent_line and before_line in one call are
          rejected: under and in front of are two answers to one question.
          Indentation is how burl records nesting (see depth above) and it is
          preserved byte for byte, spaces or tabs. So text must NOT begin with
          whitespace when either is given (the indent and the placement would be
          two spellings of one fact, and the call is rejected); with neither,
          leading whitespace in text is written verbatim and makes the new last
          line a child of whatever task precedes it. With either, LINE NUMBERS
          SHIFT: every line below the insert moves down by one, so any index held
          from an earlier burl_task_list is stale and usually still names a task,
          just the wrong one; list again before addressing a line. A NEW TASK WILL
          NOT BE WRITTEN OUT OF A PRIORITY ORDER THAT IS ALREADY THERE: if the
          level the line would land in already holds two or more lettered tasks in
          order, and the new one's priority would break that order where it lands,
          the call is rejected and the note is untouched; pass before_line naming
          the task it belongs in front of, which places it at that task's level in
          the same call. This holds for all three placements, parent_line included,
          since a subtask level is a level: the tasks compared are the new line's
          own siblings, never its parent's. A level that is not already sorted is
          never argued with, and burl never imposes an order. `text` is the task's
          sentence, written to the line verbatim: a leading "(A)" is a priority and
          a leading "x " makes a completed task, both by the format's own rule. It
          may NOT carry a key:value pair: pass pairs in `kv`, which appends each one
          to the end of the line, where todo.txt readers and burl_task_list's
          `pairs` look for them. A pair found inside text is rejected, and so is an
          ordinary word with a colon in it (a bare "12:30" is a pair by the
          format's own rule); spell that another way. Today's date is stamped as
          the task's creation date unless text already carries one: burl keeps a
          creation date on every task it writes, since nothing can recover it
          afterwards. markdown and other non-todotxt notes are rejected: a checkbox
          item has no slot for these fields, and a task appended to prose is just
          prose. The reply is an object holding `task`, the line as written, and
          `merge`: the write is merged against the version this call read, so
          anything written to the note in between survives, merge.diverged says the
          note now spells lines this edit did not, and merge.awaiting_resolution
          says a line collided and the owner owes a decision: stop and tell them
          rather than writing the note again.

          Also, from the server instructions.

          Every non-blank line of a `todotxt` note is a task, as is every
          checkbox item of a `markdown` note. Tick one with
          `burl_task_complete` rather than appending a second line saying
          it is done. The task tools merge against the version they read,
          the way `base` does, so a tick or an edit keeps what landed
          underneath it and says so in `merge`. A task's `{note_id, line}`
          address goes stale the moment a line is inserted above it,
          silently -- unless you pass the `raw` `burl_task_list` gave that
          task back with it, and then a line that moved is rejected rather
          than another task written.

          A task indented under another is its subtask, in both grammars.
          Keep leading whitespace exactly as you found it — it is the only
          record of that nesting, and normalising it silently reparents
          somebody's list. `burl_task_list` reports the structure as
          `depth` and `parent_line`, and `burl_task_create` takes a
          `parent_line` to place a child under its parent.

          The order of a note's lines can carry meaning too — a
          priority-sorted list is the common one — so it is kept rather
          than reflowed. `burl_task_create` takes a `before_line` to put a
          new task in front of an existing one, `burl_task_move`
          repositions a line that already exists, and a `key:value` pair
          belongs at the end of a line: pass it as `kv`, never inside the
          sentence.

          A long list is read a page at a time, never by raising the cap.
          `burl_task_list`, `burl_search_query` and `burl_view_run` all
          answer with two task lists, `open` and `done`, each carrying the
          full `count` of what matched and at most `limit` rows of it, and
          the `done` list carries no rows unless you pass
          `include_done`. Walk a long one with `offset` rather than asking
          for all of it: a listing large enough to be rejected by whatever
          is reading this is rejected *after* the server has answered, so
          nothing here can tell you it happened. `fingerprint` is what
          says the pages still line up — it is a digest of the tasks the
          call matched, so if it changes between two pages somebody wrote
          to the file and the paging has to start again.
          TEXT
      }
    end
  end
end

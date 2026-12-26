# The task-writes and tool-details topics (plan 1689). Topic text for `burl_help`; see help_topics.cr.
module Burl
  module MCP
    module HelpText
      TASK_WRITES_DETAILS = {
        "task-writes" => <<-'TEXT',
          The long form of the four task write tools, each as its description used to read.

          burl_task_edit:
          Change parts of one todo.txt task in place, addressed by the note_id and
          line burl_task_list reports; todotxt notes only. Pass the task's raw from
          that listing too: if the line has changed under the index, the call is
          rejected and nothing is written, where without raw it acts on whichever
          task sits there now. Every field is optional and absent means untouched:
          text replaces the whole sentence, key:value pairs too: restate +tags in
          it, and pass each pair to keep in due/kv in the same call -- they land
          after the text swap. The answer's dropped lists the pairs, and the
          priority as "(A)", that the edit removed. The line's
          leading whitespace is NOT part of text: burl reads it as nesting (see
          depth in burl_task_list) and keeps it across the edit, so text beginning
          with whitespace is rejected and nothing here re-indents or repositions a
          task -- burl_task_move does that. text may NOT carry a key:value pair
          either: pass pairs in kv (or a due date in due), which put them at the
          end of the line where readers look for them. An ordinary word with a
          colon in it, a bare "12:30", is a pair by the format's own rule and is
          rejected with them -- spell it another way. priority is a single letter
          A-Z, or null to clear it; due replaces the line's due: token in place
          (appending one if there is none) and null removes it; kv sets each named
          key:value pair -- rewritten in place where the line already carries the
          key, appended where it does not, and pairs the call does not name are
          untouched; the due argument rejects a kv pair that also names due. done
          true completes the task exactly as burl_task_complete does, with the same
          two dates; reopen true clears the completion marker and date. done and
          reopen are affirmative-only and rejected together. changed false means
          the line came back byte-identical and nothing was written. A priority
          change that would break an order the note already has is REJECTED: where
          two or more tasks at this line's level carry priorities and those are
          currently in order, setting one that would leave them out of order is
          turned down, because a line promoted where it sits reads as a mistake to
          everyone but you. Move it with burl_task_move to where the new priority
          belongs first, then set the priority. A level that is not already sorted
          is never argued with. The write is merged against the version this call
          read, so anything written to the note in between survives: merge.diverged
          says the note now spells lines this edit did not, and
          merge.awaiting_resolution says a line collided and the owner owes a
          decision -- stop and tell them rather than writing the note again.

          burl_task_complete:
          Mark one task done, and nothing else in the note changes. On a todotxt
          note the line gains a leading "x " and today's completion date, followed
          by its creation date (today, where it had none); on an unadopted
          markdown item the checkbox cell becomes [x] -- one character of one
          line, the rest of the line untouched. An adopted markdown item (see
          adopted in burl_task_list) gets both: the cell becomes [x], which is its
          done mark, and the completion date goes in front of the creation date
          behind it -- "- [x] <completed> <created> text", with no todo.txt "x " (a
          line still spelled "- [x] x <completed> <created> text" reads the same).
          This is the edit that ticking the task in burl makes, but for one thing:
          on a todotxt line with no creation date, a tick in burl takes that date
          from when the line was written, and this takes today. Address the task
          with the note_id and line
          burl_task_list reports; line is an index into the note's own lines,
          counting blank ones, not a position in that list. Pass the task's raw
          from that listing too: if the line has changed under the index, the call
          is rejected and nothing is written, where without raw it acts on
          whichever task sits there now. Pass done false to reopen a completed
          task: todotxt clears the completion date with the marker, markdown writes
          [ ] back. On a todotxt task, pass kv to append key:value pairs (e.g.
          "estimate:3h") to the line as part of the same edit -- appended, never
          replaced: a pair whose key the line already carries is rejected, and
          burl_task_edit is the tool that sets one. A markdown task rejects kv,
          having no key:value vocabulary. Calling this twice is harmless: a task
          already in the state asked for is left alone, keeping the date (or the
          [X] capital) it already had, and comes back with changed false. The write
          is merged against the version this call read, so anything written to the
          note in between survives: merge.diverged says the note now spells lines
          this edit did not, and merge.awaiting_resolution says a line collided and
          the owner owes a decision -- stop and tell them rather than writing the
          note again.

          burl_task_move:
          Move one todo.txt task so that it sits immediately IN FRONT OF another,
          without changing a word of either; todotxt notes only, both lines
          addressed by the note_id and line burl_task_list reports; pass each one's
          raw too (raw, before_raw), and a line that changed under its index is
          rejected. This is the tool for a note whose ORDER carries meaning -- a
          priority-sorted backlog, a ranked list -- where the alternative is
          rewriting the whole body with burl_note_set_body, which knows nothing
          about the format and overwrites whatever landed since your read. THE
          TASK'S SUBTASKS TRAVEL WITH IT: every line indented under it moves too,
          keeping its own indentation, so the subtree arrives intact -- moved_lines
          says how many lines moved in total. IT REORDERS WITHIN ONE LEVEL AND
          NEVER RE-PARENTS: before_line must name a task at the SAME depth (see
          depth in burl_task_list), and a destination at another depth is rejected,
          because the indent a re-parented subtree should take is not something
          burl can derive without restructuring your list. Nothing here re-parents
          a task; burl_note_set_body is where a caller who means it can see what it
          is changing. before_line inside the moved task's own span is rejected too
          -- a task cannot go in front of itself or of its own subtasks. LINE
          NUMBERS SHIFT for every line between the old position and the new one, so
          any index held from an earlier burl_task_list is stale: from is where the
          task was, task.line is where it landed, and everything else wants a fresh
          burl_task_list. changed false means the task was already there and
          nothing was written. Priorities and text are untouched -- promote a task
          with burl_task_edit, which rejects a priority that would break a sorted
          level and points back here. The move is merged against the version this
          call read, so a line written to the note in between survives:
          merge.diverged says the note now spells lines this call did not, and
          merge.awaiting_resolution says a line collided and the owner owes a
          decision -- stop and tell them rather than writing the note again.
          markdown notes are rejected: a checkbox item can wrap over several lines
          and carry nested items, burl_task_list addresses only its checkbox line,
          and moving that line alone would tear the item in half.

          burl_task_delete:
          Remove one todo.txt task line from a note -- that line and nothing else
          -- addressed by the note_id and line burl_task_list reports; todotxt
          notes only. Use this rather than rewriting the body with
          burl_note_set_body: this touches one line, so it cannot destroy an edit
          somebody else made to the note between your read and your write. LINE
          NUMBERS SHIFT: the note loses a line, so every line below the deleted one
          moves up by one and any line index you are still holding from an earlier
          burl_task_list is stale -- a stale index usually still names a task, just
          the wrong one, so call burl_task_list again before the next delete. The
          result carries the removed task and, in before, the deleted line's exact
          bytes: that is the only record of it, so keep it if there is any chance
          you want it back. Putting it back is not automatic -- burl_task_create
          writes a new line, and although its before_line can place that line where
          this one was, the block comes back under a new identity either way.
          Deleting a task does NOT delete the tasks indented under it: their lines
          stay, keep their indentation, and become subtasks of the nearest
          less-indented task still above them. lines is how many lines the note has
          after the delete. The removal is merged against the version this call
          read, so a line written to the note in between is kept rather than
          deleted with yours: merge.diverged says the note now spells lines this
          call did not, which is also why lines can be larger than you expected,
          and merge.awaiting_resolution says a line collided and the owner owes a
          decision -- stop and tell them rather than writing the note again.
          markdown notes are rejected: a checkbox item can wrap over several lines
          and carry nested items, burl_task_list addresses only its checkbox line,
          and deleting that line alone would leave the rest of the item behind.
          TEXT
        "tool-details" => <<-'TEXT',
          The long forms of burl_annotation_list, burl_view_run, burl_view_create,
          burl_board_read, burl_search_vocabulary, burl_merge_report,
          burl_note_insert_lines, burl_note_grep, burl_write_conflict_list and
          burl_question_answers.

          burl_annotation_list:
          The remarks (annotations) a person wrote in the margin of their notes,
          each against one line -- read these as feedback addressed to you. Pass
          id for one note's remarks, or omit it for every remark in the file. Each
          row carries the remark's text, author and at, the line it is on NOW
          (line, line_text, and the nearest markdown heading), and line_snapshot:
          the line as it read when the remark was written, which is how you know
          what a remark was about once the line has changed. A remark whose line
          was deleted is RETIRED: retired_at is set, and line, line_text and
          heading are null rather than omitted -- line_snapshot is then all there
          is. Retired remarks are listed last and included unless include_retired
          is false; retired_count is always the full total. A remark somebody
          REMOVED (on this copy or one it drained) is a different thing: it is
          left OUT unless include_removed is true, and then comes back with
          removed true and removed_at; removed_count is always the full total. The
          two defaults are opposite on purpose: include_retired defaults to TRUE
          (retiring is the system's act when a line goes, and line_snapshot exists
          for it), include_removed to FALSE (removing is somebody's act of taking
          the remark back). An author of exactly 32 hex characters is a person
          (their device id); any other author is an agent, written through
          burl_annotation_add. To answer a remark, call burl_annotation_add with
          its line_stable_id; to take one out, call burl_annotation_remove with
          its stable_id. Listing marks the remarks returned (this page only) as
          seen by this session, which clears them from burl_note_read's
          memo.new_remarks. marked_seen is false when the marks could not be
          written (a file another writer holds, or one a newer burl wrote); the
          list itself is unaffected.

          burl_view_run:
          Run a saved view -- a note the person kept a search as -- and answer in
          burl_search_query's shape: notes as {id, title}, tasks in
          burl_task_list's row shape, query as the clause lines the view carries,
          plus searched, total, skipped and widenings. Everything
          burl_search_query's description says about those fields is true here;
          the difference is where the query came from. A view is hidden from
          burl_tree and burl_search_query, so it is not in its own results;
          burl_search's titles and regexp modes do list it. The person who made it is how
          you learn its id, or burl_note_read on an id you already have. READ
          unsupported BEFORE TRUSTING THE RESULT. It lists the lines of this view
          that this build could not read, each with its line number, its exact
          text and whether the key was unknown (unknown_key) or the key was known
          and its value would not parse (unreadable_value). Those lines are KEPT
          in the note and were NOT applied, so a non-empty unsupported means the
          search that ran is narrower or wider than the view asks for. Never
          rewrite the view to remove them -- they are the person's text and may be
          a clause a newer burl understands. runnable false means the view has no
          find text and no tag, pair or priority term, so nothing ran and every
          count is zero for that reason rather than because nothing matched. Read
          it with unsupported: a view whose only real clause failed to parse comes
          back exactly that way. This only reads. It does not edit the view, and
          the tasks it returns are addressed the same way burl_task_list's are, so
          the task tools act on them directly.

          burl_view_create:
          Keep a query as a saved view: a note the person can open again, which
          travels with the file and appears on their other machines. ONLY WHEN A
          PERSON HAS ASKED FOR A SLICE TO BE KEPT. This is not the tool for
          running a query -- burl_search_query is, it executes and stores nothing,
          and it is what you use when you need a slice for one answer. Saving a
          view puts a permanent note in somebody else's notebook, so it is a thing
          you do because they asked, not because it would be convenient to have it
          later. It takes exactly burl_search_query's filter arguments, in the
          same spelling, so a query you ran and they liked is kept by repeating
          the same call here. The view is created at the ROOT, which is not a
          choice -- where a kept view lives is a property of the feature, and this
          is the same note burl makes when somebody keeps a search from its own
          search drawer. Pass title if the person named it; omit it and the view
          gets the name burl would have given it, which is the word SEARCH
          followed by the query's own subject. A query that asks nothing is
          rejected, because a stored view holding only kind, in, case, match or
          lines answers nothing every time it is opened. A group with no terms is
          not kept either -- it is a row nobody filled. The query field in the
          answer is what was actually written, so read it rather than assuming.
          Run one with burl_view_run. There is no tool here that edits or deletes
          a view: both are the person's to do in burl.

          burl_board_read:
          Every kanban board in a markdown note, in order. A board is the section
          under a heading marked {board}, in one of two forms, given as form.
          "list": the heading lists its columns, as {board: Todo, Doing, Done},
          and a card's col:<name> pair says which column it is in; a card with
          none sits in the first column, and a value the list does not name is a
          column after the listed ones. "headings": a bare {board}, whose columns
          are the sub-headings in its section marked {swimlane}, in order; a card
          is a checkbox under one, up to the next {swimlane} heading, and a col:
          pair there is only words. A checkbox above the first {swimlane} heading,
          or on a headings board with none, is not a card. Each board has its
          index, form, its heading's stable_id and title, and its columns in
          order; a headings board's column also has its heading's stable_id. Each
          card has its line's stable_id (what burl_board_move takes as card), its
          text without the checkbox (and, in the list form, without its col:
          pair), done, its column, placed (false only in the list form, when it
          sits in the first column because it has no col: pair), and how many
          checkboxes are nested under it and how many of those are ticked. Cards
          are in line order within a column. There is no unplaced field: it was
          removed in v1.70.0, when a bare {board} became the headings form. hash
          names the version read: pass it as base to burl_board_move. A note that
          is not markdown has no boards.

          burl_search_vocabulary:
          List the words burl_search_query's filters can be made of, each with how
          many tasks carry it -- the projects, contexts, key: pair keys, key:value
          pairs and priorities THIS file already uses, not a dictionary. It is the
          same list burl offers a person completing a filter, so asking this first
          is how a query is built out of words that exist rather than guessed. The
          count is the useful half: two tags that differ by a letter look
          identical in a list, and the one on forty tasks and the one on two do
          not. READ filter, NOT label: filter is the exact token to pass to
          burl_search_query (in tag, pair, prio or group). A pair_key filter is
          a WILDCARD -- due: matches every task carrying a due key, whatever its
          value -- and a pair_value is one whole pair, due:2026-09-12. filter is
          null only for an entry this tool did not build. label is how the word is
          written for a person: +project, @context, due: for a pair key,
          due:2026-09-12 for a pair value, (A) for a priority. name is the bare
          word without any of that, except for a pair value, where the value alone
          names no filter and name is the whole key:value. The population is every
          task in the file, done or not, in both task grammars -- a tag that only
          appears on finished work is still a word this file uses. Narrowing the
          tasks is the query's job, after a term is chosen. Most-used first; count
          is the full number of words matched, truncated says whether the listing
          was cut, and offset reaches the rest.

          burl_merge_report:
          Report what draining a copy back into this database WOULD do, without
          doing any of it. NOTHING IS WRITTEN and there is no tool here that
          performs the drain — a person does that with "Import from a copy..." in
          burl. The path must name a copy that shares history with this database:
          one it wrote itself (File > Save as...), or one copied outside burl
          whose store still names a tree this one also names. A .burl from another
          database is rejected, and so is one that shares no named tree, because
          without a state both sides held there is no honest common ancestor to
          merge from. Reports changed notes (kind: created, deleted, moved,
          renamed, retitled, restyled, guidance, remark, archived, unarchived) and changed
          blocks (kind: added, removed,
          merged, conflict), plus clean — true when nothing would conflict — and
          empty, true when nothing would change at all. attachment_count is how
          many attachments the drain would add, replace, remove or link at home,
          and attachment_bytes the size of the bytes that would arrive; a shortcut
          and a light copy's absent handle count and bring no bytes. A queued
          attachment conflict is in the conflict count, not this one.
          settings_count is how many of the file's pinned settings the drain would
          change at home. A copy that has not moved since it was last drained
          comes back with nothing_to_do true and detail naming the import that
          consumed it. trust_rows names each person or agent whose trust level the
          drain would change, as burl's import preview words them; trust is the
          count line and trust_count the full number. With trust_asked false this
          computer has no key for the notebook, so nothing was asked: trust says
          so, trust_rows is null, and that is not a report that nobody changes.

          burl_note_insert_lines:
          Insert one or more lines after a line of a note, named by the stable_id
          burl_note_read gave it, or at the top when after is omitted. You send
          only the new lines, never the rest of the note.  base and force mean
          what they mean on burl_note_set_line: pass exactly one, and use base
          (the hash of the read you took after from); force discards no edit.
          Text somebody else wrote between your read and this
          insert survives it.  after must still be a line of the note when you
          write. A line deleted or rewritten since your read is rejected, naming
          it, and nothing is inserted: read again and pick the line from that
          read. Each entry of lines is one line, with no newlines.  In a markdown
          note, under names a heading instead of a line: the lines go at the end
          of its section, after its last line that is not blank: the blank before
          the next heading is layout, not content, and stays where it is. A long
          plan gains a section's new lines in one call without reading it. It is
          named as burl_note_read's section is, and a missing or ambiguous heading
          is rejected, listing the candidates with their ids, with nothing
          written. Pass after or under, not both.  The answer is
          burl_note_set_line's: the note's hash and the merge verdict, not its
          text. merge.diverged true means read again before writing to the note a
          second time.

          burl_note_grep:
          Find the lines of one note that contain pattern, each shown with context
          lines above and below (2 by default), so you can confirm the spot and
          then write after the right line -- burl_note_insert_lines' after takes a
          stable_id from here. Works on every note format, todo.txt included.
          pattern is PLAIN TEXT, matched anywhere in a line, unless you pass
          regex: true; then it is a regular expression (PCRE2), and one that does
          not compile is rejected with the reason and nothing searched. case is
          burl_search's: "insensitive" by default for text, "sensitive" by default
          for a regex. A grep that costs more than 2 seconds of matching -- a
          regex that backtracks, on long lines -- is rejected as too expensive
          rather than left to run.  The answer is hunks: matches whose context
          touches share one, as grep's do, and every line in a hunk is {line,
          stable_id, text}, line being its 0-based number in the note. No match is
          an empty hunks list, not an error. hash names the version these ids are
          from: pass it as base when you write. match_count counts every match
          from the cursor on. A large result comes back a page at a time, and a
          hunk may carry on at the top of the next page: next is ALWAYS PRESENT,
          null when you have every match, and otherwise a line id to pass back as
          after for the next page.

          burl_write_conflict_list:
          The queue of lines two writers changed at once on THIS database — the
          conflicts a burl_note_set_body reports as awaiting_resolution, not the
          ones a drain leaves (those are burl_conflict_list, a different queue).
          Each row is one incoming version of one line, with base (the common
          ancestor, null when the line is new on both sides), mine (what the note
          holds RIGHT NOW, read live) and theirs (the version that was never
          applied — this queue is its only copy in the file). number and of_line
          place the row in its line's list, oldest first, so a line with three
          incoming versions is one decision and three rows; lines counts decisions
          and count counts rows. origin says how a version arrived: submitted (a
          writer sent this line while the owner had their own on screen) or stored
          (work already saved here when the owner's editor flushed over it). READ-
          ONLY, and this is the tool that tells you a note already owes somebody a
          decision: there is no tool here that answers one, because every answer
          discards a version somebody wrote. A person answers these in burl, at
          the mark in the body editor's gutter. Rewriting a note listed here is
          how that decision gets taken away from them — report it instead.

          burl_question_answers:
          Every question in a markdown note, in order, with its kind, its options
          and where it stands. state is unanswered, answered, invalid or stale;
          stale means closed without an answer (burl_question_stale), and
          stale_marked says the heading carries the word whatever the state, since
          an answer outranks it. invalid means the text is something no answer
          produces (two ticks under single, a ticked field left empty, a question
          with no boxes), and problem says which. answers is the ticked options'
          text as written, a filled field included ('Other: Juniper'). field is
          true for a short-answer field, open (its text still ends in ___) or
          filled (filled true: the only option of its question, or one starting
          'Other: '), and label is the text before the answer ('' or 'Other: ').
          stable_id names the question's heading line as burl_question_ask's ask
          does. A note in another format has no questions. Reading marks every
          answered question's current answer as seen by this session, which clears
          it from burl_note_read's memo.new_answers. marked_seen is false when the
          marks could not be written (a file another writer holds, or one a newer
          burl wrote); the answer itself is unaffected.
          TEXT
      }
    end
  end
end

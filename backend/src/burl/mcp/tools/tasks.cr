# The task tools: every non-blank line of a `todotxt` note and
# every checkbox item of a `markdown` one.
#
# Indentation is nesting in both grammars and is the only record
# of it, so nothing here normalises leading whitespace. Line order
# carries meaning too -- a priority-sorted list is the common case --
# which is why creating and moving take an explicit position rather
# than appending.
#
# ## Where this came from
#
# Carved out of `mcp/tools.cr` by #518, so `git log` on this file
# starts shallow and says nothing about the code in it. These were
# lines 1881-3491 of that file, in the commit the split was
# made from:
#
#     split=$(git log --diff-filter=A --format=%H \
#              -- backend/src/burl/mcp/tools/tasks.cr | tail -1)
#     git log -L 1881,3491:backend/src/burl/mcp/tools.cr "$split^"
#
# **The commit is derived rather than written down.** A sha in a
# comment is a fact about the world, and a rebase expires it
# silently with nothing red: this branch cited one, was rebased
# once before it landed, and the sha it quoted stopped being on
# any branch. Deriving it from the file's own creation commit
# cannot go stale that way.
#
# Per line, `git blame -C -C` on this file reaches those commits
# directly. Plain `blame` credits the split, and `git log --follow`
# is the wrong instrument here -- a split is not a rename, and it
# was already losing 7 of tools.cr's 60 commits before one was made.

module Burl
  module MCP
    class Tools
      #
      # Six tools over one idea (ticket #181, #295 for the fifth and
      # #363 for the sixth):
      # an assistant holding this
      # database can be *asked* what it is meant to be doing, instead of
      # fetching todotxt notes and parsing them itself, badly, every
      # time. `Burl::Tasks` (#179) is the reader and `Todotxt` (#175) is
      # the writer; neither is reimplemented here, and the whole of this
      # section is argument shapes and JSON around them. Since #273 the
      # reader scans markdown notes too — a GFM `- [ ]` item is a task
      # with the same address — and each listed task says which grammar
      # it came from in `source`, because the two answer different
      # subsets of the fields (`#write_task` says which).
      #
      # ## A task is `{note_id, line}`, and `line` is a line of the body
      #
      # Every listed task carries that pair because a task nothing can
      # address is a task nothing can act on — `burl_task_complete`,
      # `burl_task_edit`, `burl_task_delete` and `burl_task_move` take
      # exactly what `burl_task_list` reports, and that is the entire
      # contract.
      #
      # Three of them *invalidate* an address rather than only using
      # one, where completing and editing leave the numbering alone.
      # `burl_task_delete` removes a line and renumbers every line below
      # it; `burl_task_create` renumbers from the insert down when it is
      # given `parent_line` or `before_line` (and from nowhere when it
      # appends); `burl_task_move` renumbers everything between the two
      # ends of the move. Each description says so, because a caller
      # that holds a listing and acts on it twice would otherwise act on
      # the wrong second line — quietly, since the stale index almost
      # always still names *a* task.
      #
      # `line` is an index into `Blocks.split(body)`: every line of the
      # note, blank ones counted. It is emphatically *not* a position in
      # the list of tasks, because `Todotxt.parse` drops blank lines and
      # the two numbers drift apart the moment a body has one. Nothing
      # here computes that index — `Tasks` does, which is the reason it
      # exists, and the reason neither of these methods calls
      # `Todotxt.parse` at all.
      #
      # ## `note_id` is a local rowid
      #
      # The same `id` every other tool in this table addresses notes by
      # (`write_note` emits `stable_id` beside it for the one caller that
      # needs identity that travels). That is right here and would be
      # wrong in anything synced: a task address is only meaningful
      # against the database it was read from, and it is never written
      # into a note, an object or a payload that leaves this process.
      #
      # ## The `kv` argument, and why complete and edit disagree
      #
      # Every writing tool here takes an optional `kv` — a string of
      # whitespace-delimited todo.txt `key:value` pairs like
      # `"estimate:3h"`, checked by `#parse_kv` against the todotxt
      # shard's own lexer before anything is touched. Each pair is then
      # written with `TodoLine#with_pair`, the shard's one setter for a
      # pair: in place where the line carries the key, appended where it
      # does not, and the key single on the line afterwards. What a tool
      # does *before* that call, about a key the line already carries,
      # differs by tool, deliberately: **`burl_task_complete` refuses** —
      # completing is an event, and a completion that silently overwrote
      # a value the file already held would be a loss dressed as an
      # update, so the caller is told and can choose; **`burl_task_create`
      # refuses too**, because the only way its new line can already
      # carry the key is the caller's own `text` in the same call, and
      # one call naming a key twice is `#parse_kv`'s `id:1 id:2` split
      # across two arguments; **`burl_task_edit` sets it** — setting a
      # value is the whole point of an edit, and refusing it would make
      # every correction a two-call dance through `burl_note_set_body`.
      # Each method's comment carries its half of the argument.

      # Tasks, addressed, filtered, and split in two.
      #
      # The filters go through to `Tasks`, which is where their semantics
      # are documented and argued for: `project` and `context` are the
      # tag *without* its sigil, and matching is exact including case.
      # `due_before` is the one argument that is reshaped on the way in —
      # a `YYYY-MM-DD` string over the wire, because JSON has no date and
      # the model is going to write one anyway, turned into a `Time` by
      # `Todotxt.parse_date` so that this file does not become a second
      # place with an opinion about whether a date token is a date.
      #
      # `limit` bounds one *page of one list* and nothing else: the
      # filters run first, each list's `count` is what they matched for
      # it, and a short page still reports honestly how many tasks the
      # caller's question has. `DEFAULT_TASK_LIMIT` argues the number
      # and `#task_offset` argues the other half of the pair.
      #
      # ## Two lists, and `done` is no longer one of the filters (#539)
      #
      # The answer is `open` and `done`, each with its own `count`,
      # `offset`, `truncated` and `tasks`, and the `done` list carries
      # rows only when `include_done` asks for them. That is a reshape of
      # the *answer* rather than a filter on it, and the difference is
      # the point: a listing that simply dropped completed tasks would
      # leave a caller unable to tell "none are done" from "I asked for
      # the open ones", where `done.count` answers that on every call
      # including the default one.
      #
      # `#refuse_done_filter` says why the old boolean is refused rather
      # than ignored.
      private def task_list(args : JSON::Any) : String
        refuse_done_filter(args)

        project = arg_s?(args, "project")
        context = arg_s?(args, "context")
        due_before = arg_date?(args, "due_before")
        limit = change_limit(args, DEFAULT_TASK_LIMIT)
        offset = task_offset(args)
        include_done = arg_b?(args, "include_done") || false

        tasks =
          if note_id = arg_i64?(args, "note_id")
            # `Tasks#of` would answer this in one round trip, and it is
            # deliberately not used: it returns an empty array both for a
            # note that has no tasks and for a note that no grammar even
            # reads. That is the right answer for a renderer and the
            # wrong one for a model, which would read "no tasks" and
            # believe it. `#task_note` collapses neither case — it
            # raises with the format the note actually has — and the
            # `of_body` below is the same parse `#of` would have done.
            note = task_note(note_id)
            Tasks.of_body(note.id, note.title, note.body, note.format,
              project: project, context: context, done: nil, due_before: due_before)
          else
            @tasks.all(project: project, context: context, done: nil, due_before: due_before,
              archived: arg_b?(args, "archived") || false, deleted: false)
          end

        JSON.build do |json|
          json.object do
            write_task_lists(json, tasks, offset, limit, include_done)
            json.field "fingerprint", task_fingerprint(tasks)
          end
        end
      end

      # One task ticked — or un-ticked — and nothing else about the note
      # touched.
      #
      # ## It is a `burl_note_set_body` with a smaller argument
      #
      # Literally: `Notes#set_body`, the same call `#note_set_body`
      # makes, so a task an assistant completed and a task somebody
      # ticked in the app are indistinguishable afterwards — same link
      # resync, same block rows, same content hash, same lean tail. A
      # second write path that only understood tasks would be a second
      # set of those obligations to keep in step, and the first one to
      # fall out of step would fail silently.
      #
      # The body it writes is the body it read with **one element of
      # `Blocks.split` replaced**. Not a body rebuilt out of parsed
      # tasks: that drops every blank line in the note, which is a
      # reformat of somebody's file as the side effect of ticking a box.
      #
      # ## Why the note is read once
      #
      # `#todotxt_note` fetches the note and everything below works from
      # that one string: the line index is computed from it and the write
      # is that same string with one line changed. Asking for the body a
      # second time — which is what going through `Tasks#of` for the
      # index would do — would be indexing into one read and writing over
      # another, and burl is explicitly meant to be running on this file
      # at the same time.
      #
      # ## Completing twice is not completing twice
      #
      # A task already in the state being asked for is left exactly as it
      # is and reported with `changed: false`, rather than restamped with
      # today's date. The date on a completed task says when it was
      # completed, and a retry — which a model does — must not rewrite
      # history to say it happened now. The same rule keeps a markdown
      # `[X]` a `[X]`: completing an already-checked box writes nothing,
      # so the author's capital survives (a box this tool actually flips
      # is written lowercase, `MarkdownTasks.set_checked`'s one
      # spelling).
      #
      # ## `done: false` clears the date with the marker
      #
      # Not a courtesy. `TodoLine#to_line` will not write a
      # `completion_date` onto a line whose `done` is false, because the
      # format's first date on an open line *is* the creation date: the
      # value would read back as one, silently, and the task would claim
      # to have been created on the day it was un-completed.
      #
      # ## A markdown task is the same edit with a smaller alphabet
      #
      # For an **unadopted** item: one character of one line — the
      # checkbox cell — and nothing else, through the identical
      # `set_body` write (#273). There is no date to stamp or clear
      # because there is nowhere on that line to put one, which is also
      # why both directions are just the cell: `[ ]` to `[x]`
      # completing, back again reopening.
      #
      # An **adopted** item's line carries a whole todo.txt line behind
      # its sentinel (#292), so it is the todotxt edit *and* the cell:
      # the marker, the completion date, and the box that mirrors them,
      # written together by `MarkdownFlush.set_done`. Ticking the cell
      # alone there would leave the line saying it is open — `#done`
      # reads the text on an adopted line — and burl's own next flush
      # would put the box back.
      #
      # ## `kv` appends, and refuses a key the line already carries
      #
      # The pairs go on the end of the sentence — where
      # `TodoLine#with_pair` puts a pair the line does not carry —
      # *after* the completion rewrite, so they ride on the finished
      # line. A key the line already carries is refused rather than
      # replaced: this tool records an event, and the line's existing
      # `due:` or `estimate:` is somebody's data, not a default to be
      # overwritten as a side effect of ticking a box. The refusal names
      # the pair and the tool that *can* replace it. A retried completion
      # therefore cannot double-append: the second call sees the key the
      # first call left and refuses.
      #
      # The pairs are appended whichever way `done` moves, and they count
      # as the change `changed` reports — `changed` means "the line was
      # rewritten" (state moved, pairs appended, or both), which is what
      # a caller comparing `before` with `task` is asking. Completing an
      # already-complete task *without* kv still changes nothing.
      #
      # A markdown task refuses `kv` outright: `key:value` is todo.txt
      # vocabulary, and #273 keeps it off markdown on purpose — `due:` in
      # a checkbox item is prose, so a pair appended there would be words
      # the listing could never read back as a pair.
      private def task_complete(args : JSON::Any) : String
        note_id = written_note("burl_task_complete", args)
        line = arg_i32?(args, "line")
        raise ToolFailure.new("Missing required argument: line") if line.nil?
        # Defaulted here rather than in the schema so that a client that
        # omits it and a client that spells it `null` mean the same
        # thing, which is what `#arg_b?` guarantees for every other
        # optional argument in this table.
        done = arg_b?(args, "done")
        done = true if done.nil?
        # Parsed before the database is touched, so a malformed string
        # fails without so much as a read — there is nothing a valid
        # note could do to make this call succeed.
        pairs = (kv = arg_s?(args, "kv")) ? parse_kv(kv) : nil

        note, base = task_note_with_hash(note_id)
        lines = Blocks.split(note.body)
        task = task_at(note, line, arg_s?(args, "raw"))

        before = lines[line]
        state_changed = task.done != done
        appended = !pairs.nil? && !pairs.empty?
        if todo = task.todo
          if pairs && appended
            existing = todo.pairs
            clash = pairs.find { |key, _| existing.has_key?(key) }
            if clash
              clash_key, _ = clash
              raise ToolFailure.new(
                "The line already carries #{clash_key}:#{existing[clash_key]} — burl_task_complete appends " \
                "key:value pairs and never replaces one. burl_task_edit sets an existing " \
                "pair's value; burl_note_set_body rewrites the line outright.")
            end
          end
          if state_changed
            # Today, in the local calendar day. todo.txt dates are days
            # rather than instants, and a task completed at eleven at
            # night is completed today — which UTC would call tomorrow
            # for a good part of the world. A line with no creation date
            # gets today as that too (ADR-0031's amendment: rule 3 does
            # not bind these tools).
            today = TaskDates.today
            todo = TaskDates.tick(todo, done, today, created: today)
          end
          if pairs && appended
            # One `#with_pair` per key, after the completion rewrite so
            # the pairs ride on the finished line. Every key was just
            # shown absent from it, so each call appends rather than
            # rewrites — which is what makes a loop of setters an append.
            pairs.each { |key, value| todo = todo.with_pair(key, value) }
          end
          if state_changed || appended
            lines[line] = todo.to_line
            # `nesting` carried over rather than defaulted: completing a
            # task moves no line and changes no indent, so its own place
            # in the tree is the one the scan above found. (Its
            # *parent's* `open_children` did move, and this reply is
            # about one task — `burl_task_list` is where the roll-up is
            # read.)
            task = Tasks::Task.new(note_id: task.note_id, note_title: task.note_title,
              line: task.line, todo: todo, nesting: task.nesting)
          end
        else
          if appended
            raise ToolFailure.new(
              "kv is todo.txt vocabulary, and note #{note_id} has format " \
              "#{note.format.inspect}: a #{Tasks::MARKDOWN_FORMAT} task carries no key:value " \
              "pairs, so there is nothing to append them to. Pass kv on a #{Tasks::FORMAT} " \
              "task, or rewrite the item's text with burl_note_set_body.")
          end
          if state_changed
            # The scan just called this line a tasklist item, so its
            # checkbox cell is findable; a line the locator cannot match
            # is refused rather than approximated, because the wrong
            # match would edit somebody's prose.
            #
            # **Both sides on an adopted line** (#292). The box mirrors
            # the todo.txt `x` behind the sentinel, and `Tasks::Task#done`
            # reads that `x` rather than the box, so flipping the cell
            # alone here would report a state the line does not carry —
            # and burl's own next flush would put the box straight back.
            # `MarkdownFlush.set_done` writes the marker, the completion
            # date and the cell together, which is what
            # `App#toggle_todo!` does for a todotxt line.
            #
            # An **unadopted** line is one burl has never written, so it
            # has no todo.txt half to move and one character of one line
            # is still the whole edit — #273's behaviour, kept exactly
            # where the ruling leaves it. Ticking it here does not adopt
            # it: adoption belongs to the gesture that can also write the
            # creation date the marker is made of, and this tool does not
            # stamp one (note 39 records that gap against burl_task_create's
            # rule, and it is not #292's to close).
            today = Time.local.to_s("%Y-%m-%d")
            rewritten = if task.adopted?
                          MarkdownFlush.set_done(before, done, today)
                        else
                          MarkdownTasks.set_checked(before, done)
                        end
            unless rewritten
              raise ToolFailure.new(
                "Line #{line} of note #{note_id} parses as a task but its checkbox cell " \
                "could not be located; nothing was written.")
            end
            lines[line] = rewritten
            # Re-read rather than reconstructed, since #292. The old
            # code built the `Item` by hand with `text: task.text`,
            # which was exact while the edit was one character of the
            # checkbox cell and stops being exact the moment the
            # todo.txt half moves too: an `x` and a completion date in
            # front of the sentence change the item's words as cmark
            # reads them. One more parse of a body already in memory,
            # against a stale `text` in every reply — and this is a tool
            # call, not a frame.
            rescanned = Tasks.of_body(note_id, task.note_title,
              Blocks.join(lines), note.format).find { |found| found.line == line }
            task = rescanned || Tasks::Task.new(
              note_id: task.note_id, note_title: task.note_title,
              line: task.line, todo: nil,
              markdown: MarkdownTasks::Item.new(
                line: task.line, checked: done, text: task.text, raw: rewritten))
          end
        end
        changed = state_changed || appended
        merge = changed ? merge_task_body(note_id, base, Blocks.join(lines)) : nil

        JSON.build do |json|
          json.object do
            json.field "changed", changed
            # The line as it was, so a caller that wants to put it back
            # has the bytes rather than a reconstruction of them.
            json.field "before", before
            json.field("task") { write_task(json, task) }
            write_merge_field(json, base, merge)
          end
        end
      end

      # A new task, appended as the last line of a todotxt note — or
      # placed under a parent, since #300.
      #
      # ## Why creation is a task tool at all
      #
      # A task is a line of a note, and `burl_note_append` can already put
      # a line on a note — so a creation tool has to justify itself. It
      # does, and for the reason #181 exists: an assistant left to format
      # todo.txt by hand will get it wrong in ways that parse silently.
      # `(A) Call Mom` with a lowercase priority, a `due:` pair jammed
      # before the text, a line that begins `x ` by accident — each one is
      # a valid todo.txt line, and each one means something the caller did
      # not say. Going through `Todotxt.parse_line` here means the line
      # written is the line the parser reads back, and `#to_line`'s
      # byte-identical round trip guarantees the note gains exactly the
      # line that was asked for and nothing else.
      #
      # ## The one field it supplies itself: the creation date
      #
      # ADR-0031, and it is the single exception to "invents nothing" —
      # which is why it took an ADR rather than a line of code. Every
      # other part of the line comes from the caller; this one comes
      # from burl, because the caller cannot know it any better and
      # **nothing downstream can recover it later**. A block's
      # `stable_id` is a `UUID.v7` and looks like it holds the answer,
      # but `Blocks#replace_all` re-mints it on every text change, so it
      # dates the last *edit* — and ticking a box is a text change, so
      # completing a task is the exact act that destroys the timestamp a
      # backfill would want. The date has to go in at creation or it
      # does not exist.
      #
      # `TaskDates.stamp` leaves a `text` that already carries a date
      # alone, so a caller writing a dated line still gets that line
      # verbatim, and it declines the stamp where the result would not
      # read back as a creation date (see there). It runs **after** the
      # `kv` clash check, so which calls are refused is still decided
      # against the caller's own text and nothing about this can change
      # that.
      #
      # ## Where the line goes
      #
      # With no `parent_line`: last, without reflowing anything. A note
      # ending in a newline has a final empty element in `Blocks.split`'s
      # result — the phantom after the terminator — and the new task
      # takes that slot, which adds a line while moving or deleting no
      # byte already there. A note that does not end in a newline gets
      # one, and every blank line in between is left exactly where it
      # was: `Task#line` addresses stay valid across the append, which is
      # the property any other choice would have to re-establish by hand.
      #
      # ## `parent_line` places a child, and it is the *only* way to
      #
      # #300's third gap, and the concrete case for the insert AGENT-295
      # surfaced without filing: **nothing in the task surface put a line
      # at an index**, so a child could only be created at the bottom of
      # the note, where its indentation makes it a child of whatever
      # happens to precede it. `burl_note_set_body` could do it and is
      # the wrong tool for the reason #297 spells out — it hands back a
      # whole body and writes over anything that landed in between.
      #
      # The argument is `parent_line` rather than a raw index because
      # #291 decided what nesting *means* first. A caller that names a
      # position has to compute two things burl already knows and can
      # get wrong in silence: where the parent's existing subtree ends,
      # and how deep "one level in" is in this file. Naming the parent
      # asks the question the caller actually has.
      #
      #   * **Where.** After the last line of the parent's subtree —
      #     every task below it that `Tasks::Task#depth` puts deeper —
      #     so a new child lands under its siblings rather than in
      #     front of them, and no existing subtree is split in half.
      #   * **How deep.** The parent's own indent plus one unit, where
      #     the unit is **read off the file**: the parent's first
      #     existing child's indent, verbatim, when it has one; else the
      #     shortest indent any task in the note uses; else four spaces
      #     (`TaskNesting::TAB_STOP`, which is also the editor's default
      #     Tab). A note indented with tabs therefore gains tabs, and a
      #     note indented with two spaces gains two — burl does not
      #     impose a house style on somebody's file, it copies the one
      #     already there.
      #
      # **Leading whitespace in `text` is refused when `parent_line` is
      # given**, and that refusal is the whole design in one line: the
      # indent and the parent are two spellings of one fact, and a call
      # carrying both is a call that can disagree with itself. Without
      # `parent_line`, `text`'s own leading whitespace is written
      # verbatim — that round trip is what #300 measured — and the new
      # last line is then a child of whatever sits above it, which is
      # exactly the accident `parent_line` exists to replace.
      #
      # ## `before_line` places a line *in front of* one (#363)
      #
      # `parent_line`'s sibling, and the second half of "nothing in this
      # surface put a line at an index". A note whose order carries
      # meaning — a priority-sorted backlog is the case #363 was filed
      # from — could be appended to and nested into and never *inserted*
      # into, so keeping it sorted meant `burl_note_set_body`: a whole
      # body, no format awareness, and #297's racing. One argument
      # closes that, and `burl_task_move` next door closes the other
      # half for lines that already exist.
      #
      # It is a reference to a line rather than a raw index for
      # `burl_note_move`'s reason, restated by #363: an absolute
      # position is stale the moment anything is inserted above it,
      # which is the same staleness a task address already has, and
      # naming the neighbour asks the question the caller actually has.
      #
      # The new line takes **the reference task's own indent**, so it
      # lands beside that task rather than under whatever precedes the
      # slot. That is not a convenience: an insert that kept a different
      # indent would put the line at the asked-for index at a different
      # depth, which is the silent reparenting `burl_task_list`'s
      # description exists to prevent. Leading whitespace in `text` is
      # refused beside it exactly as beside `parent_line`, and
      # `parent_line` and `before_line` in one call are refused for the
      # same reason again — under and in-front-of are two answers to one
      # question.
      #
      # **Line numbers below the insert shift**, which the append form
      # never did. `burl_task_delete` carries the same warning for the
      # same reason: an index from an earlier listing usually still
      # names *a* task, just the wrong one.
      #
      # `text` is the line's sentence, written as given — a leading
      # `(A)` is a priority and a leading `x ` is the completion marker,
      # both by the format's own rule and not by this tool's decision.
      # The one thing it refuses is text a line cannot hold: nothing
      # (an empty task is indistinguishable from the blank lines this
      # whole address scheme counts, so it reads as noise however you
      # look at it) or two lines (a task is one line, and a newline in
      # `text` would create two of them — or one task and one blank —
      # without the caller choosing either).
      #
      # `kv` pairs go on the end of the sentence, one `TodoLine#with_pair`
      # each, and since #363 they are the **only** way a pair reaches the
      # line: `#check_no_pairs_in_text` refuses a `key:value` token found
      # inside `text`, with the whole argument at that method. The
      # narrower rule this replaces — a key named by both `text` and
      # `kv` — is subsumed rather than dropped, since `text` can now
      # carry no key at all.
      #
      # ## A priority will not break a level that is in order (#390)
      #
      # The rule #363 gave `#task_edit`, held by the tool that could
      # otherwise produce the identical note in one call:
      # `#check_placed_priority_order` reads the body this call is about
      # to write and refuses a new lettered line that lands out of its
      # own level's order, where that level is already sorted. It
      # applies to **all three placements** — the append form, whose
      # end-of-note landing is what #390 was filed about; `before_line`,
      # which can name a slot just as wrong; and `parent_line`, which
      # the ticket wanted exempted and which measurably produces the
      # same wrong note one level down. The argument against that
      # exemption is at the check itself.
      #
      # The refusal names `before_line` rather than `burl_task_move`,
      # and that is the whole difference from the edit's: the line does
      # not exist yet, so the fix is placing it correctly in *this* call
      # rather than repairing it in a second one.
      #
      # The write is by id (plan 280 BODYIDSHIFT, ruled by burl-coordinator):
      # `Notes#merge_body` pairs ids by index, so a line inserted mid-body
      # used to hand every later line its predecessor's id -- a remark on
      # line N+1 moved to line N. `#created_lines` pairs each line with the
      # id it had, and the new line with none, as `#task_delete` does.
      private def task_create(args : JSON::Any) : String
        note_id = written_note("burl_task_create", args)
        text = arg_s(args, "text")
        if text.blank?
          raise ToolFailure.new(
            "text is empty — a task needs at least its words. todo.txt allows an empty line, " \
            "but an empty task is indistinguishable from the blank lines burl_task_list " \
            "counts, so burl_task_create does not make one")
        end
        if text.includes?('\n')
          raise ToolFailure.new(
            "text must be one line — a task is one line of the note, and a newline in it " \
            "would create two lines without the caller choosing what either says")
        end
        # Refused before the note is read, for `#check_due`'s reason:
        # nothing a valid note could do would make this call succeed
        # (#363).
        check_no_pairs_in_text(text)
        pairs = (kv = arg_s?(args, "kv")) ? parse_kv(kv) : nil
        parent_line = arg_i32?(args, "parent_line")
        before_line = arg_i32?(args, "before_line")
        if parent_line && before_line
          raise ToolFailure.new(
            "parent_line is #{parent_line} and before_line is #{before_line} — one places " \
            "the new task under a task and the other places it in front of one, and a call " \
            "carrying both says two things about where the line goes. Pass whichever you " \
            "mean")
        end
        if (placed = parent_line || before_line) && text != text.lstrip
          raise ToolFailure.new(
            "text begins with whitespace and #{parent_line ? "parent_line" : "before_line"} " \
            "is #{placed} — the indent and the placement are two spellings of one fact, and " \
            "burl reads the indentation as the nesting (see depth in burl_task_list). Name " \
            "the line and let burl indent to match it, or drop the argument and indent text " \
            "yourself")
        end
        # #413: `raw` is the line `parent_line` or `before_line` names, and
        # one call carries at most one of them, so one argument suffices.
        raw = arg_s?(args, "raw")
        if raw && placed.nil?
          raise ToolFailure.new(
            "raw was given without parent_line or before_line -- raw is the line one of those " \
            "names, as burl_task_list reports it, and an append to the end names no line")
        end

        note, base = todotxt_note_with_hash(note_id)

        todo = Todotxt.parse_line(text)
        pairs.each { |key, value| todo = todo.with_pair(key, value) } if pairs
        todo = TaskDates.stamp(todo, TaskDates.today)

        lines = Blocks.split(note.body)
        index =
          if parent = parent_line
            at, indent = child_placement(note, parent, raw)
            todo = todo.copy_with(layout: todo.layout.copy_with(indent: indent))
            lines.insert(at, todo.to_line)
            at
          elsif before = before_line
            # The reference task's own indent, verbatim: "in front of
            # that line" means beside it, at its level, and a new line
            # that kept a different indent would land at the asked-for
            # index under a different parent — the silent reparenting
            # `burl_task_list`'s own description shouts about. It is the
            # same rule `#child_placement` uses one level down, sourced
            # the same way (off the file, never chosen here).
            reference = task_at(note, before, raw, line_name: "before_line")
            todo = todo.copy_with(
              layout: todo.layout.copy_with(indent: reference.todo!.layout.indent))
            lines.insert(before, todo.to_line)
            before
          else
            line = todo.to_line
            if lines.size == 1 && lines[0].empty?
              lines = [line]
            elsif lines.last.empty?
              lines[lines.size - 1] = line
            else
              lines << line
            end
            lines.size - 1
          end

        body = Blocks.join(lines)

        # Re-read rather than reconstructed, for the reason
        # `#task_complete`'s markdown half gives and one more of its own:
        # the reply carries #291's `depth`, `parent_line` and roll-up,
        # and those are facts about the *note*, not about the line — a
        # hand-built `Task` would report a root with no children however
        # deep the new line actually sits. One parse of a body already in
        # memory, against a wrong answer in every reply.
        #
        # Since #390 that parse is also what the order check reads, and
        # it moved above the write for that: the refusal has to be the
        # thing that stops the write, not a report about one that already
        # happened (#205's shape, and #363 already ruled on it).
        written = Tasks.of_body(note.id, note.title, body, note.format)
        check_placed_priority_order(note, written, index)

        merge = merge_task_lines(note_id, *created_lines(note_id, base, note.body, lines, index))
        created = written.find { |found| found.line == index }
        # An object rather than the bare task since #356: this write
        # merges, so the reply owes the caller the `merge` object every
        # other merging tool answers with. The task itself keeps the key
        # it always had.
        JSON.build do |json|
          json.object do
            json.field("task") do
              write_task(json, created || Tasks::Task.new(
                note_id: note.id, note_title: note.title, line: index, todo: todo))
            end
            write_merge_field(json, base, merge)
          end
        end
      end

      # Where a new child of the task on `parent` goes, and what it is
      # indented with: `{line index to insert at, indent string}` (#300).
      #
      # ## The index
      #
      # One past the last line of the parent's subtree — that task's own
      # line when nothing is nested under it, otherwise the furthest-
      # along line still inside it — so a new child lands after its
      # siblings rather than in front of them, and no existing subtree
      # is split.
      #
      # Read off `Task#depth` rather than by measuring indents again,
      # which is the point of #291 having landed first: one rule, one
      # implementation, and a listing's `depth` and this insert cannot
      # come to different conclusions about the same file. The subtree
      # is contiguous by construction — a task is a child of the nearest
      # shallower task above it — so the first task back at or above the
      # parent's own depth is where it stops.
      #
      # ## The indent
      #
      # Read off the note rather than chosen here, in three answers
      # ordered "what has this file already decided" before "what would
      # burl do":
      #
      #   1. The parent's **first existing child's** indent, verbatim.
      #      A file that indents with a tab keeps its tab and one that
      #      indents by two spaces keeps two — burl copies the style
      #      that is there instead of imposing one.
      #   2. Failing that, the parent's own indent plus the **shortest
      #      indent any task in the note uses**, which is what a
      #      first-level indent is by definition.
      #   3. Failing that, four spaces: `TaskNesting::TAB_STOP`, where a
      #      tab lands and what the editor's own Tab inserts
      #      (`Settings::DEFAULT_TAB_SIZE`). Only reachable in a note
      #      with no indentation anywhere, where there is nothing to
      #      copy.
      private def child_placement(note : Note, parent : Int32, raw : String? = nil) : {Int32, String}
        tasks = Tasks.of_body(note.id, note.title, note.body, note.format)
        # Not `tasks.find`: `#task_at` is the one place that refuses a
        # line carrying no task, with the message that says why.
        parent_task = task_at(note, parent, raw, line_name: "parent_line")

        last = parent_task.line
        tasks.each do |found|
          next if found.line <= parent_task.line
          break if found.depth <= parent_task.depth
          last = found.line
        end

        indent =
          if child = tasks.find { |found| found.parent_line == parent_task.line }
            child.todo!.layout.indent
          else
            unit = tasks.map(&.todo!.layout.indent).reject(&.empty?).min_by?(&.size)
            parent_task.todo!.layout.indent + (unit || " " * TaskNesting::TAB_STOP)
          end

        {last + 1, indent}
      end

      # One task, edited field by field, without the caller having to
      # hold the whole body the way `burl_note_set_body` demands.
      #
      # ## Every argument is a replacement, not a patch of the sentence
      #
      # Absent means untouched; present means replaced — including
      # `text`, which is the line's *whole sentence* and not just its
      # words. That is the representation's own honesty: in todo.txt the
      # tags and pairs are tokens inside the sentence (`Todotxt::TodoLine`
      # keeps them there rather than lifting them out), so "the text
      # without the tags" is not a thing the line has. A caller renaming a
      # task restates the tokens it wants to keep — `burl_task_list`'s
      # `raw` shows the sentence as it is — or passes `due`/`kv` in the
      # same call, which land after the text swap and so survive it.
      #
      # **The line's indentation is not part of `text`, and this edit
      # never moves it.** `Layout#indent` is captured separately and
      # written back by `#to_line`, so a task keeps the place in the
      # tree #291 reads out of that indent whatever its sentence becomes
      # — which is why `nesting` is carried into the reply below rather
      # than defaulted. Leading whitespace in `text` is refused for the
      # same reason it is refused beside `parent_line` next door: it is
      # a second spelling of the indent, and `to_line` would put it
      # *after* the creation date ADR-0031 stamps on every line burl
      # writes, i.e. in the middle of the sentence, where nothing reads
      # it as an indent and nothing says so. Nothing in this surface
      # re-indents an existing task; that is a move, not an edit, and it
      # is deliberately not smuggled in here.
      #
      # `priority` and `due` draw the one distinction `#arg_s?` folds
      # away, and for the same reason `burl_note_set_format` does
      # (`#arg_given?` below): absent leaves the field alone, while an
      # explicit `null` clears it — a priority of `"B"` versus `null` are
      # different requests, and without the distinction there would be no
      # way to clear either. `due` is written verbatim, `due:tomorrow`
      # included, because `Todotxt`'s reader already accepts what this
      # setter would refuse.
      #
      # ## `kv` sets
      #
      # Unlike `burl_task_complete`'s append-and-refuse (the argument
      # lives on the section header), an edit that names a key the line
      # carries is a *request to set it* — refusing would make every
      # correction a rewrite of the whole note. One `TodoLine#with_pair`
      # per named key: rewritten in place where the line carries it, and
      # single on the line afterwards even if the file had it twice;
      # appended where it does not; pairs the call does not name are
      # untouched. Naming `due` as a kv pair while the `due` argument is
      # also present is refused — one edit, one value for the key,
      # however it arrives. `due` itself is a pair value and is held to
      # the same shape (`#check_due`): `#with_due` would refuse
      # `"next week"` anyway, but with the shard's message rather than
      # one naming the argument, and after the note had been read.
      #
      # Since #363 a `key:value` token inside `text` is refused outright
      # and `kv` is the only way a pair reaches the line —
      # `#check_no_pairs_in_text` carries that argument. It is what
      # makes "restate the tokens you want to keep" true of `+project`
      # and `@context` and false of pairs, which is the asymmetry that
      # keeps a pair trailing the sentence where every reader looks for
      # one.
      #
      # ## `priority` will not break a block that is in order (#363)
      #
      # The gap the ticket was filed from: a promotion is a two-step
      # operation on a sorted note — set the letter, then move the line
      # — and nothing made the second step's absence visible. Setting
      # `(A)` on a line in the `C` block left the note claiming an order
      # it no longer had, silently, and the only tool that could have
      # repaired it was the format-blind one.
      #
      # `#check_priority_order` refuses that at the point of the write,
      # which is this project's shape rather than a lint that reports
      # (#205). What it will *not* do is impose an order: it fires only
      # where the line's own level is already sorted, so a note that
      # keeps its tasks in some other order is never argued with. That
      # is also what makes the escape route the message names honest —
      # move the line first with `burl_task_move`, which leaves the
      # level unsorted, and the priority then sets without complaint.
      #
      # ## `done` and `reopen` are affirmative-only
      #
      # `done: true` completes exactly as `burl_task_complete` does
      # (today's date, the marker, the priority moved behind it);
      # `reopen: true` clears both, as `#reopened` does. Only the `true`
      # forms mean anything: `done: false` would be a second spelling of
      # `reopen` a sentence away from it, and two spellings of one thing
      # that can also appear *together* is exactly the ambiguity this
      # tool refuses. Both true at once is refused outright — one edit
      # cannot complete and reopen the same task, and silently picking
      # one would make the call's meaning depend on argument order.
      #
      # A state flag that changes nothing (reopening an open task,
      # completing a completed one) is a no-op on the state; the other
      # fields still land. `changed` reports whether the line was
      # rewritten at all, and a call whose every field reproduces the
      # line byte-identically writes nothing — there is no reason to
      # re-mint block identities for a line that did not change.
      private def task_edit(args : JSON::Any) : String
        note_id = written_note("burl_task_edit", args)
        line = arg_i32?(args, "line")
        raise ToolFailure.new("Missing required argument: line") if line.nil?

        done = arg_b?(args, "done")
        reopen = arg_b?(args, "reopen")
        if done == false
          raise ToolFailure.new(
            "done:false is ambiguous here — pass done:true to complete the task, " \
            "reopen:true to reopen it, or omit done to leave its state alone")
        end
        if reopen == false
          raise ToolFailure.new(
            "reopen:false says nothing — omit it, or pass reopen:true to reopen the task")
        end
        if done && reopen
          raise ToolFailure.new(
            "done and reopen are both true: one edit cannot complete and reopen the " \
            "same task — call burl_task_edit twice, once for each")
        end

        pairs = (kv = arg_s?(args, "kv")) ? parse_kv(kv) : nil
        if pairs && pairs.has_key?("due") && arg_given?(args, "due")
          raise ToolFailure.new(
            "due is given twice — as the due argument and as the kv pair " \
            "due:#{pairs["due"]}; one edit carries one value for the key")
        end

        if arg_given?(args, "text")
          text = arg_s(args, "text")
          if text.blank?
            raise ToolFailure.new(
              # #295: this used to end "reopen it or delete the task
              # instead" while nothing here could delete a task, so a
              # caller that followed the advice went looking for a tool
              # that did not exist. The advice is true now rather than
              # dropped, and the tool it names is the one this message
              # was always written against.
              "text is empty — a task needs at least its words; to clear a line's " \
              "sentence, reopen it, or remove the line with burl_task_delete")
          end
          if text.includes?('\n')
            raise ToolFailure.new(
              "text must be one line — a task is one line of the note, and a newline " \
              "in it would create two lines without the caller choosing what either says")
          end
          if text != text.lstrip
            raise ToolFailure.new(
              "text begins with whitespace, and a task's indentation is not part of its " \
              "sentence — burl reads the indent as nesting (see depth in burl_task_list) " \
              "and keeps this line's own indent across the edit, so leading whitespace " \
              "here would land after the creation date, inside the sentence. Drop it")
          end
          check_no_pairs_in_text(text)
        end
        if arg_given?(args, "priority") && (priority = arg_s?(args, "priority"))
          unless priority.size == 1 && priority[0].ascii_letter?
            raise ToolFailure.new(
              "priority must be a single letter A-Z, or null to clear, got #{priority.inspect}")
          end
        end
        if arg_given?(args, "due") && (due = arg_s?(args, "due"))
          check_due(due)
        end

        note, base = todotxt_note_with_hash(note_id)
        lines = Blocks.split(note.body)
        task = task_at(note, line, arg_s?(args, "raw"))
        before = lines[line]

        if arg_given?(args, "priority")
          check_priority_order(note, task, arg_s?(args, "priority").try(&.[0].upcase))
        end

        todo = task.todo!
        todo = todo.with_text(arg_s(args, "text")) if arg_given?(args, "text")
        if arg_given?(args, "priority")
          todo = todo.with_priority(arg_s?(args, "priority").try(&.[0]))
        end
        pairs.each { |key, value| todo = todo.with_pair(key, value) } if pairs
        todo = todo.with_due(arg_s?(args, "due")) if arg_given?(args, "due")
        if done || reopen
          # The same tick `#task_complete` makes, with the same dates.
          today = TaskDates.today
          todo = TaskDates.tick(todo, !!done, today, created: today)
        end
        check_text_kept_fields(todo) if arg_given?(args, "text")

        changed = todo.to_line != before
        merge = nil.as(Blocks::BufferMerge?)
        if changed
          lines[line] = todo.to_line
          merge = merge_task_body(note_id, base, Blocks.join(lines))
        end

        JSON.build do |json|
          json.object do
            json.field "changed", changed
            json.field "before", before
            json.field "dropped", removed_by(task.todo!, todo)
            json.field("task") do
              write_task(json, Tasks::Task.new(
                note_id: task.note_id, note_title: task.note_title,
                line: task.line, todo: todo, nesting: task.nesting))
            end
            write_merge_field(json, base, merge)
          end
        end
      end

      # What *before* carried and *after* does not: each key:value pair
      # whose key is gone, and the priority as "(A)". A changed value is
      # not a removal.
      private def removed_by(before : Todotxt::TodoLine, after : Todotxt::TodoLine) : Array(String)
        kept = Todotxt.pairs(after.text, after.reading)
        gone = [] of String
        if (priority = before.priority) && !after.priority
          gone << "(#{priority})"
        end
        Todotxt.pairs(before.text, before.reading).each do |key, value|
          # `pri:` is the priority's own spelling on a completed line.
          gone << "#{key}:#{value}" unless key == "pri" || kept.has_key?(key)
        end
        gone
      end

      # **`text` may not set what `priority`, `done` and `reopen` model**
      # (#396, shape A, burl-coordinator 2026-09-26). `text` goes in the
      # sentence slot, and on a line with no priority and no dates a
      # sentence starting "(A) " or "x " *is* a priority or a done mark
      # by the format's own rule -- so the line written was an `(A)` or a
      # completed task while the reply, built from the record, said
      # `priority: null` or `done: false`, and the priority-order check,
      # gated on the `priority` argument, never ran. So the line about to
      # be written is read back, and the edit is refused when the reading
      # disagrees with the record on either field: the one shape that
      # makes the reply the next `burl_task_list` row, and keeps the
      # order check on the one path that sets a priority.
      private def check_text_kept_fields(todo : Todotxt::TodoLine) : Nil
        reread = Todotxt.parse_line(todo.to_line)
        if reread.priority != todo.priority
          raise ToolFailure.new(
            "text begins with \"(#{reread.priority})\", which todo.txt reads as this line's " \
            "priority, not as words -- nothing was written. Set it with the priority argument " \
            "(\"#{reread.priority}\"), which also checks it against an order the note already " \
            "has, and pass text without it")
        end
        return if reread.done == todo.done
        raise ToolFailure.new(
          "text begins with \"x \", which todo.txt reads as this line's done mark, not as " \
          "words -- nothing was written. Complete the task with done: true (or " \
          "burl_task_complete), and pass text without it")
      end

      # One task line taken out of the note, and every other line left
      # exactly where it was (ticket #295).
      #
      # ## Why a verb, when `burl_note_set_body` already removes lines
      #
      # Because that is a read-modify-write over the whole body, and
      # ADR-0015's whole premise is that this database has a second
      # writer: the owner typing in burl, and any other assistant on the
      # same file. Handing back "the body minus one line" writes over
      # everything that arrived between the read and the write, and the
      # caller cannot see what it destroyed. That is not a theoretical
      # hazard here — #295 was filed after a four-agent wave left a
      # todotxt note wrong and *both* actors who reached for
      # `burl_note_set_body` declined to use it, correctly, leaving the
      # note wrong instead. `#note_append`'s description already says
      # "safer than burl_note_set_body when somebody may be editing the
      # same note"; this is the same sentence for removal.
      #
      # ## `Notes#merge_body_lines`, not `#merge_body` — the identity choice
      #
      # Every other task tool ends in `Notes#merge_body`, and this one
      # deliberately does not.
      #
      # **Corrected 2026-09-07 (#443), and the correction makes the
      # argument stronger rather than weaker.** This paragraph used to
      # say `#merge_body` "goes through `Blocks#replace_all`, which
      # walks the two arrays by index and re-mints `stable_id` wherever
      # the text at a slot changed." It does not, and never did:
      # `#merge_body` (notes.cr) builds its `lines` array itself, one
      # `{base[i]?.try(&.stable_id), text}` per caller line — mapping by
      # index into `base`, not a call to `#replace_all` at all.
      # `#replace_all` re-minting is `Notes#set_body`'s rule, for the
      # no-base whole-body write; `#merge_body` never reaches it.
      #
      # The difference is not cosmetic. A re-mint is loud and honest: a
      # changed line becomes a *new* block in the same slot, so a peer
      # sees exactly one line change. Index mapping is silent and wrong:
      # deleting line 3 of a ten-line note shifts every line below it up
      # one slot, and each of those six survivors is declared to *be*
      # the base block that used to sit in its new slot — the id
      # travels, attached to its neighbour's text. `stable_id` is what a
      # block *is* to a peer and to the merkle tree (ADR-0016), so a
      # drain reads those six lines as six edits of blocks that, to this
      # note, never changed at all, and a peer's own edit to one of them
      # meets a `Diff3` over two texts that were never versions of one
      # line. That is #443's defect in general; this comment is the one
      # place it was described as something milder than it is.
      #
      # `Blocks#reconcile` is addressed by identity instead of by index:
      # given one `{stable_id, text}` per surviving line it keeps those
      # rows, deletes the block nothing named, and touches the hash once.
      # `Notes#merge_body_lines` is `#merge_buffer` over exactly that
      # array and ends in the same `#reconcile`, and going through a
      # `Notes` wrapper rather than `blocks.` directly is the rule
      # `#set_body_lines`' own header states — a body write owes three
      # things (the rows, the links derived from them, the hash over
      # them) and the way that goes wrong is a caller remembering two.
      #
      # This also makes the delete *indistinguishable from the app's*,
      # which is the property `#task_complete` claims for ticking a box.
      # burl's body editor removes a line through `body_blocks.cr` into
      # `merge_body_lines` → `#reconcile`; a person deleting this same
      # line in burl leaves the surviving blocks alone. Reaching for
      # `#merge_body` here would have made an assistant's delete wrong
      # on the wire in a way a human's never is — mislabelling the
      # blocks below it rather than merely removing one — for no reason
      # a user could see.
      #
      # ## The base, and why it is a different one from #356's (#373)
      #
      # This method used to call `Notes#set_body_lines`, which is
      # `#reconcile` with **no base** — and `#reconcile`'s own contract
      # cannot say the one sentence a removal needs: "a block in the
      # table that the buffer does not name is deleted" is true of the
      # line the caller asked to remove and false of a line a peer
      # appended after this tool's read, and without a base the two are
      # the same observation. So a concurrent write inside the
      # read-modify-write window was removed along with the caller's
      # line, silently, on both sides. That is #356's bug in the one
      # tool #356 did not reach, filed as #373 because #356's answer
      # does not fit here: `#merge_body` is `#replace_all`'s identity
      # rule, which is the thing the section above spends a page
      # refusing.
      #
      # `#merge_body_lines` is the fix that keeps both properties. It
      # takes the same `{stable_id?, text}` array, so the surviving rows
      # keep their identities, *and* it takes the base blocks — so a
      # block that base did not hold is a foreign insert and is kept,
      # while a block base held and this array does not name is the
      # deletion that was asked for. `Side::Theirs`, for #338's reason
      # and `#merge_task_body`'s: this side arrived over the wire, so a
      # line both writers moved stays as the person at the screen has
      # it and this side's version is queued for them.
      #
      # The pairing is by index but *guarded by text*: a row is only
      # allowed to carry its identity onto a line it already spells.
      # `notes.body` is materialised from these rows so the two agree by
      # construction, and where they somehow do not, `nil` mints a fresh
      # id rather than moving somebody's block identity onto a line it
      # never held. Since #373 the rows are the **base** blocks
      # `#task_base_blocks` reconstructs from the read's own hash rather
      # than a second live read of `blocks.of`, which is what makes the
      # ids the buffer names base ids — the thing `#merge_buffer` asks
      # of every caller — and removes a second read that could itself
      # race. With no base recoverable it falls back to the live rows
      # and the unmerged `#set_body_lines`, which is what "no base" has
      # always meant here (`#merge_task_body`'s last section).
      #
      # ## The payload is the undo, and says how far it goes
      #
      # `burl_note_delete` returns its rows because the payload is the
      # only undo on this side, and a destructive task tool that
      # returned nothing would be the one task operation with no way
      # back. So `removed` is the whole task and `before` is the line's
      # exact bytes — `#task_complete`'s field, for its reason: a caller
      # putting the line back wants the bytes rather than a
      # reconstruction of them.
      #
      # What it honestly cannot give back is the *position*.
      # `burl_task_create` appends, so replaying `before` through it
      # puts the line at the end, and the block comes back under a new
      # `stable_id` either way. Restoring a line where it was is
      # `burl_note_set_body`'s job, with all the racing that implies.
      # Saying so in the description is worth more than implying an undo
      # that only half exists — the same call `#attachment_delete` makes
      # about bytes it will not pretend to hand back.
      #
      # ## todo.txt only, and this one is not the usual reason
      #
      # `#task_create` and `#task_edit` refuse markdown because a
      # checkbox item has no slot for a priority or a `due:` pair. This
      # refuses it for something worse: **a markdown task is not one
      # line.** `MarkdownTasks::Item` says so in its own comment — an
      # item can wrap onto continuation lines, and can carry nested
      # items under it — and `burl_task_list` addresses only the line
      # holding the checkbox. Removing that line would leave the rest of
      # the item behind as orphaned prose and re-parent whatever was
      # nested under it, silently. Deciding where an item ends is
      # cmark's job and `MarkdownTasks` refuses to reimplement it (its
      # one regex "locates the cell to rewrite, it never decides what is
      # a task"), so this tool refuses the format rather than guessing
      # at a block boundary while deleting.
      private def task_delete(args : JSON::Any) : String
        note_id = written_note("burl_task_delete", args)
        line = arg_i32?(args, "line")
        raise ToolFailure.new("Missing required argument: line") if line.nil?

        # `#task_note` rather than `#todotxt_note`, so a markdown note
        # gets the refusal below — which is about spans, not fields —
        # instead of one about todo.txt slots that would not be true.
        # With the hash since #373: this write merges, and the version
        # it merges against is the one this read returned.
        note, base = task_note_with_hash(note_id)
        unless note.format == Tasks::FORMAT
          raise ToolFailure.new(
            "Note #{note_id} has format #{note.format.inspect}, and burl_task_delete takes " \
            "#{Tasks::FORMAT} notes only. A #{Tasks::MARKDOWN_FORMAT} task is not one line: " \
            "an item can wrap onto continuation lines and carry nested items under it, and " \
            "burl_task_list addresses only the line holding its checkbox — so removing that " \
            "line would leave the rest of the item behind. Remove a markdown item with " \
            "burl_note_set_body, where the caller can see what belongs to it.")
        end

        # Refused before anything is read for the write: the address has
        # to name a task, not a blank line and not prose, and the
        # message that says so is the one every other task tool gives.
        task = task_at(note, line, arg_s?(args, "raw"))

        lines = Blocks.split(note.body)
        before = lines[line]
        # The base blocks where they can be reconstructed, the live rows
        # where they cannot — the pairing rule below is the same either
        # way, and which array it reads decides whether this write can
        # merge (#373).
        base_blocks = task_base_blocks(note_id, base)
        blocks = base_blocks || @notes.blocks.of(note_id)

        kept = Array({String?, String}).new(lines.size)
        lines.each_with_index do |text, index|
          next if index == line
          block = blocks[index]?
          stable = block.stable_id if block && block.text == text
          kept << {stable, text}
        end
        # The note's only line, deleted. An empty body is one empty line
        # — `Blocks.split("")` is `[""]`, and that is what
        # `#set_body("")` would write — so the note keeps one block
        # rather than none. A note with no blocks at all is a shape
        # nothing else in this codebase produces, and `#reconcile` would
        # happily make one.
        kept << {nil, ""} if kept.empty?

        merge = merge_task_lines(note_id, base_blocks, kept)

        JSON.build do |json|
          json.object do
            json.field("removed") { write_task(json, task) }
            json.field "before", before
            # How many lines the note has now, which is what bounds a
            # valid `line` for the next call. Every address at or below
            # the deleted one has moved up by one and a listing held
            # from before this call is stale — the description is where
            # that is said, since a number cannot say it.
            #
            # Read off the *merged* body rather than off `kept` since
            # #373: a peer's line kept by the merge is a line of the
            # note, and answering with the caller's own count would
            # under-report the note by exactly the lines it is being
            # told about in `merge.diverged`.
            json.field "lines", merge ? Blocks.split(merge.body).size : kept.size
            write_merge_field(json, base, merge)
          end
        end
      end

      # One task moved to sit in front of another, and nothing about any
      # line rewritten (ticket #363).
      #
      # ## Why a verb at all, when three tools already write these lines
      #
      # Because none of them can put a line anywhere. `#task_create`
      # places a *new* line (at the end, under a `parent_line`, or since
      # #363 in front of a `before_line`); `#task_edit` changes a line's
      # fields and its own header says re-indenting "is a move, not an
      # edit, and it is deliberately not smuggled in here"; `#task_delete`
      # removes one and its description admits it cannot put one back
      # where it was. So a note whose *order* means something — the
      # priority-sorted backlog #363 was filed from — had exactly one
      # tool for reordering, `burl_note_set_body`, which is the one with
      # no idea what format the note is in.
      #
      # Separate from `#task_edit` rather than another of its fields,
      # for the reason #363 gives and this server already follows with
      # `burl_note_move` beside the note editors: repositioning is a
      # different kind of act from changing what a line says, and each
      # tool's refusals stay unambiguous only while that is true.
      #
      # ## `before_line`, and never an index
      #
      # `burl_note_move`'s `after_id` in the task surface. An absolute
      # destination would be stale the moment anything above it moved —
      # the staleness a `{note_id, line}` address already carries, and
      # the reason this tool's own reply reports where the line landed.
      #
      # ## The subtree travels
      #
      # A task's children are the lines indented under it, and they are
      # contiguous by construction (`#child_placement` says why). Moving
      # the head line alone would leave them where they were, re-parented
      # to whatever less-indented task ends up above them — which is
      # `burl_task_delete`'s documented behaviour for a *removal*, where
      # the alternative is deleting lines nobody named, and is the wrong
      # answer here, where nothing is being destroyed and "move this
      # task" plainly means the thing and its parts.
      #
      # Every moved line keeps its indentation byte for byte, so the
      # subtree's internal shape is untouched.
      #
      # ## It reorders within one level, and says so rather than guessing
      #
      # The destination must be a task at **the same depth**. Anything
      # else is a re-parenting, and a re-parenting has to decide what to
      # do with an indent this tool has no way to derive — the moved
      # task's own indent no longer means what it meant, the subtree's
      # indents are relative to it, and the note's indent unit may be
      # tabs. `#child_placement` can answer that question for a *new*
      # line because there is nothing under it yet; there is no honest
      # answer for a subtree, and a wrong one silently restructures
      # somebody's list.
      #
      # So this refuses, names `burl_note_set_body` as the place a
      # caller who really means it can see what it is changing, and
      # leaves the surface with no re-parenting tool. That is a gap
      # stated rather than a gap papered over, which is the choice #205
      # is about.
      #
      # ## The write is `#task_delete`'s, not the other three's
      #
      # A move changes which slot every line between the source and the
      # destination sits in, and `Blocks#replace_all` — `Notes#merge_body`,
      # what `#task_complete`, `#task_create` and `#task_edit` end in —
      # re-mints identity by slot. A reorder through it would present
      # every line in the moved span as deleted and retyped, to every
      # peer and to the merkle tree, which is precisely the argument
      # `#task_delete`'s header makes about a removal. So this goes
      # through `#merge_task_lines`: identity travels with the line, and
      # the base under it is the version this call read (#373).
      private def task_move(args : JSON::Any) : String
        note_id = written_note("burl_task_move", args)
        line = arg_i32?(args, "line")
        raise ToolFailure.new("Missing required argument: line") if line.nil?
        before_line = arg_i32?(args, "before_line")
        raise ToolFailure.new("Missing required argument: before_line") if before_line.nil?

        # `#task_note_with_hash` rather than `#todotxt_note_with_hash`,
        # so a markdown note meets the refusal below — which is about
        # spans, exactly as `#task_delete`'s is, rather than about
        # todo.txt fields this tool never writes.
        note, base = task_note_with_hash(note_id)
        unless note.format == Tasks::FORMAT
          raise ToolFailure.new(
            "Note #{note_id} has format #{note.format.inspect}, and burl_task_move takes " \
            "#{Tasks::FORMAT} notes only. A #{Tasks::MARKDOWN_FORMAT} task is not one line: " \
            "an item can wrap onto continuation lines and carry nested items under it, and " \
            "burl_task_list addresses only the line holding its checkbox — so moving that " \
            "line would tear the item in half. Reorder a markdown list with " \
            "burl_note_set_body, where the caller can see what belongs to what.")
        end

        tasks = Tasks.of_body(note.id, note.title, note.body, note.format)
        task = task_at(note, line, arg_s?(args, "raw"))
        reference = task_at(note, before_line, arg_s?(args, "before_raw"), "before_raw", "before_line")
        last = Tasks.subtree_end(tasks, task)

        if before_line >= line && before_line <= last
          raise ToolFailure.new(
            "before_line #{before_line} is inside the task on line #{line}" \
            "#{last > line ? " (which runs to line #{last} with its subtasks)" : ""} — " \
            "a task cannot be moved in front of itself or of its own subtasks. Name a task " \
            "outside that span")
        end
        if reference.depth != task.depth
          raise ToolFailure.new(
            "line #{line} is #{depth_phrase(task.depth)} and before_line #{before_line} is " \
            "#{depth_phrase(reference.depth)} — burl_task_move reorders tasks within one " \
            "level and never re-parents one, because the indent a re-parented subtree should " \
            "take is not something burl can derive without restructuring somebody's list. " \
            "Move it beside a task at its own depth (see depth in burl_task_list), or " \
            "rewrite the section with burl_note_set_body, where the caller can see what it " \
            "is changing")
        end

        # Two tasks as deep as each other may still sit under different
        # parents.
        if reference.parent_line != task.parent_line
          raise ToolFailure.new(
            "line #{line} and before_line #{before_line} are under different parents, and " \
            "burl_task_move never re-parents a task. Name a task under the same parent " \
            "(see parent_line in burl_task_list), or rewrite the section with " \
            "burl_note_set_body")
        end

        lines = Blocks.split(note.body)
        base_blocks = task_base_blocks(note_id, base)
        blocks = base_blocks || @notes.blocks.of(note_id)
        # Paired first and reordered afterwards, so a `stable_id` travels
        # with the line it names. Reordering the strings and pairing the
        # result would hand every moved line the identity of whatever
        # now sits at its index, which is `#replace_all`'s mistake made
        # by hand. The text guard is `#task_delete`'s, for its reason.
        paired = Array({String?, String}).new(lines.size)
        lines.each_with_index do |text, index|
          block = blocks[index]?
          stable = block.stable_id if block && block.text == text
          paired << {stable, text}
        end

        moved = paired[line..last]
        rest = paired[0...line] + paired[(last + 1)..]
        # The destination, re-expressed against the array the moved span
        # has already been lifted out of: a `before_line` above the span
        # is unmoved, one below it has shifted up by the span's length.
        at = before_line < line ? before_line : before_line - moved.size
        placed = rest[0...at] + moved + rest[at..]

        changed = placed.map(&.[1]) != lines
        merge = changed ? merge_task_lines(note_id, base_blocks, placed) : nil

        body = Blocks.join(placed.map(&.[1]))
        # Re-read from the body this call wrote, for `#task_create`'s
        # reason: `depth`, `parent_line` and the roll-up are facts about
        # the note at the new position, and a hand-built `Task` would
        # report the old ones.
        landed = Tasks.of_body(note.id, note.title, body, note.format)
          .find { |found| found.line == at }

        JSON.build do |json|
          json.object do
            json.field "changed", changed
            # Where it was, beside where it is: the pair a caller needs
            # to fix up a listing it is still holding, and the only
            # number this call invalidates that it can state exactly.
            json.field "from", line
            json.field "moved_lines", moved.size
            json.field("task") do
              write_task(json, landed || Tasks::Task.new(
                note_id: note.id, note_title: note.title, line: at, todo: task.todo))
            end
            write_merge_field(json, base, merge)
          end
        end
      end

      # "at the top level" or "nested N deep", for the one refusal that
      # has to compare two depths in a sentence. A bare integer either
      # side of "and" reads as a line number in a message that is
      # already full of them.
      private def depth_phrase(depth : Int32) : String
        depth.zero? ? "at the top level" : "nested #{depth} deep"
      end

      # A `key:value` token inside free `text`, refused rather than
      # written (ticket #363).
      #
      # ## What it is protecting
      #
      # `kv` already puts a pair where the format wants it — trailing
      # the sentence, after the `+project` and `@context` tags, one
      # `TodoLine#with_pair` per key — and `#parse_kv` already refuses a
      # malformed or repeated one before the note is read. None of that
      # helps a caller that never reaches for `kv`, and writing
      # `tkt:363` in the middle of a sentence is exactly what an
      # assistant left to format todo.txt by hand does. It parses, it
      # reads back as a pair, and it sits in the middle of the words
      # where nobody looking at the note sees metadata.
      #
      # Refusing here rather than reporting afterwards is the same
      # choice every other refusal in this section makes, and #205 is
      # why: a check that says "ok" until somebody reads it says "ok"
      # forever.
      #
      # ## The false positives are the price, and they are named
      #
      # `Todotxt::KEY_VALUE` is the format's own rule, so `12:30` is a
      # pair by the letter of it and there is nothing here that could
      # know it is a time. `#302` already took the one case worth
      # excluding — a value opening with the `//` of a URI authority, so
      # `https://example.com` is prose — and a second list of exceptions
      # would be this file holding an opinion the shard deliberately
      # does not. So the message says what to do about it rather than
      # pretending it cannot happen.
      #
      # The narrower rule this replaces on `#task_create` — a key named
      # by `text` and by `kv` in one call — is subsumed: `text` can now
      # carry no key at all, so the two arguments can no longer
      # disagree.
      private def check_no_pairs_in_text(text : String) : Nil
        pairs = Todotxt.parse_line(text).pairs
        return if pairs.empty?
        key, value = pairs.first_key, pairs.first_value
        raise ToolFailure.new(
          "text carries the key:value pair #{key}:#{value}, and pairs are written through " \
          "kv rather than inside text — kv puts each one at the end of the line, which is " \
          "where todo.txt readers and burl_task_list's pairs look for it, and checks the " \
          "pair before anything is read. Pass the sentence in text and #{key}:#{value} in " \
          "kv (burl_task_edit's due argument for a due date). A word that is not metadata " \
          "but has a colon in it, like a 12:30, is a pair by the format's own rule and has " \
          "to be spelled another way — \"12.30\", or \"at 1230\"")
      end

      # A priority change that would break a level already in priority
      # order, refused (ticket #363).
      #
      # ## The rule
      #
      # The line's *level* — every task with the same `parent_line`, the
      # top level included — read in line order, keeping only the tasks
      # that carry a priority. If that sequence is in order today and
      # would not be after this change, the call is refused. Anything
      # else is permitted, which includes every priority change on a
      # level that was never sorted: burl does not impose an order on
      # somebody's file, it declines to be the thing that breaks one.
      #
      # Unprioritised tasks are skipped rather than sorted last, because
      # "after the lettered ones" is a convention this file has no
      # business asserting and a note that puts them first is not wrong.
      # Skipping asks a question both spellings answer the same way.
      #
      # **Two priorities at least, or there is no order to defend.** One
      # lettered task in a level is sorted the way a one-element list is
      # sorted — trivially, and as evidence of nothing. Without this
      # floor the first priority anybody sets makes the level "ordered",
      # and the second one is refused on a note whose author never
      # sorted anything. The rule is meant to catch a promotion that
      # breaks a convention already visible in the file, so it wants the
      # convention to be visible first.
      #
      # ## Why refusing is not a dead end
      #
      # The refusal names `burl_task_move`, and the two compose exactly
      # because this check is conditional: moving the line to where the
      # new priority belongs leaves the level *out* of order, so the
      # priority then sets without complaint, and the level comes back
      # into order as it lands. Promotion is two calls, in that order,
      # and the message says so.
      private def check_priority_order(note : Note, task : Tasks::Task,
                                       priority : Char?) : Nil
        siblings = Tasks.of_body(note.id, note.title, note.body, note.format)
          .select { |found| found.parent_line == task.parent_line }
        before = siblings.compact_map(&.todo!.priority)
        after = siblings.compact_map do |found|
          found.line == task.line ? priority : found.todo!.priority
        end
        return unless Tasks.breaks_priority_order?(before, after)

        setting = priority ? "#{priority} on line #{task.line}" : "line #{task.line}'s priority"
        raise ToolFailure.new(
          "the tasks at this level of note #{note.id} are in priority order " \
          "(#{before.join(" before ")}), and setting #{setting} would break it — a line " \
          "promoted where it sits reads as a mistake to everybody but the caller. Move it " \
          "with burl_task_move to where the new priority belongs first, then set the " \
          "priority: the move leaves the level out of order, so this rejection does not fire " \
          "on the second call. burl only defends an order the note already has; a level " \
          "that was never sorted is never argued with")
      end

      # A *new* line whose priority would break the level it lands in,
      # refused (ticket #390).
      #
      # ## Why this is not `#check_priority_order` with a wider argument
      #
      # #363 gave the rule to `burl_task_edit` and only to
      # `burl_task_edit`, and #390 is the hole that left: `task_create`
      # appends at the end, so on an `(A) (B) (C)` level it writes an
      # `(A)` under the `C` block in one call — the identical wrong note
      # the edit now refuses, from the tool next door. Two tools
      # disagreeing about whether burl defends an order is worse than
      # either answer alone, because a caller that meets the refusal,
      # follows it, and then adds a *new* task the same session is told
      # nothing.
      #
      # The rule is the same rule, and it is deliberately checked
      # against the **body this call is about to write** rather than
      # against a hand-built address. A create has no `Tasks::Task` yet,
      # and the three placements reach their level three different ways:
      # `parent_line` lands one level in, `before_line` takes its
      # reference's indent, and a bare append lands wherever `text`'s
      # own leading whitespace puts it — which can be a subtask level,
      # since the append form writes that whitespace verbatim. Parsing
      # the result answers all three with one question and no line-number
      # arithmetic across the insert: the new line's siblings *after* the
      # insert, minus the new line itself, are exactly its siblings
      # before it.
      #
      # ## `parent_line` is held to it too, against the ticket
      #
      # #390 asked for the append form and `before_line` and explicitly
      # exempted `parent_line`, on the grounds that its placement is
      # "already fully determined". So is the append form's — that is
      # what the ticket is about. Measured against the merged binary,
      # `parent_line` on a parent whose children run `(A) (B) (C)`
      # appends an `(A)` under the `C` exactly as the append form does,
      # one level down, and `burl_task_edit` refuses that same level
      # (levels are read separately, and `#check_priority_order`'s own
      # spec asserts it). Exempting it would rebuild #390 inside the fix
      # for #390.
      #
      # The exemption would only have been justified if there were no
      # way out of it, and there is the same one: `before_line` naming a
      # sibling copies that task's indent, so it places a child under
      # the same parent at the right point in the order. One call, and
      # the refusal names it.
      #
      # ## Only a new line that carries a priority
      #
      # A create with no priority cannot break a priority order — the
      # unlettered tasks are skipped by the rule, at both ends of it.
      private def check_placed_priority_order(note : Note, tasks : Array(Tasks::Task),
                                              index : Int32) : Nil
        created = tasks.find { |found| found.line == index }
        return unless created
        priority = created.todo!.priority
        return unless priority
        level = tasks.select { |found| found.parent_line == created.parent_line }
        after = level.compact_map(&.todo!.priority)
        before = level.reject { |found| found.line == index }.compact_map(&.todo!.priority)
        return unless Tasks.breaks_priority_order?(before, after)

        raise ToolFailure.new(
          "the tasks at this level of note #{note.id} are in priority order " \
          "(#{before.join(" before ")}), and the new task would land at line #{index} " \
          "carrying #{priority}, out of that order — a line written where its priority does " \
          "not belong reads as a mistake to everybody but the caller. Pass before_line " \
          "naming the task this one belongs in front of: the new line takes that task's own " \
          "indent, so it lands at this same level, in order, in this one call. burl only " \
          "defends an order the note already has; a level that was never sorted is never " \
          "argued with")
      end

      # The task on `line` of `note`, or a refusal that says what the
      # line actually is. Shared by every tool that addresses a task by
      # the pair `burl_task_list` reports — the blank-line trap the
      # message describes is one a second, drifted copy of this lookup
      # would walk straight back into.
      #
      # **`raw` is the caller's proof of which line it means** (#413). A
      # line index is a position, and the owner typing above the target
      # between `burl_task_list` and this call moves a *different* task
      # onto it -- one that usually still parses, so nothing here could
      # tell. `raw` is the line `burl_task_list` printed, byte for byte,
      # and it is compared against this read's line before anything
      # else: the read is the base every task tool merges against, so a
      # line that matches here is the line the write acts on. Checked
      # first because a stale index can land on a blank line or prose,
      # and "your line moved" is the true answer there, not "no task".
      # Omitted, the lookup is what it always was. It cannot tell two
      # byte-identical lines apart, and need not: they take the
      # identical edit.
      private def task_at(note : Note, line : Int32, raw : String? = nil,
                          raw_name : String = "raw", line_name : String = "line") : Tasks::Task
        check_raw!(note, line, raw, raw_name, line_name) if raw
        tasks = Tasks.of_body(note.id, note.title, note.body, note.format)
        if task = tasks.find { |found| found.line == line }
          refuse_question(note, task)
          return task
        end
        if asked = tasks.compact_map(&.question).find { |a| a.question.items.any? { |i| i.line == line } }
          refuse_question(note, line, asked)
        end
        raise ToolFailure.new(
          "No task on line #{line} of note #{note.id}. Lines are numbered from 0 and blank " \
          "ones are counted, so a blank line has no task on it; the note has " \
          "#{Blocks.split(note.body).size} lines. burl_task_list reports the line of " \
          "every task it finds.")
      end

      # The refusal `#task_at` gives when `raw` no longer matches. It
      # quotes both lines, so the caller can see what moved, and points
      # at the one way through: a fresh listing.
      private def check_raw!(note : Note, line : Int32, raw : String,
                             raw_name : String, line_name : String) : Nil
        lines = Blocks.split(note.body)
        actual = lines[line]?
        return if actual == raw
        now = actual ? "now reads #{actual.inspect}" : "is past the note's end (it has #{lines.size} lines)"
        raise ToolFailure.new(
          "#{line_name} #{line} of note #{note.id} #{now}, not the #{raw_name} you passed, " \
          "#{raw.inspect} -- the note changed since your burl_task_list, so this call was " \
          "rejected and nothing was written. Call burl_task_list again and use the line " \
          "and raw it reports now.")
      end

      # A question (plan 308) is one task, on its heading line, and no
      # task tool writes it or its options. Its answer is its options'
      # boxes, which only burl-md's answer edit writes: completing the
      # heading would mean nothing, and ticking an option through
      # `MarkdownFlush` would stamp dates on an answer line. Refused in
      # `#task_at`, the lookup every task tool shares, so a tool added
      # later refuses too.
      private def refuse_question(note : Note, task : Tasks::Task) : Nil
        asked = task.question || return
        refuse_question(note, task.line, asked)
      end

      private def refuse_question(note : Note, line : Int32, asked : Tasks::Asked) : NoReturn
        q = asked.question
        what = line == q.line ? "is the question" : "is an option of the question on line #{q.line}"
        raise ToolFailure.new(
          "Line #{line} of note #{note.id} #{what} #{q.title.inspect} " \
          "(#{q.kind.to_s.downcase}), and the task tools do not answer questions: only the " \
          "person ticks an option, in burl. burl_question_stale closes a question that no " \
          "longer needs an answer.")
      end

      # The `kv` argument, parsed and refused before anything is read or
      # written.
      #
      # The todotxt shard's lexer is the only definition of a pair here.
      # Each whitespace-delimited token goes to `Todotxt.pairs` on its
      # own, and one that does not come back as exactly one pair is
      # refused: a bare word (`estimate`), a colon with nothing on one
      # side (`due:`, `:3h`), or a second colon (`due:a:b`, which
      # `Todotxt::KEY_VALUE` reads as no pair at all rather than as a
      # value with a colon in it). Restating that grammar as a regex in
      # this file would be a second definition, and the two would drift
      # — the shard has already tightened it once (#282). Because a
      # token carries no whitespace, the lexer's word-start anchor and
      # end lookahead can only land on the token's own ends, so "one
      # pair" means "the whole token is the pair" and nothing in it is
      # left over.
      #
      # A key named twice (`id:1 id:2`) is refused as well: a line
      # carrying both is a contradiction every reader resolves by taking
      # the first and ignoring what this tool wrote. The message names
      # the offending token, since the fix is re-spelling one token and
      # not rethinking the call. Whitespace separates tokens, so a
      # newline in the string is only another separator — a `kv` can
      # never smuggle a second line onto the note. An empty or blank
      # string is an empty hash, which every caller treats as "no kv".
      # What to do with a token kv refused, said before the rule, when
      # the token is text and not a broken pair (plan 2270): four of
      # fleet-post's five refusals were a value with a colon in it, a
      # burl:// link or a file:line, and one a bare word. The format
      # cannot carry either as a pair, so there is no form to accept;
      # both belong in the task's text. A token with an empty side is a
      # pair with a piece missing, and the rule alone says that.
      private def kv_token_fix(token : String) : String
        reason =
          case token.count(':')
          when 0 then "it has no colon, so it is not a key:value pair" # rule:kvword
          when 1 then return ""
          else        "its value has a colon, and a todo.txt pair cannot hold one, so it would read back as no pair" # rule:kvcolon
          end
        "Put #{token.inspect} in the task's text (burl_task_edit's text), not in kv: #{reason}. "
      end

      private def parse_kv(string : String) : Hash(String, String)
        pairs = {} of String => String
        string.split.each do |token|
          lexed = Todotxt.pairs(token)
          unless lexed.size == 1
            raise ToolFailure.new(
              "#{kv_token_fix(token)}" \
              "kv must be whitespace-delimited key:value pairs, like \"estimate:3h " \
              "due:2026-09-01\" — each one a key, exactly one colon, and a value, with " \
              "nothing empty on either side. #{token.inspect} is not one")
          end
          key, value = lexed.first_key, lexed.first_value
          if pairs.has_key?(key)
            raise ToolFailure.new(
              "kv sets #{key.inspect} twice (#{pairs[key].inspect}, then #{value.inspect}) — " \
              "one call carries one value per key")
          end
          pairs[key] = value
        end
        pairs
      end

      # The shard's two refusals as one, for the `due` argument.
      # `#with_due` would raise the shard's `ArgumentError` for either,
      # and the protocol layer would still hand that to the client as a
      # tool error — but one naming a "value" rather than the argument,
      # and only after the note had been read. Refusing here is what
      # keeps the message about the caller's `due` and the read
      # unspent.
      #
      # Both halves, because the shard has two and they answer different
      # questions (#307). `.check_pair_token` asks what the *format* can
      # spell — one token, no whitespace, no colon. `.check_pair_value`
      # asks what the *reader* takes back off the line, which since #302
      # excludes a value opening with the `//` of a URI authority, and
      # it asks by running the reader rather than by restating the rule,
      # so a later entry in `Reading` cannot leave this permitting what
      # `#pairs` has started ignoring. `Reading.new` because that is the
      # reading `Tasks` parses with; a `due://x` written under it would
      # leave `#due` `nil` on the line the tool had just written.
      #
      # Two arms rather than one message, since "a value is one token"
      # is the wrong advice for `//x`: that value *is* one token, and
      # its problem is that it reads as a URL and not as metadata.
      private def check_due(value : String) : Nil
        begin
          Todotxt.check_pair_token(value, "due")
        rescue ArgumentError
          raise ToolFailure.new(
            "due #{value.inspect} cannot be written as a due: pair — a value is one token, " \
            "with no whitespace and no colon; pass null to remove the pair")
        end
        begin
          Todotxt.check_pair_value(value, Todotxt::Reading.new)
        rescue ArgumentError
          raise ToolFailure.new(
            "due #{value.inspect} cannot be written as a due: pair — it opens with the " \
            "`//` of a URI authority, which burl reads as prose rather than as a pair, so " \
            "the line would carry a due: token no reader reports; pass null to remove the " \
            "pair")
        end
      end
    end
  end
end

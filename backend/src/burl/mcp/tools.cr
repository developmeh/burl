require "json"
require "../notes"
require "../links_graph"
require "../markdown_headings"
require "../line_grep"
require "../shaders"
require "../bindings"
require "../attachments"
require "../tasks"
require "../blocks"
require "../database"
require "../import"
require "../conflicts"
require "../write_conflicts"
require "../search"
require "../search_vocabulary"
require "../smart_view"
require "../verbs"
require "./announcer"

# The nine sections (#518; `questions.cr` is plan 308's). **This is
# the only file that requires them**, and `layering-rules.sh` is the
# gate that keeps it so.
#
# They are reopenings of one `Tools` class, not modules, so none of them
# would ever *need* to require a sibling in order to compile -- which is
# exactly why the layering rule is phrased as **reach** rather than as
# requires. "Does any section require another" is a check that could
# never fail, and a check that cannot fail is not a check. What a reader
# actually has to hold in their head is which helpers are everyone's,
# so the rule that matters is the third: every def or constant a section
# names that it does not define lives in `tools/shared.cr` or in the
# header below. A section needing another section's def is a finding to
# move, never a reason to add a require.
#
# The dispatch table and `DEFINITIONS` stay here, in the file that knows
# about all nine, because a tool name is the one thing that is not any
# single section's business.
require "./tools/reads"
require "./tools/vocabulary"
require "./tools/note_read"
require "./tools/writes"
require "./tools/attachments"
require "./tools/tasks"
require "./tools/reintegration"
require "./tools/databases"
require "./tools/shaders"
require "./tools/bindings"
require "./tools/questions"
require "./tools/tables"
require "./tools/boards"
require "./tools/annotations"
require "./tools/verbs"
require "./tools/shared"

module Burl
  module MCP
    # The tool table: everything an assistant can do to a `.burl`, as
    # plain method calls on `Burl::Notes` and `Burl::Attachments`
    # (ticket #28).
    #
    # No SQL of its own, on purpose. `Notes` is where ADR-0006's traversal
    # lives and where D7's two link-resync directions hang off `create`/
    # `rename`/`set_body`, so a tool that wrote its own `UPDATE notes` to
    # save a method call would silently stop maintaining `links` rows —
    # the assistant would type a `[[Wiki link]]` and it would light up
    # nowhere. Every tool here is a thin argument-shaped wrapper over a
    # method the UI already calls.
    #
    # The attachment tools are the same wrapper over `Attachments`, and
    # the rule bites harder there: which of ADR-0011's three storage
    # shapes a file lands in, and what the `note_files_gc_delete` trigger
    # does when the last reference to a deduped blob goes away, are
    # decisions that live in that class and in schema.sql. A tool here
    # that reached for `DELETE FROM files` would race the trigger or
    # destroy a blob another note still references.
    #
    # One tool here — `#database_create` — names a file that is *not* the
    # served database, which every other tool in this table and ADR-0015's
    # own consequences say does not happen. It is a knowing departure, and
    # its comment is where the argument lives; read that before assuming
    # the rule was simply forgotten.
    #
    # Deliberately free of stdio: `Protocol` handles bytes, this handles
    # meaning, and the split is what lets `backend/spec/mcp_spec.cr` drive
    # every tool against a real temp `.burl` without spawning a process.
    #
    # The shader tools (ticket #133) are the same wrapper over
    # `Burl::Shaders`, and they exist because ADR-0023 §1 already said
    # they did: "a shader is text, so *have Claude write me a diamond* is
    # a `burl_note_set_body` shaped problem that mostly already works".
    # The "mostly" was the whole sentence — the `.burl` is a shader's
    # only home, and until these three tools nothing outside a spec ever
    # wrote that table.
    class Tools
      # A tool name that was never in `tools/list`. A client bug, not
      # something a model can act on, so `Protocol` turns this one into a
      # JSON-RPC error while every other exception becomes an `isError`
      # result the model can read. See `Protocol#tools_call_response`.
      class UnknownTool < Exception
      end

      # Anything the caller can fix by calling again differently: a
      # missing argument, an id that is not there, a move that would make
      # a cycle. Reaches the model as text.
      class ToolFailure < Exception
      end

      struct Definition
        getter name : String
        getter title : String
        getter description : String
        # Compact, single-line JSON — always, whatever the literal below
        # looked like.
        getter input_schema : String

        # The schemas are written as indented heredocs because that is the
        # only way they are readable, and they are emitted through
        # `JSON::Builder#raw`, which writes bytes verbatim. Left alone,
        # every newline inside one lands in the middle of a `tools/list`
        # response -- and the stdio transport's framing rule is one
        # message per line, no embedded newlines. The client reads the
        # first fragment, cannot parse it, and waits for the rest of a
        # message that never comes: the session hangs with no error on
        # either side.
        #
        # That is not hypothetical. It shipped, and the symptom was a
        # server that connected (`initialize` is built by the builder and
        # has no raw JSON in it) and then timed out on `tools/list` --
        # 51 lines of output where there should have been 2.
        #
        # Round-tripping through the parser here rather than trusting the
        # literal is what makes the rule structural instead of a thing to
        # remember: a schema cannot be added in the wrong shape. It also
        # turns a typo in one of them into a crash at startup rather than
        # a corrupt stream mid-session.
        def initialize(@name, @title, @description, input_schema : String)
          @input_schema = JSON.parse(input_schema).to_json
        end
      end

      # `Notes#subtree` takes a depth rather than offering an unbounded
      # form; this is the same sentinel `EditController::UNBOUNDED_DEPTH`
      # uses for the same reason.
      UNBOUNDED_DEPTH = 1_000_000

      # schema.sql's `CHECK (format IN (...))` is the authority on the
      # set; this is what the tool surface validates against, so a model
      # gets a `ToolFailure` it can act on rather than a raw SQLite
      # constraint error.
      #
      # `Burl::Note::FORMATS` itself rather than a copy of it (ticket
      # #170): it used to be a fourth hand-written spelling of the same
      # five strings, and a value it fell behind on would be one the
      # database accepts and this rejects — a `ToolFailure` for a
      # perfectly legal call, with nothing in the message to say why.
      # `FORMAT_ENUM` below carries the same list into the published
      # schemas.
      FORMATS = Burl::Note::FORMATS

      # The `enum` for a `format` property, as JSON, ready to interpolate
      # into the tool schemas below.
      #
      # Interpolated rather than typed out, and this is the sharp end of
      # ticket #170. The schemas are JSON *string literals*: no compiler,
      # no type and no call site reaches inside one, so a format added to
      # the database and to `FORMATS` but not to these strings produces a
      # server that accepts a value its own advertised schema calls
      # invalid. The failure surfaces as a client-side validation error
      # with nothing pointing at a missing string in a heredoc. Two
      # copies were exactly that hazard; now there are none.
      #
      # `Definition#initialize` re-parses every schema, so a shape this
      # interpolation could break fails at startup rather than mid-stream
      # — and `formats_spec.cr` reads the `enum` back out of every
      # published schema and compares it to the canonical list, so the
      # derivation is asserted and not merely written.
      FORMAT_ENUM = Burl::Note::FORMATS.to_json

      # The `enum`s for `burl_search_query`'s own word-valued
      # properties, and for `burl_search_vocabulary`'s `family`, ready
      # to interpolate into the schemas below (#540).
      #
      # Derived for the reason `FORMAT_ENUM` directly above is: a
      # schema here is a JSON *string literal* that no compiler reaches
      # into, so a fifth search kind, a third join or a fifth
      # vocabulary family added to the engine and not to a heredoc
      # would be a value this server accepts and its own advertised
      # schema calls invalid. Through `SmartView`'s words rather than
      # through `Enum#to_s`, because those are the words a saved view's
      # body already spells and the whole point of this surface is that
      # the two are one grammar.
      KIND_ENUM   = Search::Query::ALL_KINDS.map { |kind| SmartView.kind_word(kind) }.to_json
      JOIN_ENUM   = Search::Join.values.map { |join| SmartView.join_word(join) }.to_json
      FAMILY_ENUM = Search::Vocabulary::Family.values
        .map { |family| Tools.vocabulary_family_word(family) }.to_json

      # `match` and `case` are the two whose default is spelled by
      # *absence* in a view body -- a `match:` line is written only for
      # a regex, a `case:` line only when it disagrees with `match`. So
      # "text" is this surface's name for the default rather than a
      # constant `SmartView` holds, and it is written out here while
      # the other three sides come from `SmartView`.
      MATCH_ENUM = ["text", SmartView::MATCH_REGEX].to_json
      CASE_ENUM  = [SmartView::CASE_SENSITIVE, SmartView::CASE_INSENSITIVE].to_json

      # The three spellings `Attachment::Kind.from_sql` reads and
      # `#write_attachment` emits — lowercase, matching the SQL text
      # rather than Crystal's capitalisation, so a `kind` the model reads
      # out of a listing is the same string it can hand back to
      # `burl_attachment_delete`.
      KINDS = {"sqlar", "chunked", "shortcut"}

      # `Burl::UI::Settings`' `DEFAULT_/MIN_/MAX_ATTACHMENT_LINK_THRESHOLD_MB`,
      # copied rather than read, because the dependency only runs the
      # other way: `ui/` takes `backend/` as a `path:` shard, and
      # `Burl::Attachments`' header is explicit that the backend has to
      # stay usable with no UI at all — which is why `#add_file` takes
      # the threshold as a parameter instead of reading it.
      #
      # A copy with a citation, then, and one that has to move when the
      # settings spinner moves. The ceiling is the load-bearing one: 64
      # is exactly `sqlar`'s `CHECK (sz <= 67108864)`, so a file at or
      # under the threshold is always small enough for tier 1 and a file
      # over it is never read at all. Allowing more would authorise this
      # tool to pull an arbitrarily large file through
      # `File.open(&.getb_to_end)` — the whole thing in memory, in a
      # process the client is waiting on — to reach the chunked tier the
      # UI's own attach flow cannot reach either.
      DEFAULT_LINK_THRESHOLD_MB = 50
      MIN_LINK_THRESHOLD_MB     =  1
      MAX_LINK_THRESHOLD_MB     = 64

      # How a `notes.icon` string names a shader, for the one purpose of
      # counting the notes wearing one before it is deleted.
      #
      # **`Burl::UI::Icon::SHADER_SCHEME` is the authority on this, not
      # this line.** `notes.cr#set_icon`, `shaders.cr` and schema.sql all
      # say the same thing in three different places — what an icon means
      # belongs to the renderer, and `backend/` stores the string — and
      # `ui/` is downstream of this shard, so there is nowhere shared to
      # put the constant today. Ticket #135 is that.
      #
      # What makes the duplication tolerable rather than a bug waiting to
      # happen is which way it fails. If the spelling ever moves, this
      # counts zero, `burl_shader_delete` reports "no notes are wearing
      # it", and the delete it was warning about was already the safe,
      # reversible one: no note is rewritten, no hash moves, and writing
      # the shader back under the same name restores every icon. An
      # under-warning, on an operation whose undo is in its own result
      # payload.
      ICON_SHADER_PREFIX = "shader:"

      # Plan 309, slice 2: the asks `burl_question_ask` is waiting on.
      # Injectable so a spec can hand it a fake session socket; the
      # default resolves the real one, from `/proc`.
      @announcer : Announcer

      def initialize(@notes : Notes, @db : Database, announcer : Announcer? = nil)
        @announcer = announcer || Announcer.new(@notes, @db)
        # Built here rather than injected, unlike `@notes`. There is
        # nothing to choose: `Attachments` is a stateless wrapper over
        # the same `DB::Database` the `Database` above already owns, and
        # a constructor parameter would only give a caller the chance to
        # hand this class a connection to a *different* file than the one
        # its notes come from.
        @attachments = Attachments.new(@db.db)
        # The same argument, and one more on top of it: a task is
        # addressed by a `notes.id`, which only means anything against
        # the database `@notes` reads. A `Tasks` handed a different
        # connection would answer with ids that address nothing here.
        @tasks = Tasks.new(@db.db)
        # And `Shaders` on both arguments at once (ticket #133): it is a
        # stateless wrapper, and a shader is addressed by a name that only
        # means anything against the file the notes wearing it live in.
        @shaders = Shaders.new(@db.db)
        # And `Bindings` on all of those arguments at once (ADR-0024): a
        # decoration names a region of the frame this file's notes are
        # drawn in and a shader out of the table above, so a `Bindings`
        # handed a different connection would answer with rows about a
        # different notebook's chrome.
        @bindings = Bindings.new(@db.db)
      end

      # Tools that change the database, and therefore the ones after which
      # the `.burl` needs rewriting.
      #
      # ADR-0011's lean tail is derived from note bodies, and a write that
      # only reaches SQLite leaves it stale — plus, with WAL
      # auto-checkpointing off (ADR-0015), leaves the committed rows in
      # the `-wal` sidecar rather than in the one portable file ADR-0010
      # promises. Saving after every mutating call costs ~3.6 ms on a
      # realistic 500-note/40 MB database (`backend/db/save_perf_bench.cr`)
      # — nothing beside a tool round trip — and buys the property that
      # matters here: the moment a tool returns, the `.burl` on disk is
      # complete and self-contained, whether or not burl is running to
      # save it.
      #
      # Attaching and detaching are in here for the same reason every
      # note write is, and one more: the UI's own attach/remove paths
      # both poke `@tail_autosaver.edited` (app_attachments.cr) precisely
      # because a session whose only edit was an attachment would
      # otherwise never rebuild the lean tail and would keep claiming
      # `saved`. This side has no autosaver to poke — the save *is* the
      # tool's last step.
      #
      # `burl_database_create` writes a file and is still absent from this
      # list, which is correct rather than an oversight: what this list
      # means is "the *served* database changed", and that tool never
      # touches it. The file it makes saves itself, inside
      # `Database.create`.
      HAND_MUTATING = {
        "burl_note_create", "burl_note_set_body", "burl_note_set_line", "burl_note_append",
        "burl_note_insert_lines", "burl_note_replace_lines",
        "burl_note_move", "burl_note_set_format",
        "burl_note_delete", "burl_note_restore",
        "burl_attachment_add", "burl_attachment_delete",
        # #525. Writing guidance is a write like any other and owes the
        # file a save. Accepting it is NOT here because it is not a tool
        # at all -- `Guidance#accept!` is reached from the CLI only, so
        # that an agent cannot agree, on the person's behalf, to the
        # instructions it is about to follow.
        "burl_guidance_write",
        # Completing a task is a body write and nothing else — it goes
        # through `Notes#merge_body`, the same call `burl_note_set_body`
        # makes with a `base` — so it owes the file the same save every
        # other body write does. Creating a task and editing one are body
        # writes the same way: a task is a line of a note, and all three
        # end in the same `#merge_task_body` (#356; before that all three
        # ended in the unmerged `#set_body`, which is what the ticket was
        # about and not what the list is).
        #
        # Deleting one is a body write too, and the only task tool that
        # goes through `Notes#merge_body_lines` rather than
        # `#merge_body` -- a difference in which block rows move, argued
        # in `#task_delete`'s header, and no difference at all to what
        # the file owes afterwards. It was also the one #356 did not
        # reach; #373 gave it the base it was missing, on that path
        # rather than on #356's. Moving one (#363) is the same write on
        # the same path -- lines changing slots is the case
        # `#replace_all`'s identity rule is worst at.
        "burl_task_complete", "burl_task_create", "burl_task_edit",
        "burl_task_delete", "burl_task_move",
        # The two shader writers (ADR-0023). They write the `shaders`
        # table rather than a note body, which is still the served
        # database changing, so they owe the same save.
        "burl_shader_set", "burl_shader_delete",
        # The two decoration writers (ADR-0024, slice 7 of #250's
        # plan). `bindings` is a third table that is neither a note body
        # nor the shader library, and the served database changing is
        # the whole of what this list means -- so they owe the same save
        # for the same reason the two above do.
        "burl_binding_set", "burl_binding_delete",
        # Keeping a view is a `Notes#create` -- a row in `notes` exactly
        # as `burl_note_create`'s is, and it owes the file the same
        # save. `app_search.cr`'s `#keep_search!` says the same thing
        # from the other side: "a row in `notes` is a change to the
        # `.burl` exactly as any other write is; the tree does not see
        # it, but the lean tail must."
        "burl_view_create",
        # Plan 308: asking a question appends it to a note body, through
        # the same `Notes#append_body` `burl_note_append` uses, so it owes
        # the same save.
        "burl_question_ask",
        # Plan 1303: closing a question as stale rewrites its marker line,
        # a body write, so it owes the same save.
        "burl_question_stale",
        # Plan 1009, TABLE-MCP: a cell or a row is a line of a note body,
        # written through the same `#edit_lines` as `burl_note_set_line`,
        # so it owes the same save.
        "burl_table_set_cell", "burl_table_add_row",
        # Plan 1009, BOARD-MCP: a card move rewrites one line, through
        # `#edit_lines` as the table writes do, so it owes the same save.
        "burl_board_move",
        # Plan 185 slice 5: an agent's remark is a row in `annotations`
        # and a rehash of its note, so it owes the same save.
        "burl_annotation_add",
        # REVIEW 1328 item 2: a removal is the remark's next
        # `removed_seq` and a rehash of its note, so the same save. A
        # restore is the next act on the same counter.
        "burl_annotation_remove", "burl_annotation_restore",
      }

      # The tools that write: `HAND_MUTATING` above, plus every verb in the
      # registry that writes (plan 430, slice 0). `burl_note_rename` and
      # `burl_note_archive` are verbs now, so they are here by their
      # `Verbs::Spec#writes` and not by name.
      MUTATING = HAND_MUTATING.to_a +
                 Burl::Verbs::REGISTRY.select { |v| v.verb_spec.mcp && v.verb_spec.writes }.map(&.verb_spec.tool)

      # A refused write, said in a way the model can act on (ticket
      # #315).
      #
      # `Burl::WriteRefused` reaches here as `database is locked`, which
      # is a SQLite string and not an instruction: it does not say
      # whether anything was written, and an assistant reading it has no
      # way to tell "this can never work" from "somebody else was
      # holding the file for a moment". Both halves matter -- **nothing
      # was written** is what makes calling again safe rather than a way
      # to append the same paragraph twice.
      RETRY_ADVICE = "another writer -- burl itself, or a second assistant -- was holding " \
                     "this database and this call was rejected before it wrote anything. " \
                     "Nothing changed. Call the same tool again with the same arguments."

      # The answer when a write committed but its save was then refused:
      # the notebook was replaced on disk in between (`ReplacedRefused`,
      # plan 285 A1), or the database holds no file of its own to save
      # into (`NoFileHeldError`, A2). It says the write happened, so
      # calling again is not safe, and what does fix it. "The file now at
      # that path", not "the .burl": the final save may just have written
      # into the original (A1b).
      REPLACED_ADVICE = "the write was committed to the database this server opened, but that " \
                        "file has been replaced on disk, so nothing was saved into the file now at that path. " \
                        "Do not retry this call. Restart the MCP server to reopen the notebook."

      # The same replacement seen before the write: WriteTransaction.open
      # refused ahead of any commit, so nothing was written.
      REPLACED_BEFORE_WRITE_ADVICE = "nothing was written: the notebook this server opened has been " \
                                     "replaced on disk by another file, so every write is rejected. " \
                                     "Do not retry this call. Restart the MCP server to reopen the notebook."

      # The same replacement met by a read: this server's connection to
      # the notebook it opened is gone, and a new one would open the
      # replacement, so the read is refused rather than answered from it.
      REPLACED_READ_ADVICE = "the notebook this server opened has been replaced on disk by another " \
                             "file, so it can no longer be read here. Do not retry this call. " \
                             "Restart the MCP server to reopen the notebook."

      # Nothing was at the notebook's path when the call needed a new
      # connection to it: the file was moved or deleted (F4 on BUG note
      # 666, `PathEmptyRefused`). Unlike a replacement it is over once the
      # file is back, so the texts say when to retry, and which one is
      # picked follows what the call committed: after a commit, a retry
      # would write twice.
      PATH_EMPTY_ADVICE = "the write was committed to the notebook this server opened, but nothing is " \
                          "at its path just now (it was moved or deleted), so it has not been saved into " \
                          "the file. Do not retry this call."

      PATH_EMPTY_BEFORE_WRITE_ADVICE = "nothing was written: nothing is at the notebook's path just now " \
                                       "(it was moved or deleted). Retry once the file is back at its path."

      PATH_EMPTY_READ_ADVICE = "nothing is at the notebook's path just now (it was moved or deleted), so " \
                               "this read could not reach it. Retry once the file is back at its path."

      # **Split in two on 2026-09-02, and `.ameba.yml` asked for it in
      # advance.** That file's `Metrics/CyclomaticComplexity` note ends
      # "it leaves `Tools#call` two branches of headroom on purpose: the
      # 29th tool trips this gate, and 'split a 29-arm dispatch' is a
      # reasonable thing to be asked at that point rather than a
      # nuisance." ADR-0023's three shader tools took it to 32 arms and
      # 33, which is that sentence coming true rather than a threshold
      # being wrong -- so the dispatch is split rather than the number
      # raised or the rule disabled at the site.
      #
      # The seam is **reads against writes**, which is the one this file
      # is already organised by (`--- reads ---` below) and the one the
      # tool surface's rules are stated in. It is not `MUTATING`:
      # `burl_database_create` is a write that is deliberately *not* in
      # that set, because the file it writes is not the served one, and
      # keying the split on it would put one tool on the wrong side of a
      # seam whose whole point is which database a call touches.
      #
      # `nil` means "not mine", so an unknown name falls out of both and
      # is raised on once, below. Every handler returns a `String`, so a
      # tool can never answer `nil` for a reason of its own.

      # The note a mutating call would write to, or `nil` for one that
      # writes no note at all (#538).
      #
      # **Exhaustive over `MUTATING` on purpose, and it raises rather
      # than returning `nil` for a name it does not know.** A write tool
      # added without a line here is a write tool the archived refusal
      # cannot see, and the failure mode of a permissive default is the
      # worst available: an archived note quietly editable through
      # exactly one tool. `mcp_spec` drives the same set, so the red
      # arrives in the suite rather than in somebody's notebook.
      #
      # `burl_note_create` resolves its target through a *parent*, which
      # is the part worth reading twice: creating a note under an
      # archived one changes what the archived note contains, and a
      # guard that only looked at `id` would let it through.
      #
      # `burl_note_restore` answers `nil` here. Its payload carries each
      # row's parent inside `notes`, not as an argument, so a
      # `parent_id` read here was never there. `Notes#restore_subtree`
      # refuses a live row put back inside the Archive, inside the write
      # window (plan 280).
      #
      # `burl_shader_set`, `burl_shader_delete`, `burl_view_create`,
      # `burl_binding_set` and `burl_binding_delete` answer `nil`
      # because they genuinely name no note -- the first two write the
      # `shaders` table, the last two the `bindings` table, and keeping
      # a view makes a new root note. They are listed rather than
      # defaulted, so that remains a decision somebody took.
      #
      # **A decoration is a property of the file and not of any note,
      # which is what makes that `nil` correct rather than convenient**
      # (ADR-0024 §10 D1). There is no note whose archived state could
      # have a say: binding `divider` is not a write to anything in
      # `notes`, and an archived note is no more or less decorated than
      # it was.
      private def archived_target(name : String, args : JSON::Any) : Int64?
        # A verb names its guarded parameter in its spec, or says why it
        # has none (`Verbs::Spec#guards_reason`; `verbs_spec` refuses a
        # writing verb with neither). note.archive is the one with a
        # reason: archiving is the transition itself, and it answers an
        # already-archived note with a message about that rather than
        # with the read-only refusal below, which would be true and
        # unhelpful.
        if verb = Burl::Verbs.by_tool(name)
          return verb.verb_spec.guards.try { |key| arg_i64?(args, key) }
        end
        case name
        when "burl_note_create"
          arg_i64?(args, "parent_id")
        when "burl_note_restore"
          nil
        when "burl_note_move"
          # Either end: an archived note may not be moved (only a person
          # un-archives), and nothing may be moved into one.
          arg_i64?(args, "id") || arg_i64?(args, "parent_id")
          # #525: guidance is a write to the note, so an archived note
          # refuses it like any other write. An archived note is
          # read-only; guidance that governs agents is not an exception
          # to that, and being able to add instructions to a note nobody
          # may edit is the wrong way round.
        when "burl_guidance_write"
          arg_i64?(args, "id")
        when "burl_note_set_body", "burl_note_set_line", "burl_note_append",
             "burl_note_insert_lines", "burl_note_replace_lines",
             "burl_note_set_format", "burl_note_delete",
             "burl_annotation_add"
          arg_i64?(args, "id")
        when "burl_attachment_add", "burl_attachment_delete",
             "burl_task_complete", "burl_task_create", "burl_task_edit",
             "burl_task_delete", "burl_task_move", "burl_question_ask", "burl_question_stale",
             "burl_table_set_cell", "burl_table_add_row", "burl_board_move"
          arg_i64?(args, "note_id")
        when "burl_annotation_remove", "burl_annotation_restore"
          # Names a remark, not a note. Its note is read off the rows, as
          # `#refuse_if_archived` reads the flag, adding no `Notes` read.
          # An unknown remark gives nil, and the handler refuses it.
          arg_s?(args, "stable_id").try do |sid|
            @db.db.query_one?("SELECT n.id FROM annotations a JOIN notes n " \
                              "ON n.stable_id = a.note_stable_id WHERE a.stable_id = :sid",
              sid, as: Int64)
          end
        when "burl_shader_set", "burl_shader_delete", "burl_view_create",
             "burl_binding_set", "burl_binding_delete"
          nil
        else
          raise ToolFailure.new(
            "#{name} is in MUTATING and has no archived_target arm -- a write tool " \
            "the archived rejection cannot see. Add one before shipping it.")
        end
      end

      # Refuse a write against an archived note (#538), naming the state
      # rather than the symptom.
      #
      # The message is the whole value of doing this centrally: an
      # assistant that reads "no note with id 12" retries, and one that
      # reads this stops. It also says where the reversal lives, because
      # the MCP archives and only a person un-archives -- so an
      # assistant told only "refused" has nowhere to go.

      # **Read straight off the row rather than through `Notes#find`,
      # and that is deliberate rather than an optimisation.** This is a
      # permission check, not one of the tool's own reads: routing it
      # through `#find` would add a read to every mutating call, and
      # `mcp_spec`'s `PeerBetweenReads` fixtures -- which fire a peer
      # write *after the first find* to prove a tool merges rather than
      # overwrites -- would then be answering a question about this
      # guard instead of about the tool. Measured: two of them went
      # green-but-meaningless that way before this was narrowed.
      private def refuse_if_archived(name : String, args : JSON::Any) : Nil
        return unless MUTATING.includes?(name)
        id = archived_target(name, args)
        return if id.nil?
        row = @db.db.query_one?(
          "SELECT title, archived FROM notes WHERE id = :id", id, as: {String, Int64})
        return if row.nil? || row[1].zero?
        raise ToolFailure.new(
          "note #{id} (#{row[0].inspect}) is archived: it is read-only, and its " \
          "history was collapsed when it was archived. Archiving is one-way from here " \
          "-- a person moves a note back out of the Archive section in burl itself. " \
          "Read it with burl_note_read; nothing was written.")
      end

      def call(name : String, arguments : JSON::Any) : String
        # `#definitions`, not `DEFINITIONS`: the filtered list is what
        # this server OFFERS, and a name it does not offer must not be
        # callable by somebody who knows it anyway. Validating against
        # the constant here is what made the first version of the
        # operator refusal a listing change rather than a refusal --
        # the tools vanished from `tools/list` and answered `tools/call`
        # perfectly.
        raise UnknownTool.new("Unknown tool: #{name}") unless definitions.any? { |d| d.name == name }
        # Read back in the `ReplacedRefused` rescue below: whether this
        # call committed anything before it was refused.
        commits_before = @db.commits

        # Before dispatch, not inside a handler: a refusal that fires
        # after a tool has started writing is a refusal that has already
        # changed something, and the message promises it did not.
        refuse_if_archived(name, arguments)

        text = dispatch_verb(name, arguments) || dispatch_read(name, arguments) ||
               dispatch_write(name, arguments) ||
               dispatch_annotations(name, arguments)
        raise UnknownTool.new("Unknown tool: #{name}") if text.nil?

        if MUTATING.includes?(name)
          # A write through this server answers a question as surely as
          # one from burl-ui, and `data_version` cannot see it: the counter
          # moves only for other connections' commits (plan 309).
          @announcer.wrote
          begin
            @db.save
          rescue Database::CheckpointBusy
            # #320's raise, and the one place it must *not* become a
            # tool failure. By the time this runs the tool's rows are
            # committed -- `#save` is the lean-tail refresh that follows
            # them, not the write. Telling the model its call failed
            # would invite it to make the same call again, and the
            # second `burl_note_append` is a second paragraph: a report
            # of a write that did happen, answered by doing it twice.
            #
            # The condition itself is somebody else holding a read mark
            # on the file, and under ADR-0015 that somebody is very
            # often the owner's own burl-ui -- which saves on its own
            # tick, from a process that is not blocked. So the honest
            # answer here is the quiet one: the rows are durable, the
            # `.burl` is not yet self-contained, `#unflushed?` says so,
            # and the next save on either side settles it.
            #
            # Narrow on purpose. `WriteRefused` below is the opposite
            # case -- there the write itself did not land -- and it
            # still tells the model to retry.
          rescue ReplacedRefused
            # Raised by the save after the tool ran: the notebook was
            # replaced on disk (plan 285, A1). If the tool committed rows,
            # `RETRY_ADVICE` below and `ReplacedRefused`'s "Nothing was
            # changed" would both be false, and a model following either
            # would write twice. If it committed nothing (completing a task
            # already done), "the write was committed" is the false one.
            raise ToolFailure.new(@db.commits == commits_before ? REPLACED_BEFORE_WRITE_ADVICE : REPLACED_ADVICE)
          rescue NoFileHeldError
            # The database holds no file of its own to save into (A2). No
            # commit hook runs on it, so `#commits` cannot say whether the
            # tool wrote; the advice that the write committed is the one
            # that cannot make a model write twice.
            raise ToolFailure.new(REPLACED_ADVICE)
          end
        end
        text
      rescue WriteRefused
        raise ToolFailure.new(RETRY_ADVICE)
      rescue ReplacedRefused
        # One that met #save after the tool's commit is answered above.
        # Otherwise it can come from a write refused at
        # WriteTransaction.open, or from a read refused because its
        # connection would open the replacement -- in any tool, and in a
        # write tool before or after its commit. So the advice follows
        # what this call committed, read off the commit hook's count,
        # rather than which tool it was.
        advice = if @db.commits != commits_before
                   REPLACED_ADVICE
                 elsif MUTATING.includes?(name)
                   REPLACED_BEFORE_WRITE_ADVICE
                 else
                   REPLACED_READ_ADVICE
                 end
        raise ToolFailure.new(advice)
      rescue PathEmptyRefused
        # Chosen the way the arm above chooses, and for its reason: this
        # can come from a read in any tool, or from the save after a
        # commit, where "retry" would make a model write twice.
        advice = if @db.commits != commits_before
                   PATH_EMPTY_ADVICE
                 elsif MUTATING.includes?(name)
                   PATH_EMPTY_BEFORE_WRITE_ADVICE
                 else
                   PATH_EMPTY_READ_ADVICE
                 end
        raise ToolFailure.new(advice)
      end

      # The tools that only read the served database, or `nil` when the
      # name is not one of them.
      private def dispatch_read(name : String, arguments : JSON::Any) : String?
        case name
        when "burl_search"            then search(arguments)
        when "burl_search_vocabulary" then search_vocabulary(arguments)
        when "burl_search_query"      then search_query(arguments)
        when "burl_view_run"          then view_run(arguments)
        when "burl_note_read"         then note_read(arguments)
        when "burl_note_grep"         then note_grep(arguments)
        when "burl_guidance_read"     then guidance_read(arguments)
        when "burl_guidance_write"    then guidance_write(arguments)
        when "burl_tree"              then tree(arguments)
        when "burl_backlinks"         then backlinks(arguments)
        when "burl_links_out"         then links_out(arguments)
        when "burl_ancestors"         then ancestors(arguments)
        when "burl_links_graph"       then links_graph(arguments)
        when "burl_attachment_list"   then attachment_list(arguments)
        when "burl_task_list"         then task_list(arguments)
          # Reintegration is read-only here (#149): these two say what a
          # drain would do and what a past one queued, and nothing in the
          # table drains or resolves.
        when "burl_merge_report"  then merge_report(arguments)
        when "burl_conflict_list" then conflict_list(arguments)
          # And the *other* queue (#365, #338): what a live concurrent
          # write parked, which is a different table asking a different
          # question, and is equally unanswerable from here.
        when "burl_write_conflict_list" then write_conflict_list(arguments)
        when "burl_shader_list"         then shader_list(arguments)
        when "burl_binding_list"        then binding_list(arguments)
        when "burl_question_answers"    then question_answers(arguments)
          # Plan 1009, TABLE-MCP: a note's markdown tables, read as rows.
        when "burl_table_read" then table_read(arguments)
          # Plan 1009, BOARD-MCP: a note's kanban boards, read as columns
          # of cards.
        when "burl_board_read" then board_read(arguments)
          # Plan 430, slice 0: the verb registry, searched.
        when "burl_verb_search" then verb_search(arguments)
          # Plan 430, slice 2: a recipe's lint marks.
        when "burl_recipe_lint" then recipe_lint(arguments)
        end
      end

      # The tools that write, or `nil` when the name is not one of them.
      #
      # `burl_database_create` is here and is the one entry that does not
      # write the *served* database -- it makes a new file and never
      # binds to it (ADR-0015's 2026-08-22 amendment). It is on this side
      # because it writes something; `MUTATING` above is the set that
      # owes the open file a save, and it is deliberately not this set.
      private def dispatch_write(name : String, arguments : JSON::Any) : String?
        case name
        when "burl_note_create"        then note_create(arguments)
        when "burl_note_set_body"      then note_set_body(arguments)
        when "burl_note_append"        then note_append(arguments)
        when "burl_note_set_line"      then note_set_line(arguments)
        when "burl_note_insert_lines"  then note_insert_lines(arguments)
        when "burl_note_replace_lines" then note_replace_lines(arguments)
        when "burl_note_move"          then note_move(arguments)
        when "burl_note_set_format"    then note_set_format(arguments)
        when "burl_note_delete"        then note_delete(arguments)
        when "burl_note_restore"       then note_restore(arguments)
        when "burl_attachment_add"     then attachment_add(arguments)
        when "burl_attachment_delete"  then attachment_delete(arguments)
        when "burl_task_complete"      then task_complete(arguments)
        when "burl_task_create"        then task_create(arguments)
        when "burl_task_edit"          then task_edit(arguments)
        when "burl_task_delete"        then task_delete(arguments)
        when "burl_task_move"          then task_move(arguments)
        when "burl_view_create"        then view_create(arguments)
        when "burl_database_create"    then database_create(arguments)
        when "burl_shader_set"         then shader_set(arguments)
        when "burl_shader_delete"      then shader_delete(arguments)
        when "burl_binding_set"        then binding_set(arguments)
        when "burl_binding_delete"     then binding_delete(arguments)
        else                                dispatch_grammar_write(name, arguments)
        end
      end

      # The writes that go through one of burl-md's grammars -- a question,
      # a table, a board -- or `nil` when the name is not one of them. Split
      # from `#dispatch_write` when the question tools made it 29 arms
      # (.ameba.yml's `Metrics/CyclomaticComplexity` note asks for this).
      private def dispatch_grammar_write(name : String, arguments : JSON::Any) : String?
        case name
        when "burl_question_ask"   then question_ask(arguments)
        when "burl_question_stale" then question_stale(arguments)
        when "burl_table_set_cell" then table_set_cell(arguments)
        when "burl_table_add_row"  then table_add_row(arguments)
        when "burl_board_move"     then board_move(arguments)
        end
      end

      # The tools this server offers, which is `DEFINITIONS` minus
      # anything the operator denied.
      #
      # **Filtered here rather than by making `DEFINITIONS` conditional**,
      # because that constant is fixed at compile time -- which is what
      # lets `initialize` omit `listChanged` -- and a constant that read
      # the environment would be folded at load and answer for whatever
      # the process started with. This is also the only place a tool can
      # be withheld, so "is this offered" has one answer.
      #
      # A denied tool is absent from `tools/list` AND unreachable
      # through `tools/call`: `#call` refuses a name that is not in
      # here, so the two cannot disagree about what exists. Removing it
      # from the listing alone would be a tool you can still call by
      # knowing its name, which is not a refusal.
      def definitions : Array(Definition)
        return DEFINITIONS unless Guidance::Operator.denied?
        DEFINITIONS.reject { |d| d.name.starts_with?("burl_guidance_") }
      end

      # The table itself. A constant rather than a method because it is
      # fixed at compile time — which is also why `initialize`'s declared
      # capabilities omit `listChanged` (see `Protocol`).
      DEFINITIONS = [
        Definition.new(
          name: "burl_search",
          title: "Search notes",
          description: "Search the note database. mode \"text\" (default) is a " \
                       "full-text search over titles and bodies that takes PLAIN WORDS: " \
                       "a note must hold every word, whole and in any case, and nothing " \
                       "in the query is syntax -- \"zero-length\", \"AND\" and \"f(x)\" are " \
                       "searched for as written. A word ending in * matches as a prefix " \
                       "(pelic* finds pelicans); without the * a partial word matches " \
                       "nothing. \"regexp\" matches a regular expression against title " \
                       "and body; \"titles\" is a substring match on titles only. For " \
                       "filters, subtrees and any/all grouping use burl_search_query. " \
                       "Returns ids and titles — read a note with burl_note_read.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "query":{"type":"string","description":"Plain words in text mode, where nothing is syntax; a regular expression when mode is regexp; part of a title when mode is titles"},
               "mode":{"type":"string","enum":["text","regexp","titles"],"description":"Search strategy; defaults to text"},
               "limit":{"type":"integer","description":"Maximum results, default 20"},
               "archived":{"type":"boolean","description":"Include archived notes too. Default false: archived notes are settled, history-collapsed facts and a search leaves them out unless asked. When true they come back AFTER the live ones, each row flagged archived, with live_count and archived_count saying where the boundary is."}},
             "required":["query"]}
            JSON
        ),
        Definition.new(
          name: "burl_search_vocabulary",
          title: "List the filter vocabulary",
          description: "List the words burl_search_query's filters can be made of, each " \
                       "with how many tasks carry it -- the projects, contexts, key: pair " \
                       "keys, key:value pairs and priorities THIS file already uses, not " \
                       "a dictionary. It " \
                       "is the same list burl offers a person completing a filter, so " \
                       "asking this first is how a query is built out of words that exist " \
                       "rather than guessed. The count is the useful half: two tags that " \
                       "differ by a letter look identical in a list, and the one on forty " \
                       "tasks and the one on two do not. " \
                       "READ filter, NOT label: filter is the exact token to pass to " \
                       "burl_search_query (in its tag, pair or prio array). A pair_key " \
                       "filter is a WILDCARD -- due: matches every task carrying a due " \
                       "key, whatever its value -- and a pair_value is one whole pair, " \
                       "due:2026-09-12. filter is null only for an entry this tool did " \
                       "not build. label is how the word is written for a person: " \
                       "+project, @context, due: for a pair key, due:2026-09-12 for a " \
                       "pair value, (A) for a priority. name is the bare word without any " \
                       "of that, except for a pair value, where the value alone names no " \
                       "filter and name is the whole key:value. " \
                       "The population is every task in the file, done or not, in both " \
                       "task grammars -- a tag that only appears on finished work is still " \
                       "a word this file uses. Narrowing the tasks is the query's job, " \
                       "after a term is chosen. Most-used first; count is the full number " \
                       "of words matched, truncated says whether the listing was cut, and offset reaches the rest.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "family":{"type":"string","enum":#{FAMILY_ENUM},"description":"List only this family of word; omit for all five"},
               "limit":{"type":"integer","description":"Maximum words to list, 1-#{MAX_CHANGE_LIMIT}, default #{DEFAULT_VOCABULARY_LIMIT}. count is always the full total and truncated says whether the listing was cut"},
               "offset":{"type":"integer","description":"Where this page starts in the most-used-first list, 0 or greater, default 0; pass offset + limit for the next page while truncated is true. An offset past the end answers with an empty page and an honest count, not an error"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_search_query",
          title: "Run a structured search",
          description: "Run one structured search: text, tags, contexts, key:value pairs, " \
                       "priorities, which kinds of line to look at, which subtrees to look " \
                       "in, and any/all grouping. This is the engine behind burl's own " \
                       "search drawer -- burl_search is the older, simpler tool over " \
                       "titles and bodies, and this is the one that can filter. " \
                       "EXECUTED, NEVER STORED: nothing here writes, and no note appears " \
                       "in the database as a result of calling it. Ask " \
                       "burl_search_vocabulary first for the words this file actually " \
                       "uses. " \
                       "TWO ANSWERS, because a query asks two questions. notes lists the " \
                       "notes that matched, as {id, title}. tasks lists the TASK LINES that " \
                       "matched, in burl_task_list's row shape -- so a row here is " \
                       "addressed by the same note_id and line that burl_task_complete, " \
                       "burl_task_edit, burl_task_delete and burl_task_move take. A note " \
                       "whose task matched appears in BOTH lists: notes says which notes " \
                       "the query found, tasks says which of their lines did. A line only " \
                       "reaches tasks if it matched AS a task, which is what the default " \
                       "kinds do -- narrow kind to body alone and a task line that matches " \
                       "is a note hit with no row, because you asked about lines and not " \
                       "about tasks. " \
                       "EVERY FILTER VALUE IS A TOKEN, spelled the way burl's own saved " \
                       "views spell it, so a query run here can be kept as a view " \
                       "unchanged: tag takes +project or @context, pair takes key:value, " \
                       "prio takes (A), and a leading - excludes instead of requiring -- " \
                       "so \"-@home\" means not at home. The key says which member a token " \
                       "must be: prio:+work is rejected rather than quietly read as a tag. " \
                       "in takes +<stable_id> to search that note and everything under it, " \
                       "or -<stable_id> to exclude that subtree; a stable id names the " \
                       "same note after a sync, which a note id does not. " \
                       "HOW TERMS COMBINE: passed loosely in tag/pair/prio, terms of the " \
                       "same kind are OR'd and the kinds are AND'd -- two projects means " \
                       "either project, a project and a context means both. group is the " \
                       "explicit form for anything else: each group joins its own terms " \
                       "with any or all, and the groups are AND'd with each other. There " \
                       "is ONE level and no nesting, so an OR of ANDs cannot be expressed " \
                       "and is not silently approximated. " \
                       "kind chooses what the find text is compared against: titles, body " \
                       "(every line), tasks (task lines by their whole text) or tags (task " \
                       "lines by their +project and @context tokens only, so \"home\" " \
                       "finds +home and not \"buy home insurance\"). Omit for all four. " \
                       "QUESTIONS ARE A FIFTH KIND, NOT A DEFAULT: kind [\"questions\"] " \
                       "matches the heading line of every burl question (a heading ending " \
                       "{single} or {multi}), reported in lines with the reason questions. " \
                       "A question state narrows it, written as a group term: ?open keeps " \
                       "unanswered questions, ?done answered or invalid ones, and ?stale " \
                       "ones closed as stale -- e.g. group " \
                       "[{\"join\":\"all\",\"terms\":[\"?open\"]}]. tag, pair and prio reject " \
                       "a state term. A state term turns the questions kind on, as typing " \
                       "?open does in burl's search drawer, and query echoes kind:questions " \
                       "when it did. " \
                       "Tag, pair and priority filters always restrict to task lines " \
                       "whatever kind says, because they are task vocabulary. " \
                       "A query needs something to look for -- find, or at least one tag, " \
                       "pair, prio or group term. kind, in, match, case and lines narrow a " \
                       "search and are not one, so a call carrying only those is rejected " \
                       "rather than answered with an empty result you would read as " \
                       "\"nothing matches\". " \
                       "query echoes back what your arguments became, as the clause lines " \
                       "a saved view carries. searched and total say how many notes the " \
                       "scope let this look at out of how many the file holds, and skipped " \
                       "names a scope entry whose note is gone -- the search ran on what " \
                       "was left. widenings appear only when nothing matched: each is a " \
                       "relaxation that WAS RUN, with the hits it would really find. " \
                       "THE LISTINGS ARE burl_task_list's, FIELD FOR FIELD: notes is an " \
                       "object {count, offset, truncated, notes}, and the matched task " \
                       "lines arrive as the same two lists that tool answers with -- open " \
                       "and done, each {count, offset, truncated, tasks}, done carrying no " \
                       "rows and a requested false unless you pass include_done true. " \
                       "offset and limit page all three the same way, and fingerprint is " \
                       "the same guard: a digest of the task lines this call matched, " \
                       "comparable only between calls whose query arguments are identical. " \
                       "notes is the QUERY's answer and include_done does not narrow it, so " \
                       "a note whose only task hits are completed lines still appears there " \
                       "with no rows in open -- done.count is what explains that, and the " \
                       "drawer running the same query shows the same notes. The caps are on " \
                       "the listings and not on the search, so a row in open can name a note " \
                       "the cut notes list did not reach -- raise limit, page with offset, " \
                       "or narrow the query rather than reading that as an inconsistency. " \
                       "AND lines IS THE MATCHING TEXT ITSELF: the same envelope again, " \
                       "reporting how many body lines matched and carrying none of them " \
                       "until you pass include_lines true. A row is {note_id, line, text, " \
                       "reasons, heading, heading_level}, addressed by the same note_id and " \
                       "line every task tool takes, so a hit can be read and then edited " \
                       "with no second lookup. reasons is empty on a context line -- the " \
                       "lines argument decides how many of those sit either side of a hit. " \
                       "heading is the markdown heading the line sits under, from the " \
                       "parser rather than from a search for #, and it is null when there " \
                       "is none to name: before the first heading, or in a note that is " \
                       "not markdown.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "find":{"type":"string","description":"Text to look for; omit for a filters-only query"},
               "match":{"type":"string","enum":#{MATCH_ENUM},"description":"How find is compared: text (default) is a plain substring, #{SmartView::MATCH_REGEX} compiles it as a regular expression"},
               "case":{"type":"string","enum":#{CASE_ENUM},"description":"Whether find distinguishes case; defaults to #{SmartView::CASE_INSENSITIVE} for text and #{SmartView::CASE_SENSITIVE} for #{SmartView::MATCH_REGEX}"},
               "kind":{"type":"array","items":{"type":"string","enum":#{KIND_ENUM}},"description":"Which kinds of line find is compared against; omit for all four. An empty array is rejected"},
               "in":{"type":"array","items":{"type":"string"},"description":"Scope entries: +<stable_id> searches that note and its subtree, -<stable_id> excludes one. Omit to search the whole file"},
               "tag":{"type":"array","items":{"type":"string"},"description":"+project or @context tokens, a leading - to exclude. Same-kind tokens are OR'd"},
               "pair":{"type":"array","items":{"type":"string"},"description":"key:value tokens, e.g. due:2026-09-13, a leading - to exclude. due_before:YYYY-MM-DD and due_after:YYYY-MM-DD keep tasks whose due: day is strictly before or after that day (the day itself is excluded); give both for the days between. No ranges, no relative forms"},
               "prio":{"type":"array","items":{"type":"string"},"description":"Priority tokens written (A), a leading - to exclude"},
               "group":{"type":"array","description":"Explicit grouping: each group joins its own terms with any or all, and the groups are AND'd. One level, no nesting","items":{"type":"object","properties":{"join":{"type":"string","enum":#{JOIN_ENUM},"description":"any OR's this group's terms, all AND's them"},"terms":{"type":"array","items":{"type":"string"},"description":"Tokens in the same spelling as tag, pair and prio, or a question state: ?open, ?done or ?stale, which turns the questions kind on"}},"required":["join"]}},
               "lines":{"type":"integer","description":"Context lines reported around a hit, #{Search::MIN_CONTEXT_LINES}-#{Search::MAX_CONTEXT_LINES}, default #{Search::DEFAULT_CONTEXT_LINES}"},
               "include_done":{"type":"boolean","description":"true makes the done list carry rows as well as its count; default false, which still reports done.count -- and leaves a completed task's line out of lines too, counted in lines.done_count, so the two lists agree. Same rule as burl_task_list"},
               "archived":{"type":"boolean","description":"Include archived notes too. Default false: archived notes are settled, history-collapsed facts and a query leaves them out unless asked. When true they come back AFTER the live ones, each row flagged archived, with archived_count and archived_band saying where the boundary is and whether to draw one"},
               "include_lines":{"type":"boolean","description":"true makes the lines list carry rows as well as its count; default false, which still reports lines.count. A row is {note_id, line, text, reasons, heading, heading_level} -- the matching body lines themselves, plus the context lines the lines argument asks for"},
               "offset":{"type":"integer","description":"Where the page starts within each of notes, open and done, 0 or greater, default 0. Compare fingerprint across pages: it is a digest of the matched task lines, and a change means the population moved and the pages no longer partition"},
               "limit":{"type":"integer","description":"Maximum notes and maximum tasks per page, 1-#{MAX_CHANGE_LIMIT}, default #{DEFAULT_TASK_LIMIT}. Each listing's count is always the full total it matched"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_view_run",
          title: "Run a saved view",
          description: "Run a saved view -- a note the person kept a search as -- and " \
                       "answer in burl_search_query's shape: notes as {id, title}, tasks " \
                       "in burl_task_list's row shape, query as the clause lines the view " \
                       "carries, plus searched, total, skipped and widenings. Everything " \
                       "burl_search_query's description says about those fields is true " \
                       "here; the difference is where the query came from. " \
                       "A view is hidden from burl_tree and from every search, so a view " \
                       "never appears in its own results and burl_search will not find " \
                       "one. The person who made it is how you learn its id, or " \
                       "burl_note_read on an id you already have. " \
                       "READ unsupported BEFORE TRUSTING THE RESULT. It lists the lines " \
                       "of this view that this build could not read, each with its line " \
                       "number, its exact text and whether the key was unknown " \
                       "(unknown_key) or the key was known and its value would not parse " \
                       "(unreadable_value). Those lines are KEPT in the note and were NOT " \
                       "applied, so a non-empty unsupported means the search that ran is " \
                       "narrower or wider than the view asks for. Never rewrite the view " \
                       "to remove them -- they are the person's text and may be a clause " \
                       "a newer burl understands. " \
                       "runnable false means the view has no find text and no tag, pair " \
                       "or priority term, so nothing ran and every count is zero for that " \
                       "reason rather than because nothing matched. Read it with " \
                       "unsupported: a view whose only real clause failed to parse comes " \
                       "back exactly that way. " \
                       "This only reads. It does not edit the view, and the tasks it " \
                       "returns are addressed the same way burl_task_list's are, so the " \
                       "task tools act on them directly.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"The saved view's note id; a note of any other format is rejected"},
               "include_done":{"type":"boolean","description":"true makes the done list carry rows as well as its count; default false, which still reports done.count -- and leaves a completed task's line out of lines too, counted in lines.done_count, so the two lists agree. Same rule as burl_task_list"},
               "include_lines":{"type":"boolean","description":"true makes the lines list carry rows as well as its count; default false, which still reports lines.count. A row is {note_id, line, text, reasons, heading, heading_level} -- the matching body lines themselves, plus the context lines the lines argument asks for"},
               "offset":{"type":"integer","description":"Where the page starts within each of notes, open and done, 0 or greater, default 0. Compare fingerprint across pages: it is a digest of the matched task lines, and a change means the population moved and the pages no longer partition"},
               "limit":{"type":"integer","description":"Maximum notes and maximum tasks per page, 1-#{MAX_CHANGE_LIMIT}, default #{DEFAULT_TASK_LIMIT}. Each listing's count is always the full total it matched"}},
             "required":["id"]}
            JSON
        ),
        Definition.new(
          name: "burl_view_create",
          title: "Keep a search as a view",
          description: "Keep a query as a saved view: a note the person can open again, " \
                       "which travels with the file and appears on their other machines. " \
                       "ONLY WHEN A PERSON HAS ASKED FOR A SLICE TO BE KEPT. This is not " \
                       "the tool for running a query -- burl_search_query is, it executes " \
                       "and stores nothing, and it is what you use when you need a slice " \
                       "for one answer. Saving a view puts a permanent note in somebody " \
                       "else's notebook, so it is a thing you do because they asked, not " \
                       "because it would be convenient to have it later. " \
                       "It takes exactly burl_search_query's filter arguments, in the same " \
                       "spelling, so a query you ran and they liked is kept by repeating " \
                       "the same call here. " \
                       "The view is created at the ROOT, which is not a choice -- where a " \
                       "kept view lives is a property of the feature, and this is the same " \
                       "note burl makes when somebody keeps a search from its own search " \
                       "drawer. Pass title if the person named it; omit it and the view " \
                       "gets the name burl would have given it, which is the word SEARCH " \
                       "followed by the query's own subject. " \
                       "A query that asks nothing is rejected, because a stored view " \
                       "holding only kind, in, case, match or lines answers nothing every " \
                       "time it is opened. A group with no terms is not kept either -- it " \
                       "is a row nobody filled. The query field in the answer is what was " \
                       "actually written, so read it rather than assuming. " \
                       "Run one with burl_view_run. There is no tool here that edits or " \
                       "deletes a view: both are the person's to do in burl.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "title":{"type":"string","description":"What the person called it; omit for the name burl would give it. Must not be blank"},
               "find":{"type":"string","description":"Text to look for; omit for a filters-only view"},
               "match":{"type":"string","enum":#{MATCH_ENUM},"description":"How find is compared: text (default) is a plain substring, #{SmartView::MATCH_REGEX} compiles it as a regular expression"},
               "case":{"type":"string","enum":#{CASE_ENUM},"description":"Whether find distinguishes case; defaults to #{SmartView::CASE_INSENSITIVE} for text and #{SmartView::CASE_SENSITIVE} for #{SmartView::MATCH_REGEX}"},
               "kind":{"type":"array","items":{"type":"string","enum":#{KIND_ENUM}},"description":"Which kinds of line find is compared against; omit for all four"},
               "in":{"type":"array","items":{"type":"string"},"description":"Scope entries: +<stable_id> searches that note and its subtree, -<stable_id> excludes one"},
               "tag":{"type":"array","items":{"type":"string"},"description":"+project or @context tokens, a leading - to exclude"},
               "pair":{"type":"array","items":{"type":"string"},"description":"key:value tokens, e.g. due:2026-09-13, a leading - to exclude. due_before:YYYY-MM-DD and due_after:YYYY-MM-DD keep tasks whose due: day is strictly before or after that day (the day itself is excluded); give both for the days between. No ranges, no relative forms"},
               "prio":{"type":"array","items":{"type":"string"},"description":"Priority tokens written (A), a leading - to exclude"},
               "group":{"type":"array","description":"Explicit grouping: each group joins its own terms with any or all, and the groups are AND'd. One level, no nesting","items":{"type":"object","properties":{"join":{"type":"string","enum":#{JOIN_ENUM},"description":"any OR's this group's terms, all AND's them"},"terms":{"type":"array","items":{"type":"string"},"description":"Tokens in the same spelling as tag, pair and prio, or a question state: ?open, ?done or ?stale, which turns the questions kind on"}},"required":["join"]}},
               "lines":{"type":"integer","description":"Context lines the view reports around a hit, #{Search::MIN_CONTEXT_LINES}-#{Search::MAX_CONTEXT_LINES}, default #{Search::DEFAULT_CONTEXT_LINES}"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_guidance_read",
          title: "Read the guidance that governs a note",
          description: "Every ancestor's guidance for this note, outermost first, as " \
                       "one text. Guidance is instructions you are expected to follow, " \
                       "so it is inert until a person on this machine accepts it. " \
                       "complete:false means a level inside the span has NOT been " \
                       "accepted, and then there is no text at all -- not even the " \
                       "levels that were accepted. That is deliberate: the outer " \
                       "levels are where prohibitions live, so a partial cascade is " \
                       "different guidance rather than less of it. Say which note is " \
                       "blocked and ask the person to accept it; you cannot accept it " \
                       "yourself and no tool here can. stopped_at names the note that " \
                       "declared the cascade stops with it, when one did.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"}},
             "required":["id"]}
            JSON
        ),
        Definition.new(
          name: "burl_guidance_write",
          title: "Replace a note's guidance",
          description: "Set the guidance a note carries, as lines. Writing guidance is " \
                       "allowed; accepting it is not. The write moves the guidance's " \
                       "content hash, so whatever this machine had accepted stops " \
                       "matching and the guidance is inert until a person accepts it " \
                       "again -- the reply always says accepted:false for that reason. " \
                       "Guidance cascades to every descendant, so writing it high in " \
                       "the tree governs a lot: say what you are adding and where.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "lines":{"type":"array","items":{"type":"string"},"description":"The guidance, one line per element. Replaces whatever was there"}},
             "required":["id","lines"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_read",
          title: "Read a note",
          description: "Read one note in full, including its body text. The hash it " \
                       "returns names the exact version you read: pass it back as " \
                       "burl_note_set_body's base and your rewrite is merged with " \
                       "anything written in between instead of replacing it. " \
                       "blocks lists this body's line ids IN ORDER, and by default it " \
                       "is those ids and nothing else -- an array of strings that " \
                       "lines up one-for-one with body split on newlines, because " \
                       "that split is exactly how the note is stored. Pass an id back " \
                       "in burl_note_set_body's lines argument, or to " \
                       "burl_note_set_line, to say which line you mean instead of " \
                       "replacing the whole body. You do NOT need blocks:\"full\" to " \
                       "write a line: zip the ids with body's lines. " \
                       "Ask for \"full\" only when you want each line's text repeated " \
                       "beside its id, and pass false to leave blocks out entirely -- " \
                       "on a large note that is the difference between an answer and " \
                       "a result your client rejects for being too big. " \
                       "write_conflicts counts the lines of this note already waiting " \
                       "on the owner's decision; a non-zero count means somebody is " \
                       "owed an answer about text in it, so say so rather than writing " \
                       "the note again. " \
                       "unreadable appears only when this note's stored version is " \
                       "damaged and cannot be read: the text is still right, but a write " \
                       "sending this hash as base is rejected, so say so; " \
                       "burl_note_append rewrites it. Then guidance.own may be true with " \
                       "guidance.hash null: the note has guidance of its own that cannot " \
                       "be read, and burl_guidance_read says it is blocked. " \
                       "A BIG NOTE COMES BACK ONE PAGE AT A TIME AND YOU MUST CHECK next. " \
                       "body is this page's text, blocks is this page's ids, from is the " \
                       "0-based line the page starts at, and line_count is how many lines " \
                       "the whole note has. next is ALWAYS PRESENT: null means you have " \
                       "the whole note, and any other value is a cursor to pass back, " \
                       "unchanged, as after for the following page. A note that fits comes " \
                       "back whole with next null, so a small note behaves exactly as it " \
                       "always did. Reading body and ignoring next on a large note gives " \
                       "you a PREFIX that looks like a whole note. EVERY PAGE OF ONE READ " \
                       "IS THE SAME VERSION: the cursor carries the version the first page " \
                       "came from, every later page is cut from it, and every page's hash " \
                       "is that version, so the pages joined in order are one body and " \
                       "hash is what burl_note_set_body takes as base for it. current_hash " \
                       "is the note's live version: when it differs from hash, somebody " \
                       "changed the note since your first page, and a write with hash as " \
                       "base merges with their change rather than undoing it. A read whose " \
                       "version can no longer be read is rejected and you must start again " \
                       "without after. " \
                       "MEMO: a first page (no after) may carry memo {remarks, new_remarks, " \
                       "open_questions, new_answers}, so you can decide whether to read the " \
                       "margin or the answers. remarks counts what burl_annotation_list " \
                       "returns for this note by default; new_remarks is how many of them " \
                       "this session has not been shown by burl_annotation_list, which marks " \
                       "the remarks it returns as seen. open_questions counts unanswered " \
                       "questions; new_answers counts answered ones whose answer this " \
                       "session has not read through burl_question_answers, which marks them " \
                       "seen, and a changed answer is new again. A question closed as stale " \
                       "is neither open nor a new answer. memo is left out when all four " \
                       "are 0.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "blocks":{"type":["string","boolean"],"enum":["full","ids",false],"description":"How much of blocks to return: \\"ids\\" (the default) is the line ids in order, \\"full\\" repeats each line's text beside its id, false omits the field. Ids alone are enough to address a line for writing"},
               "after":{"type":"string","description":"The next the previous page gave you, passed back unchanged. Omit for the first page. It names a line and the version the read began from, so the page continues that version whatever has been written since; a bare line id is rejected, because it cannot say which version you were reading"},
               "limit":{"type":"integer","description":"At most this many lines in the page, 1-#{MAX_CHANGE_LIMIT}. Fewer come back when the page would otherwise be too large to send, which is the usual case on a big note: the byte budget is what bounds a page and this is only a cap"},
               "section":{"type":"string","description":"Markdown notes only: read just this heading's section -- the heading and every line before the next heading of the same or a higher level. Name it by its text as the note spells it (\\"Slices\\"), with its #s (\\"## Slices\\", which also fixes the level), or by the heading line's stable_id. A missing or ambiguous heading is rejected, listing the candidates and their ids. The answer adds section {heading, level, first, last}; from and line_count stay the whole note's, and next is null at the section's end"}},
             "required":["id"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_grep",
          title: "Find lines in a note",
          description: "Find the lines of one note that contain pattern, each shown with " \
                       "context lines above and below (2 by default), so you can confirm " \
                       "the spot and then write after the right line -- " \
                       "burl_note_insert_lines' after takes a stable_id from here. Works on " \
                       "every note format, todo.txt included.\n\n" \
                       "pattern is PLAIN TEXT, matched anywhere in a line, unless you pass " \
                       "regex: true; then it is a regular expression (PCRE2), and one that " \
                       "does not compile is rejected with the reason and nothing searched. " \
                       "case is burl_search's: \"insensitive\" by default for text, " \
                       "\"sensitive\" by default for a regex. A grep that costs more than " \
                       "2 seconds of matching -- a regex that backtracks, on long lines -- " \
                       "is rejected as too expensive rather than left to run.\n\n" \
                       "The answer is hunks: matches whose context touches share one, as " \
                       "grep's do, and every line in a hunk is {line, stable_id, text}, " \
                       "line being its 0-based number in the note. No match is an empty " \
                       "hunks list, not an error. hash names the version these ids are " \
                       "from: pass it as base when you write. match_count counts every " \
                       "match from the cursor on. A large result comes back a page at a " \
                       "time, and a hunk may carry on at the top of the next page: " \
                       "next is ALWAYS PRESENT, null when you have every match, and " \
                       "otherwise a line id to pass back as after for the next page.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "pattern":{"type":"string","description":"The text to find, as written; a regular expression only when regex is true"},
               "context":{"type":"integer","description":"Lines shown above and below each match, 0-#{MAX_GREP_CONTEXT}, default 2"},
               "case":{"type":"string","enum":#{CASE_ENUM},"description":"Whether case matters; defaults to #{SmartView::CASE_INSENSITIVE} for text and #{SmartView::CASE_SENSITIVE} for a regex, as burl_search's does"},
               "regex":{"type":"boolean","description":"true makes pattern a regular expression (PCRE2). Default false: plain text"},
               "after":{"type":"string","description":"Resume after this line id, which is what next gave you. Omit for the first page"}},
             "required":["id","pattern"]}
            JSON
        ),
        Definition.new(
          name: "burl_tree",
          title: "List the note tree",
          description: "List notes as a flat array of {id, parent_id, title, format}, " \
                       "without bodies — build the tree from parent_id. With no id, " \
                       "returns every note; with an id, that note and its descendants.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Root note to list from; omit for the whole database"},
               "depth":{"type":"integer","description":"How many levels below the root to include; omit for all"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_backlinks",
          title: "Notes linking to this one",
          description: "Every note whose body contains a [[Wiki link]] resolving to this note.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"id":{"type":"integer","description":"Note id"}},
             "required":["id"]}
            JSON
        ),
        Definition.new(
          name: "burl_links_out",
          title: "Notes this one links to",
          description: "Every note this note's body links to with a [[Wiki link]]. " \
                       "Links that resolve to no note are not listed here — " \
                       "burl_links_graph reports those as shadow edges.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"id":{"type":"integer","description":"Note id"}},
             "required":["id"]}
            JSON
        ),
        Definition.new(
          name: "burl_ancestors",
          title: "Path to a note",
          description: "The path to a note: every ancestor from the root down, " \
                       "ending with the note itself.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"id":{"type":"integer","description":"Note id"}},
             "required":["id"]}
            JSON
        ),
        Definition.new(
          name: "burl_links_graph",
          title: "The graph over tree and links",
          description: "Containment and association in one graph, so one call shows " \
                       "where a note sits. Returns nodes plus labeled edges of three " \
                       "kinds, with src/dst naming node stable_ids: \"tree\" (parent " \
                       "to child, derived from parent_id, with the 0-based sibling " \
                       "ordinal in reading order), \"link\" (a [[Wiki link]] resolved " \
                       "to an existing note), and \"shadow\" (a [[Wiki link]] whose " \
                       "target has no note yet — dst is a virtual note with a derived " \
                       "stable id, virtual true and a null numeric id; it is not " \
                       "readable, and writing a note with that title is what makes it " \
                       "real). Real nodes carry the numeric id the other tools take. " \
                       "With no id, the whole database; with an id, everything within " \
                       "depth hops of that note along any edge in either direction, " \
                       "plus its ancestors.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note to centre the graph on; omit for the whole database"},
               "depth":{"type":"integer","description":"How many hops from the centre to include, following any edge kind in either direction; omit for all"},
               "limit":{"type":"integer","description":"Maximum edges to list, 1-2000, default 200. node_count and edge_count are always the full totals, and truncated says whether the edge listing was cut; nodes are never cut"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_note_create",
          title: "Create a note",
          description: "Create a note as the last child of parent_id, or as a new root " \
                       "note when parent_id is omitted. Bodies are markdown unless told " \
                       "otherwise, and [[Wiki links]] written in the body become real " \
                       "links immediately. A code note is a whole source file rather " \
                       "than prose quoting one: give it an extension and the body is " \
                       "highlighted as that language, with no fences around it.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "title":{"type":"string","description":"Note title; also what [[Wiki links]] elsewhere match against"},
               "parent_id":{"type":"integer","description":"Parent note; omit to create a root note"},
               "body":{"type":"string","description":"Initial body text"},
               "format":{"type":"string","enum":#{FORMAT_ENUM},"description":"How the body is read; defaults to markdown"},
               "extension":{"type":"string","description":"File extension for a code note, e.g. .cr or .py; selects the highlighting"}},
             "required":["title"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_set_body",
          title: "Replace a note's body",
          description: "Replace a note's entire body text. Read the note first — this " \
                       "discards whatever was there. To add to a note, use burl_note_append.\n\n" \
                       "Pass exactly one of base or force, always. base is the hash " \
                       "burl_note_read returned for the version you edited, and the write " \
                       "is three-way merged against anything that landed in between, using " \
                       "the same merge burl's own editor uses: a line only the other writer " \
                       "changed keeps their version, a line only you changed keeps yours, " \
                       "and a genuine collision keeps the version the person at the screen " \
                       "has. The result reports merge.diverged; when that is true the note " \
                       "spells lines your body does not, so read the note again before you " \
                       "write to it a second time — the result says that the note moved, " \
                       "it does not carry the note's new text. force: true is for a write " \
                       "that read nothing, and it never replaces a line that has text: that " \
                       "line keeps its text and yours is filed as a proposal the owner picks " \
                       "(merge.conflicts, merge.awaiting_resolution true), an empty line " \
                       "takes your text, and a line you drop or blank that has text stays " \
                       "(merge.diverged). The note afterwards is not the body you sent, so " \
                       "read it again. base is what you want almost always. A base the " \
                       "database has since compacted away is rejected rather than " \
                       "downgraded to a forced write.\n\n" \
                       "merge.awaiting_resolution true means a collision was queued for a " \
                       "person: your version of those lines is not in the note, it is " \
                       "parked in this file's conflict queue with a mark in the owner's " \
                       "editor until they answer it, and merge.conflicts says how many. " \
                       "Stop and tell them rather than writing the note again — a second " \
                       "write is how that decision gets taken away from them.\n\n" \
                       "Pass exactly one of body or lines, always. body replaces the whole " \
                       "text as one string; with base, the merge still has to guess which " \
                       "of your lines is which existing line, by position, so a line " \
                       "inserted or removed partway through can mislabel every line after " \
                       "it. lines names each line explicitly instead: an array of " \
                       "{stable_id, text}, where stable_id is what burl_note_read's own " \
                       "blocks field returned for that line. Omit stable_id on a line to " \
                       "make it new — this is never inferred from matching text, so two " \
                       "identical lines are never silently treated as one; give the id " \
                       "when you mean \"this is still that line\" and leave it out " \
                       "otherwise. An id burl_note_read did not just show you for this " \
                       "note — most plausibly one copied from a different note's read — " \
                       "is rejected rather than guessed at.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "body":{"type":"string","description":"The new body as one string, replacing the old one entirely. Exactly one of body or lines is required."},
               "lines":{"type":"array","description":"The new body as one entry per line: {stable_id, text}. stable_id from burl_note_read's blocks field names an existing line to keep; omitted, the line is new. Exactly one of body or lines is required.","items":{"type":"object","properties":{"stable_id":{"type":"string","description":"An id from burl_note_read's blocks field; omit to make this a new line"},"text":{"type":"string","description":"This line's text"}},"required":["text"]}},
               "base":{"type":"string","description":"The hash burl_note_read returned for the version this write was edited from — the write is merged with concurrent writes. Exactly one of base or force is required."},
               "force":{"type":"boolean","description":"true writes with no base: a line that has text keeps it and your version is filed as a proposal for the owner. Exactly one of base or force is required."}},
             "required":["id"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_set_line",
          title: "Replace one line of a note",
          description: "Replace a single line of a note, named by the stable_id " \
                       "burl_note_read gave it. Prefer this over burl_note_set_body " \
                       "whenever you are changing one line or a few: set_body makes you " \
                       "send the whole note back to change any of it, and on a long note " \
                       "that is far more text than the edit.\n\n" \
                       "Pass exactly one of base or force, always, and they mean what " \
                       "they mean on burl_note_set_body. base is the hash burl_note_read " \
                       "returned for the version you took the stable_id from, and the " \
                       "write is three-way merged against anything that landed in " \
                       "between. force: true is for a write that read nothing: if the line " \
                       "has text its text stays and yours is filed as a proposal for the " \
                       "owner to pick (merge.awaiting_resolution true), and only an empty " \
                       "line takes it. Use base unless you cannot name a version.\n\n" \
                       "merge.diverged true means the note now spells lines your edit did " \
                       "not, so read the note again before writing to it a second time; " \
                       "the result does not carry the note's text. " \
                       "merge.awaiting_resolution true means a collision was queued for a " \
                       "person and your version of that line is not in the note — stop " \
                       "and tell them rather than writing again.\n\n" \
                       "stable_id must name a line of the version you are editing. Ids " \
                       "are unique across the whole database, so one copied from another " \
                       "note's read is rejected rather than guessed at. text is one line: " \
                       "to add lines use burl_note_insert_lines, and to replace or " \
                       "delete several use burl_note_replace_lines.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "stable_id":{"type":"string","description":"The id of the line to replace, from burl_note_read's blocks field for this note"},
               "text":{"type":"string","description":"This line's new text. One line — no newlines."},
               "base":{"type":"string","description":"The hash burl_note_read returned for the version this edit was made against — the write is merged with concurrent writes. Exactly one of base or force is required."},
               "force":{"type":"boolean","description":"true writes with no base: a line that has text keeps it and your version is filed as a proposal for the owner. Exactly one of base or force is required."}},
             "required":["id","stable_id","text"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_insert_lines",
          title: "Insert lines into a note",
          description: "Insert one or more lines after a line of a note, named by the " \
                       "stable_id burl_note_read gave it, or at the top when after is " \
                       "omitted. You send only the new lines, never the rest of the " \
                       "note.\n\n" \
                       "base and force mean what they mean on burl_note_set_line: pass " \
                       "exactly one, and use base (the hash of the read you took after " \
                       "from) unless you mean to throw away concurrent edits. Text " \
                       "somebody else wrote between your read and this insert survives " \
                       "it.\n\n" \
                       "after must still be a line of the note when you write. A line " \
                       "deleted or rewritten since your read is rejected, naming it, and " \
                       "nothing is inserted: read again and pick the line from that " \
                       "read. Each entry of lines is one line, with no newlines.\n\n" \
                       "In a markdown note, under names a heading instead of a line: the " \
                       "lines go at the end of its section, after its last line that is " \
                       "not blank: the blank before the next heading is layout, not " \
                       "content, and stays where it is. A long plan gains a section's " \
                       "new lines in one call without reading it. It is named as burl_note_read's section is, " \
                       "and a missing or ambiguous heading is rejected, listing the " \
                       "candidates with their ids, with nothing written. Pass after or " \
                       "under, not both.\n\n" \
                       "The answer is burl_note_set_line's: the note's hash and the " \
                       "merge verdict, not its text. merge.diverged true means read " \
                       "again before writing to the note a second time.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "after":{"type":"string","description":"The id of the line to insert after, from burl_note_read's blocks field for this note. Omit (with under omitted too) to insert at the top."},
               "under":{"type":"string","description":"Markdown notes only, instead of after: a heading, by its text, with its #s, or by its line's stable_id. The lines go at the end of that heading's section."},
               "lines":{"type":"array","items":{"type":"string"},"description":"The lines to insert, in order, one string per line. At least one; no newlines."},
               "base":{"type":"string","description":"The hash burl_note_read returned for the version you took after from — the write is merged with concurrent writes. Exactly one of base or force is required."},
               "force":{"type":"boolean","description":"true writes with no base: a line that has text keeps it and your version is filed as a proposal for the owner. Exactly one of base or force is required."}},
             "required":["id","lines"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_replace_lines",
          title: "Replace or delete a run of lines",
          description: "Replace the lines from one line to another, inclusive, both " \
                       "named by the stable_ids burl_note_read gave them, with new " \
                       "lines; send no lines to delete the run. Rewrite a paragraph or " \
                       "delete a section without sending the rest of the note.\n\n" \
                       "base and force mean what they mean on burl_note_set_line: pass " \
                       "exactly one, and use base (the hash of the read you took from " \
                       "and to from) unless you mean to throw away concurrent edits. " \
                       "Text somebody else wrote outside the run survives. A line in " \
                       "the run that somebody else changed since your read survives " \
                       "too, beside your replacement, because a deletion never wins " \
                       "over an edit: read again if merge.diverged is true.\n\n" \
                       "to must not come before from; pass the same id as both for one " \
                       "line. Each entry of lines is one line, with no newlines. The " \
                       "answer is burl_note_set_line's: the hash and the merge verdict, " \
                       "not the note's text.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "from":{"type":"string","description":"The id of the run's first line, from burl_note_read's blocks field for this note"},
               "to":{"type":"string","description":"The id of the run's last line; the same as from for one line"},
               "lines":{"type":"array","items":{"type":"string"},"description":"The lines that replace the run, in order, one string per line. Empty deletes the run; no newlines."},
               "base":{"type":"string","description":"The hash burl_note_read returned for the version you took from and to from — the write is merged with concurrent writes. Exactly one of base or force is required."},
               "force":{"type":"boolean","description":"true writes with no base: a line that has text keeps it and your version is filed as a proposal for the owner. Exactly one of base or force is required."}},
             "required":["id","from","to","lines"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_append",
          title: "Append to a note",
          description: "Add text to the end of a note's body, separated from what is " \
                       "already there by one blank line. Nothing above the new text is " \
                       "read or rewritten, so this is safe while somebody else edits the " \
                       "same note: their change and yours both survive, which " \
                       "burl_note_set_body cannot promise because it replaces the " \
                       "whole body.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "text":{"type":"string","description":"Text to add at the end of the body"}},
             "required":["id","text"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_move",
          title: "Move a note",
          description: "Reparent a note, with its whole subtree. Omit parent_id to make " \
                       "it a root note. Without after_id it becomes the last child; with " \
                       "after_id it is placed directly after that sibling. Moving a note " \
                       "under its own descendant is rejected, and so is moving one into the " \
                       "Archive section or under an archived note: burl_note_archive is the " \
                       "way in.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note to move"},
               "parent_id":{"type":"integer","description":"New parent; omit to move to the root"},
               "after_id":{"type":"integer","description":"Sibling to place this note after; omit to append last"}},
             "required":["id"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_set_format",
          title: "Change how a note is read",
          description: "Change a note's format. Body text is never rewritten in any " \
                       "direction -- no fences are added or stripped when a note becomes " \
                       "code, and rich-text styling is kept -- so switching away and back " \
                       "is lossless. Pass extension alongside a code format to say which " \
                       "language; pass it as null to clear it, or omit it to leave it " \
                       "alone.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "format":{"type":"string","enum":#{FORMAT_ENUM},"description":"How the body should be read"},
               "extension":{"type":"string","description":"File extension for a code note, e.g. .cr or .py; null clears it, omitted leaves it unchanged"}},
             "required":["id","format"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_delete",
          title: "Delete a note and its subtree",
          description: "Delete a note AND every note beneath it. Returns every deleted " \
                       "row; pass that array straight to burl_note_restore to undo it. " \
                       "That payload is the only undo — keep it if there is any doubt.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"id":{"type":"integer","description":"Note to delete, along with its descendants"}},
             "required":["id"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_restore",
          title: "Undo a delete",
          description: "Reinsert notes returned by burl_note_delete, with their original " \
                       "ids, parents, bodies and styling. Pass the whole payload back " \
                       "exactly as it came, both arrays, in the same order. A live note " \
                       "whose parent has been archived since is rejected, and then nothing " \
                       "is restored.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "notes":{"type":"array","description":"The notes array from burl_note_delete, unmodified","items":{"type":"object"}},
               "blocks":{"type":"array","description":"The blocks array from burl_note_delete, unmodified. Leaving it out still restores the text, but the notes come back with new line identities","items":{"type":"object"}}},
             "required":["notes"]}
            JSON
        ),
        Definition.new(
          name: "burl_attachment_list",
          title: "List a note's attachments",
          description: "Every file attached to a note, with its filename, size and mime " \
                       "type. kind is \"sqlar\" or \"chunked\" when the bytes live inside " \
                       "the .burl (embedded is true), or \"shortcut\" when burl only " \
                       "recorded a path to a file elsewhere on disk. Attachments appear " \
                       "nowhere else — not in a body, not in burl_note_read — so this is " \
                       "the only way to see that a note has any. presence is \"present\" " \
                       "or \"absent\": absent means this .burl was exported without its " \
                       "attachment bytes and carries only a handle — the name, the size " \
                       "and content_hash, a SHA-256 naming the bytes. An absent " \
                       "attachment is intact and light, not damaged; its bytes are in " \
                       "whichever database it was exported from.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"note_id":{"type":"integer","description":"Note whose attachments to list"}},
             "required":["note_id"]}
            JSON
        ),
        Definition.new(
          name: "burl_attachment_add",
          title: "Attach a file to a note",
          description: "Attach a file from disk to a note. The path is read on the " \
                       "machine running this server, which is the machine holding the " \
                       "database — not wherever the file came up in conversation. Files " \
                       "at or below link_threshold_mb (50 by default) are copied into the " \
                       ".burl itself; a larger one is recorded as a shortcut to its path, " \
                       "which is never read or copied and stops working if that file is " \
                       "later moved or deleted. The result says which of the two happened. " \
                       "A note cannot hold two attachments with the same filename.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Note to attach the file to"},
               "path":{"type":"string","description":"Path to the file, on the machine holding the database"},
               "filename":{"type":"string","description":"Name to store it under; defaults to the file's own basename"},
               "mime":{"type":"string","description":"Mime type, e.g. image/png; omit if unknown"},
               "link_threshold_mb":{"type":"integer","description":"Files larger than this many MiB are linked instead of copied in; 1-64, default 50"}},
             "required":["note_id","path"]}
            JSON
        ),
        Definition.new(
          name: "burl_attachment_delete",
          title: "Detach a file from a note",
          description: "Detach one file, named by the filename burl_attachment_list " \
                       "reports. THIS CANNOT BE UNDONE: unlike burl_note_delete it hands " \
                       "back no bytes to put again, so an embedded attachment is gone from " \
                       "the database for good. Detaching a shortcut deletes only burl's " \
                       "record of the path — the file itself is left alone. Deleting an " \
                       "absent attachment throws away the handle, which is the only thing " \
                       "naming the bytes it stands for; nothing here can put one back. " \
                       "Pass kind only to choose between two attachments sharing one " \
                       "filename.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Note the attachment belongs to"},
               "filename":{"type":"string","description":"Filename exactly as burl_attachment_list reports it"},
               "kind":{"type":"string","enum":["sqlar","chunked","shortcut"],"description":"Only needed when one note has two attachments with the same filename"}},
             "required":["note_id","filename"]}
            JSON
        ),
        # The task tools. No schema has a `format` property and none
        # should grow one: which formats hold tasks is not a choice, it
        # is the pair of values `Tasks::FORMAT` and
        # `Tasks::MARKDOWN_FORMAT` name, and they are interpolated into
        # the prose below rather than typed out so that a format renamed
        # under this file cannot leave a description lying about which
        # notes hold tasks.
        Definition.new(
          name: "burl_task_list",
          title: "List tasks",
          description: "List tasks, each with the note id and line index that address it -- " \
                       "burl_task_complete, burl_task_edit, burl_task_delete and " \
                       "burl_task_move take exactly " \
                       "that pair -- and a " \
                       "source saying which grammar it was read with. Tasks live in two note " \
                       "formats: every non-blank line of a #{Tasks::FORMAT} note, and every GFM " \
                       "checkbox item (- [ ] / - [x], nested ones included) of a " \
                       "#{Tasks::MARKDOWN_FORMAT} note -- a checkbox inside a code block is " \
                       "text, not a task. A #{Tasks::FORMAT} task reports every key:value pair " \
                       "its line carries in pairs, one value per key (due included; it keeps " \
                       "its own field too). A #{Tasks::MARKDOWN_FORMAT} checkbox item reports " \
                       "those fields only once burl has written its line: such a line holds a " \
                       "whole #{Tasks::FORMAT} line behind its \"- [ ] \", creation date first " \
                       "(a ticked one: \"- [x] <completed> <created> text\", the box being its " \
                       "done mark in place of the \"x \"), and adopted true says so. An item " \
                       "burl has never written is prose with " \
                       "a box on it -- adopted false, pairs empty, every #{Tasks::FORMAT} field " \
                       "null -- because +project, @context and due: are #{Tasks::FORMAT} " \
                       "vocabulary and in markdown prose they are ordinary words. " \
                       "INDENTATION IS STRUCTURE: a task indented under another is its " \
                       "subtask, and burl preserves leading whitespace byte for byte -- so " \
                       "never strip or normalise it. depth is how many tasks this one is " \
                       "nested under and parent_line is the line of the task it sits under " \
                       "(null at the top level), addressed exactly as line is. children and " \
                       "open_children count the tasks nested directly under this one and how " \
                       "many of those are not done, which is what makes a parent with " \
                       "unfinished subtasks visible: burl reports that and never declines to " \
                       "complete such a task. Read the structure from these fields rather " \
                       "than by measuring raw: raw carries the literal indent and text does " \
                       "not, and the rule for what an indent means differs per grammar -- " \
                       "#{Tasks::FORMAT} counts indent columns with tabs at every fourth, " \
                       "#{Tasks::MARKDOWN_FORMAT} uses the list nesting the markdown parser " \
                       "found. " \
                       "Filters combine, and matching is exact including case: project and " \
                       "context name the tag without its + or @ sigil. The project, context " \
                       "and due_before filters therefore match #{Tasks::FORMAT} tasks and " \
                       "adopted #{Tasks::MARKDOWN_FORMAT} ones, never an unadopted item. " \
                       "Filters never change the nesting fields: they are " \
                       "read from the whole note, so parent_line can name a task a filter " \
                       "dropped and open_children can count one. " \
                       "line counts every line of the note, blank ones included, " \
                       "so it is not a position in this list; a markdown item that wraps over " \
                       "several lines is addressed at the line carrying its checkbox. " \
                       "THE ANSWER IS TWO LISTS: open and done, each an object with its own " \
                       "count (every matching task, not just the ones sent), offset, tasks " \
                       "and truncated (true when offset + tasks.size is less than count, so " \
                       "there is more to page through). BY DEFAULT THE DONE LIST CARRIES NO " \
                       "ROWS -- it reports done.count and requested false, so you always " \
                       "learn how many completed tasks matched even when you did not ask for " \
                       "them; pass include_done true to have it carry rows too. done is no " \
                       "longer a filter and is rejected if sent. Page with offset and limit: " \
                       "they apply to each list separately and identically, so offset 50 is " \
                       "the second page of each, and successive pages of one list partition " \
                       "it -- no task twice, none missed -- FOR AS LONG AS fingerprint IS " \
                       "UNCHANGED. fingerprint is a digest of the tasks this call matched, " \
                       "taken from the same read the page came from: offset counts " \
                       "positions, so a line " \
                       "inserted or removed above your cursor by somebody else between two " \
                       "pages shifts every later task and makes the pages repeat or skip " \
                       "one. Compare fingerprint across pages and start over if it moved. " \
                       "Every listing has one, including a listing over every note. " \
                       "IT IS COMPARABLE ONLY BETWEEN CALLS WHOSE OTHER ARGUMENTS ARE " \
                       "IDENTICAL: change note_id, a filter or include_done and you have " \
                       "asked about a different population, so a different fingerprint is " \
                       "correct and says nothing about whether anybody edited the file. " \
                       "It is also " \
                       "NOT the note hash burl_note_read returns: that one answers whether " \
                       "the NOTE changed, so renaming the note or changing its icon moves " \
                       "it while moving no task, and a listing over every note has no such " \
                       "hash at all. It guards the PARTITION and not the CONTENT of rows " \
                       "you already hold -- note_title rides on every row, so a rename " \
                       "changes what a later page says while the fingerprint correctly " \
                       "reports that the pages still line up. " \
                       "Paging does not change what line " \
                       "means: it is still the address burl_task_complete and the other task " \
                       "tools take.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"List only this note's tasks; omit for every task in the database"},
               "limit":{"type":"integer","description":"Maximum tasks per list per page, 1-#{MAX_CHANGE_LIMIT}, default #{DEFAULT_TASK_LIMIT}. Each list's count is always the full total it matched and its truncated says whether more remain"},
               "offset":{"type":"integer","description":"Where this page starts within each list, 0 or greater, default 0. Applies to open and done separately and identically, so offset #{DEFAULT_TASK_LIMIT} with the default limit is the second page of each. An offset past the end answers with an empty page and an honest count, not an error"},
               "include_done":{"type":"boolean","description":"true makes the done list carry rows as well as its count; default false, which still reports done.count so you learn how many completed tasks matched"},
               "project":{"type":"string","description":"Keep tasks carrying this +project tag, named without the +; never matches an unadopted markdown item"},
               "context":{"type":"string","description":"Keep tasks carrying this @context tag, named without the @; never matches an unadopted markdown item"},
               "due_before":{"type":"string","description":"Keep tasks whose due: date falls strictly before this YYYY-MM-DD day; drops every task with no due date, so it never matches an unadopted markdown item"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_task_complete",
          title: "Complete a task",
          description: "Mark one task done, and nothing else in the note changes. On a " \
                       "#{Tasks::FORMAT} note the line gains a leading \"x \" and today's " \
                       "completion date; on an unadopted #{Tasks::MARKDOWN_FORMAT} item the " \
                       "checkbox cell becomes [x] -- one character of one line, the rest of " \
                       "the line untouched. An adopted #{Tasks::MARKDOWN_FORMAT} item (see " \
                       "adopted in burl_task_list) gets both: the cell becomes [x], which is " \
                       "its done mark, and the completion date goes in front of the " \
                       "creation date behind it -- \"- [x] <completed> <created> text\", with " \
                       "no todo.txt \"x \" (a line still spelled \"- [x] x <completed> " \
                       "<created> text\" reads the same). This is the same edit as ticking the " \
                       "task in " \
                       "burl, so the result is indistinguishable from one. Address the task " \
                       "with the note_id and line burl_task_list reports; line is an index " \
                       "into the note's own lines, counting blank ones, not a position in " \
                       "that list. Pass the task's raw from that listing too: if the line " \
                       "has changed under the index, the call is rejected and nothing is " \
                       "written, where without raw it acts on whichever task sits there " \
                       "now. Pass done false to reopen a completed task: todotxt " \
                       "clears the completion date with the marker, markdown writes [ ] " \
                       "back. On a #{Tasks::FORMAT} task, pass kv to append key:value pairs " \
                       "(e.g. \"estimate:3h\") to the line as part of the same edit -- " \
                       "appended, never replaced: a pair whose key the line already carries " \
                       "is rejected, and burl_task_edit is the tool that sets one. A " \
                       "#{Tasks::MARKDOWN_FORMAT} task rejects kv, having no key:value " \
                       "vocabulary. Calling this twice is harmless: a task already in the " \
                       "state asked for is left alone, keeping the date (or the [X] capital) " \
                       "it already had, and comes back with changed false. " \
                       "The write is merged against the version this call read, so anything " \
                       "written to the note in between survives: merge.diverged says the note " \
                       "now spells lines this edit did not, and merge.awaiting_resolution says " \
                       "a line collided and the owner owes a decision -- stop and tell them " \
                       "rather than writing the note again.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Note holding the task, as burl_task_list reports it"},
               "line":{"type":"integer","description":"Zero-based index of the task's line within that note's body, as burl_task_list reports it"},
               "raw":{"type":"string","description":"The line exactly as burl_task_list reported it in raw. Optional, and worth passing: if the note's line at line no longer reads exactly this, the call is rejected and nothing is written, because somebody changed the note above it since your listing. Without it a stale line index silently acts on whichever task now sits there. Two byte-identical lines cannot be told apart, and take the identical edit"},
               "done":{"type":"boolean","description":"true, the default, completes the task; false reopens it and clears its completion date"},
               "kv":{"type":"string","description":"Whitespace-delimited key:value pairs appended to the line, e.g. estimate:3h; #{Tasks::FORMAT} tasks only, and a key the line already carries is rejected rather than replaced"}},
             "required":["note_id","line"]}
            JSON
        ),
        Definition.new(
          name: "burl_task_create",
          title: "Create a task",
          description: "Add one todo.txt task to a note whose format is #{Tasks::FORMAT}. " \
                       "With neither parent_line nor before_line it is appended as the last " \
                       "line -- the note grows " \
                       "by exactly one line and nothing else moves, so every line index " \
                       "burl_task_list has already reported stays valid. " \
                       "Pass parent_line to place the task as a SUBTASK of the task on that " \
                       "line instead: burl indents the new line one level in (copying the " \
                       "indent style the note already uses) and inserts it after that task's " \
                       "existing subtasks, which is the only way to nest a task through this " \
                       "surface. Pass before_line to insert the task IN FRONT OF the task on " \
                       "that line, at that task's own indent and therefore at its depth -- " \
                       "which is how a line is added to a note whose ORDER means something, " \
                       "a priority-sorted list included; burl_task_move repositions a line " \
                       "that already exists. parent_line and before_line in one call are " \
                       "rejected: under and in front of are two answers to one question. " \
                       "Indentation is how burl records nesting -- see depth in " \
                       "burl_task_list -- and it is preserved byte for byte, spaces or tabs. " \
                       "So text must NOT begin with whitespace when either is given " \
                       "(the indent and the placement would be two spellings of one fact, and " \
                       "the call is rejected); with neither, leading whitespace in text " \
                       "is written verbatim and makes the new last line a child of whatever " \
                       "task precedes it. WITH EITHER, LINE NUMBERS SHIFT: every line " \
                       "below the insert moves down by one, so any index held from an earlier " \
                       "burl_task_list is stale and usually still names a task, just the " \
                       "wrong one -- list again before addressing a line. " \
                       "A NEW TASK WILL NOT BE WRITTEN OUT OF A PRIORITY ORDER THAT IS " \
                       "ALREADY THERE: if the level the line would land in already holds " \
                       "two or more lettered tasks in order, and the new one's priority " \
                       "would break that order where it lands, the call is rejected and the " \
                       "note is untouched -- pass before_line naming the task it belongs in " \
                       "front of, which places it at that task's level in the same call. " \
                       "This holds for all three placements, parent_line included, since a " \
                       "subtask level is a level: the tasks compared are the new line's own " \
                       "siblings, never its parent's. A level that is not already sorted is " \
                       "never argued with, and burl never imposes an order. " \
                       "text is the task's sentence, written to the line verbatim: a " \
                       "leading \"(A)\" is a priority and a leading \"x \" makes a completed " \
                       "task, both by the format's own rule. It may NOT carry a key:value " \
                       "pair: pass pairs in kv, which appends each one to the end of the " \
                       "line, where todo.txt readers and burl_task_list's pairs look for " \
                       "them. A pair found inside text is rejected, and so is an ordinary " \
                       "word with a colon in it (a bare \"12:30\" is a pair by the format's " \
                       "own rule) -- spell that another way. Today's " \
                       "date is stamped as the task's creation date unless text already " \
                       "carries one -- burl keeps a creation date on every task it writes, " \
                       "since nothing can recover it afterwards. " \
                       "#{Tasks::MARKDOWN_FORMAT} and other non-#{Tasks::FORMAT} " \
                       "notes are rejected -- a checkbox item has no slot for these fields, and " \
                       "a task appended to prose is just prose. " \
                       "The reply is an object holding task, the line as written, and merge: " \
                       "the write is merged against the version this call read, so anything " \
                       "written to the note in between survives, merge.diverged says the note " \
                       "now spells lines this edit did not, and merge.awaiting_resolution says " \
                       "a line collided and the owner owes a decision -- stop and tell them " \
                       "rather than writing the note again.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"The #{Tasks::FORMAT} note to append the task to, as burl_task_list reports it"},
               "text":{"type":"string","description":"The task's sentence, one line, written verbatim -- +project/@context tags are part of it. NO key:value pair: pairs go in kv. No leading whitespace when parent_line or before_line is given; burl does the indenting"},
               "parent_line":{"type":"integer","description":"Make the new task a subtask of the task on this line of the same note, as burl_task_list reports it: indented one level in and inserted after that task's existing subtasks. Omit to append at the end. Line numbers below the insert shift by one"},
               "before_line":{"type":"integer","description":"Insert the new task immediately in front of the task on this line of the same note, at that task's own indent and depth, as burl_task_list reports it. Omit to append at the end; rejected together with parent_line. Line numbers at and below the insert shift by one"},
               "raw":{"type":"string","description":"The line parent_line or before_line names, exactly as burl_task_list reported it in raw. Optional: if that line no longer reads exactly this, the call is rejected and nothing is written. Rejected without parent_line or before_line"},
               "kv":{"type":"string","description":"Whitespace-delimited key:value pairs appended to the new line, e.g. estimate:3h; no key may repeat, and text may carry none"}},
             "required":["note_id","text"]}
            JSON
        ),
        Definition.new(
          name: "burl_task_edit",
          title: "Edit a task",
          description: "Change parts of one todo.txt task in place, addressed by the note_id and " \
                       "line burl_task_list reports; #{Tasks::FORMAT} notes only. " \
                       "Pass the task's raw from that listing too: if the line has changed " \
                       "under the index, the call is rejected and nothing is written, where " \
                       "without raw it acts on whichever task sits there now. Every field " \
                       "is optional and absent means untouched: text replaces the task's whole " \
                       "sentence (todo.txt keeps +tags and key:value tokens inside it, so " \
                       "restate the ones you want to keep, or pass due/kv in the same call -- " \
                       "they land after the text swap). The line's leading whitespace is NOT " \
                       "part of text: burl reads it as nesting (see depth in burl_task_list) " \
                       "and keeps it across the edit, so text beginning with whitespace is " \
                       "rejected and nothing here re-indents or repositions a task -- " \
                       "burl_task_move does that. text may NOT carry a key:value pair " \
                       "either: pass pairs in kv (or a due date in due), which put them at " \
                       "the end of the line where readers look for them. An ordinary word " \
                       "with a colon in it, a bare \"12:30\", is a pair by the format's own " \
                       "rule and is rejected with them -- spell it another way. " \
                       "priority is a single " \
                       "letter A-Z, or " \
                       "null to clear it; due replaces the line's due: token in place " \
                       "(appending one if there is none) and null removes it; kv sets each " \
                       "named key:value pair -- rewritten in place where the line already " \
                       "carries the key, appended where it does not, and pairs the call does " \
                       "not name are untouched; the due argument rejects a kv pair that also " \
                       "names due. done true completes the task exactly as burl_task_complete " \
                       "does, stamping today's date; reopen true clears the completion marker " \
                       "and date. done and reopen are affirmative-only and rejected together. " \
                       "changed false means the line came back byte-identical and nothing was " \
                       "written. " \
                       "A priority change that would break an order the note already has is " \
                       "REJECTED: where two or more tasks at this line's level carry " \
                       "priorities and those are currently in order, setting one that would " \
                       "leave them out of order is turned down, " \
                       "because a line promoted where it sits reads as a mistake to everyone " \
                       "but you. Move it with burl_task_move to where the new priority " \
                       "belongs first, then set the priority. A level that is not already " \
                       "sorted is never argued with. " \
                       "The write is merged against the version this call read, so anything " \
                       "written to the note in between survives: merge.diverged says the note " \
                       "now spells lines this edit did not, and merge.awaiting_resolution says " \
                       "a line collided and the owner owes a decision -- stop and tell them " \
                       "rather than writing the note again.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Note holding the task, as burl_task_list reports it"},
               "line":{"type":"integer","description":"Zero-based index of the task's line within that note's body, as burl_task_list reports it"},
               "raw":{"type":"string","description":"The line exactly as burl_task_list reported it in raw. Optional, and worth passing: if the note's line at line no longer reads exactly this, the call is rejected and nothing is written, because somebody changed the note above it since your listing. Without it a stale line index silently acts on whichever task now sits there. Two byte-identical lines cannot be told apart, and take the identical edit"},
               "text":{"type":"string","description":"Replacement sentence -- the whole todo.txt line body, +project/@context tokens included, key:value pairs NOT (pass those in kv or due). No leading whitespace: the line keeps the indent it has, and that indent is its nesting"},
               "priority":{"type":"string","description":"A single letter A-Z to set the priority, or null to clear it. Rejected where this level's tasks are in priority order and the new letter would break it -- move the line with burl_task_move first"},
               "due":{"type":"string","description":"Value for due: -- replaces the line's due: token in place, or appends one; null removes it. One token: no whitespace, no colon, and not opening with the // of a URI authority"},
               "kv":{"type":"string","description":"Whitespace-delimited key:value pairs to set, e.g. estimate:3h -- each named key is set in place or appended, other pairs untouched"},
               "done":{"type":"boolean","description":"true completes the task with today's date, exactly as burl_task_complete does"},
               "reopen":{"type":"boolean","description":"true reopens a completed task, clearing the x marker and its completion date"}},
             "required":["note_id","line"]}
            JSON
        ),
        Definition.new(
          name: "burl_task_delete",
          title: "Delete a task",
          description: "Remove one todo.txt task line from a note -- that line and nothing " \
                       "else -- addressed by the note_id and line burl_task_list reports; " \
                       "#{Tasks::FORMAT} notes only. Use this rather than rewriting the body " \
                       "with burl_note_set_body: this touches one line, so it cannot destroy " \
                       "an edit somebody else made to the note between your read and your " \
                       "write. LINE NUMBERS SHIFT: the note loses a line, so every line below " \
                       "the deleted one moves up by one and any line index you are still " \
                       "holding from an earlier burl_task_list is stale -- a stale index " \
                       "usually still names a task, just the wrong one, so call " \
                       "burl_task_list again before the next delete. The result carries the " \
                       "removed task and, in before, the deleted line's exact bytes: that is " \
                       "the only record of it, so keep it if there is any chance you want it " \
                       "back. Putting it back is not automatic -- burl_task_create writes a " \
                       "new line, and although its before_line can place that line where " \
                       "this one was, the block comes back under a new identity either way. " \
                       "Deleting a task does NOT delete the tasks " \
                       "indented under it: their lines stay, keep their indentation, and " \
                       "become subtasks of the nearest less-indented task still above them. " \
                       "lines is how many " \
                       "lines the note has after the delete. " \
                       "The removal is merged against the version this call read, so a line " \
                       "written to the note in between is kept rather than deleted with " \
                       "yours: merge.diverged says the note now spells lines this call did " \
                       "not, which is also why lines can be larger than you expected, and " \
                       "merge.awaiting_resolution says a line collided and the owner owes a " \
                       "decision -- stop and tell them rather than writing the note again. " \
                       "#{Tasks::MARKDOWN_FORMAT} notes " \
                       "are rejected: a checkbox item can wrap over several lines and carry " \
                       "nested items, burl_task_list addresses only its checkbox line, and " \
                       "deleting that line alone would leave the rest of the item behind.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Note holding the task, as burl_task_list reports it"},
               "line":{"type":"integer","description":"Zero-based index of the task's line within that note's body, as burl_task_list reports it; every index below this one changes once the line is gone"},
               "raw":{"type":"string","description":"The line exactly as burl_task_list reported it in raw. Optional, and worth passing: if the note's line at line no longer reads exactly this, the call is rejected and nothing is written, because somebody changed the note above it since your listing. Without it a stale line index silently acts on whichever task now sits there. Two byte-identical lines cannot be told apart, and take the identical edit"}},
             "required":["note_id","line"]}
            JSON
        ),
        Definition.new(
          name: "burl_task_move",
          title: "Move a task",
          description: "Move one todo.txt task so that it sits immediately IN FRONT OF " \
                       "another, without changing a word of either; #{Tasks::FORMAT} notes " \
                       "only, both lines addressed by the note_id and line burl_task_list " \
                       "reports; pass each one's raw too (raw, before_raw), and a line that " \
                       "changed under its index is rejected. This is the tool for a note " \
                       "whose ORDER carries meaning -- " \
                       "a priority-sorted backlog, a ranked list -- where the alternative is " \
                       "rewriting the whole body with burl_note_set_body, which knows nothing " \
                       "about the format and overwrites whatever landed since your read. " \
                       "THE TASK'S SUBTASKS TRAVEL WITH IT: every line indented under it " \
                       "moves too, keeping its own indentation, so the subtree arrives intact " \
                       "-- moved_lines says how many lines moved in total. " \
                       "IT REORDERS WITHIN ONE LEVEL AND NEVER RE-PARENTS: before_line must " \
                       "name a task at the SAME depth (see depth in burl_task_list), and a " \
                       "destination at another depth is rejected, because the indent a " \
                       "re-parented subtree should take is not something burl can derive " \
                       "without restructuring your list. Nothing here re-parents a task; " \
                       "burl_note_set_body is where a caller who means it can see what it is " \
                       "changing. before_line inside the moved task's own span is rejected " \
                       "too -- a task cannot go in front of itself or of its own subtasks. " \
                       "LINE NUMBERS SHIFT for every line between the old position and the " \
                       "new one, so any index held from an earlier burl_task_list is stale: " \
                       "from is where the task was, task.line is where it landed, and " \
                       "everything else wants a fresh burl_task_list. changed false means the " \
                       "task was already there and nothing was written. Priorities and text " \
                       "are untouched -- promote a task with burl_task_edit, which rejects a " \
                       "priority that would break a sorted level and points back here. " \
                       "The move is merged against the version this call read, so a line " \
                       "written to the note in between survives: merge.diverged says the note " \
                       "now spells lines this call did not, and merge.awaiting_resolution " \
                       "says a line collided and the owner owes a decision -- stop and tell " \
                       "them rather than writing the note again. " \
                       "#{Tasks::MARKDOWN_FORMAT} notes are rejected: a checkbox item can " \
                       "wrap over several lines and carry nested items, burl_task_list " \
                       "addresses only its checkbox line, and moving that line alone would " \
                       "tear the item in half.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Note holding both tasks, as burl_task_list reports it"},
               "line":{"type":"integer","description":"Zero-based index of the line of the task to move, as burl_task_list reports it; the tasks indented under it move with it"},
               "raw":{"type":"string","description":"The line exactly as burl_task_list reported it in raw. Optional, and worth passing: if the note's line at line no longer reads exactly this, the call is rejected and nothing is written, because somebody changed the note above it since your listing. Without it a stale line index silently acts on whichever task now sits there. Two byte-identical lines cannot be told apart, and take the identical edit"},
               "before_line":{"type":"integer","description":"Zero-based index of the line this task should end up in front of, as burl_task_list reports it. Must be a task at the same depth, and outside the moved task's own subtree"},
               "before_raw":{"type":"string","description":"The line before_line names, exactly as burl_task_list reported it in raw. Optional: if that line no longer reads exactly this, the call is rejected and nothing is written"}},
             "required":["note_id","line","before_line"]}
            JSON
        ),
        # The reintegration pair (#149), and both are reads. There is
        # deliberately no third entry here that drains a copy or
        # resolves a conflict — `#merge_report`'s header is where that
        # argument lives, and a tool added to this table would have to
        # answer it.
        Definition.new(
          name: "burl_merge_report",
          title: "Preview a merge from a copy",
          description: "Report what draining a copy back into this database WOULD do, " \
                       "without doing any of it. NOTHING IS WRITTEN and there is no tool here " \
                       "that performs the drain — a person does that with \"Import from a " \
                       "copy...\" in burl. The path must name a copy that shares history with " \
                       "this database: one it wrote itself (File > Save as...), or one copied " \
                       "outside burl whose store still names a tree this one also names. A .burl " \
                       "from another database is rejected, and so is one that shares no named " \
                       "tree, because without a state both sides held there is no honest common " \
                       "ancestor to merge from. Reports changed notes (kind: created, deleted, moved, renamed, " \
                       "retitled, restyled) and changed blocks (kind: added, removed, merged, conflict), " \
                       "plus clean — true when nothing would conflict — and empty, true when " \
                       "nothing would change at all. attachment_count is how many attachments the drain " \
                       "would add, replace, remove or link at home, and attachment_bytes " \
                       "the size of the bytes that would arrive; a shortcut and a light copy's " \
                       "absent handle count and bring no bytes. A queued attachment conflict is in " \
                       "the conflict count, not this one. settings_count is how many of the file's " \
                       "pinned settings the drain would change at home. A copy that has not moved since it was last " \
                       "drained comes back with nothing_to_do true and detail naming the import " \
                       "that consumed it.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "path":{"type":"string","description":"Absolute path to the published copy, on the machine holding this server. ~ is not expanded and relative paths are rejected, because the client cannot see this process's working directory"},
               "limit":{"type":"integer","description":"Maximum changed notes and changed blocks to list, 1-2000, default 200. The note_count and block_count fields are always the full totals, and truncated says whether the listings were cut"}},
             "required":["path"]}
            JSON
        ),
        Definition.new(
          name: "burl_conflict_list",
          title: "List unresolved merge conflicts",
          description: "The queue of conflicts a past drain left behind, each with all three " \
                       "sides as text: base (at the moment the copy was published), mine (what " \
                       "is in this database now, and what is still in the note) and theirs (what " \
                       "the copy has). A drain never stops for a conflict — mine is kept in " \
                       "place and theirs is parked here — so this is a to-do list, not an error " \
                       "log. READ-ONLY: there is no tool here that resolves one, because both " \
                       "answers discard something somebody wrote; a person answers these in " \
                       "burl's resolver. When scalar is true the row is a note field both sides " \
                       "changed (title, parent, format, icon, sort key) rather than a line of a " \
                       "body, its three texts are rendered field: value lines, and " \
                       "block_stable_id holds the note's stable id. When attachment is set the " \
                       "row is a file both sides changed: its three texts name the file and a " \
                       "short digest, and theirs_present false means the copy did not carry the " \
                       "bytes, so taking theirs waits for a rehydrate.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "limit":{"type":"integer","description":"Maximum rows to list, 1-2000, default 200. count is always the full total and truncated says whether the listing was cut"}},
             "required":[]}
            JSON
        ),
        # The second conflict queue, and the reason it is a second tool
        # rather than a flag on the one above is in `#write_conflict_list`.
        Definition.new(
          name: "burl_annotation_list",
          title: "Read the remarks a person wrote against lines",
          description: "The remarks (annotations) a person wrote in the margin of their notes, " \
                       "each against one line -- read these as feedback addressed to you. " \
                       "Pass id for one note's remarks, or omit it for every remark in the file. " \
                       "Each row carries the remark's text, author and at, the line " \
                       "it is on NOW (line, line_text, and the nearest markdown heading), and " \
                       "line_snapshot: the line as it read when the remark was written, which is " \
                       "how you know what a remark was about once the line has changed. A " \
                       "remark whose line was deleted is RETIRED: retired_at is set, and line, " \
                       "line_text and heading are null rather than omitted -- line_snapshot is " \
                       "then all there is. Retired remarks are listed last and included unless " \
                       "include_retired is false; retired_count is always the full total. " \
                       "A remark somebody REMOVED (on this copy or one it drained) is a " \
                       "different thing: it is left OUT unless include_removed is true, and " \
                       "then comes back with removed true and removed_at; removed_count is " \
                       "always the full total. The two defaults are opposite on purpose: " \
                       "include_retired defaults to TRUE (retiring is the system's act when a " \
                       "line goes, and line_snapshot exists for it), include_removed to FALSE " \
                       "(removing is somebody's act of taking the remark back). " \
                       "An author of exactly 32 hex characters is a person (their device id); " \
                       "any other author is an agent, written through burl_annotation_add. " \
                       "To answer a remark, call burl_annotation_add with its line_stable_id; " \
                       "to take one out, call burl_annotation_remove with its stable_id. " \
                       "Listing marks the remarks returned (this page only) as seen by this " \
                       "session, which clears them from burl_note_read's memo.new_remarks. " \
                       "marked_seen is false when the marks could not be written (a file " \
                       "another writer holds, or one a newer burl wrote); the list itself " \
                       "is unaffected.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"A note's id, for its remarks only; omit for every remark in the file"},
               "include_retired":{"type":"boolean","description":"false leaves out remarks whose line was deleted; default TRUE"},
               "include_removed":{"type":"boolean","description":"true includes remarks a person removed, flagged removed; default FALSE"},
               "offset":{"type":"integer","description":"Where this page starts, 0 or greater, default 0"},
               "limit":{"type":"integer","description":"Maximum remarks per page, 1-2000, default 200. count is always the full total and truncated says whether more remain"}},
             "required":[]}
            JSON
        ),
        # Plan 185 slice 5: the one write in the family. The name it is
        # written under is this process's writer, which is why `--as` is in
        # the description: it is the only way an agent's session gets its
        # own name in a person's margin.
        Definition.new(
          name: "burl_annotation_add",
          title: "Answer a remark in the margin of a line",
          description: "Write a remark (annotation) against one line of a note: your answer to " \
                       "a remark a person left there, or a remark of your own. Replies are flat: " \
                       "a reply is simply a later remark on the same line_stable_id, and a " \
                       "line's remarks read in time order. Take line_stable_id from " \
                       "burl_annotation_list (to answer a remark) or from burl_note_read's " \
                       "blocks; it must be a line of note id NOW. Your remark is stored under " \
                       "this server's writer name, \"burl-mcp on <host>\" unless burl-mcp was " \
                       "launched with --as NAME, and is not signed. The answer is the stored " \
                       "remark, in burl_annotation_list's row shape. Rejected, with nothing " \
                       "written: empty text, an unknown note, an ARCHIVED note, a line that is " \
                       "not in that note (another note's, or one since deleted), and a file " \
                       "another writer is holding or that a newer burl wrote. No remark can be " \
                       "edited from here; burl_annotation_remove takes one out.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"The note the line is in"},
               "line_stable_id":{"type":"string","description":"The line to write against: a remark's line_stable_id, or an id from burl_note_read's blocks"},
               "text":{"type":"string","description":"The remark; any length, newlines allowed, not blank"}},
             "required":["id","line_stable_id","text"]}
            JSON
        ),
        # REVIEW 1328 item 2: any remark, with no author check. The
        # warning leads the description because the removal reaches
        # every copy, a person's words included.
        Definition.new(
          name: "burl_annotation_remove",
          title: "Remove a remark from the margin, on every copy",
          description: "Remove one remark (annotation), named by its stable_id from " \
                       "burl_annotation_list. It removes ANY remark, a person's included, and " \
                       "the removal reaches every copy of this notebook: it travels inside the " \
                       "file, as a removal made in burl does. Use it to clear a remark you have " \
                       "answered or acted on. A remark has no resolved state, so removing it is " \
                       "how it is closed. The remark is not erased: burl_annotation_list returns " \
                       "it with removed true when include_removed is passed, and " \
                       "burl_annotation_restore brings it back. Removing a remark " \
                       "that is already removed answers with it unchanged and writes nothing. " \
                       "The answer is the remark, in burl_annotation_list's row shape. Rejected, " \
                       "with nothing written: an unknown stable_id, a remark on an ARCHIVED " \
                       "note, and a file another writer is holding or that a newer burl wrote.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "stable_id":{"type":"string","description":"The remark's stable_id, from burl_annotation_list"}},
             "required":["stable_id"]}
            JSON
        ),
        # Paul, 2026-11-16 (relayed by burl-coordinator): "Yes, add
        # restore". The undo of the tool above, on any removed remark.
        Definition.new(
          name: "burl_annotation_restore",
          title: "Bring a removed remark back, on every copy",
          description: "Restore one removed remark (annotation), named by its stable_id: from " \
                       "burl_annotation_remove's answer, or from burl_annotation_list with " \
                       "include_removed true. It restores ANY removed remark, whoever removed " \
                       "it, and the restore reaches every copy of this notebook as an undo in " \
                       "burl does. Restoring a remark that is not removed answers with it " \
                       "unchanged and writes nothing. The answer is the remark, in " \
                       "burl_annotation_list's row shape. Rejected, with nothing written: an " \
                       "unknown stable_id, a remark on an ARCHIVED note, and a file another " \
                       "writer is holding or that a newer burl wrote.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "stable_id":{"type":"string","description":"The removed remark's stable_id"}},
             "required":["stable_id"]}
            JSON
        ),
        Definition.new(
          name: "burl_write_conflict_list",
          title: "List lines a concurrent write left awaiting a decision",
          description: "The queue of lines two writers changed at once on THIS database — " \
                       "the conflicts a burl_note_set_body reports as awaiting_resolution, " \
                       "not the ones a drain leaves (those are burl_conflict_list, a " \
                       "different queue). Each row is one incoming version of one line, with " \
                       "base (the common ancestor, null when the line is new on both sides), " \
                       "mine (what the note holds RIGHT NOW, read live) and theirs (the " \
                       "version that was never applied — this queue is its only copy in the " \
                       "file). number and of_line place the row in its line's list, oldest " \
                       "first, so a line with three incoming versions is one decision and " \
                       "three rows; lines counts decisions and count counts rows. origin says " \
                       "how a version arrived: submitted (a writer sent this line while the " \
                       "owner had their own on screen) or stored (work already saved here " \
                       "when the owner's editor flushed over it). READ-ONLY, and this is the " \
                       "tool that tells you a note already owes somebody a decision: there is " \
                       "no tool here that answers one, because every answer discards a " \
                       "version somebody wrote. A person answers these in burl, at the mark " \
                       "in the body editor's gutter. Rewriting a note listed here is how that " \
                       "decision gets taken away from them — report it instead.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "limit":{"type":"integer","description":"Maximum rows to list, 1-2000, default 200. count and lines are always the full totals and truncated says whether the listing was cut"}},
             "required":[]}
            JSON
        ),
        # Last in the table, and the only entry that names a file it can
        # *write* — see `#database_create` for why that is a deliberate
        # departure from ADR-0015 rather than a hole in it.
        Definition.new(
          name: "burl_database_create",
          title: "Create a new burl database",
          description: "Create a new, empty .burl database file at an absolute path on the " \
                       "machine running this server. IT IS NOT OPENED: this server keeps " \
                       "serving the database it was launched with, and every other tool here " \
                       "still acts on that one — notes written after this call go to the old " \
                       "database, not the new one. Someone has to point an MCP client at the " \
                       "new file for an assistant to reach it. The new database has zero notes " \
                       "but is complete: schema applied, and a valid .burl from the moment it " \
                       "exists. The parent directory must already exist, and an existing file " \
                       "is never overwritten.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "path":{"type":"string","description":"Absolute path for the new file, on the machine holding this server. Conventionally ends in .burl. ~ is not expanded and relative paths are rejected, because the client cannot see this process's working directory"}},
             "required":["path"]}
            JSON
        ),
        Definition.new(
          name: "burl_shader_list",
          title: "List the shader icons in this file",
          description: "List the shader icons this .burl carries. A shader is a GLSL " \
                       "fragment program stored inside the file itself, which a note can " \
                       "wear as its icon instead of the plain text marker. Without a " \
                       "name, returns every shader with its metadata but not its source; " \
                       "with a name, that one shader including the full GLSL. used_by is " \
                       "how many notes are currently wearing it, and bound_regions " \
                       "names the regions it decorates — a shader with used_by 0 and " \
                       "a non-empty bound_regions is still in use.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"name":{"type":"string","description":"One shader to read in full; omit to list every shader without sources"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_shader_set",
          title: "Write a shader icon",
          description: "Store a GLSL fragment shader under this name, replacing the " \
                       "source if a shader by that name is already here — list first if " \
                       "that was not the intent. The source is kept exactly as given: " \
                       "burl never rewrites it and never adds a #version line, and " \
                       "nothing here can compile it, so nothing is validated. A shader " \
                       "that does not build on the machine drawing it is not fatal — " \
                       "its notes fall back to the plain text marker. Writing a shader " \
                       "changes the file's shader trust digest, so burl asks its owner " \
                       "to approve running shaders from this file again and draws text " \
                       "markers until they do; that is the trust model working, not a " \
                       "failure, and worth telling them to expect. This does not put the " \
                       "shader on any note — that is the icon picker, in burl itself.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "name":{"type":"string","description":"Shader name, which is what a note's icon refers to; writing an existing name replaces its source"},
               "source":{"type":"string","description":"GLSL fragment shader source, stored verbatim"}},
             "required":["name","source"]}
            JSON
        ),
        Definition.new(
          name: "burl_shader_delete",
          title: "Delete a shader icon",
          description: "Remove a shader from this file. Notes wearing it are not touched " \
                       "and not rewritten — they simply draw the plain text marker while " \
                       "the shader is missing, so the result reports how many that is. " \
                       "Returns the source; passing it back to burl_shader_set under the " \
                       "same name restores the shader, every one of those icons and " \
                       "every decoration, with it. That payload is the only undo on " \
                       "this side. bound_regions names the regions that stop being " \
                       "painted — their bindings are NOT removed and go on looking " \
                       "correct, so this list is the only place that says so.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"name":{"type":"string","description":"Shader to remove"}},
             "required":["name"]}
            JSON
        ),
        Definition.new(
          name: "burl_binding_list",
          title: "List this file's decorations",
          description: "List the decorations this .burl carries. A decoration binds one " \
                       "named region of burl's own window -- a pane, a border, the " \
                       "divider, a footer zone -- to a shader stored in this file, which " \
                       "paints it. Without a region, returns every binding; with one, " \
                       "just that region's. shader_missing means the binding names a " \
                       "shader this file does not have, which is legal and draws the " \
                       "region undecorated -- usually a shader that was deleted and not " \
                       "put back.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"region":{"type":"string","description":"One region to read; omit to list every binding"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_binding_set",
          title: "Decorate a region with a shader",
          description: "Bind a region of burl's window to a shader in this file, so that " \
                       "shader paints it. A region already bound is rebound -- a region " \
                       "wears one shader. THE REGION NAME IS NOT CHECKED AND CANNOT BE: " \
                       "the names belong to the part of burl that draws, a misspelt one " \
                       "is stored and simply never painted, and nothing reports an " \
                       "error. Ask the person for the name, or read them from " \
                       "ui/src/burl_ui/regions.cr's PROMISED list; the usual ones are " \
                       "tree, body, context, divider, footer and panel. The SHADER is " \
                       "checked and must already be here -- write it with " \
                       "burl_shader_set first. Decorations live in the .burl and nowhere " \
                       "else, so they travel with the file and never reach settings.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "region":{"type":"string","description":"Region name, unvalidated: a name burl does not draw is stored and ignored"},
               "shader":{"type":"string","description":"Name of a shader already in this file; the call is rejected if it is not"}},
             "required":["region","shader"]}
            JSON
        ),
        Definition.new(
          name: "burl_binding_delete",
          title: "Undecorate a region",
          description: "Remove a region's decoration, returning it to exactly the pixels " \
                       "it had before anything was bound. This is what 'bind none' means " \
                       "-- there is no off switch, the binding simply goes. The shader " \
                       "itself is untouched and stays in the file. Returns the shader " \
                       "that was bound; passing it back to burl_binding_set under the " \
                       "same region restores the decoration. Rejected if that region is " \
                       "not bound.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"region":{"type":"string","description":"Region to undecorate"}},
             "required":["region"]}
            JSON
        ),
        # Plan 308, slice 4: the question pair, over burl-md.
        Definition.new(
          name: "burl_question_ask",
          title: "Ask the person a question",
          description: "Append a question to a markdown note, for the person to answer in " \
                       "burl by clicking or typing. It is written as plain markdown: a " \
                       "'## <title> {single}' or '{multi}' heading, a blank line, then one " \
                       "'- [ ] ' box per option, and '- [ ] Other: ___' when other is true. " \
                       "With no options and other true it is a short-answer question, one " \
                       "'- [ ] ___' field. single means pick one, multi pick any. Nothing " \
                       "above the question is rewritten, so this is safe while the person " \
                       "edits the same note. Read the answer later with " \
                       "burl_question_answers. ask keys the question by its heading line's " \
                       "stable_id, which survives text added above it; burl_question_stale closes " \
                       "a question nobody will answer, by that id. announce says whether " \
                       "this session will be told when the question is answered: socket is " \
                       "where it will be told, or null with reason saying why not.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Markdown note to ask in; the question is appended at its end"},
               "title":{"type":"string","description":"The question, one line; markdown in it is kept as written"},
               "kind":{"type":"string","enum":["single","multi"],"description":"single: pick one option; multi: pick any"},
               "options":{"type":"array","items":{"type":"string"},"description":"The choices, one line each: at least two, since one option alone reads as a short answer. One is allowed with other true, and none with other true asks a short answer. An option may not end in ___ or start with 'Other: '; ask for other instead"},
               "other":{"type":"boolean","description":"Add an 'Other: ___' field the person can type into (a bare '___' when options is empty). Default false"}},
             "required":["note_id","title","kind"]}
            JSON
        ),
        Definition.new(
          name: "burl_question_answers",
          title: "Read a note's questions and their answers",
          description: "Every question in a markdown note, in order, with its kind, its " \
                       "options and where it stands. state is unanswered, answered, " \
                       "invalid or stale; stale means closed without an answer " \
                       "(burl_question_stale), and stale_marked says the heading carries " \
                       "the word whatever the state, since an answer outranks it. invalid means the text is something no answer produces " \
                       "(two ticks under single, a ticked field left empty, a question " \
                       "with no boxes), and problem says which. answers is the ticked " \
                       "options' text as written, a filled field included ('Other: " \
                       "Juniper'). field is true for a short-answer field, open (its text " \
                       "still ends in ___) or filled (filled true: the only option of its " \
                       "question, or one starting 'Other: '), and label is the text before " \
                       "the answer ('' or 'Other: '). stable_id names the question's " \
                       "heading line as burl_question_ask's ask does. A note in another " \
                       "format has no questions. Reading marks every answered question's " \
                       "current answer as seen by this session, which clears it from " \
                       "burl_note_read's memo.new_answers. marked_seen is false when the " \
                       "marks could not be written (a file another writer holds, or one a " \
                       "newer burl wrote); the answer itself is unaffected.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"note_id":{"type":"integer","description":"Note whose questions to read"}},
             "required":["note_id"]}
            JSON
        ),
        # Plan 1303, slice 2: closing a question nobody will answer.
        Definition.new(
          name: "burl_question_stale",
          title: "Close a question as stale, or reopen it",
          description: "Close an unanswered question as stale: it leaves the person's " \
                       "open questions (the bell, ?open) and is listed by ?stale. It is " \
                       "written as ' stale' in the heading's marker, '## <title> " \
                       "{single stale}', and nothing else in the note changes. Address " \
                       "the question by its heading line's stable_id, as burl_question_ask's " \
                       "ask or burl_question_answers returns it. stale false reopens it, " \
                       "and also clears the word from an answered question that carries " \
                       "it. Rejected on an answered or invalid question when stale is true, " \
                       "and on a line that is not a question's heading. Calling it again " \
                       "is harmless: a question already in the state asked for comes back " \
                       "with changed false and nothing is written. The write is merged " \
                       "against the version this call read, as burl_task_complete's is. An " \
                       "agent waiting on the question through burl_question_ask is told it " \
                       "was closed.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Markdown note holding the question"},
               "stable_id":{"type":"string","description":"The question's heading line's stable_id"},
               "stale":{"type":"boolean","description":"true (the default) closes it as stale; false reopens it"}},
             "required":["note_id","stable_id"]}
            JSON
        ),
        # Plan 1009, TABLE-MCP: a note's markdown tables, over burl-md.
        Definition.new(
          name: "burl_table_read",
          title: "Read a note's tables as rows",
          description: "Every markdown table in a note, in order, as rows. Each table has its " \
                       "index (what burl_table_add_row takes), the stable_id of its header " \
                       "line, its column names and alignments, and its rows. Each row has its " \
                       "line's stable_id (what burl_table_set_cell takes as row), its cells in " \
                       "column order as written (markup and \\| kept), and by_column, the same " \
                       "cells keyed by column name. A name two columns share is left out of " \
                       "by_column and listed in ambiguous_columns. A row may have fewer or " \
                       "more cells than the table has columns, as it does in the text. hash " \
                       "names the version read: pass it as base to the table writes. Tables " \
                       "inside a block quote or a list item are not read, and a note that is " \
                       "not markdown has none.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"note_id":{"type":"integer","description":"Note whose tables to read"}},
             "required":["note_id"]}
            JSON
        ),
        Definition.new(
          name: "burl_table_set_cell",
          title: "Change one cell of a table",
          description: "Set one cell of a markdown table, named by its row's stable_id (from " \
                       "burl_table_read) and its column's name or 0-based index. The column " \
                       "is resolved against the table as you read it, so read again if rows " \
                       "may have moved between tables since. Only that cell's text in that " \
                       "one line changes. A cell is one line: the text is trimmed, a | in it " \
                       "is escaped and a newline becomes a space, as burl's own cell editor " \
                       "writes it, and columns are never re-padded. A short row gains the " \
                       "empty cells before the one you set. Pass exactly one of base (the " \
                       "hash burl_table_read or burl_note_read returned) or force, as for " \
                       "burl_note_set_line: with base, an edit someone made to another cell " \
                       "of the same row since your read is kept. The answer is " \
                       "burl_note_set_line's: the note's hash and the merge verdict.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Markdown note holding the table"},
               "row":{"type":"string","description":"The row's line stable_id, from burl_table_read"},
               "column":{"type":["string","integer"],"description":"The column's header name as burl_table_read lists it, or its 0-based index"},
               "text":{"type":"string","description":"The cell's new text"},
               "base":{"type":"string","description":"The hash of the read the row id came from; the write is merged. Exactly one of base or force"},
               "force":{"type":"boolean","description":"true writes with no base: a line that has text keeps it and your version is filed as a proposal for the owner. Exactly one of base or force"}},
             "required":["note_id","row","column","text"]}
            JSON
        ),
        Definition.new(
          name: "burl_table_add_row",
          title: "Add a row to a table",
          description: "Add one row after the last row of a markdown table, named by its index " \
                       "among the note's tables as burl_table_read lists them. cells fills the " \
                       "columns in order; columns past the cells you give are left empty, and " \
                       "more cells than the table has columns is rejected. Each cell is written " \
                       "as burl_table_set_cell writes one. If someone else added a row after " \
                       "the same last row since your read, both rows are kept, and which comes " \
                       "first is the merge's choice. Pass exactly one of base or force. " \
                       "The answer is burl_note_set_line's: the note's hash and the merge verdict.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Markdown note holding the table"},
               "table":{"type":"integer","description":"The table's 0-based index, as burl_table_read lists it"},
               "cells":{"type":"array","items":{"type":"string"},"description":"The new row's cells, in column order"},
               "base":{"type":"string","description":"The hash of the read the table index came from; the write is merged. Exactly one of base or force"},
               "force":{"type":"boolean","description":"true writes with no base: a line that has text keeps it and your version is filed as a proposal for the owner. Exactly one of base or force"}},
             "required":["note_id","table","cells"]}
            JSON
        ),
        # Plan 1009, BOARD-MCP: a note's kanban boards, over burl-md.
        Definition.new(
          name: "burl_board_read",
          title: "Read a note's kanban boards",
          description: "Every kanban board in a markdown note, in order. A board is the section " \
                       "under a heading marked {board}, in one of two forms, given as form. " \
                       "\"list\": the heading lists its columns, as {board: Todo, Doing, Done}, " \
                       "and a card's col:<name> pair says which column it is in; a card with " \
                       "none sits in the first column, and a value the list does not name is " \
                       "a column after the listed ones. \"headings\": a bare {board}, whose " \
                       "columns are the sub-headings in its section marked {swimlane}, in " \
                       "order; a card is a checkbox under one, up to the next {swimlane} " \
                       "heading, and a col: pair there is only words. A checkbox above the " \
                       "first {swimlane} heading, or on a headings board with none, is not a " \
                       "card. Each board has its index, form, its heading's stable_id and " \
                       "title, and its columns in order; a headings board's column also has " \
                       "its heading's stable_id. Each card has its line's stable_id (what " \
                       "burl_board_move takes as card), its text without the checkbox (and, " \
                       "in the list form, without its col: pair), done, its column, placed " \
                       "(false only in the list form, when it sits in the first column because " \
                       "it has no col: pair), and how many checkboxes are nested under it and " \
                       "how many of those are ticked. Cards are in line order within a column. " \
                       "There is no unplaced field: it was removed in v1.70.0, when a bare " \
                       "{board} became the headings form. hash names the version read: pass " \
                       "it as base to burl_board_move. A note that is not markdown has no boards.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"note_id":{"type":"integer","description":"Note whose boards to read"}},
             "required":["note_id"]}
            JSON
        ),
        Definition.new(
          name: "burl_board_move",
          title: "Move a card to another column",
          description: "Move one card of a kanban board to another column, named by the card's " \
                       "stable_id (from burl_board_read) and the column's name, matched " \
                       "ignoring case with spaces read as hyphens. On a list board the move " \
                       "rewrites the card's col: pair, or adds one at the end of its line, and " \
                       "changes nothing else; a name the board has no column for makes that " \
                       "column. On a headings board the move rewrites no line: the card's " \
                       "line and the lines nested under it move to the end of the lane, " \
                       "named by its stable_id from burl_board_read or by a name only one " \
                       "lane has; a name no lane has, or two do, is rejected. Either way " \
                       "every line keeps its stable_id, so a remark on the card stays on it. " \
                       "A card already in that column is not written. Pass exactly one of " \
                       "base (the hash burl_board_read or burl_note_read returned) or force, " \
                       "as for burl_note_set_line. The answer is burl_note_set_line's: the " \
                       "note's hash and the merge verdict. Where a card sits among its " \
                       "column's cards is its line order, which this tool sets only by " \
                       "putting a moved card last; there is no argument for it yet.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Markdown note holding the board"},
               "card":{"type":"string","description":"The card's line stable_id, from burl_board_read"},
               "column":{"type":"string","description":"The column to move the card to, by name; on a headings board, a lane's stable_id from burl_board_read, or a name only one lane has"},
               "base":{"type":"string","description":"The hash of the read the card id came from; the write is merged. Exactly one of base or force"},
               "force":{"type":"boolean","description":"true writes with no base: a line that has text keeps it and your version is filed as a proposal for the owner. Exactly one of base or force"}},
             "required":["note_id","card","column"]}
            JSON
        ),
        # Plan 430, slice 0: the search over the verb registry, which an
        # editor's completer will also call (`Verbs.matching`).
        Definition.new(
          name: "burl_verb_search",
          title: "Search burl's verbs",
          description: "Search burl's verbs: the primitives a recipe step will call, each the " \
                       "same operation as one of these tools. mode \"prefix\" matches a name or " \
                       "pattern that starts with query, which is what to ask while a step is " \
                       "being typed; \"loose\" (the default) also matches a name or pattern that " \
                       "contains query or holds its letters in order, and a verb whose doc holds " \
                       "every word of it. Case is ignored. An empty query lists every verb. " \
                       "Results come in a stable order: this notebook's verbs before built-in " \
                       "ones; within each, names or patterns starting with query, then " \
                       "containing it, then holding its letters, then doc matches; each group by " \
                       "name. Each result carries the verb's name, its pattern (the phrase a " \
                       "recipe step writes, with a typed slot {param: kind} per parameter), its " \
                       "source (notebook or built-in), the tool that runs it, whether it writes, " \
                       "each parameter with its kind (note, attachment, date or text) and " \
                       "meaning, and its doc: what it does, what it writes and what its preview " \
                       "lists.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "query":{"type":"string","description":"Text to match; omit or leave empty to list every verb"},
               "mode":{"type":"string","enum":["prefix","loose"],"description":"prefix: names starting with query; loose (default): also substring, letters in order, and doc words"}},
             "required":[]}
            JSON
        ),
        # Plan 430, slice 2: the recipe linter, the marks the app draws.
        Definition.new(
          name: "burl_recipe_lint",
          title: "Lint a recipe",
          description: "Lint a recipe: every line of it that would not run, with the reason, " \
                       "exactly as burl marks them in the app. Nothing runs. A recipe note " \
                       "(format recipe) is read whole: its first line is \"Recipe: <name>\" or, " \
                       "for a verb note that defines a step other recipes call, \"Verb: <pattern>\" " \
                       "followed by a \"Doc:\" line and one \"<slot>: meaning\" line per slot. A " \
                       "markdown note's ```recipe fences are read, and its prose is not. Each " \
                       "step is a verb's pattern (see burl_verb_search) with every {slot} " \
                       "filled by one value: a [[link]], a name an earlier step bound with " \
                       "\"as name\", or a \"quoted\" string (text, a filename, a date such as " \
                       "\"{today}\", or a note path such as \"Todo > {today}\"). A schedule is " \
                       "\"When a day starts\", \"When every weekday at 07:00\" or " \
                       "\"When cron \\\"0 7 * * 1-5\\\"\". Each issue has the 1-based line, the " \
                       "character columns it covers (start inclusive, end exclusive) and the " \
                       "message. Pass body to lint text in place of what the note holds now, " \
                       "for instance before writing it; the note's format still decides how " \
                       "it is read. Other formats are rejected.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"The recipe or markdown note"},
               "body":{"type":"string","description":"Text to lint in place of the note's body; omit to lint the note as it is"}},
             "required":["id"]}
            JSON
        ),
      ] + VERB_DEFINITIONS

      # One tool per verb in the registry (plan 430, slice 0), built from
      # its spec: the same name, title, description and schema the tool
      # had when it was written by hand, which `verbs_spec` asserts byte
      # for byte. A kind gives the JSON type (`Verbs::Kind#json_type`).
      VERB_DEFINITIONS = Burl::Verbs::REGISTRY.select(&.verb_spec.mcp).map do |verb|
        spec = verb.verb_spec
        schema = JSON.build do |json|
          json.object do
            json.field "type", "object"
            json.field "properties" do
              json.object do
                spec.params.each do |param|
                  json.field param.name do
                    json.object do
                      json.field "type", param.kind.json_type
                      json.field "description", param.description
                    end
                  end
                end
              end
            end
            json.field "required", spec.params.select(&.required).map(&.name)
          end
        end
        Definition.new(name: spec.tool, title: spec.title, description: spec.description,
          input_schema: schema)
      end
    end
  end
end

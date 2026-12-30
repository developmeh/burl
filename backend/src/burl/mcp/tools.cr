require "json"
require "../notes"
require "../outside_ids"
require "../terminal_text"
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
require "./path_roots"
require "./recipe_flag"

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
require "./help_topics"
require "./tools/writes"
require "./tools/attachments"
require "./tools/recipe_run"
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

      # The most a `burl_shader_set` source may hold. Every burl-ui that
      # opens the notebook compiles it, so an unbounded one is a cost
      # laid on every reader (plan 1967, L3). 256 KiB is far above any
      # hand-written shader.
      MAX_SHADER_SOURCE_BYTES = 262_144
      MIN_LINK_THRESHOLD_MB   =       1
      MAX_LINK_THRESHOLD_MB   =      64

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

      def initialize(@notes : Notes, @db : Database, announcer : Announcer? = nil,
                     @recipes : Bool = false,
                     @recipe_limits : RecipeLimits = RecipeLimits.new,
                     @counting : RecipeCounting? = nil)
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
        # The `data_version` the last write-log replay saw (WLOG-9): another
        # process's commit moves it, and the next call replays first.
        @replayed_at_version = @db.data_version
      end

      # How the last call met a notebook moved past this build, for the
      # server to decide whether a newer build can take it over
      # (MCPSELFUPGRADE, trigger 2).
      enum NewerOutcome
        # Refused, and this call committed nothing: a newer build may run
        # the same request again.
        Clean
        # Refused after this call committed something: running it again
        # would apply that part twice, so it never is.
        Committed
        # Saved in the write log: the newer build's startup replay adds it,
        # so the request is never run again.
        Kept
      end

      @newer_outcome : NewerOutcome? = nil

      # Asked when a call meets a newer notebook: the sentence to add when
      # no newer burl-mcp is installed, or nil when one is (the server then
      # hands it the session). Unset, nothing is added.
      property no_newer_build : Proc(String?)? = nil

      getter announcer : Announcer

      # The last call's `NewerOutcome`, once.
      def take_newer_outcome : NewerOutcome?
        outcome = @newer_outcome
        @newer_outcome = nil
        outcome
      end

      private def no_newer_sentence : String
        @no_newer_build.try(&.call).try { |s| " #{s}" } || ""
      end

      # An older burl may have kept changes in the write log since this
      # server last looked (ADR-0070 section 4, plan 2320 WLOG-9). Only
      # another connection's commit moves `data_version`, and this one's
      # own replay does not, so it is asked once per outside commit, and an
      # empty log costs `WriteLog.any?`'s one query. A second server
      # replaying the same entries finds each one gone and skips it.
      private def replay_outside_entries! : Nil
        version = @db.data_version
        return if version == @replayed_at_version
        @replayed_at_version = version
        WriteLog.replay!(@db.db)
      rescue SQLite3::Exception
        # A notebook replaced on disk or moved away refuses even the
        # version read. No replay then: the tool meets the same refusal
        # and answers it with the advice that names what it did, which
        # reads this call's commit count, taken after this.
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

      # A save kept in the write log (ADR-0070, plan 2320 WLOG-3): the
      # notebook is a newer burl's, so the change waits there for it. Not
      # a failure and not retry advice: the change is saved, and sending
      # it again would add it twice. A restart alone does not help on the
      # same binary, so the advice names both steps (coordinator,
      # 2026-12-07).
      KEPT_ADVICE = "kept: a newer burl upgraded this notebook while this server had it open, so " \
                    "this change was saved in the notebook's write log. The newer burl adds it to " \
                    "the note when its window or its burl-mcp next opens the notebook. Do not send " \
                    "it again. To write normally, upgrade burl and restart this burl-mcp."

      # The same for a notebook that was newer before this server opened it.
      KEPT_ADVICE_NEWER = "kept: a newer burl than this burl-mcp wrote this notebook, so this change " \
                          "was saved in the notebook's write log. The newer burl adds it to the note " \
                          "when its window or its burl-mcp next opens the notebook. Do not send it " \
                          "again. To write normally, upgrade burl and restart this burl-mcp."

      # The answer to a call whose save went to the write log. It carries
      # no `hash`: the note has no new version to chain on.
      private def kept_answer(kept : KeptInLog, suffix : String = "") : String
        JSON.build do |json|
          json.object do
            json.field "kept" do
              json.object do
                json.field "seq", kept.seq
                json.field "note", kept.note
                json.field "link", NoteLink.for(kept.note)
              end
            end
            json.field "merge", nil
            json.field "advice", (kept.while_open? ? KEPT_ADVICE : KEPT_ADVICE_NEWER) + suffix
          end
        end
      end

      # The same refusal, when what held the file was a compaction in
      # another process (`Database#compacting_elsewhere?`, plan 247,
      # COMPACTMCP). A compaction can outlast `busy_timeout`, so the advice
      # says to wait rather than to call again at once.
      COMPACTING_ADVICE = "the notebook is being compacted by another burl process, and this call was " \
                          "rejected before it wrote anything. Nothing changed. Wait a few seconds, then " \
                          "call the same tool again with the same arguments."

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
            Annotations.note_id_of(@db.db, sid)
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
        put_away_words(id).try { |words| raise ToolFailure.new(words) }
      end

      # The words a write is refused with for a note that is archived or in
      # Deleted, or nil for any other. The tools and a sent recipe say the
      # same ones.
      def put_away_words(id : Int64) : String?
        row = Notes.brief(@db.db, id)
        return if row.nil? || (row[1].zero? && row[2].zero?)
        # The section carries `deleted` too (ADR-0066); each tool answers for
        # it by name, as `burl_note_delete` does with "Only a person empties it".
        return if row[3] == Deleted::SECTION_STABLE_ID
        # A note in Deleted is read-only as an archived one is, but its way
        # out is different: an agent may restore it, and only a person
        # deletes it for good (ADR-0065). Asked of the row's `deleted`
        # (ADR-0066), so the guard adds no read through `Notes` (the spec
        # "reads the flag off the row" counts them).
        unless row[2].zero?
          return "note #{id} (#{row[0].inspect}) is in Deleted: it is read-only, and only a person " \
                 "deletes it for good, in burl. burl_note_restore with its id puts back a note at " \
                 "the top of Deleted. Nothing was written."
        end
        "note #{id} (#{row[0].inspect}) is archived: it is read-only. " \
        "Archiving is one-way from here " \
        "-- a person moves a note back out of the Archive section in burl itself. " \
        "Read it with burl_note_read; nothing was written."
      end

      def call(name : String, arguments : JSON::Any) : String
        # `#definitions`, not `DEFINITIONS`: the filtered list is what
        # this server OFFERS, and a name it does not offer must not be
        # callable by somebody who knows it anyway. Validating against
        # the constant here is what made the first version of the
        # operator refusal a listing change rather than a refusal --
        # the tools vanished from `tools/list` and answered `tools/call`
        # perfectly.
        @newer_outcome = nil
        @recipe_committed = false
        raise UnknownTool.new("Unknown tool: #{name}") unless definitions.any? { |d| d.name == name }
        # WLOG-9: before the tool reads, so it reads what an older burl
        # kept and this one has now applied. Before the count below, so a
        # replay's commits are not this call's.
        replay_outside_entries!
        # Read back in the `ReplacedRefused` rescue below: whether this
        # call committed anything before it was refused.
        commits_before = @db.commits

        # Before dispatch, not inside a handler: a refusal that fires
        # after a tool has started writing is a refusal that has already
        # changed something, and the message promises it did not.
        refuse_if_archived(name, arguments)

        # No tool ticks or unticks a question's option (note 2899).
        text = QuestionTicks.kept do
          dispatch_recipe(name, arguments) ||
            dispatch_verb(name, arguments) || dispatch_read(name, arguments) ||
            dispatch_write(name, arguments) ||
            dispatch_annotations(name, arguments)
        end
        raise UnknownTool.new("Unknown tool: #{name}") if text.nil?

        if MUTATING.includes?(name) || @recipe_committed
          # A write through this server answers a question as surely as
          # one from burl-ui, and `data_version` cannot see it: the counter
          # moves only for other connections' commits (plan 309).
          begin
            @announcer.wrote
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
          rescue ex
            # A sent run has committed and its answer holds its run id: told
            # as an error it would be sent again (note 2963).
            raise ex unless @recipe_committed
            TerminalText::ERROR.puts "burl-mcp: after a sent run was written: #{ex.class}"
          end
        end
        text
      rescue ex : KeptInLog
        # Before the arms below, and answered rather than raised: the
        # change is saved in the write log. No announce and no `#save`,
        # because nothing landed in the note (WLOG-3).
        @newer_outcome = NewerOutcome::Kept
        kept_answer(ex, no_newer_sentence)
      rescue ex : NewerFileRefused | UnknownSchemaRefused
        # The notebook moved past this build. Whether a newer build may run
        # this request again turns on whether it committed anything here,
        # read off the commit hook as the arms below do: a request run on
        # both builds after a partial commit would land that part twice.
        @newer_outcome = @db.commits == commits_before ? NewerOutcome::Clean : NewerOutcome::Committed
        sentence = no_newer_sentence
        raise ex if sentence.empty?
        raise ToolFailure.new("#{ex.message}#{sentence}")
      rescue ex : QuestionTicks::Refused
        raise ToolFailure.new(ex.message)
      rescue WriteRefused
        raise ToolFailure.new(@db.compacting_elsewhere? ? COMPACTING_ADVICE : RETRY_ADVICE)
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
        when "burl_help"              then help(arguments)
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
        offered = @recipes ? DEFINITIONS + [RECIPE_RUN_DEFINITION, RECIPE_STEPS_DEFINITION, RECIPE_UNDO_DEFINITION] : DEFINITIONS
        return offered unless Guidance::Operator.denied?
        offered.reject { |d| d.name.starts_with?("burl_guidance_") }
      end

      # Whether this server was started with `--recipes`.
      getter? recipes : Bool

      # Set with `--count-recipes`.
      getter counting : RecipeCounting?

      # Writes what the calls so far added to the counts. The server asks
      # this once an answer has gone.
      def count_now : Nil
        @counting.try(&.flush)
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
               "archived":{"type":"boolean","description":"Include archived notes too. Default false: archived notes are settled facts and a search leaves them out unless asked. When true they come back AFTER the live ones, each row flagged archived, with live_count and archived_count saying where the boundary is."}},
             "required":["query"]}
            JSON
        ),
        Definition.new(
          name: "burl_search_vocabulary",
          title: "List the filter vocabulary",
          description: "List the words burl_search_query's filters can be made of, " \
                       "each with how many tasks carry it: the projects, contexts, " \
                       "key: pair keys, key:value pairs and priorities this file " \
                       "already uses. Ask this first, so a query is built from " \
                       "words that exist rather than guessed; the count tells two " \
                       "near-identical tags apart.\n\n" \
                       "Read filter, not label: filter is the exact token to pass " \
                       "to burl_search_query (in tag, pair, prio or group), and " \
                       "is null only for an entry this tool did not build. A " \
                       "pair_key filter is a WILDCARD, and a pair_value is one " \
                       "whole pair. label is the word as a person writes it, and " \
                       "name is the bare word. The population is every task in the " \
                       "file, done or not. Most-used first; truncated says whether " \
                       "the listing was cut and offset reaches the rest.\n\n" \
                       "burl_help topic \"tool-details\" has the rest.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "family":{"type":"string","enum":#{FAMILY_ENUM},"description":"List only this family of word; omit for all six"},
               "limit":{"type":"integer","description":"Maximum words to list, 1-#{MAX_CHANGE_LIMIT}, default #{DEFAULT_VOCABULARY_LIMIT}. count is always the full total and truncated says whether the listing was cut"},
               "offset":{"type":"integer","description":"Where this page starts in the most-used-first list, 0 or greater, default 0; pass offset + limit for the next page while truncated is true. An offset past the end answers with an empty page and an honest count, not an error"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_search_query",
          title: "Run a structured search",
          description: "Run one structured search: text, tags, contexts, key:value pairs, priorities, " \
                       "which kinds of line to look at, which subtrees to look in, any/all grouping. " \
                       "It is the engine behind burl's search drawer; burl_search is the older, " \
                       "simpler tool over titles and bodies, and this is the one that can filter. " \
                       "EXECUTED, NEVER STORED: nothing here writes. Ask burl_search_vocabulary " \
                       "first for the words this file uses. Matched notes are in notes.notes, " \
                       "matched task lines in open.tasks and done.tasks (burl_task_list's row " \
                       "shape, addressed by the same note_id and line). Every filter value is a " \
                       "token spelled as a saved view spells it: tag takes +project or @context, " \
                       "pair takes key:value, prio takes (A), and a leading - excludes. " \
                       "Same-kind terms are OR'd and the kinds AND'd; group is the explicit form. " \
                       "kind [\"questions\"] matches the heading line of every burl question, and " \
                       "a state term (?open, ?done, ?stale) in a group narrows it: A state term " \
                       "turns the questions kind on. A query needs something to look for: find, " \
                       "or a tag, pair, prio or group term. burl_help topic \"search\" has the rest: " \
                       "the listings, paging, fingerprint, widenings, lines.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "find":{"type":"string","description":"Text to look for; omit for a filters-only query"},
               "match":{"type":"string","enum":#{MATCH_ENUM},"description":"How find is compared: text (default) is a plain substring, #{SmartView::MATCH_REGEX} compiles it as a regular expression"},
               "case":{"type":"string","enum":#{CASE_ENUM},"description":"Whether find distinguishes case; defaults to #{SmartView::CASE_INSENSITIVE} for text and #{SmartView::CASE_SENSITIVE} for #{SmartView::MATCH_REGEX}"},
               "kind":{"type":"array","items":{"type":"string","enum":#{KIND_ENUM}},"description":"Which kinds of line find matches; omit for all four. An empty array is rejected"},
               "in":{"type":"array","items":{"type":"string"},"description":"Scope entries: +<stable_id> searches that note and its subtree, -<stable_id> excludes one. Omit to search the whole file"},
               "tag":{"type":"array","items":{"type":"string"},"description":"+project or @context tokens, a leading - to exclude. Same-kind tokens are OR'd"},
               "pair":{"type":"array","items":{"type":"string"},"description":"key:value tokens, e.g. due:2026-09-13, a leading - to exclude. due_before:YYYY-MM-DD and due_after:YYYY-MM-DD keep tasks whose due: day is strictly before or after that day (the day itself is excluded); give both for the days between. No ranges, no relative forms"},
               "prio":{"type":"array","items":{"type":"string"},"description":"Priority tokens written (A), a leading - to exclude"},
               "group":{"type":"array","description":"Explicit grouping: each group joins its own terms with any or all, and the groups are AND'd. One level, no nesting","items":{"type":"object","properties":{"join":{"type":"string","enum":#{JOIN_ENUM},"description":"any OR's this group's terms, all AND's them"},"terms":{"type":"array","items":{"type":"string"},"description":"Tokens in the same spelling as tag, pair and prio, or a question state: ?open, ?done or ?stale, which turns the questions kind on"}},"required":["join"]}},
               "lines":{"type":"integer","description":"Context lines reported around a hit, #{Search::MIN_CONTEXT_LINES}-#{Search::MAX_CONTEXT_LINES}, default #{Search::DEFAULT_CONTEXT_LINES}"},
               "include_done":{"type":"boolean","description":"true makes the done list carry rows; default false (done.count is still reported)"},
               "archived":{"type":"boolean","description":"Include archived notes too. Default false: archived notes are settled facts and a query leaves them out unless asked. When true they come back AFTER the live ones, each row flagged archived, with archived_count and archived_band saying where the boundary is and whether to draw one"},
               "include_lines":{"type":"boolean","description":"true makes the lines list carry rows as well as its count; default false, which still reports lines.count. A row is {note_id, line, text, reasons, heading, heading_level} -- the matching body lines themselves, plus the context lines the lines argument asks for"},
               "offset":{"type":"integer","description":"Where the page starts within each of notes, open and done, 0 or greater, default 0. Compare fingerprint across pages: it is a digest of the matched task lines, and a change means the population moved and the pages no longer partition"},
               "limit":{"type":"integer","description":"Maximum notes and maximum tasks per page, 1-#{MAX_CHANGE_LIMIT}, default #{DEFAULT_TASK_LIMIT}. Each listing's count is always the full total it matched"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_view_run",
          title: "Run a saved view",
          description: "Run a saved view, a note the person kept a search as, and " \
                       "answer in burl_search_query's shape: notes.notes as {id, title, archived}, " \
                       "open.tasks and done.tasks as burl_task_list's rows, query as the clause " \
                       "lines the view carries, plus searched, total, skipped and " \
                       "widenings. A view is hidden from burl_tree and burl_search_query; " \
                       "the person who made it, or burl_note_read on an id " \
                       "you have, is how you learn its id.\n\n" \
                       "READ unsupported BEFORE TRUSTING THE RESULT. It lists the " \
                       "view's lines this build could not read, each with its line " \
                       "number, exact text and whether the key was unknown or its " \
                       "value unreadable. Those lines are kept and were NOT " \
                       "applied, so the search that ran may be narrower or wider " \
                       "than the view asks for. Never rewrite the view to remove " \
                       "them. runnable false means the view has no find text, tag, " \
                       "pair or priority term, so nothing ran and every count is " \
                       "zero for that reason.\n\n" \
                       "This only reads; it does not edit the view. burl_help " \
                       "topic \"tool-details\" has the rest.",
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
          description: "Keep a query as a saved view: a note the person can open " \
                       "again, which travels with the file. ONLY WHEN A PERSON HAS " \
                       "ASKED FOR A SLICE TO BE KEPT. To run a query use " \
                       "burl_search_query, which stores nothing. Saving a view " \
                       "puts a permanent note in somebody else's notebook.\n\n" \
                       "It takes exactly burl_search_query's filter arguments, so " \
                       "a query you ran and they liked is kept by repeating the " \
                       "same call here. The view is created at the root. Pass " \
                       "title if the person named it; otherwise it is named SEARCH " \
                       "followed by the query's subject. A query that asks nothing " \
                       "is rejected, and so is a group with no terms. The query " \
                       "field in the answer is what was written, so read it. Run " \
                       "one with burl_view_run. No tool here edits or deletes a " \
                       "view; those are the person's to do.\n\n" \
                       "burl_help topic \"tool-details\" has the rest.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "title":{"type":"string","description":"What the person called it; omit for the name burl would give it. Must not be blank"},
               "find":{"type":"string","description":"Text to look for; omit for a filters-only view"},
               "match":{"type":"string","enum":#{MATCH_ENUM},"description":"How find is compared: text (default) is a plain substring, #{SmartView::MATCH_REGEX} compiles it as a regular expression"},
               "case":{"type":"string","enum":#{CASE_ENUM},"description":"Whether find distinguishes case; defaults to #{SmartView::CASE_INSENSITIVE} for text and #{SmartView::CASE_SENSITIVE} for #{SmartView::MATCH_REGEX}"},
               "kind":{"type":"array","items":{"type":"string","enum":#{KIND_ENUM}},"description":"Which kinds of line find matches; omit for all four"},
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
                       "again; accepted says whether it is in force. " \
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
          description: "Read one note: body text, line ids (blocks), hash, and its guidance. " \
                       "Pass hash back as burl_note_set_body's base to merge instead of " \
                       "overwrite. A big note comes back one page at a time: ALWAYS check " \
                       "next, and pass a non-null one back unchanged as after, or you hold a " \
                       "prefix that looks whole. write_conflicts above 0 means the owner is " \
                       "owed an answer about text in this note: say so, do not write it again. " \
                       "Ids alone are enough to write a line: zip blocks with body's lines, and do " \
                       "not ask for blocks:\"full\". On a large note pass blocks:false to " \
                       "leave the ids out. " \
                       "burl_help topic \"reading\" has the rest: versions across pages, " \
                       "sections, damaged notes, the memo.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "blocks":{"type":["string","boolean"],"enum":["full","ids",false],"description":"\\"ids\\" (default) is the line ids, \\"full\\" adds each line's text, false omits blocks"},
               "after":{"type":"string","description":"The next from the previous page, unchanged; omit for the first page"},
               "limit":{"type":"integer","description":"At most this many lines per page, 1-#{MAX_CHANGE_LIMIT}; a page may be shorter"},
               "section":{"type":"string","description":"Markdown only: read one heading's section, named by its text, with its #s, or by its stable_id"}},
             "required":["id"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_grep",
          title: "Find lines in a note",
          description: "Find the lines of one note that contain pattern, each " \
                       "shown with context lines above and below (2 by default), " \
                       "so you can confirm the spot and then write after the right " \
                       "line: burl_note_insert_lines' after takes a stable_id from " \
                       "here. Works on every note format.\n\n" \
                       "pattern is PLAIN TEXT unless you pass regex: true; then it " \
                       "is a PCRE2 regular expression, and one that does not " \
                       "compile is rejected with the reason. case is " \
                       "burl_search's. A grep that costs more than 2 seconds is " \
                       "rejected as too expensive.\n\n" \
                       "The answer is hunks, each a list of {line, stable_id, text}, line being " \
                       "0-based. No match is an empty hunks list, not an error. " \
                       "hash names the version; pass it as base when you write. A " \
                       "large result is paged: next is ALWAYS PRESENT, null when " \
                       "you have every match, otherwise a line id to pass back as " \
                       "after.\n\n" \
                       "burl_help topic \"tool-details\" has the rest.",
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
          description: "List notes, without bodies, as {count, notes: [{id, parent_id, title, format, " \
                       "...}]}, a flat list: build the tree from parent_id. With no id, every " \
                       "note; with an id, that note and its descendants.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Root note to list from; omit for the whole database"},
               "depth":{"type":"integer","description":"How many levels below the root to include; omit for all"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_help",
          title: "How to use these tools well",
          description: "The longer rules for the burl tools, read on demand. Topics: editing, tasks, task-writes, search, notebook, tool-details, reading. " \
                       "Call with no topic to list them. Needs no database.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "topic":{"type":"string","description":"A topic name; omit to list the topics"}},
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
          description: "Replace a note's entire body text. Read the note first: " \
                       "this discards whatever was there. To add to a note use " \
                       "burl_note_append; to change a line or a few use " \
                       "burl_note_set_line, burl_note_insert_lines or " \
                       "burl_note_replace_lines.\n\n" \
                       "Pass exactly one of base or force, and exactly one of body " \
                       "or lines. base is the hash burl_note_read returned for the " \
                       "version you edited; the write is three-way merged with " \
                       "anything that landed since. With base, send lines, an " \
                       "array of {stable_id, text} taken from burl_note_read's " \
                       "blocks (omit stable_id on a new line), not body. force: " \
                       "true is for a write that read nothing: a line that has " \
                       "text keeps it and yours is filed as a proposal for the " \
                       "owner, so read the note again afterward.\n\n" \
                       "merge.diverged true: read the note again before writing " \
                       "again. merge.awaiting_resolution true: a collision was " \
                       "queued for the owner; stop and tell them. A second write " \
                       "takes the decision from them.\n\n" \
                       "burl_help topic \"editing\" has the rest.",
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
                       "burl_note_read gave it. Prefer this over " \
                       "burl_note_set_body whenever you change one line or a few: " \
                       "set_body sends the whole note back.\n\n" \
                       "Pass exactly one of base or force, as on " \
                       "burl_note_set_body. base is the hash burl_note_read " \
                       "returned for the version you took the stable_id from. " \
                       "force: true is for a write that read nothing: a line that " \
                       "has text keeps it and yours is filed as a proposal " \
                       "(merge.awaiting_resolution true).\n\n" \
                       "merge.diverged true: read the note again before writing " \
                       "again. merge.awaiting_resolution true: stop and tell the " \
                       "owner. stable_id must name a line of the note, since an id " \
                       "from another note is rejected. text is one line: to add " \
                       "lines use burl_note_insert_lines, to replace or delete " \
                       "several use burl_note_replace_lines.\n\n" \
                       "burl_help topic \"editing\" has the rest.",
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
          description: "Insert one or more lines after a line of a note, named by " \
                       "the stable_id burl_note_read gave it, or at the top when " \
                       "after is omitted. You send only the new lines, never the " \
                       "rest of the note. Each entry of lines is one line, with no " \
                       "newlines.\n\n" \
                       "Pass exactly one of base or force, as on " \
                       "burl_note_set_line; use base (the hash of the read you " \
                       "took after from). Text somebody else wrote between your " \
                       "read and this insert survives. after must still be a line " \
                       "of the note: a line deleted or rewritten since your read " \
                       "is rejected and nothing is inserted, so read again.\n\n" \
                       "In a markdown note, under names a heading instead of a " \
                       "line: the lines go at the end of its section. A missing or " \
                       "ambiguous heading is rejected with the candidates listed. " \
                       "Pass after or under, not both.\n\n" \
                       "The answer is the note's hash and the merge verdict, not " \
                       "its text. burl_help topic \"tool-details\" has the rest.",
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
                       "and to from): under force nothing goes, lines are added. " \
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
               "force":{"type":"boolean","description":"true writes with no base and removes nothing: your lines are added beside the run, no proposal. Exactly one of base or force is required."}},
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
          description: "Reparent a note, with its whole subtree. Omit parent_id for a root " \
                       "note. Without after_id it is the last child; with it, placed after " \
                       "that sibling. Rejected: a move under its own descendant, into the " \
                       "Archive section or under an archived note (burl_note_archive is the " \
                       "way in). guidance_left in the answer names guidance the note left.",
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
          description: "Move a note AND every note beneath it into Deleted, read-only " \
                       "until the person empties it in burl. Returns restore, the " \
                       "arguments for burl_note_restore that undo it. A note already in " \
                       "Deleted is refused: only a person deletes for good.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"id":{"type":"integer","description":"Note to delete, along with its descendants"}},
             "required":["id"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_restore",
          title: "Undo a delete",
          description: "Undo burl_note_delete: pass its restore, and the note goes back " \
                       "where it was, or to the top if its old parent is gone. A notes " \
                       "and blocks payload from an older burl is still accepted.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"From burl_note_delete's restore"},
               "notes":{"type":"array","description":"From an older burl_note_delete, unmodified","items":{"type":"object"}},
               "blocks":{"type":"array","description":"From an older burl_note_delete, unmodified","items":{"type":"object"}}}}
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
          description: "Attach a file to a note, from any folder this server's " \
                       "user can read. The path is on the machine running this server, " \
                       "not wherever the file came up in conversation. A file " \
                       "up to link_threshold_mb (50 by default) is copied into the " \
                       ".burl; a larger one is recorded as a shortcut to its path, " \
                       "which is never read or copied and stops working if the file is " \
                       "moved or deleted. The result says which, and its source_path " \
                       "is the file taken, with links followed. " \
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
          description: "List tasks, each with the note id and line that address it: " \
                       "burl_task_complete, burl_task_edit, burl_task_delete and " \
                       "burl_task_move take that pair. Reads todotxt notes and markdown " \
                       "checkbox items (source says which grammar); an unadopted markdown " \
                       "item is prose with a box on it (adopted false, pairs empty), so the " \
                       "project, context and due_before filters match todotxt and adopted markdown " \
                       "tasks, never an unadopted item. Archived notes only with archived " \
                       "true; Deleted ones never. " \
                       "INDENTATION IS STRUCTURE: a task under another is its subtask " \
                       "(depth, parent_line, children, open_children), so never strip " \
                       "leading whitespace. The answer is two lists, open and done, each " \
                       "with count (the full total) and truncated; done carries no rows " \
                       "unless include_done is true. Page with offset and limit FOR AS LONG " \
                       "AS fingerprint IS UNCHANGED, and start over if it moved. " \
                       "burl_help topic \"tasks\" has the rest.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"List only this note's tasks; omit for all live notes'"},
               "limit":{"type":"integer","description":"Tasks per list per page, 1-#{MAX_CHANGE_LIMIT}, default #{DEFAULT_TASK_LIMIT}; count is always the full total"},
               "offset":{"type":"integer","description":"Where the page starts within each list, default 0; past the end is an empty page, not an error"},
               "include_done":{"type":"boolean","description":"true fills the done list with rows; default false. done.count is always reported"},
               "archived":{"type":"boolean","description":"true lists archived notes' tasks too"},
               "project":{"type":"string","description":"Keep tasks with this +project tag, named without the +"},
               "context":{"type":"string","description":"Keep tasks with this @context tag, named without the @"},
               "due_before":{"type":"string","description":"Keep tasks whose due: date is strictly before this YYYY-MM-DD; drops tasks with no due date"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_task_complete",
          title: "Complete a task",
          description: "Mark one task done and change nothing else. A #{Tasks::FORMAT} line gains a " \
                       "leading \"x \" and today's date; a #{Tasks::MARKDOWN_FORMAT} item's checkbox " \
                       "becomes [x] (an adopted item, see adopted in burl_task_list, also gets the " \
                       "date: \"- [x] <completed> <created> text\"). Address it by the note_id and " \
                       "line burl_task_list reports and pass that task's raw: a line that moved is " \
                       "rejected, where without raw the call acts on whatever sits there. done false " \
                       "reopens it. kv appends key:value pairs to a todotxt task (a key the line " \
                       "already has is rejected; burl_task_edit sets one). Calling it twice is " \
                       "harmless (changed false). merge.awaiting_resolution true means stop and " \
                       "tell the owner. burl_help topic \"task-writes\" has the rest.",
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
          description: "Add one todo.txt task to a todotxt note; markdown notes are rejected. " \
                       "With neither parent_line nor before_line it is appended last and no " \
                       "line index moves. parent_line makes it a SUBTASK of the task on that " \
                       "line (burl indents it); before_line inserts it IN FRONT OF that task " \
                       "at its depth, which is how to add to a priority-sorted list; both " \
                       "together are rejected. With either, text must not begin with whitespace, " \
                       "and LINE NUMBERS SHIFT: list again before addressing a line. A NEW TASK " \
                       "WILL NOT BE WRITTEN OUT OF A PRIORITY ORDER THAT IS ALREADY THERE; this " \
                       "holds for all three placements, parent_line included, so use before_line. " \
                       "text is written verbatim and may not carry key:value pairs: pass them " \
                       "in kv. The reply is {task, merge}: merge.awaiting_resolution true means " \
                       "stop and tell the owner. burl_help topic \"tasks\" has the rest.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"The #{Tasks::FORMAT} note to append the task to, as burl_task_list reports it"},
               "text":{"type":"string","description":"The task's sentence, one line, written verbatim (+project and @context are part of it); no key:value pair, which goes in kv; no leading whitespace with parent_line or before_line"},
               "parent_line":{"type":"integer","description":"Make the new task a subtask of the task on this line, as burl_task_list reports it"},
               "before_line":{"type":"integer","description":"Insert the new task in front of the task on this line; rejected with parent_line"},
               "raw":{"type":"string","description":"That line's raw from burl_task_list; if it no longer reads so, the call is rejected. Needs parent_line or before_line"},
               "kv":{"type":"string","description":"Whitespace-delimited key:value pairs appended to the new line, e.g. estimate:3h; no key may repeat, and text may carry none"}},
             "required":["note_id","text"]}
            JSON
        ),
        Definition.new(
          name: "burl_task_edit",
          title: "Edit a task",
          description: "Change parts of one todo.txt task in place, addressed by the note_id and line " \
                       "burl_task_list reports, with that task's raw (a line that moved is rejected, " \
                       "where without raw it edits whatever sits there); todotxt notes only. Every " \
                       "field is optional, absent untouched, but text replaces the whole sentence, " \
                       "DROPPING key:value pairs: restate +tags in it, pass pairs in kv or due. " \
                       "Also priority A-Z or null, done, reopen; dropped names what an edit removed. The line's leading " \
                       "whitespace is NOT part of text: it is nesting, kept across the edit, and text " \
                       "beginning with whitespace is rejected; burl_task_move repositions. A priority " \
                       "change that would break an order the note already has is REJECTED: move the " \
                       "task first. merge.awaiting_resolution true means stop and tell the owner. " \
                       "burl_help topic \"task-writes\" has the rest.",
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
          description: "Remove one todo.txt task line, that line and nothing else, addressed by the " \
                       "note_id and line burl_task_list reports; todotxt notes only. Use it rather " \
                       "than rewriting the body with burl_note_set_body: it touches one line, so it " \
                       "cannot destroy a concurrent edit. LINE NUMBERS SHIFT: every line below moves " \
                       "up by one, so list again before the next delete. before in the result holds " \
                       "the deleted line's exact bytes, the only record of it: keep it if you may " \
                       "want it back. Deleting a task does NOT delete the tasks indented under it: " \
                       "they become subtasks of the nearest less-indented task above. markdown " \
                       "notes are rejected. merge.awaiting_resolution true means stop and tell the " \
                       "owner. burl_help topic \"task-writes\" has the rest.",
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
          description: "Move one todo.txt task so it sits immediately IN FRONT OF another, changing no " \
                       "text; todotxt notes only, both lines addressed by the note_id and line " \
                       "burl_task_list reports, each with its raw (raw, before_raw: a line that moved " \
                       "is rejected). Use it for a note whose ORDER means something, such as a " \
                       "priority-sorted list, instead of rewriting the body. THE TASK'S SUBTASKS " \
                       "TRAVEL WITH IT. IT REORDERS WITHIN ONE LEVEL AND NEVER RE-PARENTS: " \
                       "before_line must name a task at the same depth, and one inside the moved " \
                       "task's own span is rejected. LINE NUMBERS SHIFT: list again before " \
                       "addressing a line. markdown notes are rejected. merge.awaiting_resolution " \
                       "true means stop and tell the owner. burl_help topic \"task-writes\" has the " \
                       "rest.",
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
          description: "Report what draining a copy back into this database would " \
                       "do. NOTHING IS WRITTEN and " \
                       "no tool here performs the drain; a person does " \
                       "that with \"Import from a copy...\" in burl. The path must " \
                       "name a copy that shares history with this database, in any " \
                       "folder; any other .burl is " \
                       "rejected.\n\n" \
                       "Reports changed notes (kind: created, deleted, moved, " \
                       "renamed, retitled, restyled, guidance, remark, archived, " \
                       "unarchived) " \
                       "and changed blocks (kind: " \
                       "added, removed, merged, conflict), plus clean (true when " \
                       "nothing would conflict) and empty (true when nothing would " \
                       "change). attachment_count, attachment_bytes and " \
                       "settings_count say what the drain would bring, and decoration names " \
                       "shader and binding changes. A copy not " \
                       "moved since its last drain has " \
                       "nothing_to_do true.\n\n" \
                       "burl_help topic \"tool-details\" has the rest.",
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
          description: "The remarks (annotations) a person wrote in the margin of " \
                       "their notes, each against one line. Read these as feedback " \
                       "addressed to you. Pass id for one note's remarks, or omit " \
                       "it for every remark in the file. Each row has the remark's " \
                       "text, author and at, the line it is on now (line, " \
                       "line_text, heading), and line_snapshot, the line as it " \
                       "read when the remark was written. A remark whose line was " \
                       "deleted is retired: line, line_text and heading are null. " \
                       "Retired remarks are listed unless include_retired is " \
                       "false, and removed ones are left out unless " \
                       "include_removed is true: include_retired defaults to TRUE, " \
                       "include_removed to FALSE. retired_count and removed_count " \
                       "are the full totals.\n\n" \
                       "An author of exactly 32 hex characters is a person; any " \
                       "other author is an agent. Answer a remark with " \
                       "burl_annotation_add and its line_stable_id; take one out " \
                       "with burl_annotation_remove. Listing marks the remarks " \
                       "returned as seen, which clears them from burl_note_read's " \
                       "memo.new_remarks.\n\n" \
                       "burl_help topic \"tool-details\" has the rest.",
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
          description: "The queue of lines two writers changed at once on this " \
                       "database: the conflicts a write reports as " \
                       "awaiting_resolution, not the ones a drain leaves (those " \
                       "are burl_conflict_list). Each row is one incoming version " \
                       "of one line, with base (the common ancestor), mine (what " \
                       "the note holds right now) and theirs (the version that was " \
                       "never applied; this queue is its only copy). number and " \
                       "of_line place the row in its line's list, and origin says " \
                       "whether a version was submitted or stored.\n\n" \
                       "READ-ONLY, and this is the tool that tells you a note " \
                       "already owes somebody a decision. No tool here answers " \
                       "one, because every answer discards a version somebody " \
                       "wrote; a person answers in burl, at the mark in the " \
                       "gutter. Rewriting a note listed here takes that decision " \
                       "from them: report it instead.\n\n" \
                       "burl_help topic \"tool-details\" has the rest.",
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
                       "still acts on that one, so later notes go there too. An assistant " \
                       "reaches the new file only once someone points an MCP client at it. " \
                       "The new database has no notes but is a complete, valid .burl. Its " \
                       "folder must exist and its name end in .burl. An existing file is never overwritten.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "path":{"type":"string","description":"Absolute path for the new file, on the machine holding this server. Ends in .burl. ~ is not expanded and relative paths are rejected, because the client cannot see this process's working directory"}},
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
                       "its notes fall back to the plain text marker. A new or changed " \
                       "source waits for the file's owner to allow it, its notes drawing " \
                       "text markers until then; that is the trust model working, not a " \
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
                       "that was bound; burl_binding_set there again restores it, but not a " \
                       "reach the person set on it. Rejected if that region is " \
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
          description: "Every question in a markdown note, in order, with its " \
                       "kind, its options and where it stands. state is " \
                       "unanswered, answered, invalid or stale; stale means closed " \
                       "without an answer (burl_question_stale). invalid means the " \
                       "text is something no answer produces, and problem says " \
                       "which. answers is the ticked options' text as written, a " \
                       "filled field included ('Other: Juniper'). field is true " \
                       "for a short-answer field. stable_id names the question's " \
                       "heading line as burl_question_ask's ask does. A note in " \
                       "another format has no questions.\n\n" \
                       "Reading marks every answered question's current answer as " \
                       "seen, which clears it from burl_note_read's " \
                       "memo.new_answers; marked_seen false means the marks could " \
                       "not be written.\n\n" \
                       "burl_help topic \"tool-details\" has the rest.",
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
          description: "Every kanban board in a markdown note, in order. A board " \
                       "is the section under a heading marked {board}, in one of " \
                       "two forms, given as form. \"list\": the heading lists its " \
                       "columns, as {board: Todo, Doing, Done}, and a card's " \
                       "col:<name> pair says which column it is in. \"headings\": a " \
                       "bare {board}, whose columns are the sub-headings in its " \
                       "section marked {swimlane}; a card is a checkbox under one.\n\n" \
                       "Each board has its index, form, heading stable_id and " \
                       "title, and its columns in order. Each card has its line's " \
                       "stable_id (what burl_board_move takes as card), its text, " \
                       "done, its column and placed, plus how many checkboxes are " \
                       "nested under it and how many are ticked. Cards are in line " \
                       "order within a column. hash names the version read: pass " \
                       "it as base to burl_board_move. A note that is not markdown " \
                       "has no boards.\n\n" \
                       "burl_help topic \"tool-details\" has the rest.",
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
                       "On a list board a card placed there stays. Pass exactly one of " \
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
          description: "Search the verbs that are also tools here, each the same operation as " \
                       "its tool; not every recipe step. mode \"prefix\" matches a name or " \
                       "pattern that starts with query, which is what to ask while a step is " \
                       "being typed; \"loose\" (the default) also matches a name or pattern that " \
                       "contains query or holds its letters in order, and a verb whose doc holds " \
                       "every word of it. Case is ignored. An empty query lists every verb. " \
                       "Results come in a stable order: names or patterns starting with query, then " \
                       "containing it, then holding its letters, then doc matches; each group by " \
                       "name. Each result carries the verb's name, its pattern (the phrase a " \
                       "recipe step writes, with a typed slot {param: kind} per parameter), its " \
                       "source, the tool that runs it, whether it writes, " \
                       "params (name, kind: note, attachment, date or text, description and " \
                       "required), and summary (what it does), doc_writes and doc_preview.",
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
          description: "Every line of a recipe that would not run, with the reason, as the app " \
                       "marks it. Nothing runs or is written. A recipe note " \
                       "(format recipe) is read whole: its first line is \"Recipe: <name>\" or, " \
                       "for a verb note (a step other recipes call), \"Verb: <pattern>\" " \
                       "then a \"Doc:\" line and one \"<slot>: meaning\" line per slot. A " \
                       "markdown note's ```recipe fences are read, not its prose. Each " \
                       "step is a verb's pattern (burl_recipe_steps, if there) with every {slot} " \
                       "filled by one value: a [[link]], a name bound earlier with " \
                       "\"as name\", or a \"quoted\" string (text, a filename, a date " \
                       "\"{today}\", or a note path \"Todo > {today}\"). Under Recipe: " \
                       "\"Doc: ...\", \"Schedule: every weekday at 07:00\" (or cron " \
                       "\\\"0 7 * * 1-5\\\"), \"Skip if missed\". Each issue has the 1-based line, " \
                       "character columns (end exclusive), message, and fix: true when it has " \
                       "one right answer. fixed_body is the text with every fix applied (lines " \
                       "moved or added), or null. Pass body to lint it in place of " \
                       "the note's text; the format decides how it is read. Other formats are rejected.",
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

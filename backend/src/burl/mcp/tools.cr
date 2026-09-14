require "json"
require "../notes"
require "../links_graph"
require "../markdown_headings"
require "../shaders"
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

      def initialize(@notes : Notes, @db : Database)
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
      MUTATING = {
        "burl_note_create", "burl_note_set_body", "burl_note_set_line", "burl_note_append",
        "burl_note_rename", "burl_note_move", "burl_note_set_format",
        "burl_note_delete", "burl_note_restore",
        "burl_attachment_add", "burl_attachment_delete",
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
        # Keeping a view is a `Notes#create` -- a row in `notes` exactly
        # as `burl_note_create`'s is, and it owes the file the same
        # save. `app_search.cr`'s `#keep_search!` says the same thing
        # from the other side: "a row in `notes` is a change to the
        # `.burl` exactly as any other write is; the tree does not see
        # it, but the lean tail must."
        "burl_view_create",
      }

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
                     "this database and this call was refused before it wrote anything. " \
                     "Nothing changed. Call the same tool again with the same arguments."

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
      def call(name : String, arguments : JSON::Any) : String
        raise UnknownTool.new("Unknown tool: #{name}") unless DEFINITIONS.any? { |d| d.name == name }

        text = dispatch_read(name, arguments) || dispatch_write(name, arguments)
        raise UnknownTool.new("Unknown tool: #{name}") if text.nil?

        if MUTATING.includes?(name)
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
          end
        end
        text
      rescue WriteRefused
        raise ToolFailure.new(RETRY_ADVICE)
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
        when "burl_note_create"       then note_create(arguments)
        when "burl_note_set_body"     then note_set_body(arguments)
        when "burl_note_append"       then note_append(arguments)
        when "burl_note_set_line"     then note_set_line(arguments)
        when "burl_note_rename"       then note_rename(arguments)
        when "burl_note_move"         then note_move(arguments)
        when "burl_note_set_format"   then note_set_format(arguments)
        when "burl_note_delete"       then note_delete(arguments)
        when "burl_note_restore"      then note_restore(arguments)
        when "burl_attachment_add"    then attachment_add(arguments)
        when "burl_attachment_delete" then attachment_delete(arguments)
        when "burl_task_complete"     then task_complete(arguments)
        when "burl_task_create"       then task_create(arguments)
        when "burl_task_edit"         then task_edit(arguments)
        when "burl_task_delete"       then task_delete(arguments)
        when "burl_task_move"         then task_move(arguments)
        when "burl_view_create"       then view_create(arguments)
        when "burl_database_create"   then database_create(arguments)
        when "burl_shader_set"        then shader_set(arguments)
        when "burl_shader_delete"     then shader_delete(arguments)
        end
      end

      def definitions : Array(Definition)
        DEFINITIONS
      end

      # --- reads ---

      private def search(args : JSON::Any) : String
        query = arg_s(args, "query")
        limit = arg_i32?(args, "limit") || 20
        mode = arg_s?(args, "mode") || "text"

        rows =
          case mode
          when "text"
            # FTS5 through `Notes#search`, which is also what Ctrl+F's
            # `all` scope uses.
            @notes.search(query, limit).map { |hit| {hit.id, hit.title} }
          when "regexp"
            @notes.search_regexp(query, limit)
          when "titles"
            @notes.search_titles_like(query, limit)
          else
            raise ToolFailure.new(%(mode must be "text", "regexp" or "titles", got #{mode.inspect}))
          end

        JSON.build do |json|
          json.object do
            json.field "mode", mode
            json.field "count", rows.size
            json.field "results" do
              json.array do
                rows.each do |(id, title)|
                  json.object do
                    json.field "id", id
                    json.field "title", title
                  end
                end
              end
            end
          end
        end
      end

      # The vocabulary listing is capped like every other listing here,
      # and its own number rather than the task default: this counts
      # *words*, and a notebook has far fewer distinct tags than tasks.
      DEFAULT_VOCABULARY_LIMIT = 200

      # The words this file's filters can be made of, counted (#540).
      #
      # `Search::Vocabulary.of` is the whole of the work, and it is the
      # same call the drawer's `+ filter` completion makes -- so what a
      # model may filter on and what a person is offered are one list
      # rather than two that drift. The population is every task in the
      # file, done or not, in either grammar; filtering the population
      # is `burl_search_query`'s job, after a term has been chosen.
      #
      # **`filter` is the field to read, not `label`.** Three of the
      # four families become a `burl_search_query` term on their own
      # and one does not: a pair *key* is half a `Search::Pair`, so
      # `due:` is a word this file uses and is not a filter, and
      # `filter` is null for exactly those. That is a fact about the
      # key rather than a gap in the query -- #519 is the ticket that
      # enumerates pair *values*, and until it lands there is nothing
      # here to complete `due:` with.
      private def search_vocabulary(args : JSON::Any) : String
        limit = change_limit(args, DEFAULT_VOCABULARY_LIMIT)
        entries = Search::Vocabulary.of(@tasks)
        if word = arg_s?(args, "family")
          wanted = vocabulary_family(word)
          entries = entries.select { |entry| entry.family == wanted }
        end

        JSON.build do |json|
          json.object do
            # The same pair every capped listing in this table reports,
            # and for the same reason: `count` is the full number
            # matched, above a listing that may be shorter than it.
            json.field "count", entries.size
            json.field "truncated", entries.size > limit
            json.field "terms" do
              json.array do
                entries.first(limit).each do |entry|
                  json.object do
                    json.field "family", vocabulary_family_word(entry.family)
                    json.field "name", entry.name
                    json.field "label", entry.label
                    json.field "count", entry.count
                    json.field "filter", entry.term ? entry.label : nil
                  end
                end
              end
            end
          end
        end
      end

      # A structured search: the engine the drawer runs, executed and
      # never stored (#540).
      #
      # ## It answers in two lists because a query asks two questions
      #
      # `notes` is every note that matched, as `{id, title}` --
      # `burl_search`'s shape, so the two search tools answer in one
      # vocabulary. `tasks` is every *task line* that matched, in
      # `burl_task_list`'s row shape, so a row this returns is
      # addressed by the same `{note_id, line}` pair `burl_task_complete`
      # and `burl_task_edit` take.
      #
      # A note whose task matched is in **both** lists, which is the
      # honest answer rather than a tidy one: `notes` says which notes
      # the query found and `tasks` says which of their lines did, and
      # a rule that hid one behind the other would be a rule nobody
      # could guess from the output.
      #
      # ## Executed, never stored
      #
      # Nothing here writes. A slice a model wants for the length of
      # one answer is this call; a slice a *person* asked to keep is a
      # saved view, and saving one is a different tool with a reason
      # attached to it.
      private def search_query(args : JSON::Any) : String
        refuse_done_filter(args)
        limit = change_limit(args, DEFAULT_TASK_LIMIT)
        offset = task_offset(args)
        include_done = arg_b?(args, "include_done") || false
        include_lines = arg_b?(args, "include_lines") || false
        query = build_query(args)

        # A query with no text and no terms is not a refusal in the
        # drawer -- it is an open panel nobody has typed into yet, and
        # `Search.run` correctly answers it with an empty document. A
        # tool call has no such state, and that empty document would
        # reach a model as "your filters matched nothing" when what
        # happened is that it asked no question. Refused here for
        # exactly the reason `#task_list` refuses to go through
        # `Tasks#of`: a zero a model will believe is worse than an
        # error it can act on.
        unless query.runnable?
          raise ToolFailure.new(
            "A query needs something to look for: pass find, or at least one " \
            "tag, pair, prio or group term. Filters alone (kind, in, case, " \
            "match, lines) narrow a search and are not one.")
        end

        document = Search.run(@notes, query)
        # `Match::Regexp` with a pattern that does not compile. The
        # engine reports it rather than raising because a drawer keeps
        # drawing while somebody types half a pattern; a tool call is
        # one shot with no half-typed state to preserve, so it becomes
        # the failure the caller can act on.
        if reason = document.error
          raise ToolFailure.new("find is not a valid regular expression: #{reason}")
        end

        JSON.build do |json|
          json.object do
            write_search_result(json, document, search_query_tasks(document),
              offset, limit, include_done, include_lines)
          end
        end
      end

      # One search document as JSON, and it is a method rather than the
      # tail of `#search_query` so that a **second** caller answers in
      # the same shape: #540's saved-view runner is the same document
      # from a different source, and a client that has learned to read
      # one answer should not have to learn a second.
      #
      # It writes fields into an object somebody else opened, so that
      # caller can add its own beside these -- the view runner's report
      # of the lines it could not read has no place in a search's
      # answer and every place in a view's.
      #
      # ## It answers in `burl_task_list`'s envelope since #539
      #
      # Both tools shipped in v1.47.0 with a flat `task_count` /
      # `tasks_truncated` / `tasks` trio and a tri-state `done` filter,
      # and #539's own decision is that "the same count / pagination /
      # done-on-request contract is the one the search epic's query tool
      # returns, so a caller learns one shape". Landing #539 without
      # moving these two would have made that sentence false in the same
      # tree it was written into, so they move in one commit.
      #
      # **`notes` is the query's answer and is deliberately NOT narrowed
      # by `include_done`.** A note whose only task hits are completed
      # lines still appears there, with no rows of its own in `open` —
      # and `done.count` beside it is what explains that rather than
      # leaving it to be discovered. Dropping such a note instead would
      # make this tool's answer disagree with the drawer running the
      # same query, which is a worse contradiction than the one it
      # fixes: `include_done` is a listing option, not a clause.
      # The matched lines themselves, which the engine already has and
      # this tool used to throw away (#511).
      #
      # `Search.run` builds `Section#lines` through `document_lines` --
      # every hit, plus `effective_context_lines` either side, with
      # overlapping spans already merged. Before this, `notes` reported
      # `{id, title}` and all of it was discarded, so a caller that
      # wanted to know *where* in a note its answer was had to read the
      # whole note back. That is the case #511 is about, answered
      # without a new address: a line is `{note_id, line}`, which every
      # task tool already takes.
      #
      # ## Flat rather than nested under each note
      #
      # Nesting looks more structured and was refused. It means
      # **pagination inside pagination** -- a per-note list with its own
      # count, offset and truncated -- which no other list in this
      # server has and which asks a caller to hold two offsets at once.
      # A row names its note, which is the same thing the nesting would
      # have said, in a shape that pages like everything else here.
      #
      # ## The count is always reported; the rows are not
      #
      # #539's `done` rule, for the same reason and deliberately the
      # same shape: counts are cheap and rows are not. A caller learns
      # that eleven lines matched, and what they say only if it asks.
      # Emitting them by default would grow a shipped answer on exactly
      # the large notes option C just shrank, which is the mistake the
      # v1.47.0 pair made; omitting the count would make the feature
      # discoverable only by reading a schema, which is the objection
      # that argued for emitting them.
      #
      # ## `heading` is cmark's or nothing
      #
      # Only the parser knows which `#` is a heading -- a `#` inside a
      # fence is a comment, and a setext heading has no `#` at all. So
      # the label comes from `MarkdownHeadings`, and it is `null` for a
      # line before the first heading and for a note that is not
      # markdown. **Null rather than an omitted key**: a caller that
      # branches on presence would read "this note has no headings" and
      # "this build cannot label them" as one observation.
      #
      # The body is fetched once per note and only when rows are asked
      # for, so the default path does no read at all -- a count is
      # `section.lines.size` and needs nothing.
      private def write_hit_lines(json : JSON::Builder, document : Search::Document,
                                  offset : Int32, limit : Int32,
                                  requested : Bool) : Nil
        rows = document.sections.flat_map do |section|
          section.lines.map { |line| {section, line} }
        end
        page = requested ? (rows[offset, limit]? || [] of {Search::Section, Search::Line}) : rows[0, 0]

        headings = {} of Int64 => Array(MarkdownHeadings::Heading)
        if requested
          page.each do |(section, _)|
            next if headings.has_key?(section.note_id)
            note = @notes.find(section.note_id)
            headings[section.note_id] =
              if note && note.format == Tasks::MARKDOWN_FORMAT
                MarkdownHeadings.scan(note.body)
              else
                [] of MarkdownHeadings::Heading
              end
          end
        end

        json.field "lines" do
          json.object do
            json.field "count", rows.size
            json.field "offset", offset
            json.field "truncated", offset + page.size < rows.size
            json.field "requested", requested
            json.field "lines" do
              json.array do
                page.each do |(section, line)|
                  heading = MarkdownHeadings.enclosing(headings[section.note_id]? ||
                                                       [] of MarkdownHeadings::Heading, line.number)
                  json.object do
                    json.field "note_id", section.note_id
                    json.field "note_title", section.title
                    # The same `line` every task tool takes: an index
                    # into `Blocks.split(body)`, blank lines counted.
                    json.field "line", line.number
                    json.field "text", line.text
                    # Empty for a context line, which is what says this
                    # row is here for its neighbour rather than for
                    # itself.
                    json.field "reasons" do
                      json.array { line.reasons.each { |kind| json.string(kind.to_s.underscore) } }
                    end
                    json.field "heading", heading.try(&.text)
                    json.field "heading_level", heading.try(&.level)
                  end
                end
              end
            end
          end
        end
      end

      private def write_search_result(json : JSON::Builder,
                                      document : Search::Document,
                                      tasks : Array(Tasks::Task),
                                      offset : Int32,
                                      limit : Int32,
                                      include_done : Bool,
                                      include_lines : Bool) : Nil
        # What the query actually was, as the clause lines a saved view
        # carries. Serialised out of the `Query` rather than echoed back
        # from the arguments, so it says what the engine was given --
        # normalisation, defaults and grouping included.
        json.field "query" do
          json.array { SmartView.serialize(document.query).each { |line| json.string(line) } }
        end
        sections = document.sections
        page = sections[offset, limit]? || [] of Search::Section
        json.field "notes" do
          json.object do
            # The same four fields the task lists carry, for the same
            # reason and with the same arithmetic: `count` is the whole
            # match, `truncated` is "is there a page after this one".
            # The inner key repeats the outer one because both are named
            # for what they hold, which is this file's habit everywhere
            # else.
            json.field "count", sections.size
            json.field "offset", offset
            json.field "truncated", offset + page.size < sections.size
            json.field "notes" do
              json.array do
                page.each do |section|
                  json.object do
                    json.field "id", section.note_id
                    json.field "title", section.title
                  end
                end
              end
            end
          end
        end
        write_task_lists(json, tasks, offset, limit, include_done)
        # The same guard as `burl_task_list`'s, for the same hazard:
        # these rows are paged by position too, and the note behind any
        # of them can move between two calls.
        json.field "fingerprint", task_fingerprint(tasks)
        # Facts about the run rather than about the hits: how many notes
        # the scope let this look at, out of how many the file holds. A
        # `searched` far below `total` with a scope nobody meant to set
        # is the one thing that explains an answer that looks too small.
        write_hit_lines(json, document, offset, limit, include_lines)
        json.field "searched", document.searched
        json.field "total", document.total
        # A scope entry that named no note -- a subtree deleted since
        # the view was written, typically. Reported rather than raised:
        # the search ran on what was left, and saying so is what stops
        # that being silent.
        json.field "skipped" do
          json.array do
            document.skipped.each do |skip|
              json.object do
                json.field "stable_id", skip.stable_id
                json.field "exclude", skip.exclude
                json.field "reason", skip.reason.to_s.underscore
              end
            end
          end
        end
        # Only ever present on a hitless search, and every one of them
        # has been run: `hit_count` is measured rather than estimated,
        # which is what makes this an offer and not a guess.
        json.field "widenings" do
          json.array do
            document.widenings.each do |widening|
              json.object do
                json.field "kind", widening.kind.to_s.underscore
                json.field "label", widening.label
                json.field "hit_count", widening.hit_count
              end
            end
          end
        end
      end

      # A saved view, run (#540).
      #
      # A view is a note whose body is one filter clause per line, so
      # this is `SmartView.parse` and then the same `Search.run` the ad
      # hoc tool makes -- answering in the same shape, through
      # `#write_search_result`, so a client learns one response and not
      # two. What it adds is the half a query built from arguments
      # cannot have: **the lines this build could not read**.
      #
      # ## The report is the point, not a courtesy
      #
      # ADR-0039's rule is refuse-do-not-guess at *line* level: a clause
      # that does not parse is kept in the body and reported, never
      # dropped and never repaired, so a view written by a build with
      # one more clause kind than this one still opens here and loses
      # nothing on the way back. #530 is the data loss that followed
      # from having nowhere to say it.
      #
      # `unsupported` is that report. Until this tool, `Parsed#gaps` and
      # `Element#gap?` were **reachable from specs alone** -- the
      # profile `checks.burl-unreachable` lists and #518's phase 0
      # deletes on -- and `Element#gap?`'s own comment says not to
      # delete them on that evidence, because Paul's margin mark cannot
      # be built until something can be asked. This is the something.
      #
      # ## An unrunnable view is reported, not refused
      #
      # `#search_query` refuses a query with no text and no terms,
      # because the caller wrote those arguments and can fix them. Here
      # the input is somebody's note, and the useful answer to "run this
      # view" when the view asks nothing is to say so **beside its own
      # lines**, which is what `runnable` and `unsupported` do together.
      # Raising would throw away the only explanation.
      #
      # A view never finds itself, and that is `Notes#all`'s doing
      # rather than a filter here: the engine scans the notes a person
      # can select, and `NOT_A_VIEW` is in that query.
      private def view_run(args : JSON::Any) : String
        note = fetch(arg_i64(args, "id"))
        unless note.format == Burl::Note::VIEW_FORMAT
          # Says **why** the obvious next move is closed, not only which
          # tool to use instead. A caller told "use the other tool" and
          # nothing else reaches for `burl_note_set_format` next, and
          # that door is shut by a mechanism rather than a convention:
          # `FORMAT_ENUM` is `Note::FORMATS`, `VIEW_FORMAT` is
          # deliberately outside it, and `formats_spec.cr` asserts the
          # published enum *equals* that list. So the refusal names the
          # rule `note.cr:40` states -- a view is made by keeping a
          # search -- rather than leaving it to be discovered as a
          # second refusal.
          raise ToolFailure.new(
            "Note #{note.id} is a #{note.format} note, not a saved view. A view is made " \
            "by keeping a search in burl, never by switching a note's format: " \
            "burl_note_set_format does not offer #{Burl::Note::VIEW_FORMAT.inspect} and " \
            "will refuse it, so no tool here can turn this note into one. To run a query " \
            "against this database without a view, use burl_search_query.")
        end
        refuse_done_filter(args)
        limit = change_limit(args, DEFAULT_TASK_LIMIT)
        offset = task_offset(args)
        include_done = arg_b?(args, "include_done") || false
        include_lines = arg_b?(args, "include_lines") || false

        parsed = SmartView.parse(note.body)
        document = Search.run(@notes, parsed.query)
        if reason = document.error
          raise ToolFailure.new(
            "This view's find clause is not a valid regular expression: #{reason}")
        end

        JSON.build do |json|
          json.object do
            json.field "note_id", note.id
            json.field "title", note.title
            # Before the counts, deliberately: a view with no find text
            # and no terms answers zero of everything, and a reader that
            # met `notes.count: 0` first would have read it as "nothing
            # matches" rather than "this view asks nothing".
            json.field "runnable", parsed.query.runnable?
            write_search_result(json, document, search_query_tasks(document),
              offset, limit, include_done, include_lines)
            json.field "unsupported" do
              json.array do
                parsed.gaps.each do |element|
                  json.object do
                    # The line's position in the body, which is what a
                    # person is being pointed at. `Element` stores it
                    # rather than taking it from the array for exactly
                    # this reason: `#gaps` is filtered, so position and
                    # index agree in the sequence and nowhere else.
                    json.field "line", element.index
                    json.field "source", element.source
                    json.field "reason", element.kind.to_s.underscore
                  end
                end
              end
            end
          end
        end
      end

      # The task rows behind a document's task-line hits.
      #
      # A `Search::Line` is a line of a body that carries *why* it hit;
      # a `Tasks::Task` is the addressed, parsed thing every task tool
      # in this table takes. This is the join between the two, and it
      # is a join rather than a second search: the hit lines whose
      # `reasons` include a `#task_line?` kind are exactly the task
      # lines the engine matched, and `Tasks.of_body` turns those line
      # numbers into rows.
      #
      # ## The second read is the dangerous part, and it re-resolves
      #
      # A `Search::Section` holds an id and a title by design -- a
      # result document is a result, not a second copy of the database
      # -- so the note is fetched again here. That is **two reads of one
      # note**, and burl is explicitly meant to be running on this file
      # at the same time: between them a line can be inserted above a
      # hit, which moves every number below it and leaves an address
      # that still names a task, just the wrong one. Silently.
      # `#task_list` avoids this by reading once; here reading once is
      # not available, so the numbers are re-resolved instead.
      #
      # `TaskWrite.locate` is that rule, and reaching for it rather than
      # comparing the text here is the point: `search.cr`'s own
      # `.reresolve` says this promise "was two implementations, which
      # **disagreed**" until #498 unified them, and a third would be the
      # same bug again. It answers the line when the text is still
      # there, the line the text moved to, and nil when it is gone or
      # when two identical lines make the new home unnameable. `nil`
      # drops the row: the note is still in `notes`, so the answer says
      # "this note matched, the line moved" rather than handing out an
      # address that would edit somebody else's text.
      #
      # `.reresolve` itself is not the call because it fetches the note
      # per line and maps a miss to 0 -- the note's top, which is right
      # for a cursor to jump to and wrong for a task address.
      #
      # This returns **every** matched task line, done ones included,
      # and the split into two lists happens above it (#539). It used to
      # take a `done` filter and apply it through `of_body`; a filter
      # here and a split there would be two opinions about one word, and
      # the split is the one a caller can read a count off.
      #
      # Done is not a `Search` concept at all, which is why it was never
      # a clause and must not become one here. **The asymmetry is forced
      # rather than chosen**, and it is worth saying so because the next
      # reader will meet it as an oversight: a `done` *clause* on the
      # query would be a filter no saved view could ever round-trip.
      # `SmartView` has no key to spell it, so a query holding one would
      # serialise to a body that parses back without it -- the same
      # query saved and reloaded answering a different question. The
      # place to fix that is the grammar, the way #540's `archived`
      # member does it, not this tool.
      private def search_query_tasks(document : Search::Document) : Array(Tasks::Task)
        rows = [] of Tasks::Task
        document.sections.each do |section|
          matched = section.hit_lines.select(&.reasons.any?(&.task_line?))
          next if matched.empty?
          note = @notes.find(section.note_id)
          next unless note && Tasks.reads?(note.format)
          fresh = Blocks.split(note.body)
          wanted = matched.compact_map do |line|
            TaskWrite.locate(fresh,
              LineAddress.new(note_id: section.note_id, line: line.number, text: line.text))
          end.to_set
          next if wanted.empty?
          Tasks.of_body(note.id, note.title, note.body, note.format)
            .each { |task| rows << task if wanted.includes?(task.line) }
        end
        rows
      end

      # The word a vocabulary family is written as, and the family a
      # word names. An exhaustive `case` rather than `#to_s.underscore`
      # so that a fifth family is a compile error at both ends instead
      # of a word that silently appears in one and is unmatchable in
      # the other.
      # A class method rather than an instance one so that
      # `FAMILY_ENUM` below is built from it: the published schema and
      # the value this emits are then the same table, which is #170's
      # rule and the reason `FORMAT_ENUM` exists.
      def self.vocabulary_family_word(family : Search::Vocabulary::Family) : String
        case family
        in .project?  then "project"
        in .context?  then "context"
        in .pair_key? then "pair_key"
        in .priority? then "priority"
        end
      end

      private def vocabulary_family_word(family : Search::Vocabulary::Family) : String
        Tools.vocabulary_family_word(family)
      end

      private def vocabulary_family(word : String) : Search::Vocabulary::Family
        Search::Vocabulary::Family.each do |family|
          return family if vocabulary_family_word(family) == word
        end
        raise ToolFailure.new(
          "family must be one of #{Search::Vocabulary::Family.values.map { |f| vocabulary_family_word(f) }.join(", ")}, " \
          "got #{word.inspect}")
      end

      private def note_read(args : JSON::Any) : String
        note = fetch(arg_i64(args, "id"))
        # Through `#read_result`, so the answer carries `hash` -- the
        # version this read saw, and the string a later
        # `burl_note_set_body` hands back as its `base` (#297). A read
        # that did not report it would leave the merge with no way to be
        # asked for.
        read_result(note, block_projection(args), page_of(note.id, args))
      end

      private def tree(args : JSON::Any) : String
        depth = arg_i32?(args, "depth") || UNBOUNDED_DEPTH
        root_id = arg_i64?(args, "id")

        # Bodies are deliberately left out of every row here. A tree
        # listing is for orientation, and a whole knowledge base's prose
        # arriving as one tool result is both enormous and the wrong
        # granularity — `burl_note_read` is one call away for any row
        # this turns up.
        notes =
          if root_id
            root = fetch(root_id)
            [root] + @notes.subtree(root_id, depth)
          else
            @notes.all
          end

        JSON.build do |json|
          json.object do
            json.field "count", notes.size
            json.field "notes" do
              json.array do
                notes.each { |note| write_note(json, note, body: false) }
              end
            end
          end
        end
      end

      private def backlinks(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        note_list(@notes.backlinks(id))
      end

      private def links_out(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        note_list(@notes.links_out(id))
      end

      private def ancestors(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        note_list(@notes.ancestors(id))
      end

      # One traversal instead of four (ADR-0030, ticket #274): before
      # this, an assistant working out where a note sits had to stitch
      # `burl_tree` + `burl_links_out` + `burl_backlinks` +
      # `burl_ancestors` together — and still could not see a link whose
      # target has no note yet, because those tools only report resolved
      # edges. `Burl::LinksGraph` owns the semantics (the three kinds,
      # derivation, determinism); this is the argument-shaped wrapper the
      # class comment above promises every tool is.
      #
      # `depth` follows `burl_tree`'s convention exactly: omitted means
      # unbounded, through the same sentinel. `limit` follows the
      # reintegration tools': counts are always the full totals,
      # `truncated` says whether the *edge* listing was cut. Nodes are
      # never cut — they are the legend the edges are read by, there is
      # one per distinct endpoint, and a node without its edges is
      # orientation while an edge without its nodes is two opaque
      # strings.
      private def links_graph(args : JSON::Any) : String
        depth = arg_i32?(args, "depth") || UNBOUNDED_DEPTH
        limit = change_limit(args)
        root_id = arg_i64?(args, "id")

        graph =
          if root_id
            fetch(root_id)
            LinksGraph.around(@notes, root_id, depth)
          else
            LinksGraph.build(@notes)
          end

        JSON.build do |json|
          json.object do
            json.field "node_count", graph.nodes.size
            json.field "edge_count", graph.edges.size
            json.field "truncated", graph.edges.size > limit
            json.field "nodes" do
              json.array do
                graph.nodes.each do |node|
                  json.object do
                    # Null for a virtual node, which is the honest value:
                    # there is no row, so there is no rowid, and the
                    # stable_id is the only name it has. Real nodes carry
                    # both, so an agent can hand `id` straight to
                    # `burl_note_read` without a lookup call per node.
                    json.field "id", node.id
                    json.field "parent_id", node.parent_id
                    json.field "stable_id", node.stable_id
                    json.field "title", node.title
                    json.field "virtual", node.virtual
                  end
                end
              end
            end
            json.field "edges" do
              json.array do
                graph.edges.first(limit).each do |edge|
                  json.object do
                    json.field "kind", edge.kind
                    json.field "src", edge.src
                    json.field "dst", edge.dst
                    # Only on tree edges, where `kind` already announces
                    # it — a null ordinal on every link and shadow edge
                    # would be noise pretending to be a field.
                    if ordinal = edge.ordinal
                      json.field "ordinal", ordinal
                    end
                  end
                end
              end
            end
          end
        end
      end

      # --- writes ---

      # Keep a search as a view (#540), and it is the only tool here
      # that writes a note nobody can select.
      #
      # ## The boundary is a reason, and a reason cannot be enforced
      #
      # Paul: *"the mcp can create saved queries but its default should
      # be just to execute queries it knows. making saved queries should
      # be to support a user request when it needs a slice it can write
      # its own query at execution time and its not stored."*
      #
      # So `burl_search_query` is the default and this is the exception,
      # and the exception is about **why the call is made** rather than
      # about what it can reach. Nothing in a tool surface can check
      # that: the arguments of a view somebody asked for and a view an
      # assistant invented for its own convenience are identical.
      #
      # What is here instead is a sentence -- in this tool's
      # description and in the server `INSTRUCTIONS` -- and
      # `mcp_spec.cr` asserting the sentence is still there. **That is
      # weaker than a mechanism and it is the strongest thing
      # available**, and the contrast is worth stating because the
      # *other* boundary this tool sits beside has one: a view's format
      # cannot be reached through `burl_note_set_format`, because
      # `FORMAT_ENUM` is `Note::FORMATS`, `VIEW_FORMAT` is deliberately
      # outside it, and `formats_spec.cr` fails if the published enum
      # stops equalling that list. Format is enforced; reason is
      # asserted. Do not read the second as the first.
      #
      # ## One function mints a view, and this is not it
      #
      # `SmartView.create!` is, and `app_search.cr`'s `#keep_search!`
      # calls the same one. Root, `VIEW_FORMAT`, the query's clauses,
      # the query's default title -- so an unnamed save through this
      # tool and an unnamed save from the drawer produce the identical
      # note rather than two that match today. #510 is what happens
      # when two doors onto one thing disagree.
      #
      # What this adds over that call is the argument surface
      # (`#build_query`, the same grammar `burl_search_query` takes) and
      # the two refusals below.
      private def view_create(args : JSON::Any) : String
        title = arg_s?(args, "title")
        # An explicit empty title is a caller asking for an untitled
        # note, which is a row nobody can name in a tree that shows it
        # by name. Omitting `title` is how you ask for the default, and
        # saying so is cheaper than letting them find the blank row.
        if title && title.blank?
          raise ToolFailure.new(
            "title must not be blank -- omit it entirely to use the search's own name, " \
            "which is what burl does when somebody keeps a search from the drawer.")
        end

        query = build_query(args)
        # `#keep_search!` refuses the same thing from the other side --
        # "a query that has not run keeps nothing" -- and here it is the
        # sharper refusal of the two: a stored view that asks nothing
        # answers nothing every time it is opened, forever, and looks
        # like a filter that stopped working rather than one that was
        # never written.
        unless query.runnable?
          raise ToolFailure.new(
            "A view needs something to look for: pass find, or at least one tag, pair, " \
            "prio or group term. kind, in, case, match and lines narrow a search and are " \
            "not one, so a view holding only those would answer nothing every time it is " \
            "opened.")
        end

        note = SmartView.create!(@notes, query, title)

        JSON.build do |json|
          json.object do
            json.field "id", note.id
            json.field "title", note.title
            json.field "parent_id", note.parent_id
            json.field "format", note.format
            # The clauses actually written, which is not always the
            # clauses asked for: a group with no terms is a row nobody
            # filled and does not survive a save (`SmartView.serialize`
            # argues that at length). Reported rather than silently
            # different.
            json.field "query" do
              json.array { SmartView.serialize(query).each { |line| json.string(line) } }
            end
          end
        end
      end

      private def note_create(args : JSON::Any) : String
        parent_id = arg_i64?(args, "parent_id")
        fetch(parent_id) if parent_id
        format = arg_s?(args, "format") || "markdown"
        check_format(format)

        note = @notes.create(parent_id, arg_s(args, "title"),
          body: arg_s?(args, "body") || "", format: format,
          extension: arg_s?(args, "extension"))
        write_result(note)
      end

      # Ticket #297, widened by #407 and #443. Two decisions behind one
      # tool: what this write is based on (`base` or `force`), and which
      # lines it means (`body` or `lines`).
      #
      # ## `base` or `force`, never neither, never both (#407)
      #
      # `base` merges, exactly as it always has -- see `Notes#merge_body`
      # for why a three-way merge through `Blocks#merge_buffer` is the
      # answer rather than a compare-and-swap. `force: true` is the
      # unconditional overwrite `base`'s absence used to mean silently:
      # last-writer-wins, whatever the owner or another assistant wrote
      # since the caller last read this note is gone. Naming it is the
      # whole of #407 -- a caller now has to *say* it means that, rather
      # than get it by omitting an argument nothing warned it was
      # significant. A base the store no longer holds is refused, never
      # quietly downgraded to the forced write.
      #
      # ## `body` or `lines`, never neither, never both (#443)
      #
      # `body` is the original whole-string write and is unchanged in
      # every way, `base` included -- `Notes#merge_body` still derives
      # ids from `base` **by index**, which mislabels every line after a
      # mid-note insertion or deletion (see the ticket; `Notes#merge_body`'s
      # own comment argues why that rule is sound for a whole-body caller
      # with no better information, and it is *not* sound once the caller
      # can give better information). `lines` is that better information:
      # `[{stable_id, text}]`, one entry per line, `stable_id` from a
      # previous `burl_note_read`'s own `blocks` field. A `nil` (omitted)
      # `stable_id` always means a new line -- **never** matched against
      # existing text, even identical text elsewhere in the note. Text
      # matching was considered and rejected (ADR-0016 part 3, "a wrong
      # guess still produces plausible blocks and fails silently"); the
      # rule that survives is the one `Blocks#reconcile` already has,
      # exposed rather than reinvented: a caller that wants a line kept
      # sends its id, and one that doesn't gets a new block.
      #
      # `lines`' ids are checked against `#known_block_ids` before
      # either `Notes` method below ever sees them -- see that method
      # for why an MCP caller needs a narrower rule than the editor
      # `Blocks#merge_buffer` was written for.
      private def note_set_body(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)

        body = arg_s?(args, "body")
        lines = arg_lines?(args, "lines")
        if body.nil? == lines.nil?
          raise ToolFailure.new(
            body ? "Pass exactly one of body or lines, not both." : "burl_note_set_body needs either body (a whole string) or lines " \
                                                                    "(an array of {stable_id, text} -- read the note first with " \
                                                                    "burl_note_read and its blocks field has the ids).")
        end

        base = arg_s?(args, "base")
        force = arg_b?(args, "force") || false
        if base.nil? == !force
          raise ToolFailure.new(
            base ? "Pass exactly one of base or force, not both." : "burl_note_set_body needs either base (the hash burl_note_read " \
                                                                    "returned for the version you edited, so the write is merged) or " \
                                                                    "force: true (an explicit, unconditional overwrite of whatever the " \
                                                                    "owner or another assistant wrote since). Read the note again with " \
                                                                    "burl_note_read and send that read's hash as base, or pass force: " \
                                                                    "true if you mean to discard concurrent writes on purpose.")
        end

        merge =
          if base
            check_hash(base)
            base_blocks =
              begin
                @notes.blocks_at(id, base)
              rescue ex : Notes::BaseMismatch
                raise ToolFailure.new(ex.message.to_s)
              end
            unless base_blocks
              raise ToolFailure.new(
                "base #{base} is no longer in this database's object store, so the merge " \
                "has no base to work from and this write was NOT applied. That version was " \
                "freed by a compaction. Read the note again with burl_note_read, re-apply " \
                "your change to the body it returns, and send that read's hash as base.")
            end
            if lines
              check_known_block_ids!(lines, base_blocks.map(&.stable_id))
              @notes.merge_body_lines(id, lines, base_blocks, Blocks::Side::Theirs)
            else
              @notes.merge_body(id, body.not_nil!, base_blocks)
            end
          end

        unless merge
          if lines
            check_known_block_ids!(lines, @notes.blocks.of(id).map(&.stable_id))
            @notes.set_body_lines(id, lines)
          else
            @notes.set_body(id, body.not_nil!)
          end
        end

        write_result(fetch(id), base, merge)
      end

      # One line of a note, named by its id and replaced (#511).
      #
      # ## Why this exists when `burl_note_set_body` can already do it
      #
      # It can, and the cost is entirely on the caller's side of the
      # wire. To change one line through `lines`, a caller has to send
      # *every* line back — each with its 32-character id — so a
      # one-line edit to a long note is an argument list the size of the
      # note and then some. #511 measured the shape and found the
      # surface was teaching the more expensive habit: the `lines` form
      # the tool descriptions steer careful writers toward is larger
      # over the wire than the whole-body form it is safer than.
      #
      # **The server is not what this saves.** #511 timed these writes
      # and every one finishes in well under a tenth of a second; the
      # reconstitution below is the same work `burl_note_set_body` does
      # and is not worth avoiding. What it saves is the caller emitting
      # the note to change a line of it, which is the part measured in
      # minutes rather than milliseconds. So this deliberately does the
      # expensive-looking thing — read the note's blocks, substitute one,
      # hand the whole array to the same merge — because the expensive
      # part was never there.
      #
      # ## It is `burl_note_set_body`'s rules, not new ones
      #
      # `base` or `force`, exactly one, with the identical refusals and
      # the identical message when a base has been compacted away: a
      # caller that has learned one of these tools has learned both, and
      # a second policy for the same question is how two surfaces come
      # to disagree. `base` resolves to the blocks the caller *saw* and
      # the substitution is made against those, so this is the same
      # three-way merge with the same `Side::Theirs` rule — a collision
      # leaves the line as the person at the screen has it and queues
      # this side's version for them.
      #
      # The one rule of its own is that `stable_id` has to name a line
      # of the version being edited. `burl_note_set_body` can refuse an
      # unknown id among many known ones; here the id *is* the request,
      # so an id this note does not carry is the whole thing being
      # wrong, and guessing which line was meant is not available.
      private def note_set_line(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        stable_id = arg_s(args, "stable_id")
        text = arg_s(args, "text")

        # `#task_edit`'s rule, for the same reason it gives: one line is
        # one line, and a newline here would make two without the caller
        # ever choosing what either of them says.
        if text.includes?('\n')
          raise ToolFailure.new(
            "text must be one line — this tool replaces a single line of the note, and " \
            "a newline in it would create a second line without you saying what it is. " \
            "Use burl_note_set_body with lines to change the note's line structure.")
        end

        base = arg_s?(args, "base")
        force = arg_b?(args, "force") || false
        if base.nil? == !force
          raise ToolFailure.new(
            base ? "Pass exactly one of base or force, not both." : "burl_note_set_line needs either base (the hash burl_note_read " \
                                                                    "returned for the version you read this line's stable_id from, so " \
                                                                    "the write is merged) or force: true (an explicit, unconditional " \
                                                                    "overwrite of whatever the owner or another assistant wrote since). " \
                                                                    "Read the note again with burl_note_read and send that read's hash " \
                                                                    "as base, or pass force: true if you mean to discard concurrent " \
                                                                    "writes on purpose.")
        end

        merge =
          if base
            check_hash(base)
            base_blocks =
              begin
                @notes.blocks_at(id, base)
              rescue ex : Notes::BaseMismatch
                raise ToolFailure.new(ex.message.to_s)
              end
            unless base_blocks
              raise ToolFailure.new(
                "base #{base} is no longer in this database's object store, so the merge " \
                "has no base to work from and this write was NOT applied. That version was " \
                "freed by a compaction. Read the note again with burl_note_read, find the " \
                "line you meant in that read's blocks, and send that read's hash as base.")
            end
            @notes.merge_body_lines(id, line_substitution(base_blocks, stable_id, text),
              base_blocks, Blocks::Side::Theirs)
          end

        unless merge
          @notes.set_body_lines(id, line_substitution(@notes.blocks.of(id), stable_id, text))
        end

        write_result(fetch(id), base, merge)
      end

      # Every line of `blocks`, with the one named by `stable_id`
      # carrying `text` instead of its own.
      #
      # Every id is passed through, which is the point: a line this edit
      # does not name has to arrive at the merge *as itself* rather than
      # as a new line, or a one-line change would re-mint the note.
      private def line_substitution(blocks : Array(Blocks::Block), stable_id : String,
                                    text : String) : Array({String?, String})
        found = false
        lines = blocks.map do |block|
          if block.stable_id == stable_id
            found = true
            {block.stable_id.as(String?), text}
          else
            {block.stable_id.as(String?), block.text}
          end
        end

        unless found
          raise ToolFailure.new(
            "stable_id #{stable_id} is not a line of this note. Ids are globally unique, " \
            "so one from a different note's burl_note_read reaches here and is refused " \
            "rather than guessed at. Read this note with burl_note_read and take the id " \
            "from its blocks field.")
        end

        lines
      end

      # Refuses any `lines` entry whose `stable_id` is not one of
      # `known` -- the ids `base` actually named, or (with `force`) the
      # ids this note currently has. Neither `Blocks#merge_buffer` nor
      # `Blocks#reconcile` is changed by this; both keep the rule they
      # already had (an id neither knows is a *resurrection*, trusted
      # rather than refused -- correct for the editor, whose ids only
      # ever come from its own undo snapshot of this note).
      #
      # An MCP caller is a different kind of caller and needs a
      # narrower rule. `blocks.stable_id` is `UNIQUE`, **globally**, not
      # per note (schema.sql) -- so a `stable_id` copied from a
      # different note's `burl_note_read` (or simply invented) reaches
      # `#reconcile`'s "id the table does not have" branch and attempts
      # a raw `INSERT` under an id another note's block already owns.
      # Today that surfaces as a bare `SQLite3::Exception` out of an MCP
      # call instead of a clean refusal; if the constraint were ever
      # relaxed it would silently steal that block's identity instead.
      # Refusing here costs nothing on the overwhelmingly common case
      # (every id the caller sends came from this note's own last read)
      # and forecloses both.
      private def check_known_block_ids!(lines : Array({String?, String}), known : Array(String)) : Nil
        known_set = known.to_set
        lines.each do |line|
          id = line[0]
          next unless id
          next if known_set.includes?(id)
          raise ToolFailure.new(
            "lines names stable_id #{id.inspect}, which this note does not have. A " \
            "missing stable_id always means a new line -- omit it rather than " \
            "guessing one -- and an id from a different note's burl_note_read can " \
            "never be reused here. Read this note again with burl_note_read and use " \
            "the ids its blocks field returns.")
        end
      end

      # `Notes#append_body`, and **not** a read of the body followed by a
      # `#set_body` of the concatenation, which is what this was until
      # #315.
      #
      # That shape read the whole note, held it across two transactions
      # it did not own and wrote it back, so two assistants appending to
      # one note at the same time -- which is not an edge case here, it
      # is the workflow this server exists for -- raced three ways at
      # once. The blank-line rule it carried lives in
      # `Blocks#append_paragraph` now, together with the argument for
      # why it is the same rule and not merely a similar one.
      private def note_append(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        @notes.append_body(id, arg_s(args, "text"))
        write_result(fetch(id))
      end

      private def note_rename(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        @notes.rename(id, arg_s(args, "title"))
        JSON.build { |json| write_note(json, fetch(id), body: false) }
      end

      private def note_move(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        parent_id = arg_i64?(args, "parent_id")
        fetch(parent_id) if parent_id

        # `sort_key` is computed through the same two helpers the UI's
        # own reparenting uses rather than invented here: `after_id` puts
        # the note between that sibling and whatever follows it, and its
        # absence appends as the last child. Handing the model a raw
        # fractional key would expose `Burl::SortKey`'s encoding as an
        # API, which is exactly the sort of internal a tool surface should
        # not make callers reason about — and, since every key carries the
        # writing device's suffix, one the model could not construct
        # correctly anyway.
        sort_key =
          if after_id = arg_i64?(args, "after_id")
            after = fetch(after_id)
            unless after.parent_id == parent_id
              raise ToolFailure.new("after_id #{after_id} is not a child of #{parent_id ? parent_id.to_s : "the root"}")
            end
            following = @notes.children(parent_id)
              .find { |sibling| sibling.sort_key > after.sort_key }
            @notes.sort_key_between(after.sort_key, following.try(&.sort_key))
          else
            @notes.next_sort_key(parent_id)
          end

        # `Notes::CycleError` is raised rather than caught: it reaches the
        # model as an `isError` result, which is precisely the case where
        # it can pick a different parent and try again.
        @notes.move(id, parent_id, sort_key)
        JSON.build { |json| write_note(json, fetch(id), body: false) }
      end

      private def note_set_format(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        format = arg_s(args, "format")
        check_format(format)
        @notes.set_format(id, format)

        # `extension` rides on this tool rather than getting one of its
        # own (ticket #160), and that is a decision rather than a
        # shortcut. The two answer one question -- what this note *is* --
        # and the only moment a model has to set an extension is the
        # moment it makes a note a `'code'` note. A separate
        # `burl_note_set_extension` would be a sixth note-mutating tool
        # for one nullable column, and would make the obvious sequence
        # ("make it code, call it Crystal") two round trips with a note
        # that has no highlighting in between.
        #
        # **Presence, not truthiness.** `#arg_s?` folds an absent key and
        # an explicit `null` into the same `nil`, and here they have to
        # mean different things: absent leaves whatever the note had,
        # `null` clears it. Without the distinction there would be no way
        # to take an extension back off a note, and no way to change a
        # note's format without disturbing one.
        if extension_given?(args)
          @notes.set_extension(id, arg_s?(args, "extension"))
        end
        JSON.build { |json| write_note(json, fetch(id), body: false) }
      end

      # Was `key` written in the arguments at all, whatever its value?
      # See `#note_set_format` for why that is a different question from
      # the one `#arg_s?` answers — and one `#task_edit` asks of
      # `priority` and `due` too, where absent must leave the field
      # alone while an explicit `null` clears it.
      private def extension_given?(args : JSON::Any) : Bool
        arg_given?(args, "extension")
      end

      private def note_delete(args : JSON::Any) : String
        id = arg_i64(args, "id")
        note = fetch(id)

        # Captured before the delete, root first, exactly as
        # `EditController#delete_selected` does it — and returned to the
        # caller, because on this side of the app there is no undo stack
        # to put it on. The payload *is* the undo, and
        # `burl_note_restore` takes it back verbatim.
        #
        # Root-first order matters on the way back in: `restore`
        # reinserts by explicit id, and a child whose parent is not there
        # yet fails the schema's foreign key.
        captured = [note] + @notes.subtree(id, UNBOUNDED_DEPTH)
        # The blocks the cascade takes with them (ADR-0016 part 3, ticket
        # #40). Same argument as `stable_id` in `#write_note`, one level
        # down: a note's blocks carry the identities its content hash is
        # built from, so a restore that re-split the body would give the
        # text back under a thousand new block ids and every peer would
        # read that as a thousand deletions and a thousand creations. The
        # payload is the only undo on this side, so the payload has to
        # carry them.
        blocks = @notes.subtree_blocks(id)
        @notes.delete(id)

        JSON.build do |json|
          json.object do
            json.field "deleted", captured.size
            json.field "notes" do
              json.array { captured.each { |n| write_note(json, n, body: true) } }
            end
            json.field "blocks" do
              json.array do
                blocks.each do |block|
                  json.object do
                    json.field "note_id", block.note_id
                    json.field "stable_id", block.stable_id
                    json.field "ordinal", block.ordinal
                    json.field "text", block.text
                    json.field "rich_spans", block.rich_spans
                  end
                end
              end
            end
          end
        end
      end

      private def note_restore(args : JSON::Any) : String
        rows = args["notes"]?.try(&.as_a?)
        raise ToolFailure.new("Missing required argument: notes (an array)") unless rows

        # Blocks are grouped by the note they belong to, and their absence
        # is tolerated for the reason `#note_from`'s fallbacks are: this
        # is an undo, and a payload from an older client should still give
        # the text back. Without them `Notes#restore` re-splits the body,
        # which is the right answer for an import and a lossy one for an
        # undo -- the words come back, the identities do not.
        by_note = Hash(Int64, Array(Blocks::Block)).new { |h, k| h[k] = [] of Blocks::Block }
        args["blocks"]?.try(&.as_a?).try &.each do |row|
          object = row.as_h? || raise ToolFailure.new("Each entry in blocks must be an object")
          entry = JSON::Any.new(object)
          note_id = arg_i64(entry, "note_id")
          by_note[note_id] << Blocks::Block.new(
            # A rowid nothing reads: `Blocks#restore_all` inserts without
            # one and lets SQLite assign it, exactly as `notes.id` is the
            # one identity `#note_from` does *not* invent a fallback for.
            id: 0_i64,
            note_id: note_id,
            ordinal: arg_s(entry, "ordinal"),
            text: arg_s?(entry, "text") || "",
            rich_spans: arg_s?(entry, "rich_spans"),
            stable_id: arg_s?(entry, "stable_id") || Blocks.new_stable_id,
          )
        end

        restored = rows.map do |row|
          object = row.as_h? || raise ToolFailure.new("Each entry in notes must be an object")
          note = note_from(JSON::Any.new(object))
          @notes.restore(note, blocks: by_note[note.id]?)
        end

        JSON.build do |json|
          json.object do
            json.field "restored", restored.size
            json.field "notes" do
              json.array { restored.each { |n| write_note(json, n, body: false) } }
            end
          end
        end
      end

      # --- attachments ---

      # Included, rather than shipping add and delete alone, because
      # delete resolves its target by (note_id, filename) — and an
      # assistant cannot name a file it has no way to see. Nothing else
      # in the tool surface reveals that a note has attachments at all:
      # they are not in a body, not in `burl_note_read`, and not in
      # `burl_tree`. Without this, the delete tool would be reachable
      # only by guessing.
      private def attachment_list(args : JSON::Any) : String
        note_id = arg_i64(args, "note_id")
        fetch(note_id)
        attachments = @attachments.list(note_id)

        JSON.build do |json|
          json.object do
            json.field "note_id", note_id
            json.field "count", attachments.size
            json.field "attachments" do
              json.array { attachments.each { |a| write_attachment(json, a) } }
            end
          end
        end
      end

      # Attaching by path, through `Attachments#add_file` — deliberately
      # the settings-driven entry point rather than `#add`, so that a
      # file an assistant attaches lands in the same tier it would have
      # landed in had the owner dragged it into burl's own file browser
      # (`App#attach_file!` makes this identical call). Above the
      # threshold it stats the file and records the path without ever
      # reading it, which is the whole point of that tier.
      private def attachment_add(args : JSON::Any) : String
        note_id = arg_i64(args, "note_id")
        fetch(note_id)
        path = arg_s(args, "path")
        mime = arg_s?(args, "mime")
        threshold = arg_i32?(args, "link_threshold_mb") || DEFAULT_LINK_THRESHOLD_MB

        unless MIN_LINK_THRESHOLD_MB <= threshold <= MAX_LINK_THRESHOLD_MB
          raise ToolFailure.new("link_threshold_mb must be between #{MIN_LINK_THRESHOLD_MB} " \
                                "and #{MAX_LINK_THRESHOLD_MB}, got #{threshold}")
        end

        # Both checked here rather than left to raise out of `File.size`.
        # The model is the only party that can fix either, and
        # "No such file or directory" — Crystal's message, with no path
        # in it — is not something it can act on. The wording names
        # *whose* filesystem because that is the question a model working
        # from a conversation cannot answer for itself: MCP's stdio
        # transport means the client launched this process, so the path
        # resolves on the machine holding the `.burl`.
        unless File.exists?(path)
          raise ToolFailure.new("No file at #{path} on the machine running burl-mcp, " \
                                "which is the machine holding this database")
        end
        if File.directory?(path)
          raise ToolFailure.new("#{path} is a directory; attach its files one at a time")
        end

        filename = arg_s?(args, "filename") || File.basename(path)

        # Checked before the insert, even though the schema already
        # refuses a duplicate embedded attachment on its own primary key.
        # `Attachments#add` is right to leave that to SQLite and the UI
        # is right to let it — a person who trips the constraint is
        # looking at a panel listing what is already attached.
        #
        # A model is not, and two things follow. The message: "UNIQUE
        # constraint failed: sqlar.name" names a table nothing in this
        # tool surface mentions, when the actionable sentence is "that
        # note already has one of those". And the coverage: `shortcuts`
        # carries no such constraint at all, so an unchecked attach could
        # put two rows named `report.pdf` on one note — which is
        # `#attachment_delete`'s one unresolvable state, created by this
        # server's own hand.
        if existing = @attachments.list(note_id).find { |a| a.filename == filename }
          raise ToolFailure.new("Note #{note_id} already has an attachment named " \
                                "#{filename.inspect} (#{kind_name(existing)}); delete that one " \
                                "first, or pass a different filename")
        end

        attachment = @attachments.add_file(note_id, path,
          link_threshold_mb: threshold, mime: mime, filename: filename)
        JSON.build { |json| write_attachment(json, attachment) }
      end

      # Detaching — the one tool here with no undo behind it, which is a
      # decision rather than an omission.
      #
      # ## Why the bytes do not come back, when a deleted note's do
      #
      # `burl_note_delete` returns its rows because a note is text: a
      # deep subtree is kilobytes, it survives a JSON round trip
      # unchanged, and `burl_note_restore` puts it back exactly. None of
      # those three hold for an attachment.
      #
      # Size first. An embedded attachment is up to 64 MiB in tier 1 and
      # unbounded in tier 2; base64 inflates it by 4/3; and the transport
      # rule here is one JSON object per *line*. So the undo payload for
      # one middling PDF is a single multi-megabyte line, and for a video
      # it is a line no client will buffer and no model can hold. A tool
      # result is read into the conversation whether anyone wants it or
      # not — there is no "return this but do not look at it".
      #
      # Returning bytes only when they are small was considered and
      # rejected, and it deserves the paragraph because it looks strictly
      # better than this. It makes undo a property the caller cannot
      # predict *before* calling: the same tool is reversible for a
      # 200 KB image and irreversible for the 80 MB one beside it, and
      # the model learns which afterwards. A rule it can plan around
      # ("this does not come back") is worth more than a capability it
      # cannot rely on — and the honest form of that compromise, reading
      # the attachment out first and then deleting, is the caller's call
      # to make rather than this tool's to fake.
      #
      # There is deliberately no `burl_attachment_read` for it to make
      # that call *with*, and the reason is not only size. `#attachment_add`
      # can pull any file its owner can read into the database; a tool
      # that read embedded bytes back out would compose the two into an
      # arbitrary-file-read for a client holding nothing but burl tools.
      # Attaching is the capability the owner asked for; attaching plus
      # extracting is a different one, and it should be granted on
      # purpose rather than arrive as a side effect of an undo feature.
      #
      # What is left is making the delete hard to get wrong: an exact
      # filename rather than an index, a refusal rather than a guess when
      # the name is ambiguous, and a description that says the word
      # irreversible where a model reads it before calling.
      private def attachment_delete(args : JSON::Any) : String
        note_id = arg_i64(args, "note_id")
        fetch(note_id)
        filename = arg_s(args, "filename")
        kind = arg_s?(args, "kind")
        check_kind(kind) if kind

        all = @attachments.list(note_id)
        matches = all.select { |a| a.filename == filename }
        matches = matches.select { |a| kind_name(a) == kind } if kind

        if matches.empty?
          # The available names go in the failure itself. The model
          # reached for this filename from somewhere — an earlier
          # listing, a body, a guess — and the recovery is always the
          # same list `burl_attachment_list` would return, so making it
          # spend a round trip asking for what is already in hand here
          # would be a worse error for no reason.
          raise ToolFailure.new(
            if all.empty?
              "Note #{note_id} has no attachments"
            else
              "Note #{note_id} has no attachment named #{filename.inspect}" +
              (kind ? " of kind #{kind}" : "") +
              "; it has: #{all.map(&.filename).join(", ")}"
            end)
        end

        if matches.size > 1
          # Reachable, and only from outside this server: `#attachment_add`
          # refuses a name the note already carries, but `shortcuts` has
          # no uniqueness constraint of its own, so a `.burl` where the
          # same path was linked twice from burl's UI can hold two rows
          # under one filename. Refusing beats deleting whichever
          # `LIST_SQL`'s `ORDER BY filename` happened to sort first —
          # what is being destroyed does not come back, so an arbitrary
          # choice among candidates is the one outcome that cannot be
          # corrected afterwards.
          raise ToolFailure.new("Note #{note_id} has #{matches.size} attachments named " \
                                "#{filename.inspect} (#{matches.map { |a| kind_name(a) }.join(", ")})" +
                                (kind ? "" : " — pass kind to say which"))
        end

        attachment = matches.first
        @attachments.remove(attachment)

        # The removed row, echoed back. Not an undo payload and not
        # pretending to be one (see above): it is what lets the caller
        # report *what* went, and for a `shortcut` it carries the
        # `external_path` that is still sitting on disk untouched.
        JSON.build do |json|
          json.object do
            json.field("removed") { write_attachment(json, attachment) }
            json.field "remaining", all.size - 1
          end
        end
      end

      # --- tasks ---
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
            @tasks.all(project: project, context: context, done: nil, due_before: due_before)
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
        note_id = arg_i64(args, "note_id")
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
        task = task_at(note, line)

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
            todo =
              if done
                # Today, in the local calendar day. todo.txt dates are days
                # rather than instants, and a task completed at eleven at
                # night is completed today — which UTC would call tomorrow
                # for a good part of the world.
                todo.completed(Time.local.to_s("%Y-%m-%d"))
              else
                todo.reopened
              end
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
      private def task_create(args : JSON::Any) : String
        note_id = arg_i64(args, "note_id")
        text = arg_s(args, "text")
        if text.blank?
          raise ToolFailure.new(
            "text is empty — a task needs at least its words. todo.txt allows an empty line, " \
            "but an empty task is indistinguishable from the blank lines burl_task_list " \
            "counts, so burl_task_create refuses to make one")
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

        note, base = todotxt_note_with_hash(note_id)

        todo = Todotxt.parse_line(text)
        pairs.each { |key, value| todo = todo.with_pair(key, value) } if pairs
        todo = TaskDates.stamp(todo, TaskDates.today)

        lines = Blocks.split(note.body)
        index =
          if parent = parent_line
            at, indent = child_placement(note, parent)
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
            reference = task_at(note, before)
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

        merge = merge_task_body(note_id, base, body)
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
      private def child_placement(note : Note, parent : Int32) : {Int32, String}
        tasks = Tasks.of_body(note.id, note.title, note.body, note.format)
        # Not `tasks.find`: `#task_at` is the one place that refuses a
        # line carrying no task, with the message that says why.
        parent_task = task_at(note, parent)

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
        note_id = arg_i64(args, "note_id")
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
        task = task_at(note, line)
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
        if done
          # Today, in the local calendar day — the same stamp
          # `#task_complete` writes, for the same reason.
          todo = todo.completed(Time.local.to_s("%Y-%m-%d"))
        elsif reopen
          todo = todo.reopened
        end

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
            json.field("task") do
              write_task(json, Tasks::Task.new(
                note_id: task.note_id, note_title: task.note_title,
                line: task.line, todo: todo, nesting: task.nesting))
            end
            write_merge_field(json, base, merge)
          end
        end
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
        note_id = arg_i64(args, "note_id")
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
        task = task_at(note, line)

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
        note_id = arg_i64(args, "note_id")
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
        task = task_at(note, line)
        reference = task_at(note, before_line)
        last = subtree_end(tasks, task)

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

      # The last line of `task`'s subtree — its own line where nothing is
      # indented under it.
      #
      # Read off `Task#depth` rather than by measuring indents again,
      # which is #291's rule and the reason `#child_placement` was
      # written this way first: the subtree is contiguous, because a
      # task is a child of the nearest shallower task above it, so the
      # first task back at or above this one's depth is where it stops.
      private def subtree_end(tasks : Array(Tasks::Task), task : Tasks::Task) : Int32
        last = task.line
        tasks.each do |found|
          next if found.line <= task.line
          break if found.depth <= task.depth
          last = found.line
        end
        last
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
        return unless breaks_order?(before, after)

        setting = priority ? "#{priority} on line #{task.line}" : "line #{task.line}'s priority"
        raise ToolFailure.new(
          "the tasks at this level of note #{note.id} are in priority order " \
          "(#{before.join(" before ")}), and setting #{setting} would break it — a line " \
          "promoted where it sits reads as a mistake to everybody but the caller. Move it " \
          "with burl_task_move to where the new priority belongs first, then set the " \
          "priority: the move leaves the level out of order, so this refusal does not fire " \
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
        return unless breaks_order?(before, after)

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

      # The conditional half of both refusals, in one place so the two
      # cannot drift: an order is defended only where it is **visible**
      # — two lettered tasks at the level at least, already sorted.
      # One is sorted the way a one-element list is sorted, and the
      # floor is what stops the first priority anybody sets from making
      # a level "ordered" so the second is refused on a note nobody
      # sorted (it broke an existing spec the first time #363 tried it
      # without one).
      private def breaks_order?(before : Array(Char), after : Array(Char)) : Bool
        return false if before.size < 2
        return false unless sorted?(before)
        !sorted?(after)
      end

      private def sorted?(priorities : Array(Char)) : Bool
        (1...priorities.size).all? { |i| priorities[i - 1] <= priorities[i] }
      end

      # The task on `line` of `note`, or a refusal that says what the
      # line actually is. Shared by every tool that addresses a task by
      # the pair `burl_task_list` reports — the blank-line trap the
      # message describes is one a second, drifted copy of this lookup
      # would walk straight back into.
      private def task_at(note : Note, line : Int32) : Tasks::Task
        task = Tasks.of_body(note.id, note.title, note.body, note.format)
          .find { |found| found.line == line }
        return task if task
        raise ToolFailure.new(
          "No task on line #{line} of note #{note.id}. Lines are numbered from 0 and blank " \
          "ones are counted, so a blank line has no task on it; the note has " \
          "#{Blocks.split(note.body).size} lines. burl_task_list reports the line of " \
          "every task it finds.")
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
      private def parse_kv(string : String) : Hash(String, String)
        pairs = {} of String => String
        string.split.each do |token|
          lexed = Todotxt.pairs(token)
          unless lexed.size == 1
            raise ToolFailure.new(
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

      # --- reintegration, read-only ---
      #
      # Two tools over #149's merge engine, and the first thing to say
      # about them is what is *not* here: nothing in this section drains
      # a copy, resolves a conflict, or writes a byte. `Import.apply!`
      # and `Conflicts.resolve!` are both one method call away and both
      # deliberately unreachable from the tool table.
      #
      # ## Why reading a merge is useful and performing one is not
      #
      # A drain is irreversible-in-feel even though it is technically
      # revertible: it rewrites bodies across the whole tree, and the
      # person who has to live with the result is the one sitting in
      # front of burl, not the model. Two of `Conflicts::Resolution`'s
      # three members are Mine and Theirs, and *both answers lose
      # something somebody wrote* — the resolver in the UI refuses to
      # bind either of them to Enter for that reason
      # (`docs/how-to/reintegrate-a-copy.md`) — and a model picking one
      # silently is that same affordance with nobody watching it get
      # pressed. The third, Edited (#215), is a person's own typed text,
      # which changes nothing about this argument: an assistant composing
      # that text unsupervised is the same affordance again, just typed
      # instead of clicked.
      #
      # What a model can do well is the part a person is bad at: reading
      # a three-way diff and saying, in words, what is in it. So this is
      # the read half, whole, and the write half not at all. The
      # precedent is `burl_task_complete`, which is a write and is in the
      # table because ticking a box is *the same edit* the app makes and
      # loses nothing; there is no equivalent sentence for resolving
      # somebody's merge.
      #
      # Ticket #149 states the read-only rule for this piece directly.
      # It is restated here rather than only in the ticket because a
      # ticket is closed and this file is not, and the next person with
      # a `Database` in hand and an obvious method on it will read this.
      #
      # ## `burl_merge_report` names a file, and ADR-0015 has an opinion
      #
      # `path` is the second argument in this table to name a `.burl`
      # other than the served one (`burl_database_create` was the
      # first), and 0015's amended boundary — **reach, not authorship**
      # — is the test it has to pass. It does, for a reason that is
      # structural rather than a promise:
      #
      # - Nothing is rebound. `@notes` and `@db` are fixed in
      #   `initialize`; this reads a report *about* a file and every
      #   other tool goes on acting on the served database, exactly as
      #   after a create.
      # - The engine's own lineage gate does the containment. A report
      #   is only produced for a `.burl` that **shares history with this
      #   database** — either a published copy of it (a
      #   `published_copies` row for the source's `copy_id`, and a
      #   matching `fork:<copy_id>` pin) or a file whose store names a
      #   tree this one also names. An arbitrary `.burl` on the host, or
      #   somebody else's notes, is a refusal and not a listing. That is
      #   the difference between this and a tool that reads any database
      #   given a path, and it is why this one is not the latter wearing
      #   a different name.
      #
      #   #195 widened that gate from "burl stamped this file" to "these
      #   two files share a tree" — a *weaker* claim about provenance and
      #   the same claim about reach, since a stranger's `.burl` names no
      #   tree this one names and is refused exactly as before. What the
      #   widening had to keep, and what `import_spec.cr` asserts by
      #   counting objects *and* grepping for the stranger's text, is
      #   that the check still runs before the adoption noted below,
      #   reading root hashes and nothing else. A refusal that had
      #   already adopted the source's objects would make this tool the
      #   arbitrary-`.burl` read it is not.
      # - The result is a report, not a handle: no id, no session, and
      #   nothing a later call could name to reach that file again.
      #
      # The refusals do widen *disclosure* slightly, the same way
      # `burl_database_create`'s do — "does not exist" versus "was not
      # published from this database" answers a question about the host.
      # It is the class of answer `burl_attachment_add` already gives,
      # and it is bounded by the lineage gate above: everything past
      # existence requires a file this database itself published.
      #
      # ## Neither is in `MUTATING`
      #
      # For the plain reason that list exists: it means "the served
      # database changed, rewrite its lean tail". Neither of these
      # changes it. A `#save` after a read would be a save nobody asked
      # for on a file burl may be holding.
      #
      # There is one caveat worth naming rather than discovering, and it
      # belongs to the engine rather than to this file: producing a
      # report has to make theirs' objects resolvable, and adopting
      # content-addressed objects into the home store is how `Import`
      # already does that. Objects are immutable and keyed by hash, so
      # this adds nothing a later drain would not have added and changes
      # no note, block or root — but it is not literally zero writes,
      # and a reader of the word "read-only" above deserves the
      # asterisk. Nothing an assistant can *observe* through this table
      # changes.

      # What draining `path` would do, without doing it.
      #
      # `Database#import_report` is the whole of the work; this is
      # argument shape, a refusal channel and JSON, which is what every
      # tool in this table is over the method it wraps.
      private def merge_report(args : JSON::Any) : String
        path = arg_s(args, "path")

        # Absolute only, and the argument is `burl_database_create`'s
        # verbatim: MCP's stdio transport means the client launched this
        # process and cannot see its working directory, so a relative
        # path resolves somewhere neither party can predict. The failure
        # mode is the bad kind — here it would be a "not a copy of this
        # database" refusal about a file that was never looked at, which
        # reads exactly like a real lineage mismatch.
        unless Path[path].absolute?
          raise ToolFailure.new("path must be absolute, got #{path.inspect} — it is resolved on " \
                                "the machine running burl-mcp, whose working directory the client " \
                                "cannot see. ~ is not expanded; write the full path")
        end

        limit = change_limit(args)

        report =
          begin
            @db.import_report(path)
          rescue error : Import::Error
            # Every gate the engine has speaks through this one channel,
            # and its own wording is kept rather than re-phrased: the
            # messages name which precondition failed ("was not published
            # from this database", "is not at rest", "fork pins
            # disagree"), and a model can act on that where it could not
            # act on "import failed". `Refused` is a subclass, so this
            # catches both it and anything else the engine calls an
            # error.
            raise ToolFailure.new(error.message || "the copy could not be read")
          end

        notes = report.notes
        blocks = report.blocks

        JSON.build do |json|
          json.object do
            json.field "path", path
            json.field "copy_id", report.copy_id
            json.field "base_root", report.base_root
            # How that base was arrived at (#430): the name and kind of
            # the earliest row home holds for it, and home's clock on
            # that row. An assistant reading this over a `.burl` it did
            # not watch being written has the hash and nothing else, and
            # a base chosen wrongly and one chosen rightly are the same
            # 64 characters -- `kind` is what makes the difference
            # askable. Null when the row has been pruned since.
            json.field "base_name", report.base_name
            json.field "base_kind", report.base_kind
            json.field "base_created_at", report.base_created_at
            json.field "theirs_root", report.theirs_root
            # The friendly non-event, forwarded rather than flattened
            # into an empty listing: "this copy has not moved since you
            # last drained it" and "this copy changed nothing" are
            # different answers, and `detail` names the import that
            # consumed it.
            json.field "nothing_to_do", report.nothing_to_do
            json.field "detail", report.detail
            # The two questions worth asking before a drain, answered as
            # booleans so they cannot be got wrong by counting: would
            # anything conflict, and would anything change at all.
            json.field "clean", report.clean?
            json.field "empty", report.empty?
            json.field "conflict_count", report.conflict_count
            json.field "note_count", notes.size
            json.field "block_count", blocks.size
            json.field "truncated", notes.size > limit || blocks.size > limit
            json.field "notes" do
              json.array do
                notes.first(limit).each do |change|
                  json.object do
                    json.field "stable_id", change.stable_id
                    json.field "title", change.title
                    json.field "kind", change.kind
                  end
                end
              end
            end
            json.field "blocks" do
              json.array do
                blocks.first(limit).each do |change|
                  json.object do
                    json.field "note_stable_id", change.note_stable_id
                    json.field "note_title", change.note_title
                    json.field "block_stable_id", change.block_stable_id
                    json.field "kind", change.kind
                    json.field "preview", change.preview
                  end
                end
              end
            end
            # Said in the result and not only in the schema, for
            # `burl_database_create`'s `serving` reason: a model that has
            # just been handed a merge plan has every reason to try
            # applying it next, and it needs to learn here that there is
            # nothing here to apply it with.
            json.field "applied", false
            json.field "note", "Nothing was written. This is a preview: burl-mcp has no tool " \
                               "that drains a copy. Import from a copy... in burl's F10 menu is " \
                               "where a person does it."
          end
        end
      end

      # The conflict queue a drain already left behind.
      #
      # The report above is the future tense of a merge; this is the
      # past tense of one, and without it a model can be told
      # `conflict_count: 3` by a report and then has no way to learn
      # what those three are. `Database#pending_conflicts` resolves all
      # three sides out of the object store — which is the reason it
      # exists and the reason the queue holds hashes rather than copies
      # of the text — so what comes back here is base, mine and theirs
      # as text, not as identifiers a model would have to chase.
      #
      # `scalar` is forwarded and is not decoration. A scalar row is a
      # note field both sides changed (title, parent, format, icon,
      # sort key), and `Import` parks the *note's* stable id in
      # `block_stable_id` for it; its three texts are rendered
      # `field: value` lines rather than block text. A reader that
      # assumed every row was a line of a body would describe a retitle
      # as a body conflict.
      private def conflict_list(args : JSON::Any) : String
        limit = change_limit(args)
        rows = @db.pending_conflicts

        JSON.build do |json|
          json.object do
            # From the list rather than from `#pending_conflict_count`,
            # which is a second query against a database burl may be
            # writing to between the two. One read, one number, and no
            # window in which the count contradicts the rows beside it.
            json.field "count", rows.size
            json.field "truncated", rows.size > limit
            json.field "conflicts" do
              json.array do
                rows.first(limit).each do |row|
                  json.object do
                    json.field "id", row.id
                    json.field "import_id", row.import_id
                    json.field "note_stable_id", row.note_stable_id
                    json.field "note_title", row.note_title
                    json.field "block_stable_id", row.block_stable_id
                    json.field "scalar", row.scalar?
                    # `base` and `mine` are nullable for two different
                    # reasons and the distinction survives the wire:
                    # a null `base` means the block is new on both sides
                    # and has no common ancestor to show; a null `mine`
                    # means mine deleted it and theirs edited it, which
                    # the engine settled as deletion-loses-to-edit and
                    # queued so the override is visible.
                    #
                    # `mine` is read **live** since #384 — the block or
                    # the note as it stands now, not as it stood when
                    # the drain queued the row — which matters more here
                    # than on any other surface: an assistant reading
                    # this table is a second writer on a file whose
                    # owner is editing it (ADR-0015), so a queue-time
                    # copy could have been stale before the answer was
                    # composed.
                    json.field "base", row.base_text
                    json.field "mine", row.mine_text
                    json.field "theirs", row.theirs_text
                    # A scalar row's two field lists (#385), empty for a
                    # block row. The three texts above render
                    # `asked_fields` and nothing else: those are the
                    # fields the note does *not* hold theirs' value for,
                    # so they are what answering this row decides.
                    # `settled_fields` is the rest of what the row was
                    # queued for — the note already carries theirs'
                    # value there, usually because the drain applied it
                    # on its way past.
                    #
                    # Reported rather than dropped because a reader that
                    # only saw the texts would describe a two-field row
                    # as a one-field one. Reported *separately* because
                    # before #385 they were one list and `mine` named a
                    # value the database no longer held.
                    json.field "asked_fields" do
                      json.array { row.asked_fields.each { |f| json.string f } }
                    end
                    json.field "settled_fields" do
                      json.array { row.settled_fields.each { |f| json.string f } }
                    end
                    json.field "created_at", row.created_at
                  end
                end
              end
            end
            json.field "resolvable_here", false
            json.field "note", "Read-only. burl-mcp has no tool that resolves a conflict — " \
                               "both answers discard something somebody wrote, so the resolver " \
                               "in burl is where a person answers these."
          end
        end
      end

      # The *other* conflict queue: the one a concurrent write leaves
      # behind while somebody is sitting in front of the file (#365).
      #
      # `#conflict_list` above reads `merge_conflicts`, which is what a
      # drain parks. #338's rows go to `write_conflicts`, which is a
      # different table asking a different question, and until this tool
      # nothing on this side of the wire could read one back. That gap
      # was found live and it is worse than a missing listing: a
      # `burl_note_set_body` answers `awaiting_resolution: true`, and
      # that response is the *only* notice the MCP side ever gets. The
      # session that received it can behave; the next session is blind,
      # and its most likely next move is another write over the very
      # lines a person has not answered yet.
      #
      # Deliberately a separate tool rather than a flag on
      # `#conflict_list`. `Burl::WriteConflicts`' module comment argues
      # the two mechanisms apart at length -- one is anchored to an
      # import, the other to a block; one is answered in a modal, the
      # other in the body editor's gutter; one stores hashes, the other
      # is the only copy of its text -- and a row shape that had to
      # carry `import_id` *or* `number` depending on a parameter would
      # be one listing pretending to be two.
      #
      # Read-only for #149's reason, exactly as its sibling is.
      # `Database#resolve_write_conflict!` is one call from here, and
      # every answer it takes discards a version somebody wrote -- which
      # is why burl's own resolver binds neither answer to Enter. The
      # decision stays with the person at the screen; this tool is only
      # how a later session learns that it is owed.
      private def write_conflict_list(args : JSON::Any) : String
        limit = change_limit(args)
        rows = @db.write_conflicts
        listed = rows.first(limit)

        # Rowids, resolved once per *note* rather than once per row. A
        # line carrying three incoming versions is three rows naming one
        # note and `limit` is 200 by default, so the obvious inline
        # lookup is a query per row for an answer that repeats.
        note_ids = {} of String => Int64?
        listed.each do |row|
          note_ids.put_if_absent(row.note_stable_id) do
            @notes.resolve_stable_id(row.note_stable_id)
          end
        end

        JSON.build do |json|
          json.object do
            # `count` is rows and `lines` is decisions, and they differ
            # whenever a line collected more than one incoming version.
            # Both are here because both are true answers to different
            # questions: a caller sizing its own output wants rows, and
            # a caller telling a person how much they are owed wants
            # lines -- which is the number burl's own footer shows, one
            # per mark in the gutter.
            #
            # Both derived from the one list rather than from
            # `#write_conflict_count`, which is a second query against a
            # database burl may be writing to between the two. One read,
            # and no window in which a number contradicts the rows
            # beside it -- `#conflict_list`'s reason for the same
            # choice.
            json.field "count", rows.size
            json.field "lines", rows.map(&.block_stable_id).to_set.size
            json.field "truncated", rows.size > limit
            json.field "conflicts" do
              json.array do
                listed.each do |row|
                  json.object do
                    json.field "id", row.id
                    # The rowid beside the stable id, resolved rather
                    # than carried on the row, because every other tool
                    # here takes an integer `id` -- `burl_note_read`
                    # included. Without it this listing names a note no
                    # other tool in the table can be pointed at, which
                    # would leave a client knowing a decision is owed
                    # and unable to go and look at it. Null is possible
                    # in principle and means the note is gone from
                    # `notes` while its block is not; a reader should
                    # treat the stable id as the identity either way.
                    json.field "note_id", note_ids[row.note_stable_id]?
                    json.field "note_stable_id", row.note_stable_id
                    json.field "note_title", row.note_title
                    json.field "block_stable_id", row.block_stable_id
                    # A row is one version of a line, not one decision.
                    # `number` is its place in that line's list, 1-based
                    # and oldest first, and `of_line` is how many the
                    # line carries -- so a reader can say "2 of 3"
                    # without grouping the array itself. The body's own
                    # text is version 0 and is never a row here.
                    json.field "number", row.number
                    json.field "of_line", row.of_line
                    # How this version arrived, which #338 records
                    # rather than lets anybody infer from which side
                    # kept the block's stable id. "submitted" is a
                    # writer sending this line while the owner had their
                    # own on screen; "stored" is work already saved in
                    # the file when the owner's editor flushed over it.
                    json.field "origin", row.origin.to_column
                    # `base` is null when the line is new on both sides
                    # and there is no common ancestor to show. `mine`
                    # never is: it is read live out of `blocks` through
                    # a JOIN, so it describes the line as it stands now
                    # rather than as it stood when the row was queued,
                    # and a row whose line has been deleted is not
                    # returned at all.
                    #
                    # The drain queue reads mine live too since #384,
                    # and this comment used to name that as the
                    # difference between the two tables. What is left of
                    # it is storage: there is no copy of mine here
                    # because the live block *is* mine, where
                    # `merge_conflicts` keeps a hash its own field rule
                    # still needs. `Burl::Conflicts`' module comment
                    # carries both halves.
                    json.field "base", row.base_text
                    json.field "mine", row.mine_text
                    json.field "theirs", row.theirs_text
                    json.field "created_at", row.created_at
                  end
                end
              end
            end
            json.field "resolvable_here", false
            json.field "note", "Read-only. mine is what the note holds now; theirs is a " \
                               "version that was never applied and this queue is its only " \
                               "copy in the file. burl-mcp has no tool that answers one — " \
                               "both answers discard something somebody wrote, so the person " \
                               "at the screen answers these in burl's gutter. Do not rewrite " \
                               "a note listed here to \"fix\" it: a second write takes that " \
                               "decision away from them."
          end
        end
      end

      # --- databases ---

      # Creating a `.burl` that this server will never open.
      #
      # ## This departs from ADR-0015, on purpose
      #
      # 0015's consequences say it plainly: "`burl-mcp` takes one database
      # path in argv and offers no tool to open another, so the client's
      # config — not any tool call — is where a person decides which
      # `.burl` an assistant can reach." `mcp.cr`'s header says the same
      # thing, and this is the first tool in the table that touches a file
      # other than the one named in argv. Nobody should find that by
      # accident, so: it was asked for knowingly, and the property the
      # rule protects is kept rather than traded away.
      #
      # The property is *reach*, not *authorship*. What 0015 refuses is a
      # tool that changes which database the assistant's other tools act
      # on — because then a client config naming `~/work.burl` would stop
      # being the answer to "what can this assistant read", and a model
      # could walk to any `.burl` on the disk and read it. That is a tool
      # that **opens**. This one creates, and the two are separable:
      # `@notes` and `@db` are bound in `initialize` and nothing here
      # rebinds them, the `Database` this opens is closed before the tool
      # returns, and the result carries no handle, no id and nothing else
      # a later call could name. After this runs, every other tool in the
      # table still acts on exactly the file `burl-mcp` was launched with
      # — and the new file is, from this server's side, write-only: it can
      # be brought into being and never looked at again. An assistant that
      # wants to use it has to ask its owner to point a client at it,
      # which is precisely where 0015 wanted the decision to live.
      #
      # It is also why this tool is **not** in `MUTATING`. That list means
      # "the served database changed, rewrite its lean tail", and this
      # changes nothing about the served database; `.create` does its own
      # `#save` on the file it made.
      #
      # ## What an empty one contains, and why it is empty
      #
      # Empty, deliberately, rather than seeded. `seed_demo` lives in
      # `ui/` and the dependency only runs one way — `ui/` takes
      # `backend/` as a `path:` shard — so a seeded database is not
      # something this side can produce without inverting that. Given the
      # choice is forced, it is also the right one: a database an
      # assistant made on request should contain what the assistant was
      # asked to put in it, and demo notes would be content nobody wrote
      # arriving under the owner's name.
      #
      # "Empty" is not zero rows, and the result says so rather than
      # letting a caller assume a blank file. `.create` applies
      # `schema.sql` (so `PRAGMA user_version` is at `Migrate`'s current
      # version, and every trigger the note tools rely on exists), pins a
      # live Merkle root over the empty forest so `Merkle#consistent?` has
      # an answer from the first instant, and appends ADR-0011's lean tail
      # so the file is a valid polyglot before it returns. Zero *notes*,
      # then, in a file that is already a complete `.burl`.
      private def database_create(args : JSON::Any) : String
        path = arg_s(args, "path")

        # Absolute only. The client cannot see this process's working
        # directory — MCP's stdio transport means the client *launched*
        # it, usually from wherever the client itself happened to start,
        # and nothing in the protocol reports it. A relative path would
        # therefore resolve somewhere neither party can predict, and the
        # failure mode is silent: the tool reports success and a path
        # that, read back by a human, points at a file that is not there.
        # `~` is called out by name because it is the spelling a model
        # reaches for and the one shell habit makes look absolute; no
        # expansion happens here, since guessing whose home directory is
        # meant is the same guess in a different coat.
        unless Path[path].absolute?
          raise ToolFailure.new("path must be absolute, got #{path.inspect} — it is resolved on " \
                                "the machine running burl-mcp, whose working directory the client " \
                                "cannot see. ~ is not expanded; write the full path")
        end

        # The parent has to exist already: this creates a file, not a
        # directory tree. `mkdir -p` semantics would turn one typo into a
        # tree of empty directories on somebody's disk, in a place they
        # never named, with nothing to notice it by — and the recovery
        # from a refusal is one message, while the recovery from a
        # silently manufactured `~/Notse/2026/` is finding it first.
        # Creating directories is also a capability of its own, distinct
        # from the one that was asked for.
        directory = File.dirname(path)
        unless File.directory?(directory)
          raise ToolFailure.new("No directory at #{directory} on the machine running burl-mcp; " \
                                "create it first, or pass a path inside a directory that exists")
        end

        # An error, not a soft "it was already there". `.create` refuses
        # to overwrite and this surfaces that refusal as a refusal: the
        # softer form — reporting success on an existing file — is
        # indistinguishable in the result from having created one, so a
        # caller told "ok, 0 notes" about a database that is not empty
        # would be actively misled about somebody's existing notes. The
        # message names the path because the caller may have built it
        # from parts.
        #
        # Checked here as well as inside `.create` so the wording is this
        # tool's; `AlreadyExistsError` is caught below for the race
        # between the two, which is narrow but real with burl and an
        # assistant both running.
        raise ToolFailure.new("#{path} already exists; burl-mcp will not overwrite it") if File.exists?(path)

        created =
          begin
            Database.create(path)
          rescue error : Database::AlreadyExistsError
            raise ToolFailure.new("#{path} already exists; burl-mcp will not overwrite it")
          rescue error : Exception
            # Everything else is the filesystem talking: a read-only
            # mount, a full disk, a permission the owner did not grant.
            # None of it is fixable by this process and all of it is
            # something the model should report rather than retry, so the
            # path goes in beside SQLite's own words.
            raise ToolFailure.new("Could not create #{path}: #{error.message}")
          end

        begin
          # Read back off the file just written rather than reported from
          # `Migrate::CURRENT_VERSION`, so the number is evidence the
          # schema really landed rather than a restatement of a constant.
          # It is the one field that tells a caller the file is usable at
          # all — a `.burl` at version 0 is a file with a name, not a
          # database.
          version = created.db.scalar("PRAGMA user_version").as(Int64)
          notes = created.db.scalar("SELECT count(*) FROM notes").as(Int64)

          JSON.build do |json|
            json.object do
              json.field "path", path
              json.field "schema_version", version
              json.field "notes", notes
              json.field "size", File.size(path)
              # The departure above, restated where a model reads it at
              # the moment it matters. Without this a caller that just
              # made a database has every reason to try writing notes
              # into it next, and every note tool would quietly land them
              # in the *other* file — the served one — with a successful
              # result each time.
              json.field "serving", @db.path
              json.field "note", "Created, not opened: burl-mcp keeps serving #{@db.path}. " \
                                 "Every other tool still acts on that database. To use the new " \
                                 "one, point an MCP client at it."
            end
          end
        ensure
          # Closed before returning, which is the mechanical half of
          # "created, not opened": nothing outlives this method holding
          # the new file. It also matters for the file itself — with WAL
          # auto-checkpointing off (ADR-0015), a connection left open is
          # a `-wal` sidecar left beside a `.burl` that is supposed to be
          # complete and portable the moment this returns.
          created.close
        end
      end

      # --- shaders (ADR-0023 §1, ticket #133) ---

      # Every shader without its source, or one named shader with it.
      #
      # The same split `burl_tree` and `burl_note_read` keep, for a
      # sharper version of the same reason: a shader is a whole GLSL
      # program, a listing is for orientation, and a file's entire shader
      # library arriving as one tool result is both large and the wrong
      # granularity when the caller wanted to know what is in here. Naming
      # one is a second call, and it is the call an editor makes anyway.
      private def shader_list(args : JSON::Any) : String
        if name = arg_s?(args, "name")
          shaders = [find_shader(name)]
          source = true
        else
          shaders = @shaders.all
          source = false
        end

        JSON.build do |json|
          json.object do
            json.field "count", shaders.size
            json.field "shaders" do
              json.array do
                shaders.each { |shader| json.object { write_shader(json, shader, source: source) } }
              end
            end
          end
        end
      end

      # Create-or-update, and the result says which it was.
      #
      # Refusing an existing name was the alternative, and it is worse in
      # every direction the argument runs. An assistant iterating on a
      # shader writes the same name repeatedly by definition — that is
      # what iterating *is* — and with a refusal the only way to spell it
      # is delete-then-create: two writes, two saves, two trust-digest
      # changes, and a window in between where the shader is not in the
      # file at all while burl may be drawing it. Idempotence is not a
      # convenience here, it is the difference between one intent and a
      # non-atomic pair of them.
      #
      # Nor is there content to lose. `burl_note_set_body` already
      # replaces a whole body outright and its safety comes from saying
      # so; a shader row is a name and a source, so replacing the source
      # replaces the row's entire meaning and there is no third thing
      # quietly discarded. The description tells the caller to list first
      # if that was not the intent, which is the same contract.
      #
      # Note what this deliberately is *not*: a rename. `Burl::Shaders`
      # has no `#rename` on purpose (schema.sql, ticket #131) — the name
      # is the reference every `notes.icon` carries, so renaming orphans
      # them. Writing under a new name and deleting the old is the honest
      # spelling of that, and it is exactly what these two tools compose
      # into.
      #
      # The description says the owner is asked to approve running
      # shaders from this file again, and stops there on purpose: *when*
      # they are asked is `ui/`'s problem and is moving (ticket #129 —
      # today a shader written while burl has the file open is not
      # noticed until reopen). What is true either side of that fix is
      # the part worth telling a model: the digest changed, an approval
      # is owed, and until it is given those notes draw text markers.
      private def shader_set(args : JSON::Any) : String
        name = arg_s(args, "name")
        source = arg_s(args, "source")

        # No validation of the GLSL, and that is a decision rather than an
        # omission. There is no GL context in this process and there never
        # will be — `backend/` links no GL at all — so the only judge of a
        # shader is a real compile on a real driver, whose verdict depends
        # on that driver. `shader.cr` and schema.sql both state the
        # consequence: a source *this* machine would reject still has to
        # round-trip untouched for the machine that wrote it. A cheap
        # textual guess (`#version 330`?) would refuse legitimate GLES
        # sources and still pass everything that actually fails to link,
        # which is a validation that is wrong in both directions.
        updated = @shaders.set_source(name, source)
        created = updated.nil?
        shader = updated || @shaders.create(name, source)

        JSON.build do |json|
          json.object do
            json.field "created", created
            write_shader(json, shader, source: false)
          end
        end
      end

      # Removes a shader and hands its source back, which is the undo.
      #
      # The same shape as `burl_note_delete` and for the same reason:
      # there is no undo stack on this side of the app, so the payload is
      # it. Here it is a stronger guarantee than it is for notes —
      # `Shaders#delete` leaves every `notes.icon` naming this shader
      # exactly as it was, so writing the source back under the same name
      # brings every one of those notes' icons back with it, and not one
      # note was rewritten or rehashed in between.
      #
      # `used_by` is counted *before* the delete, because after it the
      # question is unanswerable in the direction that matters: those
      # notes now name a shader that is not here, which is a state the
      # file tolerates by design and a caller should still be told about.
      private def shader_delete(args : JSON::Any) : String
        name = arg_s(args, "name")
        shader = find_shader(name)
        used_by = icon_users(name)
        @shaders.delete(name)

        JSON.build do |json|
          json.object do
            json.field "deleted", true
            json.field "used_by", used_by
            json.field "name", shader.name
            json.field "source", shader.source
          end
        end
      end

      private def find_shader(name : String) : Shader
        @shaders.find(name) || raise ToolFailure.new("No shader named #{name.inspect}")
      end

      private def icon_users(name : String) : Int64
        @notes.count_with_icon("#{ICON_SHADER_PREFIX}#{name}")
      end

      # Fields only, into an object the caller has already opened —
      # unlike `#write_note`, which opens its own. That is what lets
      # `burl_shader_set` put `created` beside a shader's fields rather
      # than nesting them under a one-key object, and a listing still
      # spells its `json.object` a line above the call.
      private def write_shader(json : JSON::Builder, shader : Shader, source : Bool) : Nil
        json.field "name", shader.name
        # The cache key `ui/` compiles against (`Shader#content_hash`),
        # carried so a caller can tell "my edit landed" from "the source I
        # sent was byte-identical to what was already there" — which
        # `updated_at` cannot, since `shaders_set_updated_at` moves it
        # either way.
        json.field "content_hash", shader.content_hash
        json.field "source_bytes", shader.source.bytesize
        json.field "used_by", icon_users(shader.name)
        json.field "created_at", shader.created_at
        json.field "updated_at", shader.updated_at
        json.field "source", shader.source if source
      end

      # --- shared ---
      #
      # **Everything more than one section needs, and nothing else.**
      #
      # This was `argument and row plumbing` until #518, and the rename
      # is the point rather than a tidy-up. *Plumbing* names a **kind**
      # of code -- a small helper. *Shared* names a **relation** -- used
      # by more than one section -- and the relation is what the layering
      # rule actually turns on. A def lands here because two sections
      # call it, whatever size it is.
      #
      # The distinction was not free. `build_query` and its seven clause
      # readers are a 147-line grammar; under the old name they would
      # have been a 147-line grammar filed under "argument plumbing",
      # which is the name-stopped-describing-its-contents defect this
      # repo has already paid for once (#507's `tags` field holding tags,
      # pairs and priorities). A name that matches the rule's own
      # predicate cannot rot that way: nothing is surprising in `shared`
      # except something only one section uses.
      #
      # `ui/../layering-rules.sh` is the gate, and rule 3 is the row that
      # matters: **every def or constant a section names that it does not
      # define is here, or in the header above.** A section needing
      # another section's def is a finding to move, never a reason to add
      # a require -- the eight are reopenings of one class, so a require
      # would not even be needed to make it compile. That is exactly why
      # the rule is phrased as reach rather than as requires: a
      # "does it require a sibling" check could never fail.

      private def fetch(id : Int64) : Note
        @notes.find(id) || raise ToolFailure.new("No note with id #{id}")
      end

      # `#fetch`, plus the hash of the *same* revision it returned
      # (tickets #355, #356). Two reads would be two revisions — see
      # `Notes#find_with_hash` — and the hash is what every task tool now
      # merges its rewritten line against, so a hash naming a version the
      # body does not have is exactly the base that discards a peer.
      private def fetch_with_hash(id : Int64) : {Note, String?}
        @notes.find_with_hash(id) || raise ToolFailure.new("No note with id #{id}")
      end

      # `#fetch`, plus the one thing a task address needs that a note id
      # cannot carry: that the note's format is one the task reader has
      # a grammar for — todotxt, or markdown since #273.
      #
      # Loud rather than empty for the rest. A `plain` or `code` note
      # has no tasks in the sense that matters — parsing prose as
      # todo.txt would answer with a task per sentence — and the two
      # ways to say so are an empty list and an error. An empty list
      # reads as "you are done", which is a dangerous thing to tell
      # somebody about a note that is full of work; the format is named
      # in the message so the caller can see what it actually addressed.
      # A markdown note *without* checkboxes answers an honest empty
      # list instead, because a checkbox is exactly what a markdown task
      # would look like and this one has none.
      private def task_note(id : Int64) : Note
        note = fetch(id)
        check_task_format(note)
        note
      end

      # `#task_note` for the writers, which need the version they read
      # named so they can merge against it (#356). The format check is
      # the same one, shared rather than restated: a second copy of that
      # message is a second place for it to go out of date.
      private def task_note_with_hash(id : Int64) : {Note, String?}
        pair = fetch_with_hash(id)
        check_task_format(pair[0])
        pair
      end

      private def check_task_format(note : Note) : Nil
        return if Tasks.reads?(note.format)
        raise ToolFailure.new(
          "Note #{note.id} has format #{note.format.inspect}, so it holds no tasks. Only " \
          "#{Tasks::FORMAT} notes and #{Tasks::MARKDOWN_FORMAT} notes do — " \
          "burl_note_set_format can change it.")
      end

      # `#todotxt_note` with the read's hash, `#task_note_with_hash`'s
      # reason exactly (#356).
      private def todotxt_note_with_hash(id : Int64) : {Note, String?}
        pair = fetch_with_hash(id)
        check_todotxt_format(pair[0])
        pair
      end

      private def check_todotxt_format(note : Note) : Nil
        return if note.format == Tasks::FORMAT
        raise ToolFailure.new(
          "Note #{note.id} has format #{note.format.inspect}, not #{Tasks::FORMAT.inspect}, so " \
          "burl_task_create and burl_task_edit cannot address it: both write todo.txt fields " \
          "a #{Tasks::MARKDOWN_FORMAT} item has no slot for. burl_note_set_format can change " \
          "the format; burl_task_complete ticks a markdown checkbox as it is.")
      end

      # Every task tool's write, since ticket #356.
      #
      # ## What was wrong
      #
      # `burl_task_complete`, `burl_task_create` and `burl_task_edit` all
      # read a note's body, rewrote one line of the array they split it
      # into, and handed the whole thing to `Notes#set_body` — a
      # read-modify-write with no base and no check, which is
      # `Blocks#replace_all` and therefore last-writer-wins. A peer
      # writing inside that window was overwritten with no signal to
      # either side. #297 had already answered this for
      # `burl_note_set_body` and the task tools were simply never given
      # the same discipline, which is why the failure is the same one and
      # the fix is not: these tools take no `base` from the caller, so
      # the base is the version *they* read, and `#fetch_with_hash` is
      # what makes that version nameable.
      #
      # ## Merged rather than refused
      #
      # `Notes#merge_body`'s argument, one layer up. A refusal tells a
      # caller that ticked a box to try again because somebody edited a
      # different line, which is worse than the three-way merge already
      # sitting behind `Blocks#merge_buffer` — and `Side::Theirs` puts
      # the collision where #338 decided it goes: the person at the
      # screen keeps their line and this side's version is queued for
      # them to answer. The caller learns which happened from the `merge`
      # object, the same one `burl_note_set_body` answers with.
      #
      # ## Where the base blocks come from, and its one soft edge
      #
      # `Notes#blocks_at` aligns base blocks to body lines **by index**,
      # so a tool that rewrites a line in place (`#task_complete`,
      # `#task_edit`) lines up exactly, and one that appends
      # (`#task_create` without `parent_line`) gets a `nil` id for the
      # new last line, which is right. `#task_create` *with*
      # `parent_line` inserts, so every line below the insert is one slot
      # off its base — the coarse case `#blocks_at` describes at length.
      # It is coarse and not lossy: a line that no longer aligns is a
      # collision, and a collision keeps both versions. That is strictly
      # what `burl_note_set_body` has done with an inserted line since
      # #297, so it is an accepted property of the merge rather than a
      # new one this introduces.
      #
      # ## Nil base
      #
      # A note with no hash at all — nothing has ever hashed this
      # database — falls back to the write these tools did before, which
      # is what "no base" has always meant. It is deliberately not
      # `#note_set_body`'s refusal: that one is refusing a base the
      # *caller* chose and can re-derive, and there is no caller here to
      # tell.
      private def merge_task_body(note_id : Int64, base : String?,
                                  body : String) : Blocks::BufferMerge?
        blocks = task_base_blocks(note_id, base)
        if blocks
          @notes.merge_body(note_id, body, blocks)
        else
          @notes.set_body(note_id, body)
          nil
        end
      end

      # `#merge_task_body` for the two task tools that hand over
      # `{stable_id?, text}` per line rather than a whole body:
      # `#task_delete` since #373, and `#task_move`, whose whole
      # operation is lines changing slots (#363).
      #
      # Everything `#merge_task_body`'s header argues holds here, with
      # one substitution: the write underneath is
      # `Notes#merge_body_lines` rather than `Notes#merge_body`, so the
      # identities come from the caller's own array instead of being
      # matched up by index. `#task_delete`'s header carries that
      # argument at length — a removal or a reorder moves lines between
      # slots, and `#replace_all`'s index rule re-mints every one of
      # them.
      #
      # `Side::Theirs` for the same reason `#merge_task_body` passes it:
      # this is ADR-0015's second writer, and #338 leaves a collided
      # line as the person at the screen has it.
      #
      # `base` is already resolved to blocks here rather than passed as
      # a hash, because both callers need those blocks *before* the
      # write — they are what the caller's line ids are read off.
      private def merge_task_lines(note_id : Int64, base : Array(Blocks::Block)?,
                                   lines : Array({String?, String})) : Blocks::BufferMerge?
        if base
          @notes.merge_body_lines(note_id, lines, base, Blocks::Side::Theirs)
        else
          @notes.set_body_lines(note_id, lines)
          nil
        end
      end

      # The blocks a task tool's read named, or nil where they cannot be
      # had — a base the object store has collected, a hash that is not
      # this note's own past, or a database that has never hashed at all
      # (`#fetch_with_hash` answering nil).
      #
      # Every caller treats nil the same way and `#merge_task_body`'s
      # last section argues it: fall back to the unmerged write these
      # tools did before #356, which is what "no base" has always meant
      # on this side. It is deliberately not `#note_set_body`'s refusal,
      # which is about a base the *caller* chose and can re-derive.
      private def task_base_blocks(note_id : Int64, base : String?) : Array(Blocks::Block)?
        return nil unless base
        begin
          @notes.blocks_at(note_id, base)
        rescue Notes::BaseMismatch
          nil
        end
      end

      # One task, address first.
      #
      # The body of this, and the argument for every field in it, moved
      # to `Tasks::Task#to_json` with #308 — when `burl-backend tasks`
      # became a second front-end that has to write the *identical*
      # object. Read it there. What is left here is the name this file's
      # other methods call it by.
      #
      # The move is the point rather than tidying: two copies of "what a
      # task is" would let the protocol surface and the shell surface
      # part company over whether an unadopted markdown item has a `due`,
      # and nothing would notice until a caller of one read the other's
      # documentation.
      private def write_task(json : JSON::Builder, task : Tasks::Task) : Nil
        task.to_json(json)
      end

      private def check_format(format : String) : Nil
        return if FORMATS.includes?(format)
        raise ToolFailure.new("format must be one of #{FORMATS.join(", ")}, got #{format.inspect}")
      end

      # A merge base is a content hash and nothing else: 64 lower-case
      # hex characters, which is what `Merkle.digest` produces.
      #
      # Checked for *shape* before it is looked up, and that is the whole
      # reason this exists rather than letting the lookup miss. A
      # truncated, upper-cased or entirely invented string would find no
      # object and be reported as "that version has been collected" --
      # advice that sends the caller off to re-read a note when what it
      # actually did was mangle the string it already had.
      private def check_hash(hash : String) : Nil
        return if hash.size == 64 && hash.each_char.all? { |c| c.ascii_number? || ('a'..'f').includes?(c) }
        raise ToolFailure.new(
          "base must be a note hash: 64 lower-case hex characters, exactly as " \
          "burl_note_read returned it. Got #{hash.inspect}.")
      end

      private def check_kind(kind : String) : Nil
        return if KINDS.includes?(kind)
        raise ToolFailure.new("kind must be one of #{KINDS.join(", ")}, got #{kind.inspect}")
      end

      # The one place an `Attachment::Kind` becomes a string, so the
      # value a listing emits and the value `#attachment_delete` matches
      # against cannot drift apart. `Enum#to_s.downcase` gives exactly
      # the three spellings `Kind.from_sql` parses.
      private def kind_name(attachment : Attachment) : String
        attachment.kind.to_s.downcase
      end

      private def write_attachment(json : JSON::Builder, attachment : Attachment) : Nil
        json.object do
          json.field "note_id", attachment.note_id
          json.field "filename", attachment.filename
          json.field "kind", kind_name(attachment)
          # Derived, not stored, and worth emitting beside `kind`: it is
          # the distinction that decides what deleting this row costs
          # (bytes out of the `.burl`, versus a forgotten path), and a
          # model should not have to know that two of the three kind
          # names mean "inside the file" to see it.
          json.field "embedded", attachment.embedded?
          json.field "mime", attachment.mime
          # Null for a shortcut, deliberately — `shortcuts` stores no
          # size and burl does not stat the external path on every list,
          # because it may be on a slow mount or gone. A caller that
          # wants a linked file's size asks the filesystem.
          json.field "size", attachment.size
          json.field "created_at", attachment.created_at
          json.field "external_path", attachment.external_path
          # `present` or `absent` — git-annex's and git-lfs's words for
          # exactly this state (#333, ADR-0037). Emitted always rather
          # than only when it is interesting, because a field that shows
          # up only in the unusual case teaches a model that its absence
          # means nothing rather than that it means present.
          #
          # It matters more here than anywhere else in the tool surface.
          # `burl_attachment_list` is the *only* way an assistant can see
          # that a note has attachments at all, and nothing on this side
          # can read an attachment's bytes — so without this field a
          # handle with no bytes and a whole file are the same row, and
          # the only tool that could tell them apart is
          # `burl_attachment_delete`, which has no undo.
          json.field "presence", attachment.presence.to_s.downcase
          # The handle itself, and only when it is the only thing left: a
          # SHA-256 that names the bytes this file does not carry. It is
          # what a re-hydrating client would ask a peer for and what
          # verifies the answer. Null for a present attachment, where the
          # bytes are the answer, and null for `sqlar`, which has no
          # content hash at all (#60).
          json.field "content_hash",
            attachment.absent? ? @attachments.content_hash(attachment) : nil
        end
      end

      private def note_list(notes : Array(Note)) : String
        JSON.build do |json|
          json.object do
            json.field "count", notes.size
            json.field "notes" do
              json.array { notes.each { |note| write_note(json, note, body: false) } }
            end
          end
        end
      end

      private def write_note(json : JSON::Builder, note : Note, body : Bool) : Nil
        json.object { write_note_fields(json, note, body) }
      end

      # One live note as a whole tool result: `#write_note`'s fields plus
      # the two a single-note answer carries and a *listing* must not.
      #
      # `hash` is the note's content hash (ADR-0016 part 5), and it is
      # here because #297 gives it a job on this side of the wire: it is
      # the `base` a later `burl_note_set_body` hands back to say which
      # version it edited. Emitted by the four tools that answer with one
      # note the caller is holding, and by no listing — a hash per row of
      # `burl_tree` would be a `note_hashes` lookup per row for a value
      # nothing in a listing can use.
      #
      # Deliberately *not* on `burl_note_delete`'s captured rows, which
      # go through `#write_note` directly. Those are an undo payload
      # rather than a note anybody can write to, `#note_from` reads them
      # back field by field, and a hash naming a version of a note that
      # no longer exists is a string with nothing to do.
      #
      # **The body and the hash come from one read** (ticket #355). They
      # used to be two: `body` off the `Note` the caller already had,
      # `hash` off a fresh `note_hashes` lookup taken here. A peer
      # writing between the two — the person typing in burl, which
      # ADR-0015's whole premise is that there is one — made this answer
      # a stale body carrying a hash that named the peer's newer version,
      # and handing *that* back as `burl_note_set_body`'s `base` resolved
      # to the peer's blocks, so the merge found nothing diverged and
      # wrote their edit away with `conflicts: 0`. It defeated the exact
      # mechanism #297 added. `Notes#find_with_hash` takes both inside
      # one read snapshot and argues the case; the `note` this is handed
      # is now only the *address* to re-read, and it stands in only for a
      # note a peer deleted in the meantime, where there is no newer
      # version to report and no hash to name one.
      #
      # `write_conflicts` is #365's cheaper half: how many of this note's
      # lines are already waiting on a person's decision, which is the
      # question a client has *before* it writes rather than after.
      # Counted per **line** and not per row, which is
      # `WriteConflicts.pending_count`'s rule and the reason it gives: a
      # line carrying three incoming versions is one decision, not three,
      # and one mark in the owner's gutter. A number that disagreed with
      # the marks would be describing bookkeeping. #338
      # tells a client that queued one to stop and say so rather than
      # write again, and that advice is only followable inside the
      # session that received it — every later session reads a note with
      # nothing on it that says a decision is owed. Counted after the
      # snapshot, deliberately: a row queued in that gap is reported and
      # a row *resolved* in it is not, so the number can only ever be
      # stale in the direction that makes a client stop.
      #
      # `merge` is null unless this write actually merged — see
      # `#note_set_body`. Present and null rather than absent, on
      # `extension`'s rule above: a key that comes and goes makes "this
      # write did not merge" and "this build cannot merge" the same
      # observation.
      private def note_snapshot(note : Note) : {Note, String?, Int32}
        hash = nil.as(String?)
        if snapshot = @notes.find_with_hash(note.id)
          note, hash = snapshot
        end
        conflicts = @db.write_conflicts_for_note(note.id).map(&.block_stable_id).uniq!.size
        {note, hash, conflicts}
      end

      # The read shape: the whole note, plus the lines it is made of.
      #
      # Of the tools that answer with one live note, `burl_note_read`'s
      # answer and nothing else's since #511. It is the caller that asked
      # for the text, so it is the caller that pays for the text.
      #
      # **That population is the whole sentence and it is not "every
      # tool".** `burl_note_delete` answers with `body: true` for every
      # note of the subtree it took, and with a `blocks` array beside
      # them — deliberately, because that payload is the only undo on
      # this side and `burl_note_restore`'s schema reads it back field by
      # field. It is the largest answer this server can produce and #511
      # does not touch it: an undo payload is not a note somebody is
      # reading, and shrinking it would be deleting the undo.
      # How much of a note one read answers with (#511 option D).
      #
      # ## Paging is the DEFAULT, and that is the decision
      #
      # #511's acceptance criterion is *"a fresh session reads notes 89
      # and 61 **with default arguments** without a refusal"*, and Paul
      # read "default arguments" as **no arguments at all**. An opt-in
      # cursor cannot satisfy that: a caller passing nothing still asks
      # for the whole note, and note 89 is 96,951 characters with ids —
      # past the cap, refused by the client, no answer at all.
      #
      # So a read that does not fit comes back as a **first page plus a
      # cursor**, and one that fits comes back whole with a null cursor.
      # A small note is unaffected in every observable way.
      #
      # **The cost, stated because it was chosen rather than missed:
      # there is no longer any way to ask for a whole large note in one
      # response.** An escape hatch was proposed — the argument being
      # that a default which cannot be overridden makes the tool unable
      # to answer a question it used to answer — and was deliberately
      # declined. Somebody who wants it back will find this paragraph
      # and know it was considered rather than forgotten.
      #
      # ## `next` is always present, and null when there is no more
      #
      # This is the only thing standing between the default and a caller
      # silently reading a prefix, and it is `done`'s rule from #539 for
      # the third time: **a fact a caller must branch on is a field, not
      # an absence.** A key that appeared only on a truncated read would
      # make "you have it all" and "this build does not page" one
      # observation, and the caller that suffers is the one that never
      # learns it is holding half a note.
      #
      # ## Why there is no `fingerprint` here, when #539 has one
      #
      # A reader who knows `burl_task_list` will look for one. `offset`
      # counts **positions**, so it cannot tell a moved population from
      # a still one and needs a digest beside it to say. `after` names a
      # **line**: lines inserted before the cursor do not disturb the
      # page, because it resolves by identity rather than by position,
      # and a cursor whose line was deleted **cannot resolve at all** —
      # the read refuses and names the id. Where `offset` could not
      # tell, this cannot help but tell. The note's `hash` stays and
      # does the other job: saying the note moved at all.
      #
      # ## The budget is bytes; the argument is lines
      #
      # A refusal is about size, but `lines: n` is not a predictable
      # size: the ids' overhead runs 1.09x on note 61's long lines to
      # 1.78x on note 89's short ones. So the caller asks in lines and
      # the server may return fewer because `MAX_PAGE_CHARS` cut the
      # page shorter — which is exactly what `limit` already means
      # everywhere in this server. A `bytes:` argument would be a caller
      # tuning a number whose effect on the answer it cannot predict.
      #
      # **A line longer than the budget is still sent, alone.** A page
      # must never come back empty with `next` naming the cursor it was
      # given: that is a caller looping for ever, which is #539's own
      # hang arriving from the other side. Progress is guaranteed by
      # taking at least one line always.
      MAX_PAGE_CHARS = 40_000

      # Lines per page when the caller does not say. Large enough that
      # `MAX_PAGE_CHARS` is what actually bounds an ordinary note, so
      # the byte budget is the rule and the line count is the cap.
      DEFAULT_PAGE_LINES = 2_000

      private record Page,
        lines : Array(Blocks::Block),
        from : Int32,
        total : Int32,
        next_id : String?

      # The slice this read answers with, cut from the note's blocks.
      private def page_of(note_id : Int64, args : JSON::Any) : Page
        blocks = @notes.blocks.of(note_id)
        wanted = change_limit(args, DEFAULT_PAGE_LINES)

        start = 0
        if after = arg_s?(args, "after")
          index = blocks.index { |block| block.stable_id == after }
          unless index
            raise ToolFailure.new(
              "after names no line of note #{note_id}: #{after.inspect}. A cursor is a " \
              "line id and the line it named is gone, so there is no place to resume " \
              "from -- read the note again from the start. (It is a line id rather than " \
              "a position precisely so that this is a refusal and not a wrong page.)")
          end
          start = index + 1
        end

        taken = [] of Blocks::Block
        chars = 0
        blocks[start..]?.try &.each do |block|
          # At least one, whatever it costs: an empty page with a cursor
          # pointing at its own input is an infinite loop.
          cost = block.text.size + block.stable_id.size + 8
          break if !taken.empty? && chars + cost > MAX_PAGE_CHARS
          break if taken.size >= wanted
          taken << block
          chars += cost
        end

        last = start + taken.size
        Page.new(lines: taken, from: start, total: blocks.size,
          next_id: last < blocks.size ? taken.last?.try(&.stable_id) : nil)
      end

      private def read_result(note : Note,
                              projection : BlockProjection = BlockProjection::Ids,
                              page : Page? = nil) : String
        note, hash, conflicts = note_snapshot(note)

        JSON.build do |json|
          json.object do
            write_note_fields(json, note, body: true,
              body_text: page.try { |p| Blocks.join(p.lines.map(&.text)) })
            json.field "hash", hash
            json.field "write_conflicts", conflicts
            write_merge_field(json, nil, nil)
            write_blocks(json, note.id, projection, page)
            if page
              json.field "from", page.from
              json.field "line_count", page.total
              json.field "next", page.next_id
            end
          end
        end
      end

      # The write shape: everything above except the note's text and the
      # blocks that spell it again (#511).
      #
      # ## Why a write stopped answering with the note
      #
      # These four used to answer with the full read shape — the body,
      # and then `blocks` spelling that same body a second time with a
      # 32-character id on every line. So a write's answer was the size
      # of a read of the note, on top of the arguments the caller had
      # just sent. On a large note that is the whole cost of the tool
      # surface, and #511 measured where it falls: the server finishes
      # every one of these writes in well under a tenth of a second, and
      # nothing waits on anything. The bytes were never the database's.
      #
      # **The failure that decided it is not slowness.** A response past
      # the client's per-result ceiling is *refused*, and a refused
      # result is not a smaller answer — it is no answer. So on exactly
      # the notes where this mattered most, a write that had already
      # succeeded and been made durable came back carrying nothing the
      # caller could read: not the body, not `merge`, not
      # `write_conflicts`. A slim answer that arrives tells a caller
      # strictly more than a fat one that does not.
      #
      # ## What a caller loses, stated plainly
      #
      # On a merge that diverged, the body this used to return was the
      # merged text — the answer, where the caller's own text is not.
      # That text is now one `burl_note_read` away rather than in hand,
      # and `merge.diverged` is what says to go and get it.
      #
      # What a caller does **not** lose is the ability to tell a merged
      # write from a clean one. `merge.diverged` is that signal and
      # always was: `mcp_spec.cr`'s merge example asserts the merged
      # body and then asserts `diverged` three lines below it, so the
      # property its comment says only the body carries is checked
      # beside the body in the same example. The signal survives here;
      # only the text moved.
      #
      # Chaining is untouched, and deliberately: `hash` is still here,
      # so a caller that writes twice in a row still has the `base` for
      # its second write without reading in between. Dropping that would
      # have traded bytes for a round trip and made the slim shape cost
      # more than the fat one.
      #
      # ## Why the metadata stayed
      #
      # `body: false` is `burl_note_rename`'s existing shape rather than
      # a fifth one invented here. The fields it keeps are a fixed few
      # dozen bytes whatever the note's size, and the cost this method
      # exists to remove is the two that grow with it. Dropping them
      # would have cost every caller that reads `format`, `extension` or
      # `parent_id` off a write and saved nothing measurable.
      #
      # There is no `changed` field. The obvious one — which ids this
      # write inserted, updated and deleted — is O(lines) exactly when it
      # is least informative: a whole-body `force` write changes every
      # line, so the list becomes a very long spelling of "all of them"
      # on the one write this method exists to shrink. Counts would be
      # constant-size and honest, and they would need a before-and-after
      # read of the block ids on every write path to populate, which is a
      # query added to a write to fill a field no caller has asked for.
      # `merge` already answers the question a client branches on.
      private def write_result(note : Note, base : String? = nil,
                               merge : Blocks::BufferMerge? = nil) : String
        note, hash, conflicts = note_snapshot(note)

        JSON.build do |json|
          json.object do
            write_note_fields(json, note, body: false)
            json.field "hash", hash
            json.field "write_conflicts", conflicts
            write_merge_field(json, base, merge)
          end
        end
      end

      # `body` split into its own lines, one `{stable_id, text}` per
      # line and in body order (#443) -- what a later `burl_note_set_body`
      # sends back as `lines` to say which block each line of its own
      # rewrite is. `Blocks#of` already returns exactly this shape,
      # ordinal-ordered; nothing here re-derives it from `body` the way
      # `#write_note_fields` derives nothing either.
      #
      # On `#read_result` alone since #511, and the rule that put it
      # there is unchanged -- only the set of tools it ranges over got
      # smaller. The rule is that whichever tool hands the caller a body
      # hands it the ids that body is made of, so the next write can name
      # them; one of the single-note answers carries a body now, so one
      # of them carries these. A write that returned ids for text it did
      # not return would be addressing a document the caller cannot see.
      #
      # `burl_note_delete` also answers with bodies and with blocks, and
      # is not a counter-example to that rule -- it obeys it. Its blocks
      # are built separately, from `Notes#subtree_blocks`, and carry a
      # `note_id` per row because the payload spans a subtree rather than
      # one note. Undo, not reading.
      # How much of `blocks` a read asks for (#511 option C).
      #
      # ## The measurement that chose the default
      #
      # `blocks` repeats the body a second time, split per line, with a
      # 32-character `stable_id` and its JSON scaffolding on every one.
      # Measured on this repo's own notes, 2026-09-13:
      #
      # | note | body | the read | ratio |
      # |---|---|---|---|
      # | 94 | 27,008 B | 75,214 | 2.8x |
      # | 117 | 22,761 B | 63,160 | 2.8x |
      # | 89 | 44,036 B | 139,511 | 3.2x |
      #
      # All three were **refused by the client** -- the cap sits between
      # 57.6K delivered and 63.2K refused -- so it was `blocks` that got
      # them refused and not the prose. Three readers that day fell back
      # to `sqlite3 ... select body from notes` instead, which is data
      # about the tool rather than about the notes.
      #
      # ## Why ids remain the default rather than being dropped
      #
      # The ids are what make `burl_note_set_body`'s `lines` usable: a
      # caller says which line each of its lines *is* instead of
      # replacing the whole body. Dropping them by default would push
      # every writer back onto whole-body writes, which is the habit
      # #511's own measurements call the expensive one.
      #
      # And they lose nothing without the text, because the two are the
      # same split: `body` already carries the text and
      # `Blocks.split(body)` is exactly the stored division, so ids in
      # order zip with the body's lines. That is why `"ids"` is an array
      # of bare strings rather than objects with one field -- the object
      # wrapper is ~18 characters a line for a fact the position already
      # states.
      #
      # `false` is here because ids alone are not always enough: note 89
      # is ~83K with them and only fits without. A projection that could
      # only *thin* the field would leave the largest note unreadable,
      # which is the case this option exists for.
      enum BlockProjection
        Full
        Ids
        None
      end

      # Refused rather than guessed, ADR-0039's rule at argument level: a
      # caller that sent `"text"` or `true` meant something, and picking
      # the nearest value would answer a question it did not ask.
      private def block_projection(args : JSON::Any) : BlockProjection
        raw = args.as_h?.try(&.[]?("blocks"))
        return BlockProjection::Ids unless raw
        return BlockProjection::None if raw.as_bool? == false
        case raw.as_s?
        when "full" then BlockProjection::Full
        when "ids"  then BlockProjection::Ids
        else
          raise ToolFailure.new(
            "blocks must be \"full\", \"ids\" or false -- \"full\" repeats every line " \
            "with its text, \"ids\" (the default) lists the line ids in order to zip " \
            "against body, and false omits them. Got #{raw.to_json}.")
        end
      end

      private def write_blocks(json : JSON::Builder, note_id : Int64,
                               projection : BlockProjection,
                               page : Page? = nil) : Nil
        if projection.none?
          # Null rather than absent: a key that comes and goes teaches a
          # reader that its absence means something, and here it would
          # be indistinguishable from a build that has no `blocks` at
          # all.
          json.field "blocks", nil
          return
        end

        json.field "blocks" do
          json.array do
            (page.try(&.lines) || @notes.blocks.of(note_id)).each do |block|
              if projection.ids?
                json.string(block.stable_id)
              else
                json.object do
                  json.field "stable_id", block.stable_id
                  json.field "text", block.text
                end
              end
            end
          end
        end
      end

      # The `merge` object, written by every tool that merges rather than
      # overwrites: `#note_set_body` since #297, and every task-mutating
      # tool since #356. One writer rather than two copies, because the
      # fields are a contract a client branches on and a second copy is
      # how the two surfaces come to disagree about what
      # `awaiting_resolution` means.
      private def write_merge_field(json : JSON::Builder, base : String?,
                                    merge : Blocks::BufferMerge?) : Nil
        unless merge && base
          json.field "merge", nil
          return
        end
        json.field "merge" do
          json.object do
            json.field "base", base
            # The one field a caller has to branch on. True means the
            # note now spells lines this write's body does not — a
            # concurrent line kept, a concurrent edit adopted, or a
            # collision kept as a pair — so the body above is the answer
            # and the caller's own text is not.
            json.field "diverged", merge.diverged
            json.field "conflicts", merge.conflicts
            # #338's answer to "does the writer learn that a human owes a
            # decision?", and it is a separate field from `conflicts`
            # rather than a bigger number because it changes what a
            # well-behaved client does next: not "retry", not "this is
            # fine", but stop and say so.
            #
            # What it means concretely, and the part worth writing into a
            # response rather than only into a schema: this write's
            # version of those lines is **not** in the body. The body
            # holds what the person at the screen has, and this side's
            # text is parked in the file's `write_conflicts` queue with a
            # mark in their editor's gutter until they answer it.
            # Overwriting the note now is how that decision gets taken
            # away from them.
            json.field "awaiting_resolution", merge.conflicts > 0
          end
        end
      end

      private def write_note_fields(json : JSON::Builder, note : Note, body : Bool,
                                    body_text : String? = nil) : Nil
        json.field "id", note.id
        json.field "parent_id", note.parent_id
        # The portable half of the note's identity, beside the local
        # rowid `id` (ADR-0016 part 1). It is carried here for one
        # concrete reason: `burl_note_delete`'s payload is the only undo
        # on this side, and a restore that invented a *new* stable id
        # would hand back a note that every `[[Text::id]]` link and
        # every content hash considered a different note.
        json.field "stable_id", note.stable_id
        json.field "title", note.title
        json.field "format", note.format
        # Emitted for every note, not only a `'code'` one, and emitted
        # even when it is null. A field that vanished when unset would
        # make "this note has no extension" and "this build does not
        # report extensions" the same observation, and `#note_from`
        # below has to read it back off exactly this shape for
        # `burl_note_restore` to be lossless.
        json.field "extension", note.extension
        json.field "sort_key", note.sort_key
        json.field "created_at", note.created_at
        json.field "updated_at", note.updated_at
        if body
          json.field "body", body_text || note.body
          json.field "icon", note.icon
          json.field "rich_spans", note.rich_spans
        end
      end

      # The inverse of `#write_note` with `body: true`, for
      # `burl_note_restore`. Every field `Notes#restore` reads has to
      # survive the round trip — `rich_spans` included, or a richtext note
      # would come back with its text and none of its styling. And
      # `extension`, or a restored `'code'` note would come back still
      # calling itself code and having lost the one thing that says
      # which language it is in.
      private def note_from(row : JSON::Any) : Note
        Note.new(
          id: arg_i64(row, "id"),
          parent_id: arg_i64?(row, "parent_id"),
          # Both fall back rather than raising, because this is an undo
          # and a payload missing a field should still give the text back.
          # The fallbacks are the honest ones available: a fresh key from
          # this device's own generator, and a fresh identity. A note
          # restored with a new `stable_id` has genuinely lost its
          # relationships — which is why `#write_note` emits the real one
          # and this line is a floor, not a design.
          sort_key: arg_s?(row, "sort_key") || @notes.sort_key_between(nil, nil),
          stable_id: arg_s?(row, "stable_id") || Notes.new_stable_id,
          title: arg_s(row, "title"),
          body: arg_s?(row, "body") || "",
          icon: arg_s?(row, "icon"),
          created_at: arg_s?(row, "created_at") || "",
          updated_at: arg_s?(row, "updated_at") || "",
          format: arg_s?(row, "format") || "markdown",
          extension: arg_s?(row, "extension"),
          rich_spans: arg_s?(row, "rich_spans"),
        )
      end

      private def arg_s(args : JSON::Any, key : String) : String
        arg_s?(args, key) || raise ToolFailure.new("Missing required argument: #{key}")
      end

      private def arg_s?(args : JSON::Any, key : String) : String?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        value.as_s? || raise ToolFailure.new("#{key} must be a string")
      end

      private def arg_i64(args : JSON::Any, key : String) : Int64
        arg_i64?(args, key) || raise ToolFailure.new("Missing required argument: #{key}")
      end

      private def arg_i64?(args : JSON::Any, key : String) : Int64?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        value.as_i64? || raise ToolFailure.new("#{key} must be an integer")
      end

      private def arg_i32?(args : JSON::Any, key : String) : Int32?
        arg_i64?(args, key).try(&.to_i32)
      end

      # `false` is a value here, not an absence, and that is the whole
      # reason this is written with an explicit nil check instead of the
      # `|| raise` every reader above uses. `burl_task_list`'s
      # `done: false` means "the open ones"; an `as_bool? || raise` would
      # reject it as a missing argument, and an `as_bool? || default`
      # would silently answer the opposite question.
      private def arg_b?(args : JSON::Any, key : String) : Bool?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        parsed = value.as_bool?
        raise ToolFailure.new("#{key} must be true or false") if parsed.nil?
        parsed
      end

      # `burl_note_set_body`'s `lines` argument (#443): an array of
      # `{stable_id, text}` objects, `stable_id` optional, in the shape
      # `Blocks#reconcile`/`#merge_buffer` take directly --
      # `Array({String?, String})`, one tuple per line. `#note_restore`'s
      # `blocks` array is the precedent for reading an id-carrying array
      # this way rather than inventing a second convention.
      private def arg_lines?(args : JSON::Any, key : String) : Array({String?, String})?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        array = value.as_a? || raise ToolFailure.new("#{key} must be an array")
        array.map do |row|
          object = row.as_h? || raise ToolFailure.new("Each entry in #{key} must be an object")
          entry = JSON::Any.new(object)
          {arg_s?(entry, "stable_id"), arg_s(entry, "text")}
        end
      end

      # An array-of-strings argument, or nil when it is absent (#540).
      #
      # Absent and empty are **not** folded together here, which is the
      # whole reason this returns a nilable array rather than an empty
      # one: `burl_search_query`'s `kind` reads an empty array as a
      # caller asking for no kinds at all and refuses it, while an
      # absent `kind` means the default four. A helper that returned
      # `[] of String` for both would make those two calls
      # indistinguishable at the point that has to tell them apart.
      private def arg_strings?(args : JSON::Any, key : String) : Array(String)?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        array = value.as_a? || raise ToolFailure.new("#{key} must be an array of strings")
        array.map do |entry|
          entry.as_s? || raise ToolFailure.new("Each entry in #{key} must be a string")
        end
      end

      # An array-of-objects argument, as `JSON::Any` so that the `arg_`
      # readers above can be turned on each entry in turn -- which is
      # what keeps one object's bad field reported with that field's
      # own message rather than as "group is malformed".
      private def arg_objects?(args : JSON::Any, key : String) : Array(JSON::Any)?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        array = value.as_a? || raise ToolFailure.new("#{key} must be an array of objects")
        array.map do |entry|
          entry.as_h? || raise ToolFailure.new("Each entry in #{key} must be an object")
          entry
        end
      end

      # A `YYYY-MM-DD` argument as a `Time`. JSON has no date type, and
      # `Todotxt.parse_date` is the codebase's single opinion on whether
      # a date token is a date — including the calendar check that makes
      # `2026-13-45` a well-formed token and not a day. Rejected here
      # rather than passed through as nil, because a filter argument that
      # silently stopped filtering would answer a different question than
      # the one asked.
      private def arg_date?(args : JSON::Any, key : String) : Time?
        value = arg_s?(args, key)
        return nil unless value
        Todotxt.parse_date(value) ||
          raise ToolFailure.new("#{key} must be a YYYY-MM-DD date, got #{value.inspect}")
      end

      private def arg_given?(args : JSON::Any, key : String) : Bool
        hash = args.as_h?
        return false unless hash
        hash.has_key?(key)
      end

      # How many changed notes or blocks one report lists, and how many
      # conflicts one listing carries.
      #
      # A cap rather than the whole array, because the transport is one
      # JSON object per line and a drain of a long-neglected copy is not
      # bounded by anything. The failure that would cause is not a
      # framing bug — the line stays a line — it is a megabyte of block
      # previews arriving in a context window because a model asked what
      # a merge would do.
      #
      # Truncation is never silent: `note_count`/`block_count` (and
      # `count`) are the *full* sizes, and `truncated` says so outright,
      # so a capped listing still answers "how big is this" honestly.
      # That is the property that makes a cap safe here — a model that
      # sees `truncated: true` knows to ask a person rather than to
      # believe it has seen everything.
      #
      # `MAX_CHANGE_LIMIT` is the ceiling for every capped listing in
      # this table, `burl_task_list` included (#298), so that one
      # explicit `limit` means the same thing everywhere and one
      # refusal message covers all of them. The *default* is per-tool,
      # because a default is a guess about a row nobody measured and the
      # rows are not the same size — see `DEFAULT_TASK_LIMIT`.
      DEFAULT_CHANGE_LIMIT =  200
      MAX_CHANGE_LIMIT     = 2000

      # The shared cap. Validated rather than clamped: a caller that
      # asked for 100000 rows has a wrong model of what it is about to
      # receive, and quietly handing back 2000 of them would leave that
      # belief intact.
      #
      # `fallback` is the only thing a caller of this may vary, and it
      # is what `limit` means when the argument is absent. The range and
      # the refusal are deliberately *not* varied: four tools spelling
      # one idea four ways is the drift this file writes comments
      # against, and a caller that has read one `limit` has read them
      # all.
      private def change_limit(args : JSON::Any, fallback : Int32 = DEFAULT_CHANGE_LIMIT) : Int32
        limit = arg_i32?(args, "limit") || fallback
        if limit < 1 || limit > MAX_CHANGE_LIMIT
          raise ToolFailure.new("limit must be between 1 and #{MAX_CHANGE_LIMIT}, got #{limit}")
        end
        limit
      end

      # A `Search::Query` out of tool arguments, in the saved view's
      # own grammar.
      #
      # **Every value here is a clause token**, read by the same
      # `SmartView` functions `.parse` uses on a `format = 'view'`
      # body: `+project`, `@context`, `key:value`, `(A)`, a leading
      # `-` to exclude, and `+<stable_id>` / `-<stable_id>` for a scope
      # entry. One grammar and one parser, so a query a model runs here
      # and a view somebody keeps are the same query -- and a token
      # this stops accepting stops being accepted in a `.burl` at the
      # same moment, rather than drifting into a second dialect.
      #
      # The key says which member a token must be, exactly as it does
      # in a body: `prio:+work` is refused rather than quietly becoming
      # a tag. ADR-0039's "refuse, do not guess", at token level.
      #
      # Nothing is clamped. `Query` clamps `context_lines` because a
      # slider cannot leave its range and a file written by a later
      # build might; an argument out of range is a caller asking for
      # something this cannot do, and the answer to that is a refusal
      # it can read rather than a silently different search.
      # One reader per clause, and the assembly here. Split that way
      # because `checks.burl-shape` asked for it -- and the split it
      # forced is the grammar's own, one method per `SmartView` key, so
      # the thing to check against a clause's rule is a method named
      # after that clause rather than a paragraph of a long one.
      private def build_query(args : JSON::Any) : Search::Query
        Search::Query.new(
          text: arg_s?(args, SmartView::FIND) || "",
          kinds: query_kinds(args),
          match: query_match(args),
          scope: query_scope(args),
          tags: query_terms(args),
          groups: query_groups(args),
          case_sensitive: query_case(args),
          context_lines: query_context_lines(args))
      end

      # "text" is this surface's name for the default because a view
      # body spells it by *absence* -- see `MATCH_ENUM`.
      private def query_match(args : JSON::Any) : Search::Match
        case word = arg_s?(args, SmartView::MATCH)
        when nil, "text"            then Search::Match::Text
        when SmartView::MATCH_REGEX then Search::Match::Regexp
        else
          raise ToolFailure.new(
            %(match must be "text" or "#{SmartView::MATCH_REGEX}", got #{word.inspect}))
        end
      end

      # `nil` rather than a default, deliberately: `Query` welds the
      # default to `match` -- insensitive for text, sensitive for a
      # regex -- and that weld is a constraint from disk rather than a
      # preference, so choosing a value here would quietly break it.
      private def query_case(args : JSON::Any) : Bool?
        case word = arg_s?(args, SmartView::CASE)
        when nil                         then nil
        when SmartView::CASE_SENSITIVE   then true
        when SmartView::CASE_INSENSITIVE then false
        else
          raise ToolFailure.new(
            %(case must be "#{SmartView::CASE_SENSITIVE}" or ) +
            %("#{SmartView::CASE_INSENSITIVE}", got #{word.inspect}))
        end
      end

      private def query_kinds(args : JSON::Any) : Array(Search::Kind)
        words = arg_strings?(args, SmartView::KIND)
        return Search::Query::ALL_KINDS unless words
        # An empty array is refused rather than read as "all four".
        # `Query` takes no kinds to mean no text hits anywhere, which is
        # a state the drawer's toggles can reach and an argument cannot
        # have been meant to ask for.
        raise ToolFailure.new("kind must name at least one kind") if words.empty?
        words.map do |token|
          SmartView.kind_of(token) ||
            raise ToolFailure.new(
              "kind must be one of #{Search::Query::ALL_KINDS.map { |k| SmartView.kind_word(k) }.join(", ")}, " \
              "got #{token.inspect}")
        end
      end

      private def query_scope(args : JSON::Any) : Array(Search::Place)
        (arg_strings?(args, SmartView::IN) || [] of String).map do |token|
          SmartView.place_of(token) ||
            raise ToolFailure.new(
              "in entries are +<stable_id> to search a subtree or -<stable_id> " \
              "to exclude one, got #{token.inspect}")
        end
      end

      # The loose `tag:`, `pair:` and `prio:` clauses. The key says
      # which member the token must be, so `prio:+work` refuses rather
      # than quietly becoming a tag -- `.parse`'s own rule, and the
      # reason this reads all three keys in one place rather than
      # three.
      private def query_terms(args : JSON::Any) : Array(Search::Term)
        terms = [] of Search::Term
        {SmartView::TAG, SmartView::PAIR, SmartView::PRIO}.each do |key|
          next unless tokens = arg_strings?(args, key)
          tokens.each do |token|
            term = SmartView.term_of(token)
            unless term && SmartView.term_key(term) == key
              raise ToolFailure.new("#{key} entries look like #{term_example(key)}, " \
                                    "optionally with a leading - to exclude; got #{token.inspect}")
            end
            terms << term
          end
        end
        terms
      end

      private def query_groups(args : JSON::Any) : Array(Search::Group)
        (arg_objects?(args, SmartView::GROUP) || [] of JSON::Any).map do |entry|
          word = arg_s(entry, "join")
          join = SmartView.join_of(word) ||
                 raise ToolFailure.new(%(group join must be "any" or "all", got #{word.inspect}))
          members = (arg_strings?(entry, "terms") || [] of String).map do |token|
            SmartView.term_of(token) ||
              raise ToolFailure.new("group terms look like +project, @context, key:value or (A), " \
                                    "optionally with a leading - to exclude; got #{token.inspect}")
          end
          Search::Group.new(join: join, terms: members)
        end
      end

      private def query_context_lines(args : JSON::Any) : Int32
        lines = arg_i32?(args, SmartView::LINES) || Search::DEFAULT_CONTEXT_LINES
        unless (Search::MIN_CONTEXT_LINES..Search::MAX_CONTEXT_LINES).includes?(lines)
          raise ToolFailure.new(
            "lines must be between #{Search::MIN_CONTEXT_LINES} and " \
            "#{Search::MAX_CONTEXT_LINES}, got #{lines}")
        end
        lines
      end

      # What a refusal shows the caller a token of this key looks like.
      # One sentence per key rather than one for all three, because the
      # sigil *is* the key here and a message naming all four sigils
      # would not say which one was wrong.
      private def term_example(key : String) : String
        case key
        when SmartView::TAG  then "+project or @context"
        when SmartView::PAIR then "key:value"
        else                      "(A)"
        end
      end

      # How many tasks one listing carries (#298).
      #
      # ## The shape is the reintegration tools'; the number cannot be
      #
      # `limit` here is `burl_merge_report`'s, `burl_conflict_list`'s and
      # `burl_links_graph`'s: same name, same 1-`MAX_CHANGE_LIMIT` range,
      # same refusal rather than a clamp, `count` staying the *full*
      # matched total and `truncated` saying whether the listing was cut.
      # A fourth spelling of one idea would cost a caller a second
      # contract to learn for nothing.
      #
      # Their **default** of 200 is the one part that does not transfer,
      # and copying it would have shipped the parameter without fixing
      # the bug. A `burl_merge_report` row is a stable id, a title and a
      # kind; a task row is `note_id`, `line`, `note_title`, `source`,
      # `raw`, `text`, `pairs` and five fields that are emitted whether
      # or not the line carries them. Measured on the note that produced
      # #298 — note 39 of this repo's own `burl.burl`, 159 tasks — that
      # is **72,018 bytes on one line, mean 452 per row, max 522**, and
      # the client refused it outright rather than putting it in front of
      # a model. 200 of those rows is ~90KB: *larger* than the payload
      # that already failed.
      #
      # 50 was that number, and it was right for the question #298
      # asked: ~23KB at note 39's measured mean, a third of what had been
      # refused, more tasks than a person acts on in one sitting.
      #
      # ## It is 25 since #539, and the evidence #298 could not have had
      #
      # #298 measured a listing. What governs is a **client's** cap on
      # the response, and the tool that made that measurable did not
      # exist yet. Measured on 2026-09-13, driving `Protocol#handle_line`
      # against a copy of this repo's own `burl.burl`, note 61 (*Open*,
      # 349 tasks, 242 open, mean line 433 characters):
      #
      # | call | at 50 | at 25 |
      # |---|---|---|
      # | default | **81,024** | **59,218** |
      # | the same with `include_done` | 139,290 | 96,282 |
      # | second page | 34,738 | 22,142 |
      # | every task, `limit: 2000` | 464,574 | 467,834 |
      #
      # And a refusal, verbatim, from a client reading this server the
      # same day: `burl_note_read` on note 94 came back as *"result
      # (75,214 characters across 1 line) exceeds maximum allowed
      # tokens"*. **75,214 was refused; the default at 50 is 81,024.**
      # So the post-#539 default at 50 is 16% smaller than the payload
      # that prompted the epic and is still over the line on that
      # client. At 25 it is 59,218, which is under it.
      #
      # (The two columns are minutes apart against a *live* file and the
      # open count moved from 242 to 243 between them, which is the
      # concurrency `fingerprint` exists for, arriving in the
      # measurement of it.)
      #
      # ## There are TWO thresholds, and 25 crosses the one that matters
      #
      # Bracketed on **2026-09-13** through a live MCP client, against
      # this same note, at three `limit` values with `done: false`:
      #
      # | limit | reported size | what the caller got | reported by |
      # |---|---|---|---|
      # | 50 | 77,688 characters | **nothing** — "exceeds maximum allowed tokens" | the refusal itself |
      # | 25 | `57.6KB`, i.e. bytes rounded to one decimal | persisted: a preview plus a file path | the persisted-output notice |
      # | 15 | **not measured** | delivered inline, complete | — |
      #
      # ## Read the provenance before the numbers
      #
      # **These were taken against the PRE-#539 tool**, whose answer is a
      # flat `{count, truncated, tasks}` with a tri-state `done` filter —
      # not the two-list envelope this file now returns. An MCP client
      # holds a `burl-mcp` binary at a store path its config named, so
      # merging #539 did not change the server that produced these; the
      # response *shape* was the only tell, and it is how the mixture was
      # caught.
      #
      # Re-measuring on the shipped tool will not reproduce either
      # figure, and the table above says why: the note is **live**, and
      # its open count moved 242 -> 243 between two runs minutes apart.
      # What was got, on 2026-09-13, at 243 open tasks, was **~59K** for
      # the default. That it is larger than the ~57.6K row is
      # **plausible and unverified** -- `open`-only rows plus the new
      # envelope would account for it, and the two figures are in
      # different units from different reporters, so nothing here can
      # carry that explanation to within ±100. It is offered so the next
      # reader does not read the difference as a regression, not as an
      # account of it.
      #
      # **The column is not one instrument.** Row 1 is a character count
      # the refusal reported. Row 2 is a *byte* figure from a different
      # reporter, rounded to one decimal and converted to characters by
      # hand. Row 3 has no number at all — it was never captured, and it
      # is left blank rather than estimated. Presenting those three as
      # one column is the normalising-filter trap this file argues
      # against elsewhere: every convenience applied on the way to a
      # measurement is a transformation of it, and the ones that feel
      # like formatting are the ones nobody subtracts back out.
      #
      # **The conclusion survives all of that, and here is exactly why.**
      # The two thresholds are properties of the *client*, not of this
      # tool, and what the table establishes is an **ordering**: at 50 the
      # answer was destroyed, at 25 it arrived degraded, at 15 it arrived
      # whole. Nothing in the argument below depends on the middle number
      # being precise, or on the three being in the same unit — only on
      # 50 being above a line that 25 is below. Do not compute anything
      # from these figures.
      #
      # Above the upper threshold the response is destroyed. Between the
      # two it is *degraded but delivered*. Below, it arrives inline.
      #
      # **25 is chosen to cross the refusal, not to reach inline
      # delivery**, and those are different claims: at 50 the answer does
      # not exist for the caller, at 25 it does. 15 would buy inline
      # delivery for one pathological note — 61's entries are enormous
      # and are not what a task list usually looks like — and charge
      # every ordinary caller a second round trip for it.
      #
      # **This is margin, not a fit.** The refusal is expressed in
      # *tokens* and reported in characters, so every figure here is in
      # the wrong unit — a dense row of 32-hex ids tokenises far worse
      # than prose. Do not compute a limit from these numbers; they
      # bracket a boundary at one shape and say nothing sharper. And a
      # row count is the wrong instrument for a byte cap at all: note
      # 61's *first* page is its fattest, because its newest entries are
      # its longest, which is the worst direction for the error since the
      # first page is the one every caller gets.
      #
      # (The 59,218 in the table above was once a coordinator's
      # arithmetic — "roughly 40K" — transcribed into this comment as
      # though it had been measured. Re-running it, rather than
      # re-reading it, is what separated the two.)
      #
      # **A default is the mitigation and `offset` is the fix.** The
      # server cannot see the cap at all — that is #539's own framing:
      # the refusal happens in the client, after this process has
      # answered, so nothing here records that the answer never arrived.
      # A smaller default makes the first call likelier to land; paging
      # is what makes a 464,574-character note reachable.
      #
      # Withholding the rest is not silent — that is the whole point of
      # keeping each list's `count` beside its `truncated`. A caller that
      # wants more says so with `limit`, walks with `offset`, or narrows
      # with `project` and `context`.
      DEFAULT_TASK_LIMIT = 25

      # Where a page starts (#539).
      #
      # `limit` on its own can only ever answer "the first N", which
      # leaves everything past the first page of a long list reachable
      # only by asking for a listing no client will accept. Measured on
      # this repo's own `burl.burl` on 2026-09-13: note 61, *Open*, 334
      # tasks of mean 433 characters, of which the default listing could
      # reach the first fifty and nothing else. `offset` is the other
      # half of that pair.
      #
      # It indexes the **matched tasks of one list**, not the lines of
      # the note and not the two lists together: `open` and `done`
      # paginate independently of one another and identically to one
      # another, so `offset: 50` is the second page of each. An index
      # into the note would be a second meaning for a number this tool
      # already publishes as `line`, and `line` is an address that has
      # to keep meaning exactly one thing — the header above is mostly
      # about why.
      #
      # Refused below zero rather than clamped, on `#change_limit`'s
      # argument: a caller that asked for -5 has a wrong model of what
      # it is about to receive, and quietly handing it page one would
      # leave that belief intact. There is deliberately **no upper
      # bound** — an offset past the end is a caller that has finished
      # paging, and it is answered with an empty page beside an honest
      # `count` rather than with a failure.
      private def task_offset(args : JSON::Any) : Int32
        offset = arg_i32?(args, "offset") || 0
        raise ToolFailure.new("offset must be 0 or greater, got #{offset}") if offset < 0
        offset
      end

      # The argument #539 replaced, refused by name.
      #
      # Dropping it from the schema is not enough: an argument no tool
      # reads is an argument silently ignored, so `done: true` would
      # come back as the *open* list with nothing anywhere saying the
      # question had changed under it. The whole of #539 is a caller
      # being able to tell what it did not get, and a filter that stops
      # filtering fails that on the first call.
      private def refuse_done_filter(args : JSON::Any) : Nil
        return unless args.as_h?.try(&.has_key?("done"))
        raise ToolFailure.new(
          "done is no longer a filter. This tool always answers with two lists, " \
          "open and done, each carrying its own count: read done.count for how many " \
          "completed tasks matched, and pass include_done true to have that list " \
          "carry rows as well as a count.")
      end

      # The two lists, paged (#539).
      #
      # Kept as a method rather than inlined because it is a **contract**
      # and not merely a shape: #540's ad hoc query answers in this same
      # envelope, and two places building it by hand is how one contract
      # becomes two for a caller to learn.
      #
      # The split is done here, over tasks `Tasks` was asked for with no
      # `done` filter at all, rather than by making two filtered calls:
      # one parse of the body, and `open.count + done.count` is then an
      # arithmetic identity over that parse rather than two numbers that
      # could disagree.
      private def write_task_lists(json : JSON::Builder, tasks : Array(Tasks::Task),
                                   offset : Int32, limit : Int32, include_done : Bool) : Nil
        open_tasks, done_tasks = tasks.partition { |task| !task.done }
        json.field "open" { write_task_page(json, open_tasks, offset, limit) }
        json.field "done" do
          write_task_page(json, done_tasks, offset, limit, requested: include_done)
        end
      end

      # One list's page, and the three numbers that make it readable.
      #
      # ## `truncated` is mechanical, including about the withheld list
      #
      # `offset + tasks.size < count`, and nothing else. At `offset: 0`
      # that is exactly what the word meant before #539, which is what
      # keeps it honest for a caller that never pages. On the `done`
      # list of a default call it is therefore **true** — completed
      # tasks matched and none were sent — and `requested` beside it is
      # what says *why*: not asked for, rather than cut by `limit`.
      # Special-casing it to `false` there would make one field mean two
      # different things depending on another field, which is worse than
      # a word that reads a little oddly in one case.
      #
      # `requested` is emitted on `done` alone. `open` is served on
      # every call, so the same field there would be a constant, and a
      # constant in a payload is one more thing a reader has to keep
      # checking is still constant.
      private def write_task_page(json : JSON::Builder, tasks : Array(Tasks::Task),
                                  offset : Int32, limit : Int32,
                                  requested : Bool? = nil) : Nil
        page =
          if requested == false
            [] of Tasks::Task
          else
            tasks[offset, limit]? || [] of Tasks::Task
          end

        json.object do
          # The full matched total, above a page that may be shorter
          # than it — the pair the other capped tools report, and the
          # only thing that makes the cut honest.
          json.field "count", tasks.size
          json.field "offset", offset
          json.field "truncated", offset + page.size < tasks.size
          json.field "requested", requested unless requested.nil?
          json.field "tasks" do
            json.array { page.each { |task| write_task(json, task) } }
          end
        end
      end

      # What makes `offset` paging honest rather than merely convenient
      # (#539).
      #
      # ## The defect offset has, stated rather than left unmeasured
      #
      # `offset` counts *positions*, so it is a partition of the matched
      # tasks only while those tasks hold still. A second writer that
      # inserts a line above the cursor between two pages pushes every
      # later task down one position, and the next page silently repeats
      # one; a deletion silently skips one. Neither shows up anywhere in
      # the answer, and both are the realistic case rather than a
      # contrived one — burl is explicitly meant to be open on this file
      # while an assistant reads it, and the note this epic was filed
      # about is edited by the person doing the reading.
      #
      # A cursor by block `stable_id` would not have that failure, and
      # it is **not available at this layer**: `Tasks::Task` carries no
      # stable id, and the single-note path — the path paging is for —
      # is `Tasks.of_body`, a pure function over a body string with no
      # database handle. Reaching the `blocks` table from there is a
      # change to `Tasks`, not to this surface. It also trades the
      # failure rather than removing it: a stable id is identity and not
      # order, so a cursor whose line was deleted between pages cannot
      # resolve at all.
      #
      # ## So the failure is made *detectable* instead
      #
      # `fingerprint` is a digest of **the population this call
      # paginated** — every matched task's note, line and raw text, in
      # the order they were listed, hashed out of the same read the page
      # came from. Unchanged across two pages, the pages partition.
      # Changed, the population moved underneath the paging and the
      # caller restarts.
      #
      # ## It is deliberately not the note's stored hash
      #
      # The obvious cheaper answer is `Merkle#hash_of` — the string
      # `burl_note_read` already publishes as `hash` and
      # `burl_note_set_body` takes as `base` — and it was written that
      # way first, on the reasoning that a caller should not have to
      # learn a fifth identifier.
      #
      # **The two answer different questions**, and the difference is
      # not academic in either direction:
      #
      # - A note hash moves when the *note* changes. `Notes#rename`,
      #   `#set_format`, `#set_icon` and `#set_rich_spans` all move it
      #   and move no task, because `Merkle.serialize_note` carries the
      #   title, the format and the icon. A caller paging *Open* would
      #   be sent back to page one because somebody renamed the note.
      # - Under a filter it is noisier still: a listing narrowed by
      #   `project` or `due_before` would restart on a change to a line
      #   the filter excluded and the caller never saw.
      # - And it is silent exactly where a guard matters most. A listing
      #   over **every** note has no one note to hash, so the field
      #   would be `null` there — and `null == null` reads as
      #   *unchanged* to a caller doing exactly the comparison this
      #   field asks for. Vacuous on the largest listing there is.
      #
      # A digest of the population is none of those things, because it
      # is taken over what was actually paged.
      #
      # **It guards the PARTITION, not the CONTENT of rows already
      # fetched.** `note_title` rides on every row (`Tasks::Task`), so a
      # rename changes what a later page says while this value correctly
      # reports that the pages still line up. That is the field doing
      # its job and it is worth stating, because it reads like a bug to
      # somebody who finds it rather than reads it. The population's
      # *order* cannot drift under a rename either: `Tasks#all` is
      # `ORDER BY id` (tasks.cr), and an id is immutable.
      private def task_fingerprint(tasks : Array(Tasks::Task)) : String
        Merkle.digest(String.build do |io|
          tasks.each do |task|
            # `\0` rather than a space: a separator a todo.txt line
            # cannot contain, so no two populations can collide by one
            # task's text ending where the next one's note id begins.
            io << task.note_id << '\0' << task.line << '\0' << task.raw << '\0'
          end
        end)
      end

      # The table itself. A constant rather than a method because it is
      # fixed at compile time — which is also why `initialize`'s declared
      # capabilities omit `listChanged` (see `Protocol`).
      DEFINITIONS = [
        Definition.new(
          name: "burl_search",
          title: "Search notes",
          description: "Search the note database. mode \"text\" (default) is a " \
                       "full-text search over titles and bodies; \"regexp\" matches a " \
                       "regular expression against title and body; \"titles\" is a " \
                       "substring match on titles only. Returns ids and titles — read a " \
                       "note with burl_note_read.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "query":{"type":"string","description":"Search terms, or a regular expression when mode is regexp"},
               "mode":{"type":"string","enum":["text","regexp","titles"],"description":"Search strategy; defaults to text"},
               "limit":{"type":"integer","description":"Maximum results, default 20"}},
             "required":["query"]}
            JSON
        ),
        Definition.new(
          name: "burl_search_vocabulary",
          title: "List the filter vocabulary",
          description: "List the words burl_search_query's filters can be made of, each " \
                       "with how many tasks carry it -- the projects, contexts, key: pair " \
                       "keys and priorities THIS file already uses, not a dictionary. It " \
                       "is the same list burl offers a person completing a filter, so " \
                       "asking this first is how a query is built out of words that exist " \
                       "rather than guessed. The count is the useful half: two tags that " \
                       "differ by a letter look identical in a list, and the one on forty " \
                       "tasks and the one on two do not. " \
                       "READ filter, NOT label: filter is the exact token to pass to " \
                       "burl_search_query (in its tag, pair or prio array), and it is null " \
                       "for a pair_key -- a key on its own is half a filter, because a " \
                       "pair is a key AND a value and this does not yet enumerate values " \
                       "(ticket #519). label is how the word is written for a person: " \
                       "+project, @context, due: for a pair key, (A) for a priority. name " \
                       "is the bare word without any of that. " \
                       "The population is every task in the file, done or not, in both " \
                       "task grammars -- a tag that only appears on finished work is still " \
                       "a word this file uses. Narrowing the tasks is the query's job, " \
                       "after a term is chosen. Most-used first; count is the full number " \
                       "of words matched and truncated says whether the listing was cut.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "family":{"type":"string","enum":#{FAMILY_ENUM},"description":"List only this family of word; omit for all four"},
               "limit":{"type":"integer","description":"Maximum words to list, 1-#{MAX_CHANGE_LIMIT}, default #{DEFAULT_VOCABULARY_LIMIT}. count is always the full total and truncated says whether the listing was cut"}},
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
                       "TWO ANSWERS, because a query asks two questions. notes is every " \
                       "note that matched, as {id, title}. tasks is every TASK LINE that " \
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
                       "must be: prio:+work is refused rather than quietly read as a tag. " \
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
                       "Tag, pair and priority filters always restrict to task lines " \
                       "whatever kind says, because they are task vocabulary. " \
                       "A query needs something to look for -- find, or at least one tag, " \
                       "pair, prio or group term. kind, in, match, case and lines narrow a " \
                       "search and are not one, so a call carrying only those is refused " \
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
               "kind":{"type":"array","items":{"type":"string","enum":#{KIND_ENUM}},"description":"Which kinds of line find is compared against; omit for all four. An empty array is refused"},
               "in":{"type":"array","items":{"type":"string"},"description":"Scope entries: +<stable_id> searches that note and its subtree, -<stable_id> excludes one. Omit to search the whole file"},
               "tag":{"type":"array","items":{"type":"string"},"description":"+project or @context tokens, a leading - to exclude. Same-kind tokens are OR'd"},
               "pair":{"type":"array","items":{"type":"string"},"description":"key:value tokens, e.g. due:2026-09-13, a leading - to exclude"},
               "prio":{"type":"array","items":{"type":"string"},"description":"Priority tokens written (A), a leading - to exclude"},
               "group":{"type":"array","description":"Explicit grouping: each group joins its own terms with any or all, and the groups are AND'd. One level, no nesting","items":{"type":"object","properties":{"join":{"type":"string","enum":#{JOIN_ENUM},"description":"any OR's this group's terms, all AND's them"},"terms":{"type":"array","items":{"type":"string"},"description":"Tokens in the same spelling as tag, pair and prio"}},"required":["join"]}},
               "lines":{"type":"integer","description":"Context lines reported around a hit, #{Search::MIN_CONTEXT_LINES}-#{Search::MAX_CONTEXT_LINES}, default #{Search::DEFAULT_CONTEXT_LINES}"},
               "include_done":{"type":"boolean","description":"true makes the done list carry rows as well as its count; default false, which still reports done.count. Same rule as burl_task_list"},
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
               "id":{"type":"integer","description":"The saved view's note id; a note of any other format is refused"},
               "include_done":{"type":"boolean","description":"true makes the done list carry rows as well as its count; default false, which still reports done.count. Same rule as burl_task_list"},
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
                       "A query that asks nothing is refused, because a stored view " \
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
               "pair":{"type":"array","items":{"type":"string"},"description":"key:value tokens, e.g. due:2026-09-13, a leading - to exclude"},
               "prio":{"type":"array","items":{"type":"string"},"description":"Priority tokens written (A), a leading - to exclude"},
               "group":{"type":"array","description":"Explicit grouping: each group joins its own terms with any or all, and the groups are AND'd. One level, no nesting","items":{"type":"object","properties":{"join":{"type":"string","enum":#{JOIN_ENUM},"description":"any OR's this group's terms, all AND's them"},"terms":{"type":"array","items":{"type":"string"},"description":"Tokens in the same spelling as tag, pair and prio"}},"required":["join"]}},
               "lines":{"type":"integer","description":"Context lines the view reports around a hit, #{Search::MIN_CONTEXT_LINES}-#{Search::MAX_CONTEXT_LINES}, default #{Search::DEFAULT_CONTEXT_LINES}"}},
             "required":[]}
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
                       "a result your client refuses for being too big. " \
                       "write_conflicts counts the lines of this note already waiting " \
                       "on the owner's decision; a non-zero count means somebody is " \
                       "owed an answer about text in it, so say so rather than writing " \
                       "the note again. " \
                       "A BIG NOTE COMES BACK ONE PAGE AT A TIME AND YOU MUST CHECK next. " \
                       "body is this page's text, blocks is this page's ids, from is the " \
                       "0-based line the page starts at, and line_count is how many lines " \
                       "the whole note has. next is ALWAYS PRESENT: null means you have " \
                       "the whole note, and any other value is a line id to pass back as " \
                       "after for the following page. A note that fits comes back whole " \
                       "with next null, so a small note behaves exactly as it always " \
                       "did. Reading body and ignoring next on a large note gives you a " \
                       "PREFIX that looks like a whole note. hash is the whole note's " \
                       "version either way, so it is still what burl_note_set_body takes " \
                       "as base.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "blocks":{"type":["string","boolean"],"enum":["full","ids",false],"description":"How much of blocks to return: \\"ids\\" (the default) is the line ids in order, \\"full\\" repeats each line's text beside its id, false omits the field. Ids alone are enough to address a line for writing"},
               "after":{"type":"string","description":"Resume after this line id, which is what next gave you. Omit for the first page. A line id rather than a position, so a line inserted above it does not move the page -- and if that line has been deleted this refuses rather than returning a plausible wrong one"},
               "limit":{"type":"integer","description":"At most this many lines in the page, 1-#{MAX_CHANGE_LIMIT}. Fewer come back when the page would otherwise be too large to send, which is the usual case on a big note: the byte budget is what bounds a page and this is only a cap"}},
             "required":["id"]}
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
                       "it does not carry the note's new text. force: true skips all of " \
                       "that and overwrites unconditionally — whatever the owner or " \
                       "another assistant wrote since you read the note is silently gone, " \
                       "including text a person is typing into burl right now, and nothing " \
                       "in the result says anything was discarded: no conflict is queued " \
                       "and awaiting_resolution stays false. Use it only when you mean " \
                       "exactly that; base is what you want almost always. A base the " \
                       "database has since compacted away is refused rather than " \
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
                       "is refused rather than guessed at.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "body":{"type":"string","description":"The new body as one string, replacing the old one entirely. Exactly one of body or lines is required."},
               "lines":{"type":"array","description":"The new body as one entry per line: {stable_id, text}. stable_id from burl_note_read's blocks field names an existing line to keep; omitted, the line is new. Exactly one of body or lines is required.","items":{"type":"object","properties":{"stable_id":{"type":"string","description":"An id from burl_note_read's blocks field; omit to make this a new line"},"text":{"type":"string","description":"This line's text"}},"required":["text"]}},
               "base":{"type":"string","description":"The hash burl_note_read returned for the version this write was edited from — the write is merged with concurrent writes. Exactly one of base or force is required."},
               "force":{"type":"boolean","description":"true overwrites unconditionally, discarding concurrent writes. Exactly one of base or force is required."}},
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
                       "between. force: true skips the merge and overwrites " \
                       "unconditionally — a write that succeeds may silently discard text " \
                       "somebody typed between your read and your write, with nothing in " \
                       "the result to say so. Use base unless you specifically mean to " \
                       "throw away concurrent edits.\n\n" \
                       "merge.diverged true means the note now spells lines your edit did " \
                       "not, so read the note again before writing to it a second time; " \
                       "the result does not carry the note's text. " \
                       "merge.awaiting_resolution true means a collision was queued for a " \
                       "person and your version of that line is not in the note — stop " \
                       "and tell them rather than writing again.\n\n" \
                       "stable_id must name a line of the version you are editing. Ids " \
                       "are unique across the whole database, so one copied from another " \
                       "note's read is refused rather than guessed at. text is one line: " \
                       "to change how many lines the note has, use burl_note_set_body " \
                       "with lines.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "stable_id":{"type":"string","description":"The id of the line to replace, from burl_note_read's blocks field for this note"},
               "text":{"type":"string","description":"This line's new text. One line — no newlines."},
               "base":{"type":"string","description":"The hash burl_note_read returned for the version this edit was made against — the write is merged with concurrent writes. Exactly one of base or force is required."},
               "force":{"type":"boolean","description":"true overwrites unconditionally, discarding concurrent writes. Exactly one of base or force is required."}},
             "required":["id","stable_id","text"]}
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
          name: "burl_note_rename",
          title: "Rename a note",
          description: "Change a note's title. [[Wiki links]] elsewhere are re-resolved " \
                       "in both directions, but no other note's text is rewritten.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "title":{"type":"string","description":"The new title"}},
             "required":["id","title"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_move",
          title: "Move a note",
          description: "Reparent a note, with its whole subtree. Omit parent_id to make " \
                       "it a root note. Without after_id it becomes the last child; with " \
                       "after_id it is placed directly after that sibling. Moving a note " \
                       "under its own descendant is refused.",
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
                       "exactly as it came, both arrays, in the same order.",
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
                       "whole #{Tasks::FORMAT} line behind its \"- [ ] \", creation date first, " \
                       "and adopted true says so. An item burl has never written is prose with " \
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
                       "unfinished subtasks visible: burl reports that and never refuses to " \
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
                       "longer a filter and is refused if sent. Page with offset and limit: " \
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
                       "adopted in burl_task_list) gets both: the \"x \" and the completion " \
                       "date go into the todo.txt line behind its \"- [ ] \", and the cell " \
                       "is set to match, because on such a line the text is the task and the " \
                       "box only shows what it says. This is the same edit as ticking the " \
                       "task in " \
                       "burl, so the result is indistinguishable from one. Address the task " \
                       "with the note_id and line burl_task_list reports; line is an index " \
                       "into the note's own lines, counting blank ones, not a position in " \
                       "that list. Pass done false to reopen a completed task: todotxt " \
                       "clears the completion date with the marker, markdown writes [ ] " \
                       "back. On a #{Tasks::FORMAT} task, pass kv to append key:value pairs " \
                       "(e.g. \"estimate:3h\") to the line as part of the same edit -- " \
                       "appended, never replaced: a pair whose key the line already carries " \
                       "is refused, and burl_task_edit is the tool that sets one. A " \
                       "#{Tasks::MARKDOWN_FORMAT} task refuses kv, having no key:value " \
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
               "done":{"type":"boolean","description":"true, the default, completes the task; false reopens it and clears its completion date"},
               "kv":{"type":"string","description":"Whitespace-delimited key:value pairs appended to the line, e.g. estimate:3h; #{Tasks::FORMAT} tasks only, and a key the line already carries is refused rather than replaced"}},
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
                       "refused: under and in front of are two answers to one question. " \
                       "Indentation is how burl records nesting -- see depth in " \
                       "burl_task_list -- and it is preserved byte for byte, spaces or tabs. " \
                       "So text must NOT begin with whitespace when either is given " \
                       "(the indent and the placement would be two spellings of one fact, and " \
                       "the call is refused); with neither, leading whitespace in text " \
                       "is written verbatim and makes the new last line a child of whatever " \
                       "task precedes it. WITH EITHER, LINE NUMBERS SHIFT: every line " \
                       "below the insert moves down by one, so any index held from an earlier " \
                       "burl_task_list is stale and usually still names a task, just the " \
                       "wrong one -- list again before addressing a line. " \
                       "A NEW TASK WILL NOT BE WRITTEN OUT OF A PRIORITY ORDER THAT IS " \
                       "ALREADY THERE: if the level the line would land in already holds " \
                       "two or more lettered tasks in order, and the new one's priority " \
                       "would break that order where it lands, the call is refused and the " \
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
                       "them. A pair found inside text is refused, and so is an ordinary " \
                       "word with a colon in it (a bare \"12:30\" is a pair by the format's " \
                       "own rule) -- spell that another way. Today's " \
                       "date is stamped as the task's creation date unless text already " \
                       "carries one -- burl keeps a creation date on every task it writes, " \
                       "since nothing can recover it afterwards. " \
                       "#{Tasks::MARKDOWN_FORMAT} and other non-#{Tasks::FORMAT} " \
                       "notes are refused -- a checkbox item has no slot for these fields, and " \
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
               "before_line":{"type":"integer","description":"Insert the new task immediately in front of the task on this line of the same note, at that task's own indent and depth, as burl_task_list reports it. Omit to append at the end; refused together with parent_line. Line numbers at and below the insert shift by one"},
               "kv":{"type":"string","description":"Whitespace-delimited key:value pairs appended to the new line, e.g. estimate:3h; no key may repeat, and text may carry none"}},
             "required":["note_id","text"]}
            JSON
        ),
        Definition.new(
          name: "burl_task_edit",
          title: "Edit a task",
          description: "Change parts of one todo.txt task in place, addressed by the note_id and " \
                       "line burl_task_list reports; #{Tasks::FORMAT} notes only. Every field " \
                       "is optional and absent means untouched: text replaces the task's whole " \
                       "sentence (todo.txt keeps +tags and key:value tokens inside it, so " \
                       "restate the ones you want to keep, or pass due/kv in the same call -- " \
                       "they land after the text swap). The line's leading whitespace is NOT " \
                       "part of text: burl reads it as nesting (see depth in burl_task_list) " \
                       "and keeps it across the edit, so text beginning with whitespace is " \
                       "refused and nothing here re-indents or repositions a task -- " \
                       "burl_task_move does that. text may NOT carry a key:value pair " \
                       "either: pass pairs in kv (or a due date in due), which put them at " \
                       "the end of the line where readers look for them. An ordinary word " \
                       "with a colon in it, a bare \"12:30\", is a pair by the format's own " \
                       "rule and is refused with them -- spell it another way. " \
                       "priority is a single " \
                       "letter A-Z, or " \
                       "null to clear it; due replaces the line's due: token in place " \
                       "(appending one if there is none) and null removes it; kv sets each " \
                       "named key:value pair -- rewritten in place where the line already " \
                       "carries the key, appended where it does not, and pairs the call does " \
                       "not name are untouched; the due argument refuses a kv pair that also " \
                       "names due. done true completes the task exactly as burl_task_complete " \
                       "does, stamping today's date; reopen true clears the completion marker " \
                       "and date. done and reopen are affirmative-only and refused together. " \
                       "changed false means the line came back byte-identical and nothing was " \
                       "written. " \
                       "A priority change that would break an order the note already has is " \
                       "REFUSED: where two or more tasks at this line's level carry " \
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
               "text":{"type":"string","description":"Replacement sentence -- the whole todo.txt line body, +project/@context tokens included, key:value pairs NOT (pass those in kv or due). No leading whitespace: the line keeps the indent it has, and that indent is its nesting"},
               "priority":{"type":"string","description":"A single letter A-Z to set the priority, or null to clear it. Refused where this level's tasks are in priority order and the new letter would break it -- move the line with burl_task_move first"},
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
                       "are refused: a checkbox item can wrap over several lines and carry " \
                       "nested items, burl_task_list addresses only its checkbox line, and " \
                       "deleting that line alone would leave the rest of the item behind.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Note holding the task, as burl_task_list reports it"},
               "line":{"type":"integer","description":"Zero-based index of the task's line within that note's body, as burl_task_list reports it; every index below this one changes once the line is gone"}},
             "required":["note_id","line"]}
            JSON
        ),
        Definition.new(
          name: "burl_task_move",
          title: "Move a task",
          description: "Move one todo.txt task so that it sits immediately IN FRONT OF " \
                       "another, without changing a word of either; #{Tasks::FORMAT} notes " \
                       "only, both lines addressed by the note_id and line burl_task_list " \
                       "reports. This is the tool for a note whose ORDER carries meaning -- " \
                       "a priority-sorted backlog, a ranked list -- where the alternative is " \
                       "rewriting the whole body with burl_note_set_body, which knows nothing " \
                       "about the format and overwrites whatever landed since your read. " \
                       "THE TASK'S SUBTASKS TRAVEL WITH IT: every line indented under it " \
                       "moves too, keeping its own indentation, so the subtree arrives intact " \
                       "-- moved_lines says how many lines moved in total. " \
                       "IT REORDERS WITHIN ONE LEVEL AND NEVER RE-PARENTS: before_line must " \
                       "name a task at the SAME depth (see depth in burl_task_list), and a " \
                       "destination at another depth is refused, because the indent a " \
                       "re-parented subtree should take is not something burl can derive " \
                       "without restructuring your list. Nothing here re-parents a task; " \
                       "burl_note_set_body is where a caller who means it can see what it is " \
                       "changing. before_line inside the moved task's own span is refused " \
                       "too -- a task cannot go in front of itself or of its own subtasks. " \
                       "LINE NUMBERS SHIFT for every line between the old position and the " \
                       "new one, so any index held from an earlier burl_task_list is stale: " \
                       "from is where the task was, task.line is where it landed, and " \
                       "everything else wants a fresh burl_task_list. changed false means the " \
                       "task was already there and nothing was written. Priorities and text " \
                       "are untouched -- promote a task with burl_task_edit, which refuses a " \
                       "priority that would break a sorted level and points back here. " \
                       "The move is merged against the version this call read, so a line " \
                       "written to the note in between survives: merge.diverged says the note " \
                       "now spells lines this call did not, and merge.awaiting_resolution " \
                       "says a line collided and the owner owes a decision -- stop and tell " \
                       "them rather than writing the note again. " \
                       "#{Tasks::MARKDOWN_FORMAT} notes are refused: a checkbox item can " \
                       "wrap over several lines and carry nested items, burl_task_list " \
                       "addresses only its checkbox line, and moving that line alone would " \
                       "tear the item in half.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Note holding both tasks, as burl_task_list reports it"},
               "line":{"type":"integer","description":"Zero-based index of the line of the task to move, as burl_task_list reports it; the tasks indented under it move with it"},
               "before_line":{"type":"integer","description":"Zero-based index of the line this task should end up in front of, as burl_task_list reports it. Must be a task at the same depth, and outside the moved task's own subtree"}},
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
                       "from another database is refused, and so is one that shares no named " \
                       "tree, because without a state both sides held there is no honest common " \
                       "ancestor to merge from. Reports changed notes (kind: created, deleted, moved, renamed, " \
                       "retitled) and changed blocks (kind: added, removed, merged, conflict), " \
                       "plus clean — true when nothing would conflict — and empty, true when " \
                       "nothing would change at all. A copy that has not moved since it was last " \
                       "drained comes back with nothing_to_do true and detail naming the import " \
                       "that consumed it.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "path":{"type":"string","description":"Absolute path to the published copy, on the machine holding this server. ~ is not expanded and relative paths are refused, because the client cannot see this process's working directory"},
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
                       "block_stable_id holds the note's stable id.",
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
               "path":{"type":"string","description":"Absolute path for the new file, on the machine holding this server. Conventionally ends in .burl. ~ is not expanded and relative paths are refused, because the client cannot see this process's working directory"}},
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
                       "how many notes are currently wearing it.",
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
                       "same name restores the shader and every one of those icons with " \
                       "it. That payload is the only undo on this side.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"name":{"type":"string","description":"Shader to remove"}},
             "required":["name"]}
            JSON
        ),
      ]
    end
  end
end

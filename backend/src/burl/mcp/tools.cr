require "json"
require "../notes"
require "../shaders"
require "../attachments"
require "../tasks"
require "../blocks"
require "../database"
require "../import"
require "../conflicts"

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
        "burl_note_create", "burl_note_set_body", "burl_note_append",
        "burl_note_rename", "burl_note_move", "burl_note_set_format",
        "burl_note_delete", "burl_note_restore",
        "burl_attachment_add", "burl_attachment_delete",
        # Completing a task is a body write and nothing else — it goes
        # through `Notes#set_body`, the same call `burl_note_set_body`
        # makes — so it owes the file the same save every other body
        # write does.
        "burl_task_complete",
        "burl_shader_set", "burl_shader_delete",
      }

      def call(name : String, arguments : JSON::Any) : String
        raise UnknownTool.new("Unknown tool: #{name}") unless DEFINITIONS.any? { |d| d.name == name }

        text =
          case name
          when "burl_search"            then search(arguments)
          when "burl_note_read"         then note_read(arguments)
          when "burl_tree"              then tree(arguments)
          when "burl_backlinks"         then backlinks(arguments)
          when "burl_links_out"         then links_out(arguments)
          when "burl_ancestors"         then ancestors(arguments)
          when "burl_note_create"       then note_create(arguments)
          when "burl_note_set_body"     then note_set_body(arguments)
          when "burl_note_append"       then note_append(arguments)
          when "burl_note_rename"       then note_rename(arguments)
          when "burl_note_move"         then note_move(arguments)
          when "burl_note_set_format"   then note_set_format(arguments)
          when "burl_note_delete"       then note_delete(arguments)
          when "burl_note_restore"      then note_restore(arguments)
          when "burl_attachment_list"   then attachment_list(arguments)
          when "burl_attachment_add"    then attachment_add(arguments)
          when "burl_attachment_delete" then attachment_delete(arguments)
          when "burl_task_list"         then task_list(arguments)
          when "burl_task_complete"     then task_complete(arguments)
          when "burl_merge_report"      then merge_report(arguments)
          when "burl_conflict_list"     then conflict_list(arguments)
          when "burl_database_create"   then database_create(arguments)
          when "burl_shader_list"       then shader_list(arguments)
          when "burl_shader_set"        then shader_set(arguments)
          when "burl_shader_delete"     then shader_delete(arguments)
          else                               raise UnknownTool.new("Unknown tool: #{name}")
          end

        @db.save if MUTATING.includes?(name)
        text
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

      private def note_read(args : JSON::Any) : String
        note = fetch(arg_i64(args, "id"))
        JSON.build { |json| write_note(json, note, body: true) }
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

      # --- writes ---

      private def note_create(args : JSON::Any) : String
        parent_id = arg_i64?(args, "parent_id")
        fetch(parent_id) if parent_id
        format = arg_s?(args, "format") || "markdown"
        check_format(format)

        note = @notes.create(parent_id, arg_s(args, "title"),
          body: arg_s?(args, "body") || "", format: format,
          extension: arg_s?(args, "extension"))
        JSON.build { |json| write_note(json, note, body: true) }
      end

      private def note_set_body(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        @notes.set_body(id, arg_s(args, "body"))
        JSON.build { |json| write_note(json, fetch(id), body: true) }
      end

      private def note_append(args : JSON::Any) : String
        id = arg_i64(args, "id")
        note = fetch(id)
        text = arg_s(args, "text")

        # One blank line between what was there and what is being added,
        # and never a leading one on an empty note. Markdown treats a
        # single newline as a soft break inside the same paragraph, so
        # appending a new paragraph with one `\n` would silently glue it
        # onto the last sentence of the previous one. Trailing newlines on
        # the existing body are absorbed rather than added to, so
        # appending twice cannot drift the gap wider each time.
        body = note.body.empty? ? text : "#{note.body.rstrip('\n')}\n\n#{text}"
        @notes.set_body(id, body)
        JSON.build { |json| write_note(json, fetch(id), body: true) }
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

      # Was `extension` written in the arguments at all, whatever its
      # value? See `#note_set_format` for why that is a different
      # question from the one `#arg_s?` answers.
      private def extension_given?(args : JSON::Any) : Bool
        hash = args.as_h?
        return false unless hash
        hash.has_key?("extension")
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
      # Two tools over one idea (ticket #181): an assistant holding this
      # database can be *asked* what it is meant to be doing, instead of
      # fetching todotxt notes and parsing them itself, badly, every
      # time. `Burl::Tasks` (#179) is the reader and `Todotxt` (#175) is
      # the writer; neither is reimplemented here, and the whole of this
      # section is argument shapes and JSON around them.
      #
      # ## A task is `{note_id, line}`, and `line` is a line of the body
      #
      # Every listed task carries that pair because a task nothing can
      # address is a task nothing can act on — `burl_task_complete` takes
      # exactly what `burl_task_list` reports, and that is the entire
      # contract between them.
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

      # Tasks, addressed, filtered.
      #
      # The filters go through to `Tasks`, which is where their semantics
      # are documented and argued for: `project` and `context` are the
      # tag *without* its sigil, matching is exact including case, and
      # `done: false` selects open tasks rather than meaning "no filter".
      # `due_before` is the one argument that is reshaped on the way in —
      # a `YYYY-MM-DD` string over the wire, because JSON has no date and
      # the model is going to write one anyway, turned into a `Time` by
      # `Todotxt.parse_date` so that this file does not become a second
      # place with an opinion about whether a date token is a date.
      private def task_list(args : JSON::Any) : String
        project = arg_s?(args, "project")
        context = arg_s?(args, "context")
        done = arg_b?(args, "done")
        due_before = arg_date?(args, "due_before")

        tasks =
          if note_id = arg_i64?(args, "note_id")
            # `Tasks#of` would answer this in one round trip, and it is
            # deliberately not used: it returns an empty array both for a
            # note that has no tasks and for a note that is not a task
            # list at all. That is the right answer for a renderer and
            # the wrong one for a model, which would read "no tasks" and
            # believe it. `#todotxt_note` collapses neither case — it
            # raises with the format the note actually has — and the
            # `of_body` below is the same parse `#of` would have done.
            note = todotxt_note(note_id)
            Tasks.of_body(note.id, note.title, note.body,
              project: project, context: context, done: done, due_before: due_before)
          else
            @tasks.all(project: project, context: context, done: done, due_before: due_before)
          end

        JSON.build do |json|
          json.object do
            json.field "count", tasks.size
            json.field "tasks" do
              json.array { tasks.each { |task| write_task(json, task) } }
            end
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
      # history to say it happened now.
      #
      # ## `done: false` clears the date with the marker
      #
      # Not a courtesy. `TodoLine#to_line` will not write a
      # `completion_date` onto a line whose `done` is false, because the
      # format's first date on an open line *is* the creation date: the
      # value would read back as one, silently, and the task would claim
      # to have been created on the day it was un-completed.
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

        note = todotxt_note(note_id)
        lines = Blocks.split(note.body)
        task = Tasks.of_body(note.id, note.title, note.body).find { |found| found.line == line }
        unless task
          raise ToolFailure.new(
            "No task on line #{line} of note #{note_id}. Lines are numbered from 0 and blank " \
            "ones are counted, so a blank line has no task on it; the note has #{lines.size} " \
            "lines. burl_task_list reports the line of every task it finds.")
        end

        before = lines[line]
        todo = task.todo
        changed = todo.done != done
        if changed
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
          lines[line] = todo.to_line
          @notes.set_body(note_id, Blocks.join(lines))
        end

        JSON.build do |json|
          json.object do
            json.field "changed", changed
            # The line as it was, so a caller that wants to put it back
            # has the bytes rather than a reconstruction of them.
            json.field "before", before
            json.field("task") do
              write_task(json, Tasks::Task.new(
                note_id: task.note_id, note_title: task.note_title,
                line: task.line, todo: todo))
            end
          end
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
      DEFAULT_CHANGE_LIMIT =  200
      MAX_CHANGE_LIMIT     = 2000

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
                    json.field "base", row.base_text
                    json.field "mine", row.mine_text
                    json.field "theirs", row.theirs_text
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

      # The shared cap. Validated rather than clamped: a caller that
      # asked for 100000 rows has a wrong model of what it is about to
      # receive, and quietly handing back 2000 of them would leave that
      # belief intact.
      private def change_limit(args : JSON::Any) : Int32
        limit = arg_i32?(args, "limit") || DEFAULT_CHANGE_LIMIT
        if limit < 1 || limit > MAX_CHANGE_LIMIT
          raise ToolFailure.new("limit must be between 1 and #{MAX_CHANGE_LIMIT}, got #{limit}")
        end
        limit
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

      # --- argument and row plumbing ---

      private def fetch(id : Int64) : Note
        @notes.find(id) || raise ToolFailure.new("No note with id #{id}")
      end

      # `#fetch`, plus the one thing a task address needs that a note id
      # cannot carry: that the note is a task list.
      #
      # Loud rather than empty. A markdown note has no tasks in the sense
      # that matters — parsing prose as todo.txt would answer with a task
      # per sentence — and the two ways to say so are an empty list and
      # an error. An empty list reads as "you are done", which is a
      # dangerous thing to tell somebody about a note that is full of
      # work; the format is named in the message so the caller can see
      # what it actually addressed.
      private def todotxt_note(id : Int64) : Note
        note = fetch(id)
        return note if note.format == Tasks::FORMAT
        raise ToolFailure.new(
          "Note #{id} has format #{note.format.inspect}, not #{Tasks::FORMAT.inspect}, so it " \
          "holds no tasks. Only #{Tasks::FORMAT} notes do — burl_note_set_format can change it.")
      end

      # One task, address first.
      #
      # The fields of the task itself are `Todotxt::TodoLine`'s, flattened
      # rather than nested under a `todo` key: an assistant reading this
      # wants `done` and `due` beside the id and the line, and a wrapper
      # object would be structure with no information in it.
      #
      # `raw` is the exact line in the body, and it is worth its bytes —
      # `TodoLine#to_line` round-trips byte-identically, so a caller can
      # confirm it is looking at the line it thinks it is before writing
      # over it, and can see the `key:value` tokens burl does not model.
      private def write_task(json : JSON::Builder, task : Tasks::Task) : Nil
        todo = task.todo
        json.object do
          json.field "note_id", task.note_id
          json.field "note_title", task.note_title
          json.field "line", task.line
          json.field "raw", todo.to_line
          json.field "text", todo.text
          json.field "done", todo.done
          json.field "priority", todo.priority.try(&.to_s)
          json.field "completion_date", todo.completion_date
          json.field "creation_date", todo.creation_date
          json.field "due", todo.due
          # Without their sigils, which is how `Tasks`' filters take them
          # back: a value read out of here round-trips through
          # `burl_task_list`'s `project`/`context` unchanged.
          json.field "projects", todo.projects
          json.field "contexts", todo.contexts
        end
      end

      private def check_format(format : String) : Nil
        return if FORMATS.includes?(format)
        raise ToolFailure.new("format must be one of #{FORMATS.join(", ")}, got #{format.inspect}")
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
        json.object do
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
            json.field "body", note.body
            json.field "icon", note.icon
            json.field "rich_spans", note.rich_spans
          end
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
          name: "burl_note_read",
          title: "Read a note",
          description: "Read one note in full, including its body text.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{"id":{"type":"integer","description":"Note id"}},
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
                       "Links that resolve to no note are not listed — they exist only " \
                       "as text in the body.",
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
                       "discards whatever was there. To add to a note, use burl_note_append.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "body":{"type":"string","description":"The new body, replacing the old one entirely"}},
             "required":["id","body"]}
            JSON
        ),
        Definition.new(
          name: "burl_note_append",
          title: "Append to a note",
          description: "Add text to the end of a note's body, separated from what is " \
                       "already there by one blank line. Safer than burl_note_set_body " \
                       "when somebody may be editing the same note.",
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
                       "the only way to see that a note has any.",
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
                       "record of the path — the file itself is left alone. Pass kind only " \
                       "to choose between two attachments sharing one filename.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Note the attachment belongs to"},
               "filename":{"type":"string","description":"Filename exactly as burl_attachment_list reports it"},
               "kind":{"type":"string","enum":["sqlar","chunked","shortcut"],"description":"Only needed when one note has two attachments with the same filename"}},
             "required":["note_id","filename"]}
            JSON
        ),
        # The task pair. Neither schema has a `format` property and
        # neither should grow one: a task's format is not a choice, it is
        # the single value `Tasks::FORMAT` names, and it is interpolated
        # into the prose below rather than typed out so that a format
        # renamed under this file cannot leave a description lying about
        # which notes hold tasks.
        Definition.new(
          name: "burl_task_list",
          title: "List tasks",
          description: "List todo.txt tasks, each with the note id and line index that address " \
                       "it — burl_task_complete takes exactly that pair. Only notes whose " \
                       "format is #{Tasks::FORMAT} hold tasks. Filters combine, and matching " \
                       "is exact including case: project and context name the tag without its " \
                       "+ or @ sigil, and done true keeps completed tasks while done false " \
                       "keeps open ones. line counts every line of the note, blank ones " \
                       "included, so it is not a position in this list.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"List only this note's tasks; omit for every task in the database"},
               "project":{"type":"string","description":"Keep tasks carrying this +project tag, named without the +"},
               "context":{"type":"string","description":"Keep tasks carrying this @context tag, named without the @"},
               "done":{"type":"boolean","description":"true keeps completed tasks, false keeps open ones; omit for both"},
               "due_before":{"type":"string","description":"Keep tasks whose due: date falls strictly before this YYYY-MM-DD day; drops every task with no due date"}},
             "required":[]}
            JSON
        ),
        Definition.new(
          name: "burl_task_complete",
          title: "Complete a task",
          description: "Mark one todo.txt task done, stamping today's date — the line gains a " \
                       "leading \"x \" and a completion date, and nothing else in the note " \
                       "changes. This is the same edit as ticking the task in burl, so the " \
                       "result is indistinguishable from one. Address the task with the " \
                       "note_id and line burl_task_list reports; line is an index into the " \
                       "note's own lines, counting blank ones, not a position in that list. " \
                       "Pass done false to reopen a completed task, which clears its " \
                       "completion date with it. Calling this twice is harmless: a task " \
                       "already in the state asked for is left alone, keeping the date it " \
                       "was completed on, and comes back with changed false.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "note_id":{"type":"integer","description":"Note holding the task, as burl_task_list reports it"},
               "line":{"type":"integer","description":"Zero-based index of the task's line within that note's body, as burl_task_list reports it"},
               "done":{"type":"boolean","description":"true, the default, completes the task; false reopens it and clears its completion date"}},
             "required":["note_id","line"]}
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

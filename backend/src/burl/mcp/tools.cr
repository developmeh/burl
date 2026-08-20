require "json"
require "../notes"
require "../shaders"
require "../database"

module Burl
  module MCP
    # The tool table: everything an assistant can do to a `.burl`, as
    # plain method calls on `Burl::Notes` (ticket #28).
    #
    # No SQL of its own, on purpose. `Notes` is where ADR-0006's traversal
    # lives and where D7's two link-resync directions hang off `create`/
    # `rename`/`set_body`, so a tool that wrote its own `UPDATE notes` to
    # save a method call would silently stop maintaining `links` rows —
    # the assistant would type a `[[Wiki link]]` and it would light up
    # nowhere. Every tool here is a thin argument-shaped wrapper over a
    # method the UI already calls.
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

      FORMATS = {"plain", "markdown", "todotxt", "richtext"}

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
      MUTATING = {
        "burl_note_create", "burl_note_set_body", "burl_note_append",
        "burl_note_rename", "burl_note_move", "burl_note_set_format",
        "burl_note_delete", "burl_note_restore",
        "burl_shader_set", "burl_shader_delete",
      }

      def call(name : String, arguments : JSON::Any) : String
        raise UnknownTool.new("Unknown tool: #{name}") unless DEFINITIONS.any? { |d| d.name == name }

        text =
          case name
          when "burl_search"          then search(arguments)
          when "burl_note_read"       then note_read(arguments)
          when "burl_tree"            then tree(arguments)
          when "burl_backlinks"       then backlinks(arguments)
          when "burl_links_out"       then links_out(arguments)
          when "burl_ancestors"       then ancestors(arguments)
          when "burl_note_create"     then note_create(arguments)
          when "burl_note_set_body"   then note_set_body(arguments)
          when "burl_note_append"     then note_append(arguments)
          when "burl_note_rename"     then note_rename(arguments)
          when "burl_note_move"       then note_move(arguments)
          when "burl_note_set_format" then note_set_format(arguments)
          when "burl_note_delete"     then note_delete(arguments)
          when "burl_note_restore"    then note_restore(arguments)
          when "burl_shader_list"     then shader_list(arguments)
          when "burl_shader_set"      then shader_set(arguments)
          when "burl_shader_delete"   then shader_delete(arguments)
          else                             raise UnknownTool.new("Unknown tool: #{name}")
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
            # FTS5 through `Notes#search`, which is also what Ctrl+K's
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
          body: arg_s?(args, "body") || "", format: format)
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
        JSON.build { |json| write_note(json, fetch(id), body: false) }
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

      private def check_format(format : String) : Nil
        return if FORMATS.includes?(format)
        raise ToolFailure.new("format must be one of #{FORMATS.join(", ")}, got #{format.inspect}")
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
      # would come back with its text and none of its styling.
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
                       "links immediately.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "title":{"type":"string","description":"Note title; also what [[Wiki links]] elsewhere match against"},
               "parent_id":{"type":"integer","description":"Parent note; omit to create a root note"},
               "body":{"type":"string","description":"Initial body text"},
               "format":{"type":"string","enum":["plain","markdown","todotxt","richtext"],"description":"How the body is read; defaults to markdown"}},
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
          description: "Change a note's format. Body text is never rewritten and rich-text " \
                       "styling is kept, so switching away and back is lossless.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "format":{"type":"string","enum":["plain","markdown","todotxt","richtext"],"description":"How the body should be read"}},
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

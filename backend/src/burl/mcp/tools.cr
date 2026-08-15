require "json"
require "../notes"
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

      def initialize(@notes : Notes, @db : Database)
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
      ]
    end
  end
end

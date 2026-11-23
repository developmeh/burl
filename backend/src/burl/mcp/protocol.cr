require "json"
require "../trace"

module Burl
  # A Model Context Protocol server over the burl data library, so an
  # assistant can work on the same `.burl` its owner has open (ticket #28,
  # ADR-0015).
  #
  # ADR-0012 described this binary before there was a reason for it:
  # `backend/` keeps a `targets:` entry for "anything that wants headless
  # access without the UI ... and never listens on a socket". MCP over
  # stdin/stdout is exactly that shape — the client *launches* the server
  # as a child process and talks to it down a pipe, so there is no port,
  # no socket, and no second lifecycle to manage. The ADR's rule survives
  # intact; only its "no multi-client story" premise had to be amended,
  # and that is ADR-0015's subject.
  #
  # Hand-written rather than taken from a shard because the three Crystal
  # MCP shards that exist are all dead or partial (the most-starred has 11
  # stars, 8 commits, nothing since 2025-07 and no release; one is
  # serialization types with no transport; one was created and abandoned
  # the same day). The alternative — a Node or Python server reimplementing
  # or shelling out to the data library — is a runtime dependency across a
  # process boundary, the one dependency shape this project has never
  # taken (it is why PDF export is a non-goal, ticket #19). What is left is
  # small: newline-delimited JSON-RPC 2.0 over two pipes, six methods, and
  # stdlib `JSON`. This module takes **no shards at all**, which also means
  # it never meets the `cmark` postinstall problem the rest of `backend/`
  # has.
  module MCP
    # The JSON-RPC/handshake half. Knows nothing about notes: it is handed
    # a `Tools` and asks it for definitions and results, which is what
    # makes both halves testable without ever spawning a process or
    # touching a real pipe (`backend/spec/mcp_spec.cr`).
    class Protocol
      # The protocol revision this server speaks.
      #
      # Deliberately the *legacy* era. MCP's current revision (2026-07-28)
      # is a breaking redesign — no handshake at all, per-request version
      # metadata, a mandatory `server/discover` — and buys a tools-only
      # server nothing. Clients in the field are dual-era and negotiate
      # down. Revisit when a client burl cares about drops legacy support;
      # until then this is the widely-documented, stable shape.
      VERSION = "2025-06-18"

      # Revisions we will echo back if a client asks for one of them. The
      # lifecycle spec says a server MUST echo a version it supports and
      # otherwise answer with its own latest, leaving the client to
      # disconnect if it cannot cope.
      SUPPORTED_VERSIONS = {"2025-06-18", "2025-03-26", "2024-11-05"}

      # JSON-RPC's own codes. Only these five are used: MCP's extra codes
      # (`-32002` resource-not-found, `-32022` unsupported-version) belong
      # to capabilities this server does not declare.
      PARSE_ERROR      = -32700
      INVALID_REQUEST  = -32600
      METHOD_NOT_FOUND = -32601
      INVALID_PARAMS   = -32602
      INTERNAL_ERROR   = -32603

      # The `burl.mcp.request` span currently open, or `nil` outside one.
      #
      # ADR-0044 §1: `burl.mcp.tool` is a *child* of `burl.mcp.request`,
      # and `Tracer#span` takes an explicit `parent : Span?` rather than
      # reading one off a fiber-local context -- so the parent has to be
      # reachable from `#tools_call_response` some other way.  A single
      # `Protocol` is driven by exactly one `Server#run` loop, one line
      # at a time (never two lines concurrently), so an instance
      # variable set for the duration of one `#handle_line` and restored
      # on the way out is the whole of what threading it through needs.
      @request_span : Burl::OTel::Span? = nil

      def initialize(@tools : Tools, @server_name : String = "burl",
                     @server_version : String = "0.1.0")
      end

      # One line in, one line out — or `nil`, meaning "say nothing", which
      # is a real and load-bearing answer rather than an error case.
      #
      # Two things produce it. A **notification** (a message with no `id`)
      # must never be answered; `notifications/initialized` is one, arrives
      # on every session, and replying to it is a protocol violation
      # because there is no id to reply *to*. And a notification naming a
      # method we do not have is still a notification — silence, not a
      # `-32601` addressed to nobody.
      #
      # `burl.mcp.request` (ADR-0044 §1) wraps the whole of this method's
      # former body -- one span per line in, at the method boundary and
      # never inside it, so a later auto-instrumentation layer could wrap
      # this method outright. `Burl::Trace.tracer` is `Tracer.disabled`
      # unless a binary's entry point installed a live one, and its
      # `#span` costs a block call and nothing else -- there is
      # deliberately no `if tracing_enabled?` here.
      def handle_line(line : String) : String?
        Burl::Trace.tracer.span("burl.mcp.request") do |span|
          span.attributes["burl.mcp.request.bytes"] = line.bytesize

          previous_span = @request_span
          @request_span = span
          begin
            handle_line!(line)
          ensure
            @request_span = previous_span
          end
        end
      end

      private def handle_line!(line : String) : String?
        line = line.strip
        return nil if line.empty?

        request =
          begin
            JSON.parse(line)
          rescue JSON::ParseException
            # No id to quote back: the message we could not parse is
            # exactly the message whose id we cannot read. JSON-RPC says
            # to answer with a null id, which is the one case where a
            # response carries one.
            return error_response(JSON::Any.new(nil), PARSE_ERROR, "Invalid JSON")
          end

        begin
          handle(request)
        rescue e : Exception
          # A session must survive a bug. Everything a *tool* can raise is
          # already caught and turned into an `isError` result below, so
          # reaching here means the failure was in this class — and
          # dropping the connection over it would take the whole
          # conversation's other work with it. Answer the one request and
          # keep reading.
          STDERR.puts "burl-mcp: #{e.class}: #{e.message}"
          error_response(request.as_h?.try(&.["id"]?) || JSON::Any.new(nil),
            INTERNAL_ERROR, "#{e.class}: #{e.message}")
        end
      end

      # :ditto:
      def handle(request : JSON::Any) : String?
        object = request.as_h?
        unless object
          # A bare array is the old JSON-RPC batch form, removed from MCP
          # in 2025-06-18; anything else is not a message at all.
          return error_response(JSON::Any.new(nil), INVALID_REQUEST,
            "Expected a single JSON-RPC object")
        end

        id = object["id"]?
        method = object["method"]?.try(&.as_s?)

        # `burl.mcp.request.method` (#563 S7). Set here rather than in
        # `#handle_line` because this is where the line has already been
        # parsed, and parsing it twice to name the span would be the
        # instrument changing what it measures.
        #
        # **A method name is protocol vocabulary and ADR-0044 §3 permits
        # it, on the same terms as `burl.mcp.tool.name`.** What makes it
        # not content is where it comes from: the *client* writes it, and
        # there is no path by which anything out of the person's notebook
        # reaches it. `params` is the opposite and stays out -- §3's
        # refusal list names *MCP tool arguments* explicitly, and a
        # note's title, body and search query all arrive in there.
        #
        # **It is scrubbed and clamped, because it is NOT from a fixed
        # set.** The `case` twenty lines down has an `else`, and that arm
        # exists precisely so an unrecognised method is answered rather
        # than dropped -- so this string is whatever a client sent, of
        # whatever length, with whatever bytes in it. A legitimate
        # `tools/call` passes through unchanged; a megabyte of control
        # characters becomes two hundred printable ones. The same
        # scrubber a `Health` detail goes through, so a span attribute
        # and a panel row cannot disagree about what bounding means.
        #
        # An unparsed or method-less line leaves the attribute absent
        # rather than setting it to a placeholder. A span with no
        # `method` is a line that never named one, which is a true
        # statement; `"unknown"` would be a value a collector could
        # group by.
        if (named = method) && (request_span = @request_span)
          request_span.attributes["burl.mcp.request.method"] = Burl::OTel::Transport.scrub(named)
        end

        unless method
          return nil unless id
          return error_response(id, INVALID_REQUEST, "Missing method")
        end

        # Notifications first, and *all* of them: the rule is about the
        # absence of an id, not about which method was named.
        return nil unless id

        case method
        when "initialize"
          initialize_response(id, object["params"]?)
        when "tools/list"
          tools_list_response(id)
        when "tools/call"
          tools_call_response(id, object["params"]?)
        when "ping"
          # An empty result object, per the spec's own example. Cheap, and
          # a client that pings a server which answers `-32601` may decide
          # the connection is dead.
          result_response(id) { |json| json.object { } }
        else
          # `server/discover` lands here, and that is the point.
          #
          # A dual-era client probes with `server/discover` *before*
          # `initialize` and falls back to the legacy handshake only when
          # the probe fails to validate. So this branch is not a
          # nicety — it is what makes the connection happen at all, and a
          # server that hung here (or answered something well-formed)
          # would look like a server that simply never connects.
          #
          # `-32601` specifically: a client swallows MethodNotFound
          # silently when probing for an undeclared capability, and
          # surfaces every *other* code to the user as an error.
          error_response(id, METHOD_NOT_FOUND, "Unknown method: #{method}")
        end
      end

      private def initialize_response(id : JSON::Any, params : JSON::Any?) : String
        requested = params.try(&.as_h?).try(&.["protocolVersion"]?).try(&.as_s?)
        version = SUPPORTED_VERSIONS.includes?(requested) ? requested.not_nil! : VERSION

        result_response(id) do |json|
          json.object do
            json.field "protocolVersion", version
            # Exactly what is implemented and not one key more.
            #
            # A client gates `resources/list` and `prompts/list` on the
            # declared capability and never sends them at all when they
            # are absent — so declaring nothing extra is what keeps those
            # methods off the wire, rather than relying on the `-32601`
            # above. The inverse is worse than useless: declaring a
            # capability with no implementation behind it produces a
            # specific "advertises X but does not implement it"
            # diagnostic. `listChanged` is omitted from `tools` for the
            # same reason — it is a promise to emit
            # `notifications/tools/list_changed`, and the tool table here
            # is fixed at compile time.
            json.field "capabilities" do
              json.object { json.field("tools") { json.object { } } }
            end
            json.field "serverInfo" do
              json.object do
                json.field "name", @server_name
                json.field "version", @server_version
              end
            end
            json.field "instructions", INSTRUCTIONS
          end
        end
      end

      # Shown to the model once, at connect time. Worth spending: the
      # things an assistant cannot infer from the tool schemas are that
      # somebody may be *looking at* these notes right now, that deleting
      # one takes its whole subtree with it, and that the two deletes on
      # offer differ on whether anything can be put back.
      #
      # Every paragraph earns its place by preventing a *named* mistake,
      # which is the rule to apply to the next one somebody wants to add.
      #
      # **The views paragraph is the one exception, and it is deliberate
      # (#540).** It names a mistake nobody has made yet, because it
      # names one this tool surface has only just become able to make:
      # `burl_view_create` lets an assistant leave a permanent note in
      # somebody else's notebook, and the default behaviour of a model
      # that can save a query is to save queries. Waiting for a named
      # instance means waiting for a notebook full of views nobody asked
      # for, and the instruction is Paul's own -- *"making saved queries
      # should be to support a user request when it needs a slice"*. The
      # asymmetry is worth marking rather than quietly breaking the rule
      # above: everything else here is evidence, this one is a decision.
      # #540 asks for it in both places, and `mcp_spec.cr` asserts both.
      # The tasks paragraph is #294's: four assistants in one wave were
      # each told to record progress in a `todotxt` note and every one of
      # them reached for `burl_note_append`, putting a second done-marked
      # line beside the open line that already said the same thing --
      # because nothing here had ever used the word "task", and the tool
      # whose *name* matched the verb was the wrong one. What it does not
      # restate is the addressing rule `burl_task_list` and
      # `burl_task_complete` already spell out at length and `#task_at`
      # refuses loudly on; what it does add is the one hazard neither of
      # them mentions -- a `line` that is still a valid index onto a
      # *different* task -- and, since #413, the `raw` that detects it.
      #
      # The `base` sentence is #297's, and it clears the same bar. The
      # same wave again: five actors were appending to one note, a
      # cleanup needed one line removed, and the only tool for that was
      # `burl_note_set_body`. Two of them independently worked out that a
      # whole-body write would clobber the others' concurrent appends and
      # both declined, so the cleanup did not happen. That is the good
      # outcome and it happened only because both of them reasoned about
      # it -- nothing in the tool, the schema or the server said a word.
      # Now the tool can merge, and this is where an assistant learns
      # that before it picks between two tools.
      INSTRUCTIONS = <<-TEXT
        These tools read and write a burl note database (a `.burl` file): a
        tree of notes where every note is both a folder and a document.
        Bodies are markdown by default, and `[[Wiki links]]` between notes
        are derived from body text — write one and the link appears.

        The person who owns this database may have burl open on it at the
        same time; their app picks up your writes within a frame. Prefer
        small, targeted edits over rewriting a whole body, and read a note
        before replacing its text. To change one line, use
        `burl_note_set_line` with the `stable_id` that line has in
        `burl_note_read`'s `blocks`: rewriting a whole note to change a
        line of it means sending the whole note, which on a long note is
        far more text than the edit. To add lines, use
        `burl_note_insert_lines` after a line's `stable_id`; to rewrite or
        delete a run of lines, `burl_note_replace_lines` from one
        `stable_id` to another. Each carries only the lines it changes.
        To find the line in a long note without reading all of it,
        `burl_note_grep` returns the lines that match with their
        neighbours and ids (plain text unless `regex: true`); in a
        markdown note, `burl_note_read`'s `section` reads one heading's
        lines and `burl_note_insert_lines`' `under` adds to the end of
        one, by its heading.
        When you do replace a whole body,
        pass the hash `burl_note_read` gave you as `burl_note_set_body`'s
        `base`: the write is then merged with whatever landed in between
        instead of overwriting it.

        **A write that carries a `base` has to carry `lines`, not `body`,
        and `body` with a `base` is rejected.** A base-relative merge
        needs to know which line is which, and a bare body cannot say:
        identities would be assigned by position against the base, which
        is correct only when the base is the exact version that body came
        from. An older hash you are still holding is *wrong* rather than
        merely stale -- it moves every line's identity after the first
        difference, and the merge then does its correct work on the wrong
        lines.

        Pair the ids in `burl_note_read`'s `blocks` with the lines of the
        `body` it returned, in order, and send that as `lines` — one
        entry per line, `stable_id` null on a line you are adding.
        **You pair them against the note you just read, which is always
        the right pairing; the server pairing them against a `base` is
        the thing that is only right when the base is that same read.**

        That read also reports
        `write_conflicts` — how many lines of the note are already
        waiting on the owner's decision. A non-zero count means somebody
        owes an answer about text in it: say so rather than writing the
        note again.

        `force: true` is for a write that read nothing, and it is not an
        overwrite: a line that already has text keeps it. For each such
        line your forced version is filed as a "sent" proposal the owner
        picks in their gutter, `merge.conflicts` counts them and
        `merge.awaiting_resolution` is true, so stop and say so rather
        than writing again. A line that is empty takes your text, a new
        line is added, and a line you drop or blank that has text stays,
        which `merge.diverged` reports. So the note after a forced write
        is not the text you sent: read it again. `merge.base` is null, as
        there was no base. Use `base` when you can: it also merges your
        edit into a line they changed, which `force` never does.

        `burl_note_create`, `burl_note_set_body`, `burl_note_set_line`,
        `burl_note_insert_lines`, `burl_note_replace_lines` and
        `burl_note_append` answer with the note's identity, its
        `hash`, its `write_conflicts` count and the `merge` verdict —
        and deliberately not with the note's text or its lines. On a
        large note that echo is big enough for the whole answer to be
        rejected before you can read it, which is how a write that
        succeeded comes back looking like a failure. Because `hash` is
        in the answer, those six chain: you can write twice in a row
        without reading in between. When `merge.diverged` is true the
        note now spells lines your write did not, so read it again
        before writing to it a second time.

        Those six only. `burl_note_rename`, `burl_note_move` and
        `burl_note_set_format` answer with the note's fields and no
        `hash`, so a rename does not hand you a `base` for a following
        body write — read the note again for that. The task tools carry
        `merge` but no `hash`. `burl_note_delete` and
        `burl_note_restore` have their own shapes, and delete's is the
        one answer here that is deliberately large: it carries the whole
        deleted subtree because that payload is the only undo on this
        side.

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

        To hand the person a note, give its link,
        `burl://note/<stable_id>` -- `burl_note_read` returns it as
        `link` -- and burl opens that note when they follow it. For one
        line, append `#` and that line's `stable_id` from `blocks`:
        `burl://note/<stable_id>#<line stable_id>`. Build it from a
        `stable_id`, never the integer `id`, which means nothing in
        another copy of the notebook.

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

        `burl_search_query` runs a structured search — tags, contexts,
        `key:value` pairs, priorities — and stores nothing. That is the
        one to reach for when you need a slice of this notebook for an
        answer. `burl_view_create` keeps such a query as a permanent
        note, and it is for when the **person has asked** for a slice to
        be kept, not for making your own next query easier.

        Deleting a note deletes its entire subtree. `burl_note_delete`
        returns every deleted row so `burl_note_restore` can put them
        back — that returned payload is the only undo on this side.

        Notes can also carry attached files, which appear in no body and
        in no other tool: `burl_attachment_list` is the only way to see
        them. `burl_attachment_delete` has no undo at all — it returns no
        bytes, and nothing here can read an attachment's bytes back out,
        so a file removed from the database is gone.

        Write note text in plain ASCII: no emoji, and use `-`, `--` or
        the word "to" rather than em/en dashes. The owner's display
        covers only a small punctuation set beyond ASCII, and an emoji
        has no glyph there at all — either way the character draws as a
        missing-glyph box on their screen even though the file stores it
        correctly.
        TEXT

      private def tools_list_response(id : JSON::Any) : String
        result_response(id) do |json|
          json.object do
            json.field "tools" do
              json.array do
                @tools.definitions.each do |definition|
                  json.object do
                    json.field "name", definition.name
                    json.field "title", definition.title
                    json.field "description", definition.description
                    # Written straight through rather than parsed and
                    # re-emitted: the schemas are literals in `tools.cr`,
                    # so a round trip through `JSON::Any` would cost
                    # allocation per request to produce the same bytes.
                    json.field "inputSchema" { json.raw definition.input_schema }
                  end
                end
              end
            end
          end
        end
      end

      private def tools_call_response(id : JSON::Any, params : JSON::Any?) : String
        object = params.try(&.as_h?)
        name = object.try(&.["name"]?).try(&.as_s?)
        return error_response(id, INVALID_PARAMS, "Missing tool name") unless name

        arguments = object.try(&.["arguments"]?) || JSON::Any.new({} of String => JSON::Any)

        # `burl.mcp.tool` (ADR-0044 §1): a child of the request span
        # above, carrying the tool NAME and a result byte count. Never
        # `arguments` -- ADR-0044 §3 is explicit that tool params hold
        # note text by definition, and nothing derived from them beyond
        # a plain byte count of the finished response text may reach an
        # attribute here.
        Burl::Trace.tracer.span("burl.mcp.tool", parent: @request_span) do |span|
          span.attributes["burl.mcp.tool.name"] = name

          # The two error channels, and the whole reason they are separate.
          #
          # `UnknownTool` is a *protocol* failure — the client sent a name
          # that was never in `tools/list`, which is a bug in the client,
          # not something the model can act on. It goes back as a JSON-RPC
          # error, which the model never sees.
          #
          # Everything else is a *tool* failure: no note with that id, a
          # move that would make a cycle, a format the schema rejects. Those
          # come back as a **successful** result carrying `isError: true`,
          # because that is the only channel whose text reaches the model —
          # and every one of them is something it can read and recover from
          # by calling again differently. Returning a JSON-RPC error here
          # would hide the failure from the one party able to fix it.
          response =
            begin
              text = Burl::Trace.with_parent(span) { @tools.call(name, arguments) }
              tool_result(id, text, is_error: false)
            rescue e : Tools::UnknownTool
              error_response(id, INVALID_PARAMS, e.message || "Unknown tool")
            rescue e : Exception
              tool_result(id, e.message || e.class.name, is_error: true)
            end

          span.attributes["burl.mcp.tool.result_bytes"] = response.bytesize
          response
        end
      end

      private def tool_result(id : JSON::Any, text : String, is_error : Bool) : String
        result_response(id) do |json|
          json.object do
            json.field "content" do
              json.array do
                json.object do
                  json.field "type", "text"
                  json.field "text", text
                end
              end
            end
            json.field "isError", is_error
          end
        end
      end

      private def result_response(id : JSON::Any, & : JSON::Builder ->) : String
        JSON.build do |json|
          json.object do
            json.field "jsonrpc", "2.0"
            json.field("id") { id.to_json(json) }
            json.field("result") { yield json }
          end
        end
      end

      private def error_response(id : JSON::Any, code : Int32, message : String) : String
        JSON.build do |json|
          json.object do
            json.field "jsonrpc", "2.0"
            json.field("id") { id.to_json(json) }
            json.field "error" do
              json.object do
                json.field "code", code
                json.field "message", message
              end
            end
          end
        end
      end
    end
  end
end

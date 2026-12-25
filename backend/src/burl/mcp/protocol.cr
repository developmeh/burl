require "json"
require "../trace"
require "digest/sha256"
require "../terminal_text"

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

      # What `initialize` negotiated, kept so a swap can carry it to the
      # build it execs (MCPSELFUPGRADE). Nothing here reads them back.
      getter negotiated_version : String? = nil
      getter client_name : String? = nil

      # SHA-256 of the last `tools/list` answer this session sent, nil until
      # the client lists.
      getter listed_digest : String? = nil

      # Set on a build that took the session over: the one sentence the
      # next tool result carries as a second content item, and then never
      # again.
      @took_over : String? = nil

      # Takes over a session an older build negotiated.
      def restore(negotiated_version : String?, client_name : String?, listed_digest : String?,
                  took_over : String, listens : Array(JSON::Any) = [] of JSON::Any) : Nil
        @negotiated_version = negotiated_version
        @client_name = client_name
        @listed_digest = listed_digest
        @took_over = took_over
        restore_listens(listens)
        Burl::NoteLog.by = "mcp:#{client_name}" if Burl::NoteLog.by && client_name && !client_name.empty?
      end

      # SHA-256 of the `tools/list` answer this build gives, with the
      # request id left out so two answers compare by their tools alone.
      def tools_digest : String
        Digest::SHA256.hexdigest(tools_list_response(JSON::Any.new(0_i64)))
      end

      # How the last tool call met a notebook moved past this build, once
      # (`Tools#take_newer_outcome`).
      def take_newer_outcome : Tools::NewerOutcome?
        @tools.take_newer_outcome
      end

      # The notification a client re-lists its tools on.
      LIST_CHANGED = %({"jsonrpc":"2.0","method":"notifications/tools/list_changed"})

      # The answer to the last line has gone: what it left to do after that.
      def answered : Nil
        @tools.count_now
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
          TerminalText::ERROR.puts "burl-mcp: #{e.class}: #{e.message}"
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

        cancelled(object) if !id && method == "notifications/cancelled" && @tools.recipes?

        # Notifications first, and *all* of them: the rule is about the
        # absence of an id, not about which method was named.
        return nil unless id

        if meta = modern_meta(object)
          return modern(id, method, object["params"]?, meta)
        end

        case method
        when "initialize"
          initialize_response(id, object["params"]?)
        when "tools/list"
          @listed_digest = tools_digest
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

      # `mcp:<client name>` for this process's `note_log` rows (ADR-0067),
      # once burl-mcp's main has said it is an agent. Left alone otherwise,
      # so a spec that speaks the protocol does not name every later
      # spec's rows.
      private def name_client_in_note_log(params : JSON::Any?) : Nil
        return unless Burl::NoteLog.by
        client = params.try(&.as_h?).try(&.["clientInfo"]?).try(&.as_h?).try(&.["name"]?).try(&.as_s?)
        Burl::NoteLog.by = "mcp:#{client}" if client && !client.empty?
      end

      private def initialize_response(id : JSON::Any, params : JSON::Any?) : String
        requested = params.try(&.as_h?).try(&.["protocolVersion"]?).try(&.as_s?)
        version = SUPPORTED_VERSIONS.includes?(requested) ? requested.not_nil! : VERSION
        name_client_in_note_log(params)
        @negotiated_version = version
        @client_name = params.try(&.as_h?).try(&.["clientInfo"]?).try(&.as_h?).try(&.["name"]?).try(&.as_s?)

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
            # diagnostic. `listChanged` is a promise to emit
            # `notifications/tools/list_changed`, and this build keeps it:
            # a newer build that takes over the session sends it when its
            # tool table differs from the one the client listed
            # (MCPSELFUPGRADE).
            json.field "capabilities" do
              json.object { json.field("tools") { json.object { json.field "listChanged", true } } }
            end
            json.field "serverInfo" do
              json.object do
                json.field "name", @server_name
                json.field "version", @server_version
              end
            end
            json.field "instructions", @tools.recipes? ? INSTRUCTIONS + RECIPE_INSTRUCTIONS : INSTRUCTIONS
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
        These tools read and write a burl note database (a `.burl` file): a tree of
        notes, each a folder and a document, with `[[Wiki links]]` derived from body
        text. The owner may have burl open on it and sees your writes within a frame.

        EDITING. Prefer small edits: `burl_note_set_line`, `burl_note_insert_lines` and
        `burl_note_replace_lines` take line `stable_id`s from `burl_note_read`'s
        `blocks` (`burl_note_grep` finds a line). To replace a whole body, pass
        `burl_note_read`'s `hash` as `base` and send `lines` (each id paired with its
        line, `stable_id` null for a new line), never `body`: `body` with a `base` is
        rejected. `force: true` is for a write that read nothing and is not an overwrite:
        a line that has text keeps it (yours is proposed or added); use `base`. A non-zero `write_conflicts` means the owner is owed an answer about
        text in that note: say so, do not write it again. The six write tools (create,
        set_body, set_line, insert_lines, replace_lines, append) answer with `hash` and
        `merge` but not the text: chain on `hash`, and read again when `merge.diverged`.

        TASKS. Every non-blank line of a `todotxt` note and every checkbox of a
        `markdown` note is a task: use the task tools (`burl_task_list`,
        `burl_task_complete`, ...), never a second line saying it is done. A task
        indented under another is its subtask: keep leading whitespace exactly. Read a
        long list a page at a time with `offset`, never by raising the cap, and compare
        `fingerprint` across pages. `burl_search_query` stores nothing;
        `burl_view_create` keeps a query as a note only when the person has asked.

        To hand over a note, give `burl://note/<stable_id>` (`burl_note_read` returns it
        as `link`); for one line, `burl://note/<stable_id>#<line stable_id>`:
        never the integer `id`. Deleting moves a subtree to Deleted. Write plain ASCII: no emoji,
        and `-` or `--` for dashes.

        `burl_help` has the rest, by topic: editing, tasks, task-writes, search, notebook, tool-details, reading.

        TEXT

      # Added with `--recipes`. Fixed text: nothing from a notebook is ever
      # put in it (security-coordinator, 2026-12-23).
      RECIPE_INSTRUCTIONS = <<-TEXT

        RECIPES. `burl_recipe_run` runs a recipe you send, once: several steps in one
        write. A first line `Recipe: <name>`, then one indented step a line, as
        `Add text "done" to [[Log]]`. Prefer it when a job takes several tool calls.
        One change to many tasks or notes is one recipe, not a call for each:

            Tasks of [[Inbox]] with status "open" and project "office" as t
            Set due of t to "{today}"

        `preview: true` shows the changes and writes nothing. A run that changes or
        removes text needs `base`, each such note's hash: without it the answer is
        the preview, with the `base` to send. A failed run writes nothing.
        `burl_recipe_steps` lists the steps there are; `burl_recipe_undo` takes a run
        of this session back by the id it answered.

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
              tool_result(id, text, is_error: false, note: take_took_over)
            rescue e : Tools::UnknownTool
              error_response(id, INVALID_PARAMS, e.message || "Unknown tool")
            rescue e : Exception
              tool_result(id, e.message || e.class.name, is_error: true, note: take_took_over)
            end

          span.attributes["burl.mcp.tool.result_bytes"] = response.bytesize
          response
        end
      end

      # The took-over sentence, once: the first tool result after a swap
      # carries it, and no later one does.
      private def take_took_over : String?
        note = @took_over
        @took_over = nil
        note
      end

      # `note` is a second text item after the tool's own answer, so a
      # client that parses the first item reads exactly what it always did.
      private def tool_result(id : JSON::Any, text : String, is_error : Bool, note : String? = nil) : String
        result_response(id) do |json|
          json.object do
            json.field "content" do
              json.array do
                json.object do
                  json.field "type", "text"
                  json.field "text", text
                end
                if note
                  json.object do
                    json.field "type", "text"
                    json.field "text", note
                  end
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

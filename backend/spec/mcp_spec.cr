require "./spec_helper"
require "../src/burl/mcp"

# Two layers, and the split between them is the reason both are testable
# at all: `Protocol` turns bytes into decisions and knows nothing about
# notes; `Tools` turns decisions into `Burl::Notes` calls and never sees a
# pipe. Neither of these specs spawns a process, and between them they
# still cover every rule the stdio contract imposes.
#
# What is deliberately *not* mocked: the database. Every tool here runs
# against a real `.burl` from `with_test_db`, because half of what these
# tools have to get right is D7's link maintenance firing off `create`/
# `rename`/`set_body`, and a stubbed `Notes` would assert the calls
# happened rather than that they did anything.

# Multi-line GLSL with the characters a round trip through a
# newline-delimited transport mangles: a `#` directive in column one, real
# line breaks, a tab, an embedded quote in a comment and a backslash. Used
# by the framing spec below rather than a one-liner, because a one-liner
# would pass the one assertion that matters here for the wrong reason.
private SPINNING_DIAMOND = <<-GLSL
  #version 330

  in vec2 fragTexCoord;
  out vec4 finalColor;

  uniform float frame;
  uniform float open;
  uniform vec4 accent;

  void main() {
  \t// the "diamond", drawn as |x| + |y| < r \\ nothing else
      float spin = frame * (0.02 + 0.08 * open);
      vec2 p = fragTexCoord - vec2(0.5);
      float c = cos(spin), s = sin(spin);
      p = vec2(c * p.x - s * p.y, s * p.x + c * p.y);
      finalColor = abs(p.x) + abs(p.y) < 0.35 ? accent : vec4(0.0);
  }

  GLSL

private def with_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes, db
  end
end

private def with_protocol(&)
  with_tools do |tools, notes, db|
    yield Burl::MCP::Protocol.new(tools), notes, db
  end
end

private def args(json : String) : JSON::Any
  JSON.parse(json)
end

# A tool's result text, unwrapped from the MCP envelope. Every tool
# returns a JSON document as its `content[0].text`, so this is what
# "the tool's answer" means throughout.
private def payload(response : String) : JSON::Any
  JSON.parse(JSON.parse(response)["result"]["content"][0]["text"].as_s)
end

describe Burl::MCP::Protocol do
  describe "framing and the JSON-RPC envelope" do
    it "answers unparseable input with a parse error and a null id" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line("{not json").not_nil!)
        response["error"]["code"].should eq(Burl::MCP::Protocol::PARSE_ERROR)
        # The one case where a response carries a null id: the message we
        # could not parse is exactly the message whose id we cannot read.
        response["id"].raw.should be_nil
      end
    end

    it "says nothing at all to a notification" do
      with_protocol do |protocol|
        # `notifications/initialized` arrives on every single session.
        # Replying to it is a protocol violation -- there is no id to
        # reply to -- so the only correct output is none.
        protocol.handle_line(%({"jsonrpc":"2.0","method":"notifications/initialized"})).should be_nil
      end
    end

    it "says nothing to a notification naming a method it does not have" do
      with_protocol do |protocol|
        # The silence rule is about the absent id, not about the method.
        # A `-32601` addressed to nobody would be a second violation on
        # top of the first.
        protocol.handle_line(%({"jsonrpc":"2.0","method":"notifications/cancelled"})).should be_nil
      end
    end

    it "ignores blank lines" do
      with_protocol do |protocol|
        protocol.handle_line("").should be_nil
        protocol.handle_line("   \n").should be_nil
      end
    end

    it "rejects a batch array" do
      with_protocol do |protocol|
        # Batches were removed from MCP in 2025-06-18. One object per
        # line, and anything else is not a message.
        response = JSON.parse(protocol.handle_line(%([{"jsonrpc":"2.0","id":1,"method":"ping"}])).not_nil!)
        response["error"]["code"].should eq(Burl::MCP::Protocol::INVALID_REQUEST)
      end
    end

    it "never emits a response containing a raw newline, for any method" do
      with_protocol do |protocol, notes|
        # The framing rule: messages are delimited by newlines and MUST
        # NOT contain embedded ones. Break it and there is no error on
        # either side -- the client reads a fragment, cannot parse it,
        # and waits forever for the rest of a message that will never
        # come.
        #
        # Every method, not a representative one. An earlier version of
        # this spec checked only a tool result carrying a body with real
        # newlines in it, on the reasoning that a body is the thing most
        # likely to contain one. It missed the bug that actually shipped:
        # `tools/list` writes each tool's input schema through
        # `JSON::Builder#raw`, the schemas are indented heredocs, and the
        # response came out as 51 lines. The lesson is in the loop -- the
        # rule is about the transport, so it belongs to every message
        # rather than to the ones carrying suspicious-looking data.
        notes.create(nil, "Multi", body: "one\ntwo\nthree")
        [
          %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}),
          %({"jsonrpc":"2.0","id":2,"method":"tools/list"}),
          %({"jsonrpc":"2.0","id":3,"method":"ping"}),
          %({"jsonrpc":"2.0","id":4,"method":"server/discover"}),
          %({"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"burl_note_read","arguments":{"id":1}}}),
          %({"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"burl_note_read","arguments":{"id":404}}}),
        ].each do |request|
          response = protocol.handle_line(request).not_nil!
          response.should_not contain('\n')
          # ...and each one is a whole message, not a prefix of one.
          JSON.parse(response)["jsonrpc"].should eq("2.0")
        end
      end
    end

    it "keeps a whole GLSL shader on one line, in and out" do
      with_protocol do |protocol|
        # The framing rule again, aimed at the tools most able to break
        # it. Every other payload on this wire is prose that *might*
        # contain a newline; a fragment shader is multi-line by
        # construction -- there is no such thing as a one-line `#version`
        # directive plus a `main()` -- so `burl_shader_set` and
        # `burl_shader_list` carry a guaranteed newline in both
        # directions, on the transport whose entire framing is newlines.
        #
        # Counting lines rather than only checking `should_not contain`,
        # because the failure this guards is exactly "one response
        # arrived as N lines" (see above), and the count is the shape the
        # symptom takes.
        source = SPINNING_DIAMOND.to_json # a JSON string literal, quotes included
        [
          %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"burl_shader_set","arguments":{"name":"diamond","source":#{source}}}}),
          %({"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"burl_shader_list","arguments":{"name":"diamond"}}}),
          %({"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"burl_shader_delete","arguments":{"name":"diamond"}}}),
        ].each do |request|
          response = protocol.handle_line(request).not_nil!
          response.lines.size.should eq(1)
          response.should_not contain('\n')
          JSON.parse(response)["result"]["isError"].should be_false
        end
      end
    end

    it "gives the shader source back byte for byte through the envelope" do
      with_protocol do |protocol|
        # The other half of the rule: escaping the newlines is only
        # correct if they come back. A transport that flattened them
        # would satisfy the line count above and hand the user's GPU a
        # shader whose `//` comment had swallowed the rest of the
        # program.
        protocol.handle_line(
          %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"burl_shader_set","arguments":{"name":"diamond","source":#{SPINNING_DIAMOND.to_json}}}}))
        read = protocol.handle_line(
          %({"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"burl_shader_list","arguments":{"name":"diamond"}}})).not_nil!
        payload(read)["shaders"][0]["source"].should eq(SPINNING_DIAMOND)
      end
    end

    it "emits every tool's input schema as compact single-line JSON" do
      with_protocol do |protocol|
        # The other half of the fix above, asserted where it is produced
        # rather than only where it is framed: `Tools::Definition`
        # round-trips each literal through the parser at construction, so
        # a schema cannot be added in a shape that would break the
        # transport.
        response = protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/list"})).not_nil!
        schemas = JSON.parse(response)["result"]["tools"].as_a.map { |t| t["inputSchema"] }
        schemas.size.should eq(Burl::MCP::Tools::DEFINITIONS.size)
        Burl::MCP::Tools::DEFINITIONS.each do |definition|
          definition.input_schema.should_not contain('\n')
          # Parseable, so the round trip cannot have mangled it.
          JSON.parse(definition.input_schema)["type"].should eq("object")
        end
      end
    end
  end

  describe "the handshake" do
    it "answers server/discover with MethodNotFound so the client falls back" do
      with_protocol do |protocol|
        # This is the branch that makes the connection happen at all: a
        # dual-era client probes `server/discover` first and only falls
        # back to the legacy handshake when the probe fails to validate.
        # `-32601` specifically -- a client swallows MethodNotFound
        # silently and surfaces every other code as an error.
        response = JSON.parse(protocol.handle_line(%({"jsonrpc":"2.0","id":0,"method":"server/discover"})).not_nil!)
        response["error"]["code"].should eq(Burl::MCP::Protocol::METHOD_NOT_FOUND)
      end
    end

    it "echoes back a protocol version it supports" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line(
          %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}})).not_nil!)
        response["result"]["protocolVersion"].should eq("2024-11-05")
      end
    end

    it "answers with its own version when asked for one it does not speak" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line(
          %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2026-07-28"}})).not_nil!)
        response["result"]["protocolVersion"].should eq(Burl::MCP::Protocol::VERSION)
      end
    end

    it "declares tools and nothing else" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}})).not_nil!)
        capabilities = response["result"]["capabilities"].as_h
        # Declaring a capability with nothing behind it is worse than
        # useless: a client gates `resources/list`/`prompts/list` on the
        # declaration and produces a specific "advertises X but does not
        # implement it" diagnostic when the call then fails. And
        # `listChanged` would be a promise to send a notification this
        # server has no way to generate -- the tool table is a constant.
        capabilities.keys.should eq(["tools"])
        capabilities["tools"].as_h.should be_empty
      end
    end

    it "answers ping with an empty result" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line(%({"jsonrpc":"2.0","id":2,"method":"ping"})).not_nil!)
        response["result"].as_h.should be_empty
      end
    end

    it "lists every tool with a parseable input schema" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/list"})).not_nil!)
        tools = response["result"]["tools"].as_a
        tools.map { |t| t["name"].as_s }.should contain("burl_note_create")
        # The schemas are written as raw JSON literals and passed
        # straight through the builder rather than parsed and re-emitted,
        # so nothing else would catch a typo in one of them.
        tools.each do |tool|
          tool["inputSchema"]["type"].should eq("object")
          tool["title"].as_s.should_not be_empty
          tool["description"].as_s.should_not be_empty
        end
      end
    end
  end

  describe "the two error channels" do
    it "reports an unknown tool as a protocol error" do
      with_protocol do |protocol|
        # A name that was never in `tools/list` is a client bug, not
        # something a model can act on -- so it goes back where the model
        # will never see it.
        response = JSON.parse(protocol.handle_line(
          %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"burl_nope","arguments":{}}})).not_nil!)
        response["error"]["code"].should eq(Burl::MCP::Protocol::INVALID_PARAMS)
      end
    end

    it "reports a failing tool as a successful result with isError" do
      with_protocol do |protocol|
        # The distinction this whole design turns on. A missing note is
        # something the model can recover from by calling again
        # differently, and `isError` is the *only* channel whose text
        # reaches it. A JSON-RPC error here would hide the failure from
        # the one party able to fix it.
        response = JSON.parse(protocol.handle_line(
          %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"burl_note_read","arguments":{"id":404}}})).not_nil!)
        response["error"]?.should be_nil
        response["result"]["isError"].should be_true
        response["result"]["content"][0]["text"].as_s.should contain("404")
      end
    end
  end
end

describe Burl::MCP::Server do
  it "runs a whole session over a pair of pipes and stops at EOF" do
    with_tools do |tools|
      input = IO::Memory.new(
        %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n) +
        %({"jsonrpc":"2.0","method":"notifications/initialized"}\n) +
        %({"jsonrpc":"2.0","id":2,"method":"ping"}\n)
      )
      output = IO::Memory.new
      Burl::MCP::Server.new(Burl::MCP::Protocol.new(tools), input, output).run

      lines = output.to_s.lines
      # Two requests, one notification, two lines out. The notification
      # producing no line is the whole point of counting them.
      lines.size.should eq(2)
      lines.each { |line| JSON.parse(line)["jsonrpc"].should eq("2.0") }
      # `run` returning at all is the EOF rule: the client closing the
      # pipe is the only graceful-shutdown signal there is.
    end
  end
end

describe Burl::MCP::Tools do
  describe "reads" do
    it "searches by full text, regexp and title" do
      with_tools do |tools, notes|
        notes.create(nil, "Storage engine", body: "SQLite with a lean tail")
        notes.create(nil, "Reading list", body: "Godel Escher Bach")

        payload_of = ->(json : String) { JSON.parse(tools.call("burl_search", args(json))) }

        text = payload_of.call(%({"query":"lean"}))
        text["results"].as_a.map { |r| r["title"] }.should eq(["Storage engine"])

        regexp = payload_of.call(%({"query":"G.del","mode":"regexp"}))
        regexp["results"].as_a.map { |r| r["title"] }.should eq(["Reading list"])

        titles = payload_of.call(%({"query":"engine","mode":"titles"}))
        titles["results"].as_a.map { |r| r["title"] }.should eq(["Storage engine"])
      end
    end

    it "refuses a search mode it does not have" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::ToolFailure, /mode must be/) do
          tools.call("burl_search", args(%({"query":"x","mode":"semantic"})))
        end
      end
    end

    it "leaves bodies out of a tree listing and puts them in a read" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root", body: "root body")
        notes.create(root.id, "Child", body: "child body")

        tree = JSON.parse(tools.call("burl_tree", args("{}")))
        tree["count"].should eq(2)
        # Orientation, not prose: a whole knowledge base's bodies
        # arriving as one tool result is both enormous and the wrong
        # granularity.
        tree["notes"].as_a.each { |note| note.as_h.has_key?("body").should be_false }

        read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{root.id}}))))
        read["body"].should eq("root body")
      end
    end

    it "scopes a tree listing to a subtree" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root")
        child = notes.create(root.id, "Child")
        notes.create(child.id, "Grandchild")
        notes.create(nil, "Elsewhere")

        scoped = JSON.parse(tools.call("burl_tree", args(%({"id":#{root.id}}))))
        scoped["notes"].as_a.map { |n| n["title"] }.should eq(["Root", "Child", "Grandchild"])

        shallow = JSON.parse(tools.call("burl_tree", args(%({"id":#{root.id},"depth":1}))))
        shallow["notes"].as_a.map { |n| n["title"] }.should eq(["Root", "Child"])
      end
    end

    it "reports links in both directions and the path to a note" do
      with_tools do |tools, notes|
        # Written in the order people actually write in -- mention it,
        # then make it -- so this also exercises `resync_referrers!`.
        ideas = notes.create(nil, "Ideas", body: "see [[Reading list]]")
        reading = notes.create(ideas.id, "Reading list")

        back = JSON.parse(tools.call("burl_backlinks", args(%({"id":#{reading.id}}))))
        back["notes"].as_a.map { |n| n["title"] }.should eq(["Ideas"])

        out = JSON.parse(tools.call("burl_links_out", args(%({"id":#{ideas.id}}))))
        out["notes"].as_a.map { |n| n["title"] }.should eq(["Reading list"])

        # Breadcrumbs, root first and including the note itself -- which
        # is what makes the result usable as a path rather than needing
        # the caller to append the note it just asked about.
        path = JSON.parse(tools.call("burl_ancestors", args(%({"id":#{reading.id}}))))
        path["notes"].as_a.map { |n| n["title"] }.should eq(["Ideas", "Reading list"])
      end
    end
  end

  describe "writes" do
    it "creates a note whose body links resolve immediately" do
      with_tools do |tools, notes|
        target = notes.create(nil, "Target")
        created = JSON.parse(tools.call("burl_note_create",
          args(%({"title":"Source","body":"go to [[Target]]"}))))
        notes.backlinks(target.id).map(&.title).should eq(["Source"])
        created["format"].should eq("markdown")
      end
    end

    it "appends with exactly one blank line, and does not drift on repeat" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Log", body: "first")
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"second"})))
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"third"})))
        # A single `\n` would be a markdown soft break, gluing the new
        # paragraph onto the last sentence of the old one; absorbing the
        # existing trailing newlines is what stops the gap widening on
        # every append.
        notes.find(note.id).not_nil!.body.should eq("first\n\nsecond\n\nthird")
      end
    end

    it "appends to an empty note without a leading blank line" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Empty")
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"first"})))
        notes.find(note.id).not_nil!.body.should eq("first")
      end
    end

    it "places a moved note after a named sibling" do
      with_tools do |tools, notes|
        parent = notes.create(nil, "Parent")
        first = notes.create(parent.id, "First")
        notes.create(parent.id, "Second")
        loose = notes.create(nil, "Loose")

        tools.call("burl_note_move", args(%({"id":#{loose.id},"parent_id":#{parent.id},"after_id":#{first.id}})))
        notes.children(parent.id).map(&.title).should eq(["First", "Loose", "Second"])
      end
    end

    it "appends as the last child when no sibling is named" do
      with_tools do |tools, notes|
        parent = notes.create(nil, "Parent")
        notes.create(parent.id, "First")
        loose = notes.create(nil, "Loose")

        tools.call("burl_note_move", args(%({"id":#{loose.id},"parent_id":#{parent.id}})))
        notes.children(parent.id).map(&.title).should eq(["First", "Loose"])
      end
    end

    it "moves a note to the root when parent_id is omitted" do
      with_tools do |tools, notes|
        parent = notes.create(nil, "Parent")
        child = notes.create(parent.id, "Child")

        tools.call("burl_note_move", args(%({"id":#{child.id}})))
        notes.find(child.id).not_nil!.parent_id.should be_nil
      end
    end

    it "refuses a move that would make a cycle" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root")
        child = notes.create(root.id, "Child")
        # Raised rather than caught, so it reaches the model as an
        # `isError` result -- precisely the case where it can pick a
        # different parent and try again.
        expect_raises(Burl::Notes::CycleError) do
          tools.call("burl_note_move", args(%({"id":#{root.id},"parent_id":#{child.id}})))
        end
      end
    end

    it "refuses an after_id that is not a sibling" do
      with_tools do |tools, notes|
        parent = notes.create(nil, "Parent")
        notes.create(parent.id, "Child")
        stranger = notes.create(nil, "Stranger")
        loose = notes.create(nil, "Loose")

        expect_raises(Burl::MCP::Tools::ToolFailure, /not a child/) do
          tools.call("burl_note_move", args(%({"id":#{loose.id},"parent_id":#{parent.id},"after_id":#{stranger.id}})))
        end
      end
    end

    it "keeps rich-text styling across a format switch" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Styled", body: "hello world", format: "richtext")
        notes.set_rich_spans(note.id, %([{"from":0,"to":5,"bold":true}]))

        tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"plain"})))
        tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"richtext"})))
        # Spans are offsets over `body` and a format switch rewrites no
        # body text, so the round trip has to be lossless.
        notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":0,"to":5,"bold":true}]))
      end
    end

    it "refuses a format the schema would reject" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Note")
        expect_raises(Burl::MCP::Tools::ToolFailure, /format must be one of/) do
          tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"orgmode"})))
        end
      end
    end
  end

  describe "delete and restore" do
    it "round-trips a whole subtree, links in both directions included" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root", body: "down to [[Leaf]]")
        child = notes.create(root.id, "Child", body: "styled", format: "richtext")
        notes.set_rich_spans(child.id, %([{"from":0,"to":6,"bold":true}]))
        leaf = notes.create(child.id, "Leaf")
        outsider = notes.create(nil, "Outsider", body: "up to [[Root]]")

        deleted = JSON.parse(tools.call("burl_note_delete", args(%({"id":#{root.id}}))))
        deleted["deleted"].should eq(3)
        notes.all.map(&.title).should eq(["Outsider"])

        # The payload straight back in, exactly as it came out -- this is
        # the only undo on this side of the app.
        restore_args = JSON.parse(%({"notes":#{deleted["notes"].to_json}}))
        restored = JSON.parse(tools.call("burl_note_restore", restore_args))
        restored["restored"].should eq(3)

        # Ids, structure, bodies and styling all survive...
        #
        # The body comes back bound: creating `Leaf` wrote its stable id
        # into the link that had been waiting for it (ticket #43), and
        # `#restore` reinserts the note with the *same* stable id, so
        # this is a link that re-resolves exactly rather than by finding
        # something called Leaf again.
        notes.find(root.id).not_nil!.body.should eq("down to [[Leaf::#{leaf.stable_id}]]")
        notes.find(child.id).not_nil!.parent_id.should eq(root.id)
        notes.find(child.id).not_nil!.rich_spans.should eq(%([{"from":0,"to":6,"bold":true}]))
        notes.find(leaf.id).not_nil!.parent_id.should eq(child.id)

        # ...and so do both directions of D7's links, which is the half a
        # captured-rows fix would have missed: the incoming one lives in
        # *another* note's body and was never captured at all.
        notes.links_out(root.id).map(&.title).should eq(["Leaf"])
        notes.backlinks(root.id).map(&.title).should eq(["Outsider"])
      end
    end

    it "gives the blocks back too, so the notes come back as the same notes" do
      # Ticket #40's half of the same argument `stable_id` already makes
      # above. A note's blocks carry the identities its content hash is
      # built from, so a restore that re-split the body would hand the
      # text back under new line ids -- and every peer would read the undo
      # as every line having been deleted and retyped. The payload is the
      # only undo on this side, so the payload carries them.
      with_tools do |tools, notes|
        note = notes.create(nil, "Doomed", body: "first line\nsecond line\n\nfourth")
        before_ids = notes.blocks.of(note.id).map(&.stable_id)
        before_root = notes.merkle.root_hash

        deleted = JSON.parse(tools.call("burl_note_delete", args(%({"id":#{note.id}}))))
        deleted["blocks"].as_a.size.should eq(4)

        restore_args = JSON.parse(
          %({"notes":#{deleted["notes"].to_json},"blocks":#{deleted["blocks"].to_json}}))
        tools.call("burl_note_restore", restore_args)

        notes.find(note.id).not_nil!.body.should eq("first line\nsecond line\n\nfourth")
        notes.blocks.of(note.id).map(&.stable_id).should eq(before_ids)
        notes.merkle.root_hash.should eq(before_root)
      end
    end

    it "still restores the text when an older client sends no blocks" do
      # The fallback is tolerated for the reason `#note_from`'s field
      # fallbacks are: this is an undo, and a payload missing something
      # should still give the words back. What it cannot give back is the
      # identities, and that is the honest cost rather than a bug.
      with_tools do |tools, notes|
        note = notes.create(nil, "Doomed", body: "one\ntwo")
        before_ids = notes.blocks.of(note.id).map(&.stable_id)

        deleted = JSON.parse(tools.call("burl_note_delete", args(%({"id":#{note.id}}))))
        tools.call("burl_note_restore", JSON.parse(%({"notes":#{deleted["notes"].to_json}})))

        notes.find(note.id).not_nil!.body.should eq("one\ntwo")
        (notes.blocks.of(note.id).map(&.stable_id) & before_ids).should be_empty
      end
    end
  end

  describe "shaders" do
    it "creates on a new name and replaces on an existing one" do
      with_tools do |tools|
        created = JSON.parse(tools.call("burl_shader_set",
          args(%({"name":"diamond","source":#{SPINNING_DIAMOND.to_json}}))))
        created["created"].should be_true

        # Create-or-update rather than a refusal, because iterating on a
        # shader *is* writing the same name repeatedly, and the only
        # alternative spelling -- delete then create -- is two writes,
        # two saves, two trust-digest changes and a window with no
        # shader in the file at all.
        again = JSON.parse(tools.call("burl_shader_set",
          args(%({"name":"diamond","source":"#version 330\\nvoid main() {}"}))))
        again["created"].should be_false
        again["content_hash"].should_not eq(created["content_hash"])
      end
    end

    it "stores GLSL exactly as given, validating nothing" do
      with_tools do |tools, notes, db|
        # There is no GL context in this process and there never will be,
        # so the only judge of a shader is a real compile on a real
        # driver -- whose verdict depends on that driver. A source this
        # machine would reject still has to round-trip untouched for the
        # machine that wrote it (shader.cr, schema.sql).
        tools.call("burl_shader_set", args(%({"name":"nonsense","source":"not glsl at all"})))
        Burl::Shaders.new(db.db).find("nonsense").not_nil!.source.should eq("not glsl at all")
      end
    end

    it "leaves sources out of a listing and puts them in a named read" do
      with_tools do |tools, notes, db|
        Burl::Shaders.new(db.db).create("diamond", SPINNING_DIAMOND)
        Burl::Shaders.new(db.db).create("bullet", "#version 330\nvoid main() {}")

        listed = JSON.parse(tools.call("burl_shader_list", args("{}")))
        listed["count"].should eq(2)
        # Orientation, not programs: `burl_tree`'s argument one level
        # over, and sharper -- a shader is a whole GLSL program and a
        # file's entire library as one tool result is the wrong
        # granularity for "what is in here".
        listed["shaders"].as_a.each { |s| s.as_h.has_key?("source").should be_false }
        listed["shaders"].as_a.map { |s| s["name"] }.should eq(["bullet", "diamond"])

        one = JSON.parse(tools.call("burl_shader_list", args(%({"name":"diamond"}))))
        one["shaders"].as_a.size.should eq(1)
        one["shaders"][0]["source"].should eq(SPINNING_DIAMOND)
      end
    end

    it "counts the notes wearing a shader" do
      with_tools do |tools, notes, db|
        Burl::Shaders.new(db.db).create("diamond", SPINNING_DIAMOND)
        wearing = notes.create(nil, "Wearing one")
        notes.create(nil, "Wearing none")
        notes.set_icon(wearing.id, "shader:diamond")

        listed = JSON.parse(tools.call("burl_shader_list", args("{}")))
        listed["shaders"][0]["used_by"].should eq(1)
      end
    end

    it "deletes without touching a single note, and hands back the undo" do
      with_tools do |tools, notes, db|
        Burl::Shaders.new(db.db).create("diamond", SPINNING_DIAMOND)
        wearing = notes.create(nil, "Wearing one")
        notes.set_icon(wearing.id, "shader:diamond")
        before_root = notes.merkle.root_hash

        deleted = JSON.parse(tools.call("burl_shader_delete", args(%({"name":"diamond"}))))
        deleted["used_by"].should eq(1)
        deleted["source"].should eq(SPINNING_DIAMOND)
        Burl::Shaders.new(db.db).find("diamond").should be_nil

        # The whole reason `notes.icon` carries no foreign key: the icon
        # is left exactly as it was, so not one note is rewritten and not
        # one note's hash moves. A cascade would surface on the next sync
        # as an edit nobody made.
        notes.find(wearing.id).not_nil!.icon.should eq("shader:diamond")
        notes.merkle.root_hash.should eq(before_root)

        # And the payload is the undo, which here restores the icons too:
        # putting the source back under the same name is all it takes.
        tools.call("burl_shader_set", args(%({"name":"diamond","source":#{deleted["source"].to_json}})))
        Burl::Shaders.new(db.db).find("diamond").not_nil!.source.should eq(SPINNING_DIAMOND)
      end
    end

    it "refuses to read or delete a shader that is not here" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::ToolFailure, /No shader named/) do
          tools.call("burl_shader_list", args(%({"name":"absent"})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /No shader named/) do
          tools.call("burl_shader_delete", args(%({"name":"absent"})))
        end
      end
    end

    it "saves the file after writing a shader" do
      with_tools do |tools, notes, db|
        # The shader tools are in `MUTATING` for the same reason every
        # note write is: with WAL auto-checkpointing off (ADR-0015), a
        # write that only reached SQLite leaves the committed rows in the
        # `-wal` sidecar rather than in the one portable file ADR-0010
        # promises -- and a shader that is not in the `.burl` is a shader
        # that does not travel with it, which is the whole of ADR-0023 §1.
        tools.call("burl_shader_set", args(%({"name":"diamond","source":#{SPINNING_DIAMOND.to_json}})))
        reopened = Burl::Database.open(db.path)
        begin
          Burl::Shaders.new(reopened.db).find("diamond").not_nil!.source.should eq(SPINNING_DIAMOND)
        ensure
          reopened.close
        end
      end
    end
  end

  describe "arguments" do
    it "names the argument it is missing" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::ToolFailure, /Missing required argument: title/) do
          tools.call("burl_note_create", args("{}"))
        end
      end
    end

    it "rejects an argument of the wrong type" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::ToolFailure, /id must be an integer/) do
          tools.call("burl_note_read", args(%({"id":"twelve"})))
        end
      end
    end

    it "treats an explicit null as absent" do
      with_tools do |tools|
        # A client that spells "no parent" as `"parent_id": null` means
        # the same thing as one that omits the key, and a root note is
        # the correct answer to both.
        created = JSON.parse(tools.call("burl_note_create", args(%({"title":"Root","parent_id":null}))))
        created["parent_id"].raw.should be_nil
      end
    end

    it "refuses an unknown tool name" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::UnknownTool) { tools.call("burl_nope", args("{}")) }
      end
    end
  end

  it "leaves the .burl complete and self-contained after every mutating call" do
    with_tools do |tools, notes, db|
      tools.call("burl_note_create", args(%({"title":"Written"})))
      # The property the per-call save buys: the moment a tool returns,
      # the file on disk is the whole database, not a database plus a
      # `-wal` sidecar holding rows it does not have. ADR-0010's single
      # portable file, and ADR-0011's derived tail, both restated as one
      # assertion.
      #
      # *Empty*, not absent: `wal_checkpoint(TRUNCATE)` truncates the WAL
      # to nothing but SQLite keeps the file itself around until the last
      # connection closes, and `#save` runs on a database that is still
      # open. Zero bytes is the real claim -- no committed row lives
      # outside the `.burl`.
      wal = "#{db.path}-wal"
      File.size(wal).should eq(0) if File.exists?(wal)
      reopened = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(reopened.db).all.map(&.title).should eq(["Written"])
      ensure
        reopened.close
      end
    end
  end
end

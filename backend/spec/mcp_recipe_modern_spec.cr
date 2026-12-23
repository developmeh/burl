require "./spec_helper"
require "./support/recipe_modern"

# Note 2955, slice 3: protocol 2026-07-28, spoken only with `--recipes`,
# beside the old handshake.

describe "burl-mcp --recipes, protocol 2026-07-28" do
  it "answers server/discover with what it is and can do" do
    with_wire do |_, _, tools|
      result = modern_result(modern_protocol(tools), "server/discover")
      result["resultType"].should eq("complete")
      result["supportedVersions"].as_a.map(&.as_s).should eq([MODERN])
      result["capabilities"].should eq(JSON.parse(
        %({"tools":{"listChanged":true},"resources":{},"extensions":{"io.modelcontextprotocol/skills":{}}})))
      result["_meta"]["io.modelcontextprotocol/serverInfo"]["name"].should eq("burl")
      result["instructions"].as_s.should contain("burl_recipe_run")
      result["ttlMs"].should eq(0)
      result["cacheScope"].should eq("private")
    end
  end

  it "lists the same tools as the old handshake, as a complete result" do
    with_wire do |_, _, tools|
      protocol = modern_protocol(tools)
      old = JSON.parse(protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/list"})).not_nil!)["result"]
      modern = modern_result(protocol, "tools/list")
      modern["tools"].should eq(old["tools"])
      modern["resultType"].should eq("complete")
      modern["ttlMs"].should eq(0)
      modern["cacheScope"].should eq("private")
      old.as_h.keys.should eq(["tools"])
    end
  end

  it "marks every tool result complete, a failed one too, and no old one" do
    with_wire do |_, _, tools|
      protocol = modern_protocol(tools)
      call = %({"name":"burl_recipe_run","arguments":{"recipe":"Recipe: r\\n  Frob"}})
      result = modern_result(protocol, "tools/call", call)
      result["resultType"].should eq("complete")
      result["isError"].as_bool.should be_true
      old = protocol.handle_line(%({"jsonrpc":"2.0","id":2,"method":"tools/call","params":#{call}})).not_nil!
      JSON.parse(old)["result"]["resultType"]?.should be_nil
    end
  end

  it "keeps today's handshake for a client that sends initialize" do
    with_wire do |_, _, tools|
      request = %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}})
      result = JSON.parse(modern_protocol(tools).handle_line(request).not_nil!)["result"]
      result.as_h.keys.should eq(["protocolVersion", "capabilities", "serverInfo", "instructions"])
      result["capabilities"].should eq(JSON.parse(%({"tools":{"listChanged":true}})))
    end
  end

  # A legacy client may send `_meta` of its own, such as a progress token.
  it "takes a request for old when its _meta names no protocol version" do
    with_wire do |_, _, tools|
      line = %({"jsonrpc":"2.0","id":1,"method":"ping","params":{"_meta":{"progressToken":1}}})
      JSON.parse(modern_protocol(tools).handle_line(line).not_nil!)["result"].should eq(JSON.parse("{}"))
    end
  end

  it "does not have the methods the revision removed" do
    with_wire do |_, _, tools|
      protocol = modern_protocol(tools)
      {"initialize", "ping", "logging/setLevel", "resources/subscribe"}.each do |method|
        modern_ask(protocol, method)["error"]["code"].should eq(-32601)
      end
    end
  end

  it "names the version it speaks when asked for another" do
    with_wire do |_, _, tools|
      error = modern_ask(modern_protocol(tools), "tools/list", meta: modern_meta("1900-01-01"))["error"]
      error["code"].should eq(-32022)
      error["data"].should eq(JSON.parse(%({"supported":["#{MODERN}"],"requested":"1900-01-01"})))
    end
  end

  it "rejects a request that names a version and no client capabilities" do
    with_wire do |_, _, tools|
      meta = modern_meta
      meta.delete("io.modelcontextprotocol/clientCapabilities")
      modern_ask(modern_protocol(tools), "tools/list", meta: meta)["error"]["code"].should eq(-32602)
    end
  end

  # security-coordinator: capped, escaped as the log does, never the writer.
  it "names the client in the note log, scrubbed and capped" do
    with_wire do |_, _, tools|
      before = Burl::NoteLog.by
      begin
        Burl::NoteLog.by = "mcp"
        name = "a\u001b[31m\n" + "b" * 10_000
        modern_ask(modern_protocol(tools), "tools/list", meta: modern_meta(client: name))
        by = Burl::NoteLog.by.not_nil!
        by.should start_with("mcp:a")
        by.size.should be <= 204
        by.each_char.any?(&.control?).should be_false
      ensure
        Burl::NoteLog.by = before
      end
    end
  end

  it "names nobody when this process has not said it is an agent" do
    with_wire do |_, _, tools|
      before = Burl::NoteLog.by
      begin
        Burl::NoteLog.by = nil
        modern_ask(modern_protocol(tools), "tools/list")
        Burl::NoteLog.by.should be_nil
      ensure
        Burl::NoteLog.by = before
      end
    end
  end
end

describe "burl-mcp without --recipes, asked in protocol 2026-07-28" do
  it "does not have server/discover, and answers the rest as it does today" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      protocol = modern_protocol(Burl::MCP::Tools.new(notes, db))
      error = modern_ask(protocol, "server/discover")["error"]
      error.should eq(JSON.parse(%({"code":-32601,"message":"Unknown method: server/discover"})))
      {"skills/list", "resources/list", "resources/read", "subscriptions/listen"}.each do |method|
        modern_ask(protocol, method)["error"]["code"].should eq(-32601)
      end
      plain = protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/list"}))
      protocol.handle_line(modern_line("tools/list")).should eq(plain)
    end
  end
end

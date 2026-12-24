require "./spec_helper"
require "./support/recipe_modern"

# Note 2955, slice 3: `subscriptions/listen`, and what the build that takes
# a session over owes a client that listens.

private WANTS_TOOLS = %({"notifications":{"toolsListChanged":true,"resourcesListChanged":true,"resourceSubscriptions":["file:///etc/passwd"]}})

private def listen(protocol : Burl::MCP::Protocol, id : String, params : String = WANTS_TOOLS) : JSON::Any?
  protocol.handle_line(modern_line("subscriptions/listen", params, id: id)).try { |line| JSON.parse(line) }
end

private def cancel(protocol : Burl::MCP::Protocol, id : String) : String?
  protocol.handle_line(%({"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":#{id}}}))
end

private def told(protocol : Burl::MCP::Protocol) : Array(JSON::Any)
  protocol.list_changed_lines.map { |line| JSON.parse(line) }
end

describe "burl-mcp --recipes, subscriptions/listen" do
  it "acknowledges what it will send, and nothing it will not" do
    with_wire do |_, _, tools|
      answer = listen(modern_protocol(tools), %("listen:0")).not_nil!
      answer.should eq(JSON.parse(%({"jsonrpc":"2.0","method":"notifications/subscriptions/acknowledged",) +
                                  %("params":{"_meta":{"io.modelcontextprotocol/subscriptionId":"listen:0"},) +
                                  %("notifications":{"toolsListChanged":true}}})))
    end
  end

  it "tells each listener of new tools under its own id, of the id's own type" do
    with_wire do |_, _, tools|
      protocol = modern_protocol(tools)
      listen(protocol, %("a"))
      listen(protocol, "7")
      told(protocol).map(&.["method"].as_s).uniq.should eq(["notifications/tools/list_changed"])
      told(protocol).map(&.["params"]["_meta"]["io.modelcontextprotocol/subscriptionId"].raw)
        .should eq(["a", 7_i64])
    end
  end

  it "tells nobody who asked for no tool changes" do
    with_wire do |_, _, tools|
      protocol = modern_protocol(tools)
      listen(protocol, "1", %({"notifications":{"resourcesListChanged":true}}))
      told(protocol).should be_empty
    end
  end

  it "stops telling a listener that cancelled, and answers the cancel with nothing" do
    with_wire do |_, _, tools|
      protocol = modern_protocol(tools)
      listen(protocol, %("a"))
      cancel(protocol, %("a")).should be_nil
      told(protocol).should be_empty
    end
  end

  # security-coordinator: a small fixed number at once.
  it "holds four listeners and no fifth, until one cancels" do
    with_wire do |_, _, tools|
      protocol = modern_protocol(tools)
      (1..4).each { |i| listen(protocol, i.to_s).not_nil!["method"]?.should_not be_nil }
      listen(protocol, "5").not_nil!["error"]?.should_not be_nil
      told(protocol).size.should eq(4)
      cancel(protocol, "1")
      listen(protocol, "5").not_nil!["method"]?.should_not be_nil
    end
  end

  # An id is kept and written back in every notice, so it has a bound.
  it "does not keep an id longer than 200 bytes, or one that is no string or integer" do
    with_wire do |_, _, tools|
      protocol = modern_protocol(tools)
      {("x" * 201).to_json, "[1]", %({"a":1}), "1.5"}.each do |id|
        listen(protocol, id).not_nil!["error"]?.should_not be_nil
      end
      told(protocol).should be_empty
    end
  end

  # What the handover carries, so the newer build can tell them.
  it "hands its listeners to the build that takes over" do
    with_wire do |_, _, tools|
      old = modern_protocol(tools)
      listen(old, %("a"))
      carry = Burl::MCP::Carry.new("1", "launch_path", "c", nil, [] of Burl::MCP::Carry::Ask,
        false, old.listed_digest, Bytes.empty, listens: old.listens)
      back = Burl::MCP::Carry.from_json(carry.to_json)
      successor = modern_protocol(tools)
      successor.restore(back.protocol_version, back.client_name, back.tools_digest, "took over",
        listens: back.listens)
      told(successor).map(&.["params"]["_meta"]["io.modelcontextprotocol/subscriptionId"].raw).should eq(["a"])
    end
  end

  # The carry is a file: what it holds is held to `listen`'s own rules.
  it "takes from a handover only ids it would have kept, and four of them" do
    with_wire do |_, _, tools|
      successor = modern_protocol(tools)
      ids = JSON.parse([("x" * 201), [1], {"a" => 1}, 1.5, "a", 2, "c", 4, "e", 6].to_json).as_a
      successor.restore(nil, nil, nil, "took over", listens: ids)
      told(successor).map(&.["params"]["_meta"]["io.modelcontextprotocol/subscriptionId"].raw)
        .should eq(["a", 2_i64, "c", 4_i64])
    end
  end

  it "tells a client of the old handshake as it does today" do
    with_wire do |_, _, tools|
      protocol = modern_protocol(tools)
      protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}))
      protocol.list_changed_lines.should eq([Burl::MCP::Protocol::LIST_CHANGED])
    end
  end
end

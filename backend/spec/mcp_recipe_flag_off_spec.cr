require "./spec_helper"
require "../src/burl/mcp"

# Note 2872, Paul, 2026-12-23: "isn't enabled for the MCP unless started
# with a flag". Without `--recipes`, burl-mcp answers byte for byte as it
# did before the flag existed.
#
# This file uses only what existed before the flag, so the answers in
# fixtures/mcp_flag_off/ are recorded from the build without it:
#
#     BURL_RECORD_MCP_GOLDENS=1 crystal spec spec/mcp_recipe_flag_off_spec.cr
#
# A later change that moves `tools/list` or the instructions on purpose
# records them again, and its diff shows what moved.

private GOLDENS = "#{__DIR__}/fixtures/mcp_flag_off"

private def golden(name : String, request : String) : Nil
  with_test_db do |db|
    tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
    protocol = Burl::MCP::Protocol.new(tools, server_version: "golden")
    answer = protocol.handle_line(request).not_nil!
    path = "#{GOLDENS}/#{name}.json"
    File.write(path, answer) if ENV["BURL_RECORD_MCP_GOLDENS"]? == "1"
    answer.should eq(File.read(path))
  end
end

describe "burl-mcp without --recipes" do
  before_each { ENV.delete("BURL_GUIDANCE_DENY") }

  it "answers initialize as before, with the same capabilities and instructions" do
    golden("initialize",
      %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}))
  end

  it "lists the same tools" do
    golden("tools_list", %({"jsonrpc":"2.0","id":2,"method":"tools/list"}))
  end

  it "answers server/discover with method not found, as before" do
    golden("server_discover",
      %({"jsonrpc":"2.0","id":3,"method":"server/discover","params":{}}))
  end

  it "has no recipe tool to call" do
    with_test_db do |db|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
      expect_raises(Burl::MCP::Tools::UnknownTool) do
        tools.call("burl_recipe_run", JSON.parse(%({"recipe":"Recipe: r"})))
      end
    end
  end
end

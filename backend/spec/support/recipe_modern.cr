require "./recipe_wire"

# What the specs of protocol 2026-07-28 share (note 2955, slice 3). Each
# request carries its own `_meta`; there is no handshake.

MODERN = "2026-07-28"

def modern_meta(version : String = MODERN, client : String = "claude-code") : Hash(String, JSON::Any)
  JSON.parse({
    "io.modelcontextprotocol/protocolVersion"    => version,
    "io.modelcontextprotocol/clientInfo"         => {"name" => client, "version" => "1"},
    "io.modelcontextprotocol/clientCapabilities" => {} of String => String,
  }.to_json).as_h
end

def modern_line(method : String, params : String = "{}", id : String = "1",
                meta : Hash(String, JSON::Any) = modern_meta) : String
  object = JSON.parse(params).as_h
  object["_meta"] = JSON::Any.new(meta)
  %({"jsonrpc":"2.0","id":#{id},"method":#{method.to_json},"params":#{object.to_json}})
end

def modern_protocol(tools : Burl::MCP::Tools) : Burl::MCP::Protocol
  Burl::MCP::Protocol.new(tools, server_version: "t")
end

def modern_ask(protocol : Burl::MCP::Protocol, method : String, params : String = "{}",
               meta : Hash(String, JSON::Any) = modern_meta) : JSON::Any
  JSON.parse(protocol.handle_line(modern_line(method, params, meta: meta)).not_nil!)
end

def modern_result(protocol : Burl::MCP::Protocol, method : String, params : String = "{}") : JSON::Any
  modern_ask(protocol, method, params)["result"]
end

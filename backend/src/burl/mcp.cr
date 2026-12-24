# Deliberately *not* required from `src/burl.cr`.
#
# `burl.cr` is what `ui/` pulls in as a `path:` shard dependency, and the
# MCP server is of no use to the desktop app — requiring it there would
# put a JSON-RPC dispatcher and a tool table into every `packages.burl-ui`
# build for nothing. `src/mcp.cr` (the `burl-mcp` target) requires both
# this and `burl.cr`; nothing else needs either.
require "./mcp/path_roots"
require "./mcp/protocol"
require "./mcp/modern"
require "./mcp/tools"
require "./mcp/server"
require "./mcp/session_socket"
require "./mcp/replacement_watch"
require "./mcp/open_wait"
require "./mcp/idle_compactor"
require "./mcp/carry"
require "./mcp/line_reader"
require "./mcp/swap"

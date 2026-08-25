# `burl-mcp` — the Model Context Protocol server (ticket #28, ADR-0015).
#
# The second of ADR-0012's "convenience" binaries over the data library,
# and still not a service: MCP's stdio transport means the *client*
# launches this process and talks to it down its own stdin/stdout, so
# there is no port, no socket and nothing listening. One database, named
# on the command line, for the life of the process — the client's config
# (`.mcp.json`) is where a person chooses which `.burl` an assistant can
# reach, which is a decision that belongs there rather than in a tool an
# assistant could call.
require "./burl"
require "./burl/mcp"

# stdout belongs to the protocol and nothing else — the spec is explicit
# that a server MUST NOT write anything there that is not a message, and
# a single stray line silently corrupts the stream for the rest of the
# session. Usage, errors and any future logging go to stderr, which the
# spec blesses and clients capture without reading as failure.
def usage
  STDERR.puts "usage: burl-mcp PATH.burl"
  STDERR.puts
  STDERR.puts "Serves the Model Context Protocol over stdin/stdout against"
  STDERR.puts "an existing burl database. Launched by an MCP client, not by hand."
  exit 1
end

path = ARGV[0]?
usage unless path

unless File.exists?(path)
  STDERR.puts "burl-mcp: no such database: #{path}"
  STDERR.puts "Create one with burl itself, or `burl-backend create #{path}`."
  exit 1
end

database = Burl::Database.open(path)
begin
  tools = Burl::MCP::Tools.new(Burl::Notes.new(database.db), database)
  Burl::MCP::Server.new(Burl::MCP::Protocol.new(tools, server_version: Burl::VERSION)).run
ensure
  # Reached on EOF, which is the ordinary end of a session rather than an
  # exceptional one. Closing here matters more than it looks: with WAL
  # auto-checkpointing off (ADR-0015) an unclosed connection can leave the
  # `-wal` sidecar holding rows the `.burl` itself does not, and every
  # mutating tool has already saved, so this is the last chance to leave
  # the file in the self-contained state ADR-0010 promises.
  database.close
end

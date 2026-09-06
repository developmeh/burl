burl-mcp(1)

# NAME

burl-mcp - Model Context Protocol server for a .burl notes database

# SYNOPSIS

*burl-mcp* _PATH.burl_

# DESCRIPTION

*burl-mcp* (ADR-0015) gives an assistant real tools against a *.burl*
database over the Model Context Protocol -- and is meant to be used
*while burl itself has the same file open*. It is not a service: MCP's
stdio transport means the client launches this process and speaks
JSON-RPC down its own stdin and stdout, so there is no port, no socket,
and no lifecycle beyond the client holding its pipes.

_PATH_ is the one *.burl* this server acts on for as long as it runs,
chosen where the MCP client is configured (its *.mcp.json* or
equivalent) -- a decision that belongs there, not in a tool an assistant
could call. *burl_database_create* is the one tool that writes a
different path, and it deliberately never binds to what it creates:
nothing here changes which database the rest of the tool table acts on.

If _PATH_ does not exist, *burl-mcp* refuses and suggests *burl-backend
create* _PATH_ or opening it in burl itself.

# THE OWNER MAY HAVE IT OPEN TOO

burl supports more than one writer on the same *.burl* at once, and an
assistant through *burl-mcp* is one of them. The owner's burl-ui picks
up a write within a frame. A line an assistant changes while the owner
is also editing it does not silently overwrite -- it is queued as a
marked line in the owner's gutter (see *docs/how-to/resolve-a-write-conflict.md*
in the burl source tree), and the decision between the two versions
always stays with the person looking at the note. No tool here resolves
one; the protocol's own boundary is read-only for exactly this reason --
see *burl-backend*(1)'s *resolve* for the same boundary drawn around
reintegration conflicts instead of write conflicts.

# STDOUT

Nothing but the protocol may ever be written to stdout: one compact
JSON object per line. A single stray line there silently corrupts the
session. Logging goes to stderr, which the protocol blesses and clients
do not read as failure.

# EXIT STATUS

Runs until the client closes its pipes (ordinary end of session) or the
database fails to open. There is no other exit path.

# TOOLS

The tool table itself is not documented here, on purpose -- it changes
too often for a man page to track and an MCP client lists it directly
(*tools/list*). ADR-0015 and its 2026-08-22 amendment record the rules
that hold across whatever tools currently exist: reach without
authorship, and reintegration decisions that never leave the person at
the screen.

# SEE ALSO

*burl-backend*(1), *burl-ui*(1)

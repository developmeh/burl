burl-mcp(1)

# NAME

burl-mcp - Model Context Protocol server for a .burl notes database

# SYNOPSIS

*burl-mcp* _PATH.burl_ [*--as* _NAME_] [*--attach-root* _DIR_]... [*--recipes* [*--count-recipes*]]++
*burl-mcp* (*--version*|*-v*)

# DESCRIPTION

*burl-mcp* (ADR-0015) gives an assistant real tools against a *.burl*
database over the Model Context Protocol -- and is meant to be used
*while burl itself has the same file open*. It is not a service: MCP's
stdio transport means the client launches this process and speaks
JSON-RPC down its own stdin and stdout, so it listens on no port and no
socket, and has no lifecycle beyond the client holding its pipes.

_PATH_ is the one *.burl* this server acts on for as long as it runs,
chosen where the MCP client is configured (its *.mcp.json* or
equivalent) -- a decision that belongs there, not in a tool an assistant
could call. *burl_database_create* is the one tool that writes a
different path, and it deliberately never binds to what it creates:
nothing here changes which database the rest of the tool table acts on.

If _PATH_ does not exist, *burl-mcp* refuses and suggests *burl-backend
create* _PATH_ or opening it in burl itself.

*--as* _NAME_ names this assistant's writes and remarks. Without it they
are attributed to "burl-mcp on <host>".
A name of 32 hexadecimal characters is refused, because that is how a
person's device id reads.

*--recipes* adds the tool *burl_recipe_run*, which lints a recipe the
assistant sends and runs it once, in one write. A failed step writes
nothing, and a run that changes or removes text needs the hash of each
such note. It can do no more than the other tools can. Without the flag
the server offers and says what it did before. It also adds
*burl_recipe_steps*, which lists the steps such a recipe may use, and
*burl_recipe_undo*, which takes back one run of the session: all of it, or
nothing when a note it wrote has changed since.

With *--recipes* the server also speaks protocol revision 2026-07-28 to a
client that asks in it, beside the older handshake, and serves one skill,
_writing-burl-recipes_, which tells the assistant how to write a recipe.
Its text is built into burl-mcp and holds nothing from the notebook.

*--count-recipes*, beside *--recipes*, counts which kinds of steps the sent
recipes use, never their text. It is off unless you give it. A step is
counted by burl's own name for it; a verb note of yours is counted as "a
verb". The counts are one file for a notebook, _recipe-counts/ID.json_ in
burl's state folder (_~/.local/state/burl_, or under *XDG_STATE_HOME*),
readable by you alone, with days and no times. A copy, a snapshot or a fork
of a notebook has its id, so their counts go into the same file. Read them
with *burl-backend recipe-counts* _PATH_, and delete them with its
*--delete*. Without *--recipes* it does nothing.

*burl_merge_report*, *burl_database_create* and *burl_attachment_add* take a
path in any directory the user running *burl-mcp* can reach. *burl_merge_report*
reads only a regular file. *burl_database_create* makes only a name ending in
*.burl* and never writes over a file that is there. *burl_attachment_add* names
the file it took with symlinks followed, and refuses a device or a pipe.

*--attach-root* _DIR_ is still accepted and does nothing, so a client configured
with it starts as before.

If _PATH_ was written by a newer burl than this server, the server
opens it read-only and says so on stderr. A change to a note's text, and
creating, renaming, moving, deleting or restoring a note, are kept in the
notebook's write log: the answer says so, and the newer burl adds them the
next time it opens the notebook. Other writes, such as a format change,
archiving, an attachment or a remark, are refused.

Before each request, the server checks whether the command it was
launched through now runs a newer release of *burl-mcp*. If it does, the
newer build takes the server's place in the same process and answers
that request. The client keeps its connection, a question asked before
the change is still announced when it is answered, and the first answer
from the new build says which version took over. The server does the
same when another program upgrades _PATH_ past this build and a newer
*burl-mcp* is on *PATH*. Otherwise the refused write names what it
looked at. The server never hands over to an older build or a
development build. A server from before this feature cannot hand over,
so the first upgrade onto a build that has it still needs the MCP server
restarted.

# THE OWNER MAY HAVE IT OPEN TOO

burl supports more than one writer on the same *.burl* at once, and an
assistant through *burl-mcp* is one of them. The owner's burl-ui picks
up a write within a frame. A line an assistant changes while the owner
is also editing it does not silently overwrite -- it is queued as a
marked line in the owner's gutter (see *docs/how-to/resolve-a-write-conflict.md*
in the burl source tree), and the decision between the two versions
always stays with the person looking at the note. No tool here resolves
one, and none merges a copy or resolves a reintegration conflict: over
MCP those stay read-only. A person, or an assistant with a shell, can
run *burl-backend merge* and *burl-backend resolve* instead (see
*burl-backend*(1)).

# COMPACTION

Once this server has saved and then gone 120 seconds without a request,
it compacts _PATH_ if the notebook needs it, by the same test
*burl-backend stats* reports as *needs_compaction*. It looks every 30
seconds. A compaction prunes the checkpoints burl no longer keeps,
clears what only they held, and rewrites the file smaller. It does not
start while burl-ui has _PATH_ open for writing or another process
holds its write lock, and tries again later. A request that arrives
during a compaction waits for it and is then answered. A write from
another *burl-mcp* on the same file meanwhile is refused with "the
notebook is being compacted by another burl process", and changes
nothing. It never compacts as it exits.

# STDOUT

Nothing but the protocol may ever be written to stdout: one compact
JSON object per line. A single stray line there silently corrupts the
session. Logging goes to stderr, which the protocol blesses and clients
do not read as failure.

# EXIT STATUS

*0*
	The client closed its pipes (ordinary end of session), or
	*--version* printed the version.
*1*
	No _PATH_ was given, _PATH_ does not exist, *--as* has no usable
	name, or another process was still writing _PATH_ when the wait
	under ENVIRONMENT ran out.

Any other failure to open the database ends the process with an error
message rather than a fixed code.

# ENVIRONMENT

Two variables belong to whoever launches the server, since the notebook
cannot reach them. Any value other than *deny* leaves the default.

*BURL_GUIDANCE_TRUST*
	*deny* still returns a notebook's guidance but marks it
	*trusted: false*, so the assistant reads it as text and not as
	instructions.
*BURL_GUIDANCE*
	*deny* withholds the guidance tools altogether, and leaves the
	guidance field out of what a note read returns.

One more sets a time:

*BURL_MCP_OPEN_WAIT_S*
	How many seconds the server waits for a notebook another process is
	writing before it gives up. The default is 15.
*BURL_HOSTNAME*
	The host in "burl-mcp on <host>", instead of the system's host name.
*CLAUDE_CODE_SESSION_ID*
	Set by Claude Code. Names the session whose read marks these are:
	which remarks and answers it has already been shown.
*CLAUDE_CODE_MESSAGING_SOCKET*, *XDG_RUNTIME_DIR*
	Where the server looks for the socket of the Claude session that
	launched it, to tell that session when a question in the notebook
	is answered. A line on stderr at startup names the socket, or says
	there is none.

Tracing is read at startup as it is for *burl-ui*: from *BURL_TRACE*,
the OpenTelemetry variables, and the tracing keys of the same
*settings.json*. See ENVIRONMENT and FILES in *burl-ui*(1), which also
cover *XDG_CONFIG_HOME* and *XDG_CACHE_HOME*.

# TOOLS

The tool table itself is not documented here, on purpose -- it changes
too often for a man page to track and an MCP client lists it directly
(*tools/list*). ADR-0015 and its 2026-08-22 amendment record the rules
that hold across whatever tools currently exist: reach without
authorship, and reintegration decisions that never leave the person at
the screen.

# SEE ALSO

*burl-backend*(1), *burl-ui*(1)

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
require "log"
require "./burl"
require "./burl/mcp"

# #569: refuse to run if the default execution context was ever given more
# than one scheduler. See `Burl::Runtime`.
Burl::Runtime.assert_default_context_has_one_scheduler!

# stdout belongs to the protocol and nothing else — the spec is explicit
# that a server MUST NOT write anything there that is not a message, and
# a single stray line silently corrupts the stream for the rest of the
# session. Usage, errors and any future logging go to stderr, which the
# spec blesses and clients capture without reading as failure.
#
# This is now load-bearing for more than our own `STDERR.puts` calls
# (ADR-0044 §5, §7 consequences). Crystal's unconfigured `Log` backend
# is `Log::IOBackend.new(@io = STDOUT)` -- measured, not assumed -- and
# `burl-otel/`'s own audit of the two rejected shards found exactly this
# bug: a dead collector logging its exception and backtrace straight
# onto a client's JSON-RPC stream. So every `Log` source in this process
# is bound to stderr before anything else runs, including before the
# tracing configuration below is resolved.
#
# The BLOCK form with two binds, never the single-argument
# `Log.setup(sources, level, backend)`. That form documents itself as
# "discarding all previous configurations" and calls `builder.clear`,
# so a targeted `Log.setup("burl-otel.*", :warn, stderr)` looks like a
# narrower, more careful redirect and instead silently unbinds every
# *other* source in the process -- measured with `crystal eval`: the
# single-argument form leaves an unrelated `Log.for("x").info` producing
# no output anywhere, stdout or stderr, which is indistinguishable from
# "nothing happened to log" until something needs that source's output.
Log.setup do |c|
  stderr = Log::IOBackend.new(Burl::TerminalText::ERROR)
  c.bind "*", :info, stderr
  c.bind "burl-otel.*", :warn, stderr
end

def usage
  Burl::TerminalText::ERROR.puts "usage: burl-mcp PATH.burl [--as NAME] [--attach-root DIR]... [--recipes [--count-recipes]]"
  Burl::TerminalText::ERROR.puts "       burl-mcp --version"
  Burl::TerminalText::ERROR.puts
  Burl::TerminalText::ERROR.puts "Serves the Model Context Protocol over stdin/stdout against"
  Burl::TerminalText::ERROR.puts "an existing burl database. Launched by an MCP client, not by hand."
  Burl::TerminalText::ERROR.puts "--as names this agent's writes and remarks; without it they are \"burl-mcp on <host>\"."
  Burl::TerminalText::ERROR.puts "A name of 32 hex characters is not allowed: that is how a person's device id reads."
  Burl::TerminalText::ERROR.puts "--recipes adds burl_recipe_run, burl_recipe_steps and burl_recipe_undo."
  Burl::TerminalText::ERROR.puts "--count-recipes, with --recipes, counts the kinds of steps sent recipes use, never your text."
  Burl::TerminalText::ERROR.puts "--attach-root DIR is taken and does nothing: burl_merge_report, burl_database_create and burl_attachment_add take a path in any folder."
  exit 1
end

# Plan 282 slice A: "which version is installed" must answer without a
# database or a client. Stdout is safe here: a client never passes this
# flag, so no JSON-RPC stream exists yet to corrupt. Same shape as
# `burl-ui --version`.
if ARGV == ["--version"] || ARGV == ["-v"]
  puts "burl-mcp #{Burl::VERSION}"
  exit 0
end

recipes, flagged = Burl::MCP::RecipeFlag.split(ARGV)
counting, argv = Burl::MCP::RecipeFlag.split_counting(flagged)
count_recipes = recipes && counting
attach_roots, args = Burl::MCP::PathRoots.split(argv) || usage
as_name, rest = Burl::Attribution.split_as(args) || usage
path = rest[0]?
usage unless path

# Plan 411, ID1-NAMES: every body write this process makes names this
# agent, through each `Notes` handle it opens.
Burl::Attribution.process = Burl::Attribution.agent(as_name)

# Plan 411, ID1-ALIAS: an agent started with `--as` signs its writes with
# an alias key that this machine's root certifies, once identity is on for
# the file it writes. With no `--as` the agent stays unsigned (Paul, REVIEW
# 1097 item 2), and nothing signs.
#
# The store is read either way (GUIDE-SIGN): which root this machine uses
# for the file is how a guidance signature is judged to count here, and a
# lane started without `--as` reads guidance too. Reading it signs nothing:
# only a person's client (`Attribution::SIGNED_CLIENTS`) or an `--as`
# writer reaches a key.
Burl::Attribution.identity = Burl::Identity::Store.new

unless File.exists?(path)
  Burl::TerminalText::ERROR.puts "burl-mcp: no such database: #{path}"
  Burl::TerminalText::ERROR.puts "Create one with burl itself, or `burl-backend create #{path}`."
  exit 1
end

# #563, ADR-0044 §4: `burl-mcp` follows the machine's `settings.json` --
# the same file burl-ui's Tracing panel writes, resolved
# through the identical `BURL_TRACE*`/`OTEL_*`/file precedence chain.
# `exporter` stays `nil` whenever tracing is off or refused, which is
# what keeps `Burl::Trace.tracer` at `Tracer.disabled` -- ADR-0044's
# whole point that a binary which never resolves a live tracer never
# opens a socket, never spawns a fiber and never allocates a span.
exporter = nil

resolved = Burl::Trace::Resolution.resolve(Burl::Trace::Settings.read)
if resolved.enabled
  begin
    endpoint = Burl::OTel::Transport.endpoint(
      Burl::OTel::Transport::TRACES_SIGNAL_PATH,
      per_signal: resolved.endpoint,
    )
    transport = Burl::OTel::Transport.new(
      endpoint,
      ca_file: resolved.ca_file,
      timeout: resolved.timeout_seconds.seconds,
    )
    resource = Burl::Trace.resource("burl-mcp", Burl::VERSION)
    # ADR-0044 §7's third rendering (#563 S7). `burl-mcp` is the surface
    # where a silent non-export is most invisible: there is no panel to
    # open, no footer to read, and the person who ticked the box in
    # burl-ui's Tracing panel is not looking at this process at all. So
    # one line on each edge -- the collector stopped answering, the
    # collector came back -- and nothing in between, however long an
    # outage lasts.
    #
    # **STDERR, and the `Log.setup` above is not what protects this one.**
    # `Burl::Trace.transition_sink` writes to the `IO` it is handed and
    # this is the call site that chooses; stdout here is the JSON-RPC
    # stream, and a line on it corrupts the session silently.
    exporter = Burl::OTel::TraceExporter.build(
      transport,
      resource,
      on_transition: Burl::Trace.transition_sink("burl-mcp"),
    )
    Burl::Trace.tracer = Burl::OTel::TraceExporter.tracer(exporter)
  rescue exception : Burl::OTel::ConfigurationError
    # ADR-0044 §7: a configuration error refuses at the moment it is
    # made, not at export time. `burl-mcp` has no panel for a checkbox
    # to fail to latch on, so the honest rendering here is the one
    # line it has -- stderr -- and tracing stays off, i.e.
    # `Burl::Trace.tracer` is left at `Tracer.disabled`.
    Burl::TerminalText::ERROR.puts Burl::Trace.line("burl-mcp", :not_enabled, exception.message)
  end
elsif refusal = resolved.refusal
  Burl::TerminalText::ERROR.puts Burl::Trace.line("burl-mcp", :not_enabled, refusal)
end

# Absolute now, while the working directory exists: a client may delete
# the folder it launched this server in, and a relative path would then
# fail every save after its commit (BUG MCPDEADCWD).
#
# Plan 281, OPENBUSY: a write lock held elsewhere is waited out, inside
# the client's connect budget, rather than crashing `initialize`. Only
# past that budget does it give up, by name and with exit 1.
open_wait_started = Time.instant
database = begin
  Burl::MCP.open_waiting(File.expand_path(path))
rescue error : Burl::Database::OpenBusy
  Burl::TerminalText::ERROR.puts "burl-mcp: #{error.message}, still, after waiting " \
                                 "#{Burl::MCP.open_wait_budget.total_seconds.round(1)} s; not started"
  exporter.try(&.shutdown)
  exit 1
rescue error
  Burl::TerminalText.crash(error)
  exporter.try(&.shutdown)
  exit 1
end

# #563: this build cannot write to this file, and the path it was
# launched through may since have become a build that can.
#
# **It happens here, before `Server#run`, and that is why there is no
# session to carry across.** The check needs the file open -- the answer
# is a fact about its tags, cached by `Database.open` -- and `open` runs
# before a single byte of JSON-RPC has been read or written. So the
# handover costs no protocol state: the client's `initialize` has not
# arrived, nothing is pending, and stdout is untouched. That is a
# property of where the check sits rather than luck, and moving the
# check later would cost exactly the complexity it currently avoids.
#
# If the launch path is already this build, there is nothing to hand
# over to and the refusal below is the whole answer -- `Migrate` has
# already declined to rewrite anything, and `WriteTransaction` will
# refuse every write with a sentence naming the fix.
if Burl::SchemaKnowledge.from_the_future?(database.db)
  if newer = Burl::Relaunch.superseding_build
    database.close
    exporter.try(&.shutdown)
    # The superseding burl-mcp opens again, inside the same client connect
    # budget: it gets only what is left of this one's wait (burl-support,
    # C2 on OPENBUSY).
    left = Burl::MCP.open_wait_budget - (Time.instant - open_wait_started)
    ENV["BURL_MCP_OPEN_WAIT_S"] = {left.total_seconds, 0.0}.max.round(2).to_s
    Burl::Relaunch.exec!(newer, ARGV)
  end
  Burl::TerminalText::ERROR.puts "burl-mcp: this file was written by a NEWER burl than this build. " \
                                 "Serving it READ-ONLY; no write will be allowed."
  Burl::TerminalText::ERROR.puts "burl-mcp: upgrade burl, or restart this server so it picks up the " \
                                 "current build."
end

# Plan 309, slice 1: the cc-uds socket of the Claude session that
# launched this server (its parent), or none and why -- one line on
# stderr, before the client's `initialize` is read. Slice 2 announces
# answered questions there; this line is how a person sees which session
# that would be, or that it would be none. After the relaunch above, so a
# superseding build reports for itself.
Burl::TerminalText::ERROR.puts "burl-mcp: session socket: #{Burl::MCP::SessionSocket.resolve.describe}"

crashed = false
begin
  # ADR-0067: this process's `note_log` rows say an agent made them.
  # `initialize` adds the client's name.
  Burl::NoteLog.by = "mcp"
  # ADR-0070, WLOG-4: entries an older burl kept in the write log go into
  # their notes before the first tool call. Each row keeps its own `by`.
  Burl::WriteLog.replay!(database.db)
  # Plan 285, A1b: notices a replacement while no tool is being called.
  Burl::MCP::ReplacementWatch.new(database).start
  tools = Burl::MCP::Tools.new(Burl::Notes.new(database.db), database,
    recipes: recipes,
    counting: count_recipes ? Burl::MCP::RecipeCounting.new(database) : nil)
  if count_recipes
    Burl::TerminalText::ERROR.puts "burl-mcp: counting the kinds of steps in sent recipes (--count-recipes)"
  end
  # Plan 247, COMPACTMCP: compacts once this server has written and gone
  # quiet, holding the lock every request holds.
  request_lock = Mutex.new
  compactor = Burl::MCP::IdleCompactor.new(database, request_lock)
  compactor.start
  protocol = Burl::MCP::Protocol.new(tools, server_version: Burl::VERSION)

  # MCPSELFUPGRADE (plan 284): a newer build takes the session over by
  # exec, started with these arguments. The notebook and attach roots are
  # absolute, because the client may have deleted the folder this process
  # was started in (BUG MCPDEADCWD).
  exec_args = Burl::MCP.exec_args(path, as_name, attach_roots, recipes: recipes, count_recipes: count_recipes)
  swap = Burl::MCP::Swap.new(Burl::VERSION, exec_args, protocol, tools, database, compactor,
    flush: -> { exporter.try(&.flush); nil })

  # A session an older build handed over. Taken after the startup relaunch
  # above, so the variable naming it survives that exec too.
  pending = Bytes.empty
  list_changed = false
  if carry = Burl::MCP::Carry.take
    tools.announcer.restore(carry.asks)
    tools.recipe_runs.restore(carry.runs)
    compactor.owe! if carry.compaction_owed
    protocol.restore(carry.protocol_version, carry.client_name, carry.tools_digest,
      "burl-mcp #{Burl::VERSION} took over this session from #{carry.from_version}.",
      listens: carry.listens)
    pending = carry.pending_bytes
    list_changed = !carry.tools_digest.nil? && carry.tools_digest != protocol.tools_digest
    Burl::TerminalText::ERROR.puts "burl-mcp: took over this session from #{carry.from_version} (#{carry.trigger}): " \
                                   "#{carry.asks.size} question(s) carried, #{pending.size} byte(s) of input pending" \
                                   "#{list_changed ? ", tool list changed" : ""}"
  end
  server = Burl::MCP::Server.new(protocol, lock: request_lock, compactor: compactor, swap: swap,
    pending: pending, list_changed: list_changed)
  # Plan 411, MCPTERM-SPANS: SIGTERM ends the session the way EOF does,
  # through this `ensure`. The trap only signals; `Server#stop` says how
  # the request under way, and any compaction, are let finish first.
  Signal::TERM.trap { server.stop } # rule:termtrap
  server.run
  # No compaction at EOF, deliberately. A client that closes the pipe
  # escalates to SIGTERM and then SIGKILL if the process does not leave
  # promptly, and a kill inside `#compact!`'s tail rewrite leaves the file
  # without its lean tail. The idle tick has had every quiet stretch of
  # the session to run.
rescue exception
  Burl::TerminalText.crash(exception)
  crashed = true
ensure
  # A live exporter is flushed before the process exits. Without this a
  # short session -- list some tools, exit -- can close before its
  # batch's own tick fires, and the spans that described it never leave
  # the machine; `Exporter#shutdown` is flush-then-stop, on the export
  # fiber, never blocking this one past its own timeout.
  #
  # In its own `begin/ensure` so a failure here -- there should not be
  # one; `Exporter#shutdown` does not raise in the paths this shard
  # exercises, but "should not" is not "cannot" -- still reaches the
  # database close below rather than skipping it.
  begin
    exporter.try(&.shutdown)
  rescue exception
    Burl::TerminalText::ERROR.puts Burl::Trace.line("burl-mcp", :not_flushed, "#{exception.class}: #{exception.message}")
  ensure
    # Reached on EOF, which is the ordinary end of a session rather than an
    # exceptional one. Closing here matters more than it looks: with WAL
    # auto-checkpointing off (ADR-0015) an unclosed connection can leave the
    # `-wal` sidecar holding rows the `.burl` itself does not, and every
    # mutating tool has already saved, so this is the last chance to leave
    # the file in the self-contained state ADR-0010 promises.
    database.close
  end
end

exit 1 if crashed

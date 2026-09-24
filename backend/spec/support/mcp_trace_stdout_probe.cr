# A standalone binary for `mcp_spec.cr`'s ADR-0044 stdout-hygiene reds
# (#563 S4) and its §7 transition-line reds (#563 S7) -- NOT required by
# any spec file, and not itself a spec.
#
# ## Why this has to be a separate process
#
# The property under test is "nothing but protocol lines ever reaches
# THIS PROCESS's real stdout" -- and that cannot be observed from
# inside the same process that is also running the rest of the spec
# suite. `Burl::MCP::Server`'s injected `@output` (an `IO::Memory` the
# other examples in `mcp_spec.cr` pass in) only captures what the
# *protocol layer* writes; a stray write from underneath it -- the
# export fiber, or anything in `burl-otel/` -- goes straight to the
# real `STDOUT` constant and would never touch that buffer at all. A
# test built on the injected `IO::Memory` alone cannot fail on exactly
# the defect ADR-0044 exists to prevent, which is the mistake this file
# is here to not repeat (measured while writing this slice: it does not
# fail when `burl-otel/`'s export-failure path is mutated to add a
# `puts`, because the mutated line goes to the real STDOUT and the
# assertion was reading the wrong IO).
#
# Reopening the spec binary's own real `STDOUT` mid-suite and restoring
# it afterward was tried and abandoned: `IO::FileDescriptor#reopen`
# dup2s onto the SAME fd number, so `STDOUT.dup` (a shallow *object*
# copy, sharing that same fd number) cannot be reopened back to later --
# `self.fd == other.fd` short-circuits the reopen as a no-op, and the
# pipe end that used to be `STDOUT` is never released, which reads as a
# hang on the read end rather than as a clean failure. A genuine second
# file descriptor needs `LibC.dup`/`fcntl(F_DUPFD)`, neither of which
# this platform's `LibC` bindings expose. A subprocess's stdout has none
# of this: `Process.run` gives back a plain, separate pipe with no
# global state to save or restore.
#
# ARGV: `[db_path, endpoint]`. `endpoint` is a full `.../v1/traces` URL,
# or an empty string to leave tracing off (`Burl::Trace.tracer` untouched
# at its `Tracer.disabled` default) -- the same probe covers both
# "tracing enabled against an unreachable collector" and "tracing off",
# so the two are provably driven through identical code up to that one
# argument. stdin is the JSON-RPC session, newline-delimited; stdout
# MUST be nothing but protocol lines out.
require "../../src/burl"
require "../../src/burl/mcp"

db_path = ARGV[0]
endpoint = ARGV[1]?.presence

exporter = nil
if endpoint
  transport = Burl::OTel::Transport.new(URI.parse(endpoint), timeout: 1.second)
  resource = Burl::OTel::Resource.new("burl-mcp-spec-probe", "test")
  exporter = Burl::OTel::TraceExporter.build(
    transport,
    resource,
    # **One span per batch, and that is the arrangement the transition
    # reds need rather than a tuning knob (#563 S7).** With the default
    # batch of 512 this session's handful of spans is ONE post, and a
    # per-batch failure printer and a per-transition reporter both write
    # exactly one stderr line against a dead collector -- an assertion
    # that cannot tell them apart. At `batch_size: 1` the session posts
    # once per span, so the per-batch mutation writes one line per span
    # and the count goes wrong.
    queue: Burl::OTel::Queue(Burl::OTel::Span).new(capacity: 256, batch_size: 1),
    tick: 10.milliseconds,
    # ADR-0044 §7's third rendering, through the same
    # `Burl::Trace.transition_sink` `mcp.cr` installs -- so the stderr
    # this spec reads back is produced by the shipped function and not
    # by a probe-local imitation of it. Its `io` defaults to STDERR, and
    # this process's stdout is the protocol.
    on_transition: Burl::Trace.transition_sink("burl-mcp-spec-probe"),
  )
  Burl::Trace.tracer = Burl::OTel::TraceExporter.tracer(exporter)
end

database = Burl::Database.open(db_path)
tools = Burl::MCP::Tools.new(Burl::Notes.new(database.db), database)
Burl::MCP::Server.new(Burl::MCP::Protocol.new(tools)).run

# Forces at least one encode-and-POST attempt against a closed port
# before this process exits, rather than trusting the 10ms tick to have
# already fired on its own -- the same reason `mcp.cr`'s own wiring
# flushes on the way out.
exporter.try(&.shutdown(2.seconds))
database.close

# Headless entrypoint for the burl data library (ADR-0012) — a
# convenience for scripting/import tools and manual smoke-testing, not the
# application's real entrypoint (that's `ui/`, once it links this as a
# `path:` dependency).
#
# Since #149 it is also the display-less end of reintegration: `report`,
# `merge`, `conflicts` and `resolve` drive the same engine the menu and
# the resolver panel do. That did not change what this file is — every
# decision those verbs make lives in `Burl::CLI`, which takes an `argv`
# and two `IO`s and can therefore be specced without spawning anything
# (`spec/cli_spec.cr`). What is left here is the process: the arguments in,
# the status code out.
#
# ## And the tracer, because a tracer is process state (#563, ADR-0044)
#
# ADR-0044 §1 names the `burl-backend` CLI as one of the three binaries
# that emit, and the seams it reaches are already instrumented --
# `Database.open`, `#save`, `#compact!`, `Migrate.run`, `Import.report`
# and `Import.apply!` all call `Burl::Trace.tracer` today. What was
# missing was the entry point that installs a live one, so every one of
# those spans went to `Tracer.disabled` no matter what `settings.json`
# said.
#
# **It goes here rather than in `Burl::CLI.run`, and that is the same
# argument `cli.cr`'s own header makes about everything else.** `.run`
# takes an `argv` and two `IO`s and is driven directly by
# `spec/cli_spec.cr`, dozens of times per suite run; a tracer installed
# in there would be process-wide state written by a spec helper, and
# `Burl::Trace`'s own comment says an entry point installs it *once*.
# `mcp.cr` is the same shape for the same reason.
require "./burl"
require "./burl/cli"

# #569: see `Burl::Runtime`.
Burl::Runtime.assert_default_context_has_one_scheduler!

# ADR-0044 §4: the machine's `settings.json`, through the identical
# `BURL_TRACE*`/`OTEL_*`/file precedence chain `burl-mcp` and `burl-ui`
# resolve. A refusal is a stderr line and tracing stays off — §7's *a
# silent non-export is the failure nobody sees* — and it is never fatal:
# `burl-backend merge` is not a command that should stop working because
# a collector address has a typo in it.
trace_exporter = nil
trace_resolved = Burl::Trace::Resolution.resolve(Burl::Trace::Settings.read)

if trace_resolved.enabled
  begin
    trace_exporter = Burl::OTel::TraceExporter.build(
      Burl::OTel::Transport.new(
        Burl::OTel::Transport.endpoint(
          Burl::OTel::Transport::TRACES_SIGNAL_PATH,
          per_signal: trace_resolved.endpoint,
        ),
        ca_file: trace_resolved.ca_file,
        timeout: trace_resolved.timeout_seconds.seconds,
      ),
      Burl::Trace.resource("burl-backend", Burl::VERSION),
      # ADR-0044 §7's third rendering (#563 S7). The CLI has no panel and
      # no footer either, and a scripted `for f in *.burl` loop has
      # nobody watching at all — so one line on each edge, on stderr,
      # which this surface already reserves for everything that is not
      # the answer (`cli.cr`'s "stdout is the answer" rule). A line per
      # failed export would land in the middle of a pipeline's diagnostics
      # every few seconds for as long as a collector stayed down.
      on_transition: Burl::Trace.transition_sink("burl-backend"),
    )
    Burl::Trace.tracer = Burl::OTel::TraceExporter.tracer(trace_exporter)
  rescue exception : Burl::OTel::ConfigurationError
    Burl::TerminalText::ERROR.puts Burl::Trace.line("burl-backend", :not_enabled, exception.message)
  end
elsif refusal = trace_resolved.refusal
  Burl::TerminalText::ERROR.puts Burl::Trace.line("burl-backend", :not_enabled, refusal)
end

# Plan 411, ID1-NAMES and ID1-ROOT: process state, for this header's reason,
# so it is set here and not in `.run`.
Burl::Attribution.person!("cli")

status = begin
  Burl::CLI.run(ARGV)
rescue exception
  Burl::TerminalText.crash(exception)
  1
end

# `Exporter#shutdown` is flush-then-stop, and it is the whole reason
# `#flush` exists: a CLI verb that emits three spans and exits is
# otherwise invisible, because three spans is neither a full batch nor
# five seconds of waiting. Bounded by its own timeout, on the export
# fiber, so a dead collector delays the exit rather than hanging it.
#
# The exit status is computed before this and is not touched by it. A
# telemetry flush that went wrong must not change what a script reads
# out of `$?` — that is ADR-0044's fourth property at the one place in
# this binary where it would be easiest to break.
begin
  trace_exporter.try(&.shutdown)
rescue exception
  Burl::TerminalText::ERROR.puts Burl::Trace.line("burl-backend", :not_flushed, "#{exception.class}")
end

exit status

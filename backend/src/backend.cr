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

# The tracer, from settings.json and the BURL_TRACE*/OTEL_* chain, with
# its flush registered to run on every exit (`Burl::Trace.start_cli`,
# plan 411 SERVESTOP-SPANS).
Burl::Trace.start_cli("burl-backend", Burl::VERSION)

# Plan 411, ID1-NAMES and ID1-ROOT: process state, for this header's reason,
# so it is set here and not in `.run`.
Burl::Attribution.person!("cli")

status = begin
  Burl::CLI.run(ARGV)
rescue exception
  Burl::TerminalText.crash(exception)
  1
end

# The flush `start_cli` registered runs on this exit, as it does on any
# other; the status is computed first and is not touched by it.
exit status

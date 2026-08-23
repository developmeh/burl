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
require "./burl"
require "./burl/cli"

exit Burl::CLI.run(ARGV)

# `checks.burl-handoff-order`: the dated session-log entries are still
# newest-first, and every entry heading still carries a date (#203).
#
# The convention broke once and was found by accident: `history-153`
# wrote its section against its old base, the rebase onto v1.13.0 moved
# the code and not the prose, and the newest entry came to rest six down
# between v1.9.0 and v1.8.0. Somebody grepping for something else
# noticed the headings. `CLAUDE.md` opens by telling a session to read
# the handoff first, so the order is not cosmetic -- it is the only
# thing saying which of two contradictory paragraphs is the later one.
#
# **What the corpus is, and why it is not just `HANDOFF.md`.** #203 was
# filed against a 5,068-line `HANDOFF.md` with twelve dated entries in
# it. `72c8bcf` split the log out to `docs/handoff/<date>-<slug>.md` a
# week later and left the standing facts behind, so today `HANDOFF.md`
# holds **zero** `# Handoff` headings and the ticket's proposed
# one-liner would have passed on the empty set every time it ever ran.
# Both files are passed, `HANDOFF.md` included -- it is still the file
# the convention is about and an entry appended there tomorrow must be
# checked -- and `docs/handoff/order-check.sh` refuses outright when the
# whole corpus yields nothing, which is the difference between a lint
# and a green light. That refusal is #205's rule one directory over: a
# check with no input reports a problem, not `ok`.
#
# `*.md` is globbed in the builder rather than listed here, so a new
# archive is covered the day it is written and nobody has to remember
# this file exists. Nix still only sees git-tracked files, so a new
# archive that has not been `git add`ed is invisible to the sandbox --
# the same trap as an unstaged golden, and the reason `just check`
# refuses on untracked files before it runs anything.
{ ... }:
{
  perSystem = { pkgs, ... }:
    {
      checks.burl-handoff-order = pkgs.runCommand "burl-handoff-order" { } ''
        # Copied under their repo-relative names rather than checked in
        # place: the script reports `file:line`, and a bare store path
        # is not something a reader can open.
        mkdir -p src/docs/handoff
        cp ${../../HANDOFF.md} src/HANDOFF.md
        cp ${../../docs/handoff}/* src/docs/handoff/
        cd src
        bash docs/handoff/order-check.sh HANDOFF.md docs/handoff/*.md
        touch $out
      '';
    };
}

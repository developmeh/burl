#!/usr/bin/env bash
# perf/unjudged.sh -- `just check`'s reading of checks.burl-perf-gate's
# verdict (plan 1509, burl-docs' backlog item; rule by burl-coordinator,
# 2026-11-20).
#
#   unjudged.sh GATE_OUT
#
# GATE_OUT is the check's $out. Its `verdict` file is one line: `judged`,
# or `not-judged <machine key>` when perf/budgets.tsv has no rows for the
# machine the check ran on (gate.sh exit 3).
#
# The check cannot tell, from inside its sandbox, an outsider's machine
# from one of our builders whose key moved (the box resized from 32 to 16
# cpus had no rows, and judged nothing). Only the host running `just
# check` can, so the rule is here: a MAINTAINER is anyone with burl's
# build routing configured -- the file burl-route reads,
# $BURL_BUILDERS or ~/.config/burl/builders.toml
# (nix/builders/internal/config, DefaultPath).
#
#   judged                     exit 0, silent
#   not-judged, maintainer     exit 1: an unjudged gate never reads as a pass
#   not-judged, no config      exit 0, with a NOT JUDGED line naming the
#                              file that was looked for, so a maintainer
#                              whose config moved sees why the gate went quiet
#   no or unreadable verdict   exit 2
set -uo pipefail
out=${1:?usage: unjudged.sh GATE_OUT}
v="$out/verdict"
[ -r "$v" ] || { echo "perf gate: no verdict at $v; cannot say whether it judged anything" >&2; exit 2; }
read -r kind key <"$v" || true
case $kind in
  judged) exit 0 ;;
  not-judged) ;;
  *) echo "perf gate: unreadable verdict in $v: \"$kind $key\"" >&2; exit 2 ;;
esac
config=${BURL_BUILDERS:-${HOME:-}/.config/burl/builders.toml}
if [ -f "$config" ]; then
  echo "perf gate: NOT JUDGED on \"$key\": perf/budgets.tsv has no budgets for this machine, and this is a maintainer's check (builders config at $config), where an unjudged gate is red. Add its rows from the check's n=5 summary (after a warm-up run): $out/summary-1.txt" >&2
  exit 1
fi
echo "perf gate: NOT JUDGED on \"$key\" -- this machine has no budgets in perf/budgets.tsv, so its numbers were measured and not judged. Not red, because there is no builders config at $config (~/.config/burl/builders.toml or \$BURL_BUILDERS); a maintainer's check is red here."
exit 0

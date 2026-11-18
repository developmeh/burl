#!/usr/bin/env bash
# recount.sh ATTR...: run each named check again on the build box, pinned
# to its store, and print the count or verdict line its log ends with.
# check-counts.sh names this command, with the attrs, for every check whose
# counts it could not read (plan 281, DESKLOG).
#
# Why pinned, measured 2026-11-18 (lane-gobuild): a check whose log is
# empty here was sent by the builders hook to a builder that already held
# its output, so nothing ran. The hook's `--rebuild` runs nothing either
# (the builder compares what it holds). A build with `--store
# ssh-ng://buildbox` runs on the box and streams its log with -L. But
# `--rebuild` refuses an output the box does not hold yet ("some outputs
# ... are not valid"), and a plain build of one it does hold runs nothing.
# So each attr is asked about first: held, it is rebuilt; not held, built,
# with substitution off so the box runs it rather than fetching it.
#
# A rebuild whose output differs from the held one (a check that keeps a
# timestamp in $out, as kcov's cobertura.xml does) makes nix exit 1 with
# "may not be deterministic" after the check itself passed. That is
# reported with the count, not as a failure (burl-support's break pass).
# Recount does not judge a count; check-counts.sh's rules (0 examples is
# suspicious) apply to what it prints.
#
# BURL_RECOUNT_STORE overrides the store (the spec points it at a stub).
set -uo pipefail
store="${BURL_RECOUNT_STORE:-ssh-ng://buildbox}"
[ "$#" -gt 0 ] || { echo "usage: recount.sh ATTR..." >&2; exit 2; }
# One reachability test first: path-info cannot tell "not held" from "no
# box", and every attr would otherwise wait out its own ssh connect.
nix store info --store "$store" >/dev/null 2>&1 \
  || { echo "recount: the build box ($store) does not answer; start it with \`just box up\`, then run this again" >&2; exit 2; }
# The line each check's log ends with, by the check's name, as
# check-counts.sh reads it: coverage's log carries its four suites'
# example lines too, so it is read for its verdict alone.
pattern_for() {
  case "$1" in
    *burl-coverage) echo 'burl-coverage: (all four suites at or above their floors|below floor)' ;;
    *burl-discovery-netns) echo 'burl-discovery-netns: [0-9]+ arm\(s\) passed, [0-9]+ failed' ;;
    *.tree) echo '[0-9]+ ELF file\(s\) need at most GLIBC_2\.[0-9]+ and name no /nix/store path' ;;
    *) echo '[0-9]+ examples?, [0-9]+ failures?[^)]*|[0-9]+ (of [0-9]+ )?render scenario\(s\) [a-z]+|[0-9]+ inspected, [0-9]+ failures?' ;;
  esac
}
rc=0
for attr in "$@"; do
  out="$(nix eval --raw "$attr.outPath" 2>/dev/null)" || { echo "$attr: does not evaluate" >&2; rc=1; continue; }
  if nix path-info --store "$store" "$out" >/dev/null 2>&1; then mode=(--rebuild); how="rebuilt"
  else mode=(--option substitute false); how="built"; fi
  log="$(nix build --eval-store auto --store "$store" "${mode[@]}" --no-link -L "$attr" 2>&1)"; b=$?
  line="$(printf '%s\n' "$log" | grep -oE "$(pattern_for "$attr")" | tail -1)"
  if [ "$b" -ne 0 ] && [ -n "$line" ] && [ "$how" = rebuilt ] && printf '%s\n' "$log" | grep -q 'may not be deterministic'; then
    echo "$attr: $line (rebuilt on the box; its output differs from the held one, which nix calls not deterministic)"
  elif [ "$b" -ne 0 ]; then
    echo "$attr: the $( [ "$how" = rebuilt ] && echo rebuild || echo build ) failed (exit $b): $(printf '%s\n' "$log" | tail -2 | tr '\n' ' ')"; rc=1
  elif [ -z "$line" ]; then
    echo "$attr: $how on the box, and its log carries no count or verdict line"; rc=1
  else
    echo "$attr: $line ($how on the box)"
  fi
done
exit "$rc"

#!/usr/bin/env bash
# check-counts.sh SYSTEM NAME=ATTR...: the counts table that `just check`
# ends with, one line per check, read out of each check's own build log.
# It was inline in the justfile; it lives here so a spec can feed it logs
# (check-counts-spec.sh, checks.burl-check-counts).
#
# The log command is `nix log` unless BURL_COUNTS_LOG says otherwise, and
# it is run as `$BURL_COUNTS_LOG ATTR`.
#
# THE RULE THIS FILE EXISTS FOR (plan 281, DESKLOG): a check that should
# carry counts and has none is NAMED and counted unreadable, so the total
# is marked INCOMPLETE and never quotable by accident. `nix log` exits 0
# with an empty body for a check whose log never reached this store
# (measured 2026-11-17: 21 spec/lint/coverage checks), so the exit status
# alone cannot say a log is missing.
#
# Why a log is empty, measured 2026-11-18 (lane-gobuild) with a marker
# derivation: a build that really runs on a remote builder, the AWS box or
# the desktop, sends its whole log back. An empty one is a build the
# builders hook sent to a builder that ALREADY HELD the output: nothing ran
# there, and the hook recorded an empty log here. No log exists to fetch:
# an ssh-ng store has no log operation ("getBuildLogExact is not
# supported"), and the desktop's builder key runs only nix-daemon --stdio.
# `nix build --rebuild` through the hook does not help either: the builder
# compares the output it holds and runs nothing. A rebuild pinned to the
# box's store does run the check and streams its log with -L, so that is
# the command the footer names, per check.
set -uo pipefail
system="$1"; shift
# `--store auto` is this machine's own store, whatever a pin set in
# NIX_CONFIG: on the desk-pinned route `store = ssh-ng://...` is in force and
# an ssh-ng store has no log operation (plan 281, DESKCOUNTS; measured
# 2026-11-27, "operation 'getBuildLogExact' is not supported"), so a read
# there costs an ssh connection and returns nothing.
log_cmd="${BURL_COUNTS_LOG:-nix log --store auto}"
# A read that does not answer is a row, never silence: the step that calls
# this is watched for writes to its log, and a hundred reads at ten
# seconds of ssh each wrote nothing for twenty minutes.
read_timeout="${BURL_COUNTS_TIMEOUT:-120}"

# A check built in THIS run has its log in the run's own: nix prints it with
# --print-build-logs as `<derivation name>> <line>`. BURL_COUNTS_DRVS is
# NAME<TAB>DRVPATH for each check, and BURL_COUNTS_RUNLOGS the log files.
from_run_log() { # NAME: that check's lines, prefix removed
  [ -n "${BURL_COUNTS_RUNLOGS:-}" ] && [ -n "${BURL_COUNTS_DRVS:-}" ] || return 0
  local d
  d="$(awk -F'\t' -v n="$1" '$1 == n { print $2; exit }' "$BURL_COUNTS_DRVS")"
  [ -n "$d" ] || return 0
  d="${d##*/}"; d="${d#*-}"; d="${d%.drv}"
  # shellcheck disable=SC2086
  awk -v p="$d> " 'index($0, p) == 1 { print substr($0, length(p) + 1) }' $BURL_COUNTS_RUNLOGS 2>/dev/null
}

# fetch NAME ATTR: the check's log into $body. 0 read; 1 no log; 124 no answer.
fetch() {
  local tmp rc
  body="$(from_run_log "$1")"
  if [ -n "$(printf '%s' "$body" | tr -d '[:space:]')" ]; then return 0; fi
  # A file, not a pipe: a read's orphaned child would hold a pipe open past
  # the timeout.
  tmp="$(mktemp)"
  # shellcheck disable=SC2086
  timeout "$read_timeout" $log_cmd "$2" >"$tmp" 2>/dev/null; rc=$?
  body="$(cat "$tmp")"; rm -f "$tmp"
  [ "$rc" = 0 ] || { body=""; [ "$rc" = 124 ] && return 124; return 1; }
  return 0
}

# A check whose log is expected to end in a count or a verdict. Every
# other check passes by exiting 0 and may print nothing at all
# (burl-layering, burl-docs), so an empty log there is a fact about the
# check and says nothing is missing. A new spec check is covered by its
# -spec suffix; anything else that should be here goes on this list.
#
# Every check this file READS a count or verdict from belongs on the
# list (burl-ui-render reads scenarios, burl-lint reads inspected). Some
# checks print a verdict this file does not read yet, so a full log and
# an empty one look alike for them: todotxt-doc-examples, the
# conformance checks, plantuml-corpus, plantuml-judge and the *-selftest
# checks. They are knowingly unread: they add no examples, and reading
# one means a pattern below plus a name here.
expects_counts() {
  case "$1" in
    *-spec | burl-ui-render | burl-lint | burl-coverage | burl-discovery-netns) return 0 ;;
    *) return 1 ;;
  esac
}

missing=()
missing_attrs=()

echo "counts, read out of each check's own build log (nix log), not remembered:"

if [ "$#" -eq 0 ]; then
  echo "  no checks to count: nothing was built or selected, so there is no total."
  exit 0
fi

unreadable=0
total_examples=0
total_failures=0
for spec in "$@"; do
  name="${spec%%=*}"
  attr="${spec#*=}"
  # Two ways a log is missing, and nix reports only one as an error. A
  # check substituted from a cache, or whose log was collected, makes
  # `nix log` fail: the first test. A check built by a remote builder
  # whose log never came back makes it EXIT 0 WITH NOTHING (measured
  # 2026-11-17 in the laptop's store: burl-ui-spec, burl-md-spec,
  # burl-lint and others): the second test, and only for a check that
  # is expected to print counts. One that is not (`burl-docs`,
  # `burl-layering`) may print nothing and falls through.
  fetch "$name" "$attr"; fstatus=$?
  if [ "$fstatus" = 124 ]; then
    printf '  %-22s  no build log read within %s s\n' "$name" "$read_timeout"
    missing+=("$name"); missing_attrs+=("$attr")
    unreadable=$(( unreadable + 1 ))
    continue
  fi
  if [ "$fstatus" != 0 ]; then
    printf '  %-22s  no build log in this store -- substituted, or collected\n' "$name"
    missing+=("$name"); missing_attrs+=("$attr")
    unreadable=$(( unreadable + 1 ))
    continue
  fi
  if [ -z "$(printf '%s' "$body" | tr -d '[:space:]')" ] && expects_counts "$name"; then
    printf '  %-22s  EMPTY build log -- its builder already held the output, so nothing ran\n' "$name"
    missing+=("$name"); missing_attrs+=("$attr")
    unreadable=$(( unreadable + 1 ))
    continue
  fi
  # burl-coverage (#305) re-runs four suites this loop has already
  # counted -- todotxt, backend, raylib-widgets, pglite-embed --
  # under kcov, so its log carries their example lines a second
  # time. Falling through to the generic branch below picked up
  # whichever suite ran last and added its 68 examples to the
  # total, quietly moving the tree's headline number from 2297 to
  # 2365. Its verdict is the thing to report here; its examples are
  # already in the sum, once.
  if [ "$name" = "burl-coverage" ]; then
    verdict="$(printf '%s\n' "$body" | grep -oE 'burl-coverage: (all four suites at or above their floors|below floor)' | tail -1)"
    if [ -z "$verdict" ]; then
      printf '  %-22s  no verdict in its log\n' "$name"
      missing+=("$name"); missing_attrs+=("$attr"); unreadable=$(( unreadable + 1 ))
      continue
    fi
    printf '  %-22s  %s\n' "$name" "${verdict#burl-coverage: }"
    continue
  fi
  # burl-discovery-netns runs shell harnesses, not specs: its count
  # is the arms that passed, kept out of the example total.
  if [ "$name" = "burl-discovery-netns" ]; then
    verdict="$(printf '%s\n' "$body" | grep -oE 'burl-discovery-netns: [0-9]+ arm\(s\) passed, [0-9]+ failed' | tail -1)"
    if [ -z "$verdict" ]; then
      printf '  %-22s  no verdict in its log\n' "$name"
      missing+=("$name"); missing_attrs+=("$attr"); unreadable=$(( unreadable + 1 ))
      continue
    fi
    printf '  %-22s  %s\n' "$name" "${verdict#burl-discovery-netns: }"
    continue
  fi
  # burl-dist-linux is the release tarball; its own log is tar and
  # sha256sum. What it proves is the portability gate's verdict, which
  # runs in the tree it packs (passthru `tree`) and is in THAT log.
  # No such log, or a log with no verdict in it (gate.sh reworded, say),
  # is the same fact as no log above, and counted so: the total must
  # not read complete with no verdict behind it (burl-ff).
  if [ "$name" = "burl-dist-linux" ]; then
    if ! tree_log="$(timeout "$read_timeout" $log_cmd "$attr.tree" 2>/dev/null)"; then
      printf '  %-22s  no build log for its tree in this store -- substituted, or collected\n' "$name"
      missing+=("$name"); missing_attrs+=("$attr.tree"); unreadable=$(( unreadable + 1 ))
      continue
    fi
    verdict="$(printf '%s\n' "$tree_log" | grep -oE '[0-9]+ ELF file\(s\) need at most GLIBC_2\.[0-9]+ and name no /nix/store path' | tail -1)"
    if [ -z "$verdict" ]; then
      printf '  %-22s  no gate verdict in the log of its tree\n' "$name"
      missing+=("$name"); missing_attrs+=("$attr.tree"); unreadable=$(( unreadable + 1 ))
      continue
    fi
    printf '  %-22s  %s\n' "$name" "$verdict"
    continue
  fi
  examples="$(printf '%s\n' "$body" | grep -oE '[0-9]+ examples?, [0-9]+ failures?[^)]*' | tail -1)"
  scenarios="$(printf '%s\n' "$body" | grep -oE '[0-9]+ (of [0-9]+ )?render scenario\(s\) [a-z]+' | tail -1)"
  # ameba (#304) counts files and findings, not examples, so it gets
  # its own pattern rather than being folded into the total above --
  # "0 failures" out of 127 inspected is a different fact from a spec
  # run's, and adding 127 to an example count would be a lie that
  # looks like progress. Without this it would fall through to "its
  # log reports no counts", which is the one thing a gate whose whole
  # point is a zero must not say.
  linted="$(printf '%s\n' "$body" | grep -oE '[0-9]+ inspected, [0-9]+ failures?' | tail -1)"
  if [ -n "$examples" ]; then
    printf '  %-22s  %s\n' "$name" "$examples"
    n="${examples%% *}"
    f="$(printf '%s\n' "$examples" | grep -oE '[0-9]+ failures?' | grep -oE '[0-9]+')"
    total_examples=$(( total_examples + n ))
    total_failures=$(( total_failures + ${f:-0} ))
    if [ "$n" = 0 ] && expects_counts "$name"; then
      # A spec that ran nothing (a filter or a glob that matched
      # nothing) reads as a clean zero and is not.
      printf "  %-22s  counted 0 examples -- suspicious\n" "$name"
      missing+=("$name"); missing_attrs+=("$attr"); unreadable=$(( unreadable + 1 ))
    fi
  elif [ -n "$scenarios" ]; then
    printf '  %-22s  %s\n' "$name" "$scenarios"
  elif [ -n "$linted" ]; then
    printf '  %-22s  %s\n' "$name" "$linted"
  else
    if expects_counts "$name"; then
      printf '  %-22s  its log carries no count line\n' "$name"
      missing+=("$name"); missing_attrs+=("$attr"); unreadable=$(( unreadable + 1 ))
    else
      printf '  %-22s  its log reports no counts\n' "$name"
    fi
  fi
done

echo
# A partial sum presented as a total is worse than no total. `nix
# log` has no log to give when a check's output was substituted from
# a cache or when the log was collected, and this loop already says
# so per check -- but it used to add up whatever it could read and
# print the result under "put these in a commit message", which is
# how a real run reported 850 for a tree whose true count was 1123.
# The verdict is unaffected: the build exited 0, so every check
# passed. What went missing is the counts, not the result.
if [ "$unreadable" -gt 0 ]; then
  echo "  total: $total_examples examples, $total_failures failures   <-- INCOMPLETE"
  echo
  echo "$unreadable check(s) had no readable counts, so that total is a"
  echo "PARTIAL SUM.  Do not quote it, and do not put it in a commit message."
  echo "They are, by name:"
  printf '    %s\n' "${missing[@]}"
  echo
  echo "The build still exited 0, so every check genuinely passed -- a"
  echo "missing log says something about this store, not about the tree."
  echo "To read their counts, run them again on the build box, pinned to its"
  echo "store (nix/deskbox/recount.sh says why). A plain \`nix build --rebuild\`"
  echo "through the builders hook does not do it: a builder that already holds"
  echo "the output compares it and runs nothing."
  echo
  echo "    bash nix/deskbox/recount.sh ${missing_attrs[*]}"
else
  echo "  total: $total_examples examples, $total_failures failures"
  echo
  echo "Those are the numbers to put in a commit message.  Nothing else is."
fi

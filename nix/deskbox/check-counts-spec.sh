#!/usr/bin/env bash
# check-counts-spec.sh CHECK_COUNTS_SH: the counts table `just check` ends
# with (checks.burl-check-counts, plan 281 DESKLOG), fed canned logs through
# BURL_COUNTS_LOG instead of `nix log`. It decides what the table would
# print for each way a log can be missing, and runs no nix at all.
# Exits 1 if any case goes wrong, naming it.
set -uo pipefail
counts_sh="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1: $2"; failed=1; }

# The fake `nix log`: $work/logs/<attr> is its body, and a file named
# <attr>.fail makes it exit 1, as nix does for a substituted check.
mkdir "$work/logs"
cat >"$work/fakelog" <<EOF
#!/usr/bin/env bash
[ -e "$work/logs/\$1.fail" ] && exit 1
[ -e "$work/logs/\$1" ] || exit 1
cat "$work/logs/\$1"
EOF

# A fresh set of logs, every one readable: two specs, the lint, the
# coverage and netns verdicts, and a check that is silent by design.
reset() {
  rm -rf "$work/logs"; mkdir "$work/logs"
  printf '10 examples, 0 failures\n' >"$work/logs/a-spec"
  printf '20 examples, 1 failure\n' >"$work/logs/b-spec"
  printf '127 inspected, 0 failures\n' >"$work/logs/burl-lint"
  printf 'burl-coverage: all four suites at or above their floors\n' >"$work/logs/burl-coverage"
  printf 'burl-discovery-netns: 3 arm(s) passed, 0 failed\n' >"$work/logs/burl-discovery-netns"
  : >"$work/logs/burl-layering"
}
run() {
  BURL_COUNTS_LOG="bash $work/fakelog" bash "$counts_sh" x86_64-linux \
    a-spec=a-spec b-spec=b-spec burl-lint=burl-lint burl-coverage=burl-coverage \
    burl-discovery-netns=burl-discovery-netns burl-layering=burl-layering
}
expect() { # name needle: the output of the last run has this line
  printf '%s\n' "$out" | grep -qF -- "$2" && ok "$1" || bad "$1" "no '$2' in: $out"
}
refuse() { # name needle: and does not
  printf '%s\n' "$out" | grep -qF -- "$2" && bad "$1" "unexpected '$2' in: $out" || ok "$1"
}

reset; out="$(run)"
expect "all readable: total" "total: 30 examples, 1 failures"
refuse "all readable: not incomplete" "INCOMPLETE"
refuse "a silent check by design is not flagged" "burl-layering   EMPTY"

# The measured bug: nix log exits 0 and prints nothing.
reset; : >"$work/logs/a-spec"; out="$(run)"
expect "empty spec log: named" "a-spec                  EMPTY build log"
expect "empty spec log: INCOMPLETE" "INCOMPLETE"
expect "empty spec log: listed by name" "    a-spec"
refuse "empty spec log: the other spec is still read" "b-spec                  EMPTY"
expect "empty spec log: partial sum still shown" "total: 20 examples, 1 failures"
expect "empty spec log: the cause, as measured" "a-spec                  EMPTY build log -- its builder already held the output, so nothing ran"
expect "empty spec log: recount.sh is named with it" "    bash nix/deskbox/recount.sh a-spec"
refuse "empty spec log: no recount of a readable check" "recount.sh a-spec b-spec"
refuse "empty spec log: not the hook rebuild, which runs nothing" "nix build --rebuild .#checks"

reset; printf '\n  \n' >"$work/logs/a-spec"; out="$(run)"
expect "whitespace-only log counts as empty" "a-spec                  EMPTY build log"

reset; : >"$work/logs/burl-lint"; out="$(run)"
expect "empty lint log: named" "burl-lint               EMPTY build log"

reset; touch "$work/logs/b-spec.fail"; out="$(run)"
expect "log command failing: named" "b-spec                  no build log in this store"
expect "log command failing: listed by name" "    b-spec"
expect "log command failing: recount.sh is named with it" "recount.sh b-spec"

reset; printf 'nothing useful\n' >"$work/logs/burl-coverage"; out="$(run)"
expect "coverage with no verdict: named" "burl-coverage           no verdict in its log"
expect "coverage with no verdict: INCOMPLETE" "INCOMPLETE"

reset; : >"$work/logs/burl-discovery-netns"; out="$(run)"
expect "netns with no log: named" "burl-discovery-netns    EMPTY build log"

reset; printf 'built, no summary line\n' >"$work/logs/a-spec"; out="$(run)"
expect "a spec log with no count line: named" "a-spec                  its log carries no count line"

reset; : >"$work/logs/burl-ui-render"; out="$(BURL_COUNTS_LOG="bash $work/fakelog" bash "$counts_sh" x86_64-linux burl-ui-render=burl-ui-render)"
expect "empty ui-render log: named" "burl-ui-render          EMPTY build log"
expect "empty ui-render log: INCOMPLETE" "INCOMPLETE"

reset; printf "built, no verdict\n" >"$work/logs/burl-dist-linux"; : >"$work/logs/burl-dist-linux.tree"
out="$(BURL_COUNTS_LOG="bash $work/fakelog" bash "$counts_sh" x86_64-linux burl-dist-linux=burl-dist-linux)"
expect "dist-linux with an empty tree log: named" "no gate verdict in the log of its tree"
expect "dist-linux with an empty tree log: INCOMPLETE" "INCOMPLETE"
expect "dist-linux: its tree is what is recounted, where its verdict is" "recount.sh burl-dist-linux.tree"

reset; out="$(BURL_COUNTS_LOG="bash $work/fakelog" bash "$counts_sh" x86_64-linux)"
expect "no checks: says so" "no checks to count"
refuse "no checks: prints no total" "total:"

reset; printf "0 examples, 0 failures\n" >"$work/logs/a-spec"; out="$(run)"
expect "a spec counting 0 examples: named" "a-spec                  counted 0 examples"
expect "a spec counting 0 examples: INCOMPLETE" "INCOMPLETE"


# ---- Plan 281, DESKCOUNTS -------------------------------------------------
# On the desk-pinned route every nix call follows `store = ssh-ng://...`.
# An ssh-ng store has no log operation (measured 2026-11-27 on nix 2.34:
# "operation 'getBuildLogExact' is not supported"), so every `nix log` read
# there fails after about ten seconds of ssh, and with a hundred checks the
# step wrote nothing for twenty minutes and the stall guard killed it. The
# log of a check built in THIS run is in the run's own log, because nix
# prints it with --print-build-logs as `<drv name>> <line>`.

drvdir="$work/drv"; mkdir -p "$drvdir"
# BURL_COUNTS_DRVS: NAME<TAB>DRVPATH per check; BURL_COUNTS_RUNLOGS: the files.
printf 'a-spec\t/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-a-spec.drv\nb-spec\t/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-b-spec.drv\n' >"$drvdir/drvs"
printf 'a-spec> 10 examples, 0 failures\nother> noise\nb-spec> 20 examples, 1 failure\n' >"$drvdir/run.log"
runlog() {
  BURL_COUNTS_DRVS="$drvdir/drvs" BURL_COUNTS_RUNLOGS="$drvdir/run.log" \
    BURL_COUNTS_LOG="bash $work/fakelog" bash "$counts_sh" x86_64-linux a-spec=a-spec b-spec=b-spec
}

reset; rm -f "$work/logs/a-spec" "$work/logs/b-spec"; out="$(runlog)"
expect "a check built in this run is counted from the run's own log" "a-spec                  10 examples, 0 failures"
expect "the run log's second check too" "b-spec                  20 examples, 1 failure"
expect "run log: the total is complete" "total: 30 examples, 1 failures"
refuse "run log: not INCOMPLETE" "INCOMPLETE"

# The absence control: the same run log, a check it holds nothing for.
reset; rm -f "$work/logs/a-spec" "$work/logs/b-spec"
printf 'a-spec> 10 examples, 0 failures\n' >"$drvdir/run.log"; out="$(runlog)"
expect "control: a check with no run-log lines falls to nix log" "b-spec                  no build log in this store"
expect "control: and the total is INCOMPLETE" "INCOMPLETE"

# The run's own log is this run's; a stale log in the store is not.
reset; printf '99 examples, 9 failures\n' >"$work/logs/a-spec"
printf 'a-spec> 10 examples, 0 failures\nb-spec> 20 examples, 1 failure\n' >"$drvdir/run.log"; out="$(runlog)"
expect "the run log is preferred to a log already in the store" "a-spec                  10 examples, 0 failures"
refuse "the stale store log is not read" "99 examples"

# A hung read is a row, not silence.
cat >"$work/hanglog" <<EOF
#!/usr/bin/env bash
sleep 30
EOF
start=$SECONDS
out="$(BURL_COUNTS_TIMEOUT=1 BURL_COUNTS_LOG="bash $work/hanglog" bash "$counts_sh" x86_64-linux a-spec=a-spec b-spec=b-spec)"
took=$(( SECONDS - start ))
expect "a hung log read is named, with its timeout" "a-spec                  no build log read within 1 s"
expect "a hung log read makes the total INCOMPLETE" "INCOMPLETE"
[ "$took" -lt 15 ] && ok "two hung reads took ${took} s, not 60" || bad "hung reads" "took ${took} s"

# Rows appear as they are read: the first is out while the second blocks.
cat >"$work/gatelog" <<EOF
#!/usr/bin/env bash
if [ "\$1" = b-spec ]; then
  for _ in \$(seq 100); do [ -e "$work/go" ] && break; sleep 0.1; done
fi
cat "$work/logs/\$1"
EOF
reset; rm -f "$work/go"
BURL_COUNTS_LOG="bash $work/gatelog" bash "$counts_sh" x86_64-linux a-spec=a-spec b-spec=b-spec >"$work/stream.out" 2>&1 &
cpid=$!
seen=0
for _ in $(seq 40); do grep -q 'a-spec  *10 examples' "$work/stream.out" && { seen=1; break; }; sleep 0.1; done
alive=0; [ -e "/proc/$cpid" ] && alive=1
touch "$work/go"; wait "$cpid"
[ "$seen" = 1 ] && [ "$alive" = 1 ] && ok "a row is written while the next check's log is still being read" || bad "streaming" "seen=$seen alive=$alive"

# The default log command reads this machine's store, never the pinned one.
mkdir "$work/stub"
cat >"$work/stub/nix" <<EOF
#!$(command -v bash)
echo "\$*" >>"$work/nix.args"
exit 1
EOF
chmod +x "$work/stub/nix"; : >"$work/nix.args"
PATH="$work/stub:$PATH" bash "$counts_sh" x86_64-linux a-spec=a-spec >/dev/null 2>&1
grep -qx 'log --store auto a-spec' "$work/nix.args" && ok "nix log is told --store auto" || bad "default log command" "args: $(cat "$work/nix.args")"

[ "$failed" = 0 ] && echo "burl-check-counts: all cases passed"
exit "$failed"

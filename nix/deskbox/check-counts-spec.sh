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

[ "$failed" = 0 ] && echo "burl-check-counts: all cases passed"
exit "$failed"

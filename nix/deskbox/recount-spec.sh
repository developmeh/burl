#!/usr/bin/env bash
# recount-spec.sh RECOUNT_SH: recount.sh against a stub `nix` on PATH, so no
# real nix runs (checks.burl-check-counts, plan 281 DESKLOG). It decides
# the one thing recount.sh exists for: an output the box already holds is
# rebuilt (`--rebuild`), and one it does not is built plainly, since
# `--rebuild` refuses an output the store does not hold (measured
# 2026-11-18). The count line comes back either way, and a build that
# fails, or a log with no count, exits 1.
set -uo pipefail
recount="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1: $2"; failed=1; }

# The stub: `nix eval --raw ATTR.outPath` prints /out/ATTR; `nix path-info
# --store S P` succeeds when $work/held/<basename> exists; `nix build`
# records its arguments, refuses --rebuild of an output not held, prints
# nothing for a held one built without --rebuild (nix runs nothing then;
# both measured), and otherwise prints $work/logs/<attr> as its log.
mkdir -p "$work/bin" "$work/held" "$work/logs" "$work/nondet"
# The stub starts with this bash's own path: a nix sandbox has no
# /usr/bin/env (as control-selftest.sh found).
cat >"$work/bin/nix" <<EOF
#!$BASH
case "\$1" in
  store) [ ! -e "$work/down" ] ;;
  eval) a="\${3%.outPath}"; printf '/out/%s' "\$a" ;;
  path-info) [ -e "$work/held/\$(basename "\$4")" ] ;;
  build)
    shift; echo "\$*" >> "$work/calls"
    attr="\${@: -1}"
    if printf '%s\n' "\$@" | grep -qx -- --rebuild && [ ! -e "$work/held/\$attr" ]; then
      echo "error: some outputs of '\$attr' are not valid, so checking is not possible" >&2; exit 1
    fi
    [ -e "$work/logs/\$attr.fail" ] && { echo "error: builder failed" >&2; exit 1; }
    # A rebuild of a check that keeps a timestamp in \$out: its log, then
    # nix's verdict that the output differs.
    if [ -e "$work/nondet/\$attr" ] && printf '%s\n' "\$@" | grep -qx -- --rebuild; then
      cat "$work/logs/\$attr" >&2; echo "error: derivation '\$attr' may not be deterministic: output differs" >&2; exit 1
    fi
    # A held output built without --rebuild runs nothing, so no log.
    if [ -e "$work/held/\$attr" ] && ! printf '%s\n' "\$@" | grep -qx -- --rebuild; then exit 0; fi
    cat "$work/logs/\$attr" >&2 2>/dev/null ;;
esac
EOF
chmod +x "$work/bin/nix"
run() { : >"$work/calls"; out="$(PATH="$work/bin:$PATH" bash "$recount" "$@" 2>&1)"; rc=$?; }

printf 'x-spec> 12 examples, 0 failures, 0 errors\n' >"$work/logs/x-spec"
printf 'y-spec> 7 examples, 1 failure\n' >"$work/logs/y-spec"
touch "$work/held/y-spec"
run x-spec y-spec
[ "$rc" = 0 ] && ok "two checks: exit 0" || bad "two checks: exit 0" "exit $rc: $out"
printf '%s\n' "$out" | grep -qx 'x-spec: 12 examples, 0 failures, 0 errors (built on the box)' && ok "not held: built, count shown" || bad "not held" "$out"
printf '%s\n' "$out" | grep -qx 'y-spec: 7 examples, 1 failure (rebuilt on the box)' && ok "held: rebuilt, count shown" || bad "held" "$out"
grep -q -- '--rebuild.* x-spec$' "$work/calls" && bad "not held: no --rebuild" "$(cat "$work/calls")" || ok "not held: no --rebuild"
grep -q -- '--rebuild.* y-spec$' "$work/calls" && ok "held: --rebuild" || bad "held: --rebuild" "$(cat "$work/calls")"
grep -q -- '--store ssh-ng://buildbox' "$work/calls" && ok "pinned to the box's store" || bad "pinned" "$(cat "$work/calls")"

touch "$work/logs/x-spec.fail"; run x-spec; rm "$work/logs/x-spec.fail"
[ "$rc" = 1 ] && printf '%s\n' "$out" | grep -q 'x-spec: the build failed' && ok "a failing build: named, exit 1" || bad "a failing build" "exit $rc: $out"

printf 'nothing to count\n' >"$work/logs/x-spec"; run x-spec
[ "$rc" = 1 ] && printf '%s\n' "$out" | grep -q 'carries no count or verdict line' && ok "no count line: named, exit 1" || bad "no count line" "exit $rc: $out"

run; [ "$rc" = 2 ] && ok "no attrs: usage, exit 2" || bad "no attrs" "exit $rc: $out"

# burl-support's break pass on ca2269d5.
printf 'x-spec> 12 examples, 0 failures\n' >"$work/logs/x-spec"
run x-spec
grep -q -- '--option substitute false.* x-spec$' "$work/calls" && ok "not held: built with substitution off" || bad "not held: substitution" "$(cat "$work/calls")"

touch "$work/nondet/y-spec"; run y-spec; rm "$work/nondet/y-spec"
[ "$rc" = 0 ] && printf '%s\n' "$out" | grep -q '^y-spec: 7 examples, 1 failure (rebuilt on the box; its output differs' && ok "a rebuild that differs: count shown, exit 0" || bad "a rebuild that differs" "exit $rc: $out"

touch "$work/logs/y-spec.fail"; run y-spec; rm "$work/logs/y-spec.fail"
[ "$rc" = 1 ] && printf '%s\n' "$out" | grep -q 'y-spec: the rebuild failed' && ok "a failing rebuild: named as a rebuild, exit 1" || bad "a failing rebuild" "exit $rc: $out"

printf 'c> 10 examples, 0 failures\nc> burl-coverage: all four suites at or above their floors\nc> 68 examples, 0 failures\n' >"$work/logs/burl-coverage"; run burl-coverage
printf '%s\n' "$out" | grep -qx 'burl-coverage: burl-coverage: all four suites at or above their floors (built on the box)' && ok "coverage: its verdict, not a suite's examples printed after it" || bad "coverage" "$out"

touch "$work/down"; run x-spec; rm "$work/down"
[ "$rc" = 2 ] && printf '%s\n' "$out" | grep -q 'does not answer' && ! grep -q . "$work/calls" && ok "box down: one message, exit 2, nothing built" || bad "box down" "exit $rc: $out; calls: $(cat "$work/calls")"

[ "$failed" = 0 ] && echo "recount: all cases passed"
exit "$failed"

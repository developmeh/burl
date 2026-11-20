#!/usr/bin/env bash
# perf/unjudged-selftest.sh -- checks.burl-perf-unjudged-selftest:
# perf/unjudged.sh against stubbed gate outputs and builders configs.
#
#   unjudged-selftest.sh [UNJUDGED]   (default: unjudged.sh beside this)
#
# Every case runs with HOME and BURL_BUILDERS set by the case, never the
# caller's, so a maintainer running it cannot turn an outsider case into
# a maintainer one.
#
# The gate outputs are STORE-ONLY: each case passes a path under
# /nonexistent-store, which is on no filesystem, and the stub reader
# (UNJUDGED_READ, run through bash: a build sandbox has no /usr/bin/env)
# serves it from this script's own directory -- as
# `nix store cat` serves a path that is only in the box's store while a
# builder is reserved (burl-support2's M1 on 1fbd1a9c). A step that reads
# the path off the disk finds nothing.
set -uo pipefail
step=${1:-$(dirname "$0")/unjudged.sh}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fails=0 cases=0

store=/nonexistent-store
mkdir -p "$work/store/judged" "$work/store/unjudged" "$work/store/garbled" "$work/store/none"
echo judged >"$work/store/judged/verdict"
echo "not-judged 8 cpus, Intel(R) Xeon(R) E-2334" >"$work/store/unjudged/verdict"
echo "maybe" >"$work/store/garbled/verdict"
[ ! -e "$store" ] || { echo "unjudged selftest: $store exists here, so the store-only paths are not" >&2; exit 2; }
cat >"$work/read" <<EOF
#!/usr/bin/env bash
# The stub \`nix store cat\`: $store/... is served from $work/store/...
case \$1 in $store/*) exec cat "$work/store/\${1#$store/}" ;; *) exit 1 ;; esac
EOF
chmod +x "$work/read"
mkdir -p "$work/home-maint/.config/burl" "$work/home-out" "$work/elsewhere"
touch "$work/home-maint/.config/burl/builders.toml" "$work/elsewhere/builders.toml"

# case NAME WANT_RC HOME BURL_BUILDERS GATE_OUT PATTERN... : each PATTERN
# (an ERE) must be in the output, or, starting with !, must not be.
case_() {
  local name=$1 want=$2 home=$3 bb=$4 gate=$5; shift 5
  cases=$((cases + 1))
  local out rc=0 bad=""
  out=$(env -u BURL_BUILDERS HOME="$home" ${bb:+BURL_BUILDERS="$bb"} UNJUDGED_READ="bash $work/read" bash "$step" "$gate" 2>&1) || rc=$?
  [ "$rc" = "$want" ] || bad="exit $rc, wanted $want"
  for p in "$@"; do
    if [ "${p:0:1}" = "!" ]; then
      grep -Eq -- "${p:1}" <<<"$out" && bad="${bad:+$bad; }a line matching /${p:1}/"
    else
      grep -Eq -- "$p" <<<"$out" || bad="${bad:+$bad; }no line matching /$p/"
    fi
  done
  if [ -n "$bad" ]; then fails=$((fails + 1)); echo "FAIL case $name: $bad"; sed 's/^/    | /' <<<"$out"; else echo "ok   case $name"; fi
}

# A judged gate is silent and green, for anyone.
case_ judged-outsider 0 "$work/home-out" "" "$store/judged" '!NOT JUDGED'
case_ judged-maintainer 0 "$work/home-maint" "" "$store/judged" '!NOT JUDGED'
# The outsider: no config at the default path, none named. Green, loud,
# and it names the file it looked for.
case_ unjudged-outsider 0 "$work/home-out" "" "$store/unjudged" \
  'NOT JUDGED on "8 cpus, Intel\(R\) Xeon\(R\) E-2334"' \
  "no builders config at $work/home-out/.config/burl/builders.toml" '!maintainer.s check \(builders'
# The maintainer by the default path, and by BURL_BUILDERS alone (the
# default path absent): red, naming the machine and the config found.
case_ unjudged-maintainer-default 1 "$work/home-maint" "" "$store/unjudged" \
  'NOT JUDGED on "8 cpus' "builders config at $work/home-maint/.config/burl/builders.toml" 'Add its rows'
case_ unjudged-maintainer-env 1 "$work/home-out" "$work/elsewhere/builders.toml" "$store/unjudged" \
  "builders config at $work/elsewhere/builders.toml"
# BURL_BUILDERS naming a file that is not there: only a maintainer sets
# it, so a moved or mistyped config is red, never an outsider's green
# (burl-support2), whatever the default path holds.
case_ unjudged-env-names-missing 2 "$work/home-out" "$work/elsewhere/gone.toml" "$store/unjudged" \
  "BURL_BUILDERS names $work/elsewhere/gone.toml, which is not there"
case_ unjudged-env-names-missing-with-default 2 "$work/home-maint" "$work/elsewhere/gone.toml" "$store/unjudged" \
  "which is not there"
# No verdict, or one it cannot read: never a pass.
case_ no-verdict 2 "$work/home-out" "" "$store/none" 'no verdict'
case_ garbled-verdict 2 "$work/home-out" "" "$store/garbled" 'unreadable verdict'

echo "unjudged selftest: $cases case(s), $fails failed"
[ "$fails" = 0 ]

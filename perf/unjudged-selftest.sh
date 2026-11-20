#!/usr/bin/env bash
# perf/unjudged-selftest.sh -- checks.burl-perf-unjudged-selftest:
# perf/unjudged.sh against stubbed gate outputs and builders configs.
#
#   unjudged-selftest.sh [UNJUDGED]   (default: unjudged.sh beside this)
#
# Every case runs with HOME and BURL_BUILDERS set by the case, never the
# caller's, so a maintainer running it cannot turn an outsider case into
# a maintainer one.
set -uo pipefail
step=${1:-$(dirname "$0")/unjudged.sh}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fails=0 cases=0

mkdir -p "$work/judged" "$work/unjudged" "$work/garbled" "$work/none"
echo judged >"$work/judged/verdict"
echo "not-judged 8 cpus, Intel(R) Xeon(R) E-2334" >"$work/unjudged/verdict"
echo "maybe" >"$work/garbled/verdict"
mkdir -p "$work/home-maint/.config/burl" "$work/home-out" "$work/elsewhere"
touch "$work/home-maint/.config/burl/builders.toml" "$work/elsewhere/builders.toml"

# case NAME WANT_RC HOME BURL_BUILDERS GATE_OUT PATTERN... : each PATTERN
# (an ERE) must be in the output, or, starting with !, must not be.
case_() {
  local name=$1 want=$2 home=$3 bb=$4 gate=$5; shift 5
  cases=$((cases + 1))
  local out rc=0 bad=""
  out=$(env -u BURL_BUILDERS HOME="$home" ${bb:+BURL_BUILDERS="$bb"} bash "$step" "$gate" 2>&1) || rc=$?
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
case_ judged-outsider 0 "$work/home-out" "" "$work/judged" '!NOT JUDGED'
case_ judged-maintainer 0 "$work/home-maint" "" "$work/judged" '!NOT JUDGED'
# The outsider: no config at the default path, none named. Green, loud,
# and it names the file it looked for.
case_ unjudged-outsider 0 "$work/home-out" "" "$work/unjudged" \
  'NOT JUDGED on "8 cpus, Intel\(R\) Xeon\(R\) E-2334"' \
  "no builders config at $work/home-out/.config/burl/builders.toml" '!maintainer.s check \(builders'
# The maintainer by the default path, and by BURL_BUILDERS alone (the
# default path absent): red, naming the machine and the config found.
case_ unjudged-maintainer-default 1 "$work/home-maint" "" "$work/unjudged" \
  'NOT JUDGED on "8 cpus' "builders config at $work/home-maint/.config/burl/builders.toml" 'Add its rows'
case_ unjudged-maintainer-env 1 "$work/home-out" "$work/elsewhere/builders.toml" "$work/unjudged" \
  "builders config at $work/elsewhere/builders.toml"
# BURL_BUILDERS replaces the default, as burl-route reads it: naming a
# file that is not there is no config, even with one at the default path.
case_ unjudged-env-names-missing 0 "$work/home-maint" "$work/elsewhere/gone.toml" "$work/unjudged" \
  "no builders config at $work/elsewhere/gone.toml"
# No verdict, or one it cannot read: never a pass.
case_ no-verdict 2 "$work/home-out" "" "$work/none" 'no verdict'
case_ garbled-verdict 2 "$work/home-out" "" "$work/garbled" 'unreadable verdict'

echo "unjudged selftest: $cases case(s), $fails failed"
[ "$fails" = 0 ]

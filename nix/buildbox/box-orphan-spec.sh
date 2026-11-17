#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034,SC2329
# (box.sh is sourced from an argument, and the functions stubbed here,
# aws and instance_id, are called from it.)
#
# box-orphan-spec.sh BOX_SH [--mutants]: box.sh's name_orphans (plan 281,
# ORPHANBOX; checks.burl-buildbox-orphans). box.sh is sourced for its
# functions only, under a HOME of the spec's own, and aws and instance_id
# are shell functions here: nothing reaches AWS, tofu or a box.
#
#   - a STOPPED orphan beside the state's RUNNING box (2026-11-17's case):
#     named, on stderr, as "box: ORPHAN <id> ...", with a terminate
#     command naming it alone;
#   - no orphan: the state's own box is never named, and nothing printed;
#   - an empty state: every burl-buildbox AWS holds is an orphan;
#   - a listing that fails: says it could not look, returns 0, names none;
#   - the listing asks only for burl-buildbox instances that are not
#     terminated (pending, running, stopping, stopped);
#   - up, down and status each call it.
# With --mutants, each rule is broken in a copy of box.sh, one at a time,
# and the spec must fail against every copy.
set -uo pipefail
box_sh="$(readlink -f "${1:?box.sh}")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

spec() { # box.sh -> 0 when every case holds
  (
    failed=0
    ok() { echo "ok: $1"; }
    bad() { echo "FAIL: $1: $2"; failed=1; }
    export HOME="$work/home"
    mkdir -p "$HOME"
    BOX_SH_FUNCTIONS_ONLY=1 source "$1"
    set +e
    # The stubs. AWS_LIST is what describe-instances prints, AWS_FAIL makes
    # it fail, and every call's arguments are kept. STATE_ID is the state's
    # instance; empty, the state names none.
    aws() {
      printf '%s\n' "$*" >>"$work/aws.calls"
      [ -z "${AWS_FAIL:-}" ] || { echo "An error occurred (RequestLimitExceeded)" >&2; return 254; }
      printf '%b' "${AWS_LIST:-}"
    }
    instance_id() { [ -n "${STATE_ID:-}" ] || return 1; echo "$STATE_ID"; }
    run() { # -> $work/out (stdout), $work/err (stderr), $work/rc
      : >"$work/aws.calls"
      name_orphans >"$work/out" 2>"$work/err"
      echo $? >"$work/rc"
    }
    running=i-08c2f7406fa0e784b
    stopped=i-0379132d123d01d1e

    # 2026-11-17: a stopped orphan beside the state's running box.
    STATE_ID=$running AWS_LIST="$running\trunning\tm7a.4xlarge\t2026-11-17T21:20:00+00:00\n$stopped\tstopped\tm7a.2xlarge\t2026-11-17T11:08:00+00:00\n" run
    if [ "$(cat "$work/rc")" = 0 ] && [ ! -s "$work/out" ] \
      && grep -q "^box: ORPHAN $stopped (stopped, m7a.2xlarge, launched 2026-11-17T11:08:00+00:00) " "$work/err" \
      && ! grep -q "ORPHAN $running" "$work/err" \
      && grep -q "^box: ORPHAN to terminate .*: aws ec2 terminate-instances --profile burl-buildbox --region us-east-2 --instance-ids $stopped\$" "$work/err"; then
      ok "a stopped orphan beside the state's running box: named on stderr, with a terminate command for it alone"
    else
      bad "a stopped orphan beside a running box" "rc $(cat "$work/rc"), out [$(cat "$work/out")], err [$(tr '\n' '|' <"$work/err")]"
    fi

    # No orphan: the state's own box only.
    STATE_ID=$running AWS_LIST="$running\trunning\tm7a.8xlarge\t2026-11-17T22:00:00+00:00\n" run
    if [ "$(cat "$work/rc")" = 0 ] && [ ! -s "$work/err" ] && [ ! -s "$work/out" ]; then
      ok "no orphan: the state's own box is never named, and nothing is printed"
    else
      bad "no orphan" "rc $(cat "$work/rc"), err [$(tr '\n' '|' <"$work/err")]"
    fi

    # An empty state: whatever AWS holds is an orphan.
    STATE_ID="" AWS_LIST="$stopped\tstopped\tm7a.2xlarge\t2026-11-17T11:08:00+00:00\n" run
    if [ "$(grep -c '^box: ORPHAN i-' "$work/err")" = 1 ] && grep -q "instance-ids $stopped\$" "$work/err"; then
      ok "an empty state: the box AWS holds is named an orphan"
    else
      bad "an empty state" "err [$(tr '\n' '|' <"$work/err")]"
    fi

    # A box an `up` is launching right now: in AWS, not yet in the state.
    # Named as maybe in flight, never in the terminate line (burl-support,
    # F1). Beside a stale orphan, the terminate line names the stale one
    # alone.
    fresh=i-0aaaaaaaaaaaaaaaa
    just_now="$(date -u -d '-30 seconds' +%Y-%m-%dT%H:%M:%S+00:00)"
    STATE_ID=$running AWS_LIST="$running\trunning\tm7a.8xlarge\t2026-11-17T22:00:00+00:00\n$fresh\tpending\tm7a.8xlarge\t$just_now\n" run
    if grep -q "^box: ORPHAN? $fresh (pending, m7a.8xlarge, launched $just_now, [0-9]* s ago) is not in the state yet" "$work/err" \
      && ! grep -q 'terminate-instances' "$work/err" && ! grep -q "^box: ORPHAN $fresh" "$work/err"; then
      ok "a box launched 30 s ago beside the state's: named as maybe an up in flight, and no terminate line"
    else
      bad "a box launched 30 s ago" "err [$(tr '\n' '|' <"$work/err")]"
    fi
    STATE_ID=$running AWS_LIST="$running\trunning\tm7a.8xlarge\t2026-11-17T22:00:00+00:00\n$fresh\tpending\tm7a.8xlarge\t$just_now\n$stopped\tstopped\tm7a.2xlarge\t2026-11-17T11:08:00+00:00\n" run
    if grep -q "instance-ids $stopped\$" "$work/err" && ! grep 'terminate-instances' "$work/err" | grep -q "$fresh"; then
      ok "a fresh box beside a stale orphan: the terminate line names the stale one alone"
    else
      bad "a fresh box beside a stale orphan" "err [$(tr '\n' '|' <"$work/err")]"
    fi

    # A listing that fails: no orphan claimed, and up, down and status go on.
    STATE_ID=$running AWS_FAIL=1 run
    if [ "$(cat "$work/rc")" = 0 ] && grep -q '^box: could not list the burl-buildbox instances AWS holds' "$work/err" && ! grep -q 'ORPHAN' "$work/err"; then
      ok "a listing that fails: says so, names none, and returns 0"
    else
      bad "a failed listing" "rc $(cat "$work/rc"), err [$(tr '\n' '|' <"$work/err")]"
    fi

    # The listing asks only for burl-buildbox instances not terminated.
    if grep -q 'Name=tag:Name,Values=burl-buildbox' "$work/aws.calls" && grep -q 'Name=instance-state-name,Values=pending,running,stopping,stopped' "$work/aws.calls"; then
      ok "the listing asks for burl-buildbox instances in pending, running, stopping or stopped only"
    else
      bad "the listing's filters" "$(cat "$work/aws.calls")"
    fi

    # up, down and status each name orphans, straight after init. The block
    # is read whole before it is searched: under pipefail, `awk | grep -q`
    # fails whenever grep stops early and awk, still writing a long block,
    # gets SIGPIPE.
    for a in up down status; do
      blk="$(awk -v a="  $a)" '$0 == a { on = 1; next } on && /^  [a-z]+\)$/ { exit } on' "$1")"
      if grep -qx '    name_orphans' <<<"$blk"; then
        ok "box $a names orphans"
      else
        bad "box $a" "does not call name_orphans"
      fi
    done
    exit $failed
  )
}

if spec "$box_sh"; then echo "box-orphan-spec: every case holds"; else echo "box-orphan-spec: FAILED"; exit 1; fi
[ "${2:-}" = --mutants ] || exit 0

# One mutant per rule, each in a copy of box.sh.
mutate() { # name sed-expression
  sed "$2" "$box_sh" >"$work/box.sh"
  if cmp -s "$box_sh" "$work/box.sh"; then echo "FAIL: mutant $1 did not land"; return 1; fi
  if spec "$work/box.sh" >"$work/mlog" 2>&1; then echo "FAIL: mutant $1 SURVIVED"; return 1; fi
  echo "ok: mutant $1: red ($(grep -m1 '^FAIL' "$work/mlog" | cut -c1-90))"
}
mfailed=0
mutate ownbox 's/^    \[ "\$id" != "\$own" \] || continue # rule:ownbox$/    true # rule:ownbox/' || mfailed=1
mutate stdout 's/; it bills, and nothing here uses it" >&2$/; it bills, and nothing here uses it"/' || mfailed=1
mutate statefilter 's/ Name=instance-state-name,Values=pending,running,stopping,stopped//' || mfailed=1
mutate fatal '/none was checked for an orphan/{n;s/return 0/return 1/}' || mfailed=1
mutate inflight 's/-lt 600 \]; then # rule:inflight$/-lt 0 ]; then # rule:inflight/' || mfailed=1
mutate noupcall '/^    up_args=("\$@")$/{n;n;s/^    name_orphans$/    true/}' || mfailed=1
exit $mfailed

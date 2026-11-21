#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2329
# (The stubs below are called from the status arm this spec evals.)
#
# box-terminate-spec.sh BOX_SH MAIN_TF [--mutants]: an idle build box is
# destroyed with its disk, not stopped (plan 281, SLICE BOXTERM 1635;
# checks.burl-buildbox-terminate). It restores what Paul ruled before
# 09e67181 ("who cares if it gets destroyed it doesn't take long to
# standup") and he asked for again on 2026-11-21. Nothing here reaches
# AWS, tofu or a box.
#
#   - main.tf's launch template says a shutdown from inside the box
#     TERMINATES it, so idle.sh's power-off ends the instance and its
#     root disk (delete_on_termination = true);
#   - `up` replaces the fleet when the state's instance is terminated,
#     shutting-down or gone, which is every wake after an idle auto-down;
#   - `status` says a terminated or unknown box ended itself when idle and
#     that `up` makes a new one, in the status arm run against stubs, and
#     still says stopped for a box someone stopped by hand;
#   - name_orphans lists only instances that are not terminated, so a box
#     that ended itself is never an orphan (box-orphan-spec.sh pins the
#     four states it does list; this pins that no fifth is added).
# With --mutants, each rule is broken in a copy, one at a time, and the
# spec must fail against every copy.
set -uo pipefail
box_sh="$(readlink -f "${1:?box.sh}")"
main_tf="$(readlink -f "${2:?main.tf}")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

spec() { # box.sh main.tf -> 0 when every case holds
  (
    failed=0
    ok() { echo "ok: $1"; }
    bad() { echo "FAIL: $1: $2"; failed=1; }

    if grep -Eq '^[[:space:]]*instance_initiated_shutdown_behavior[[:space:]]*=[[:space:]]*"terminate"[[:space:]]*$' "$2"; then
      ok "the launch template terminates the box on a shutdown from inside"
    else
      bad "launch template" "instance_initiated_shutdown_behavior is not \"terminate\": $(grep -n 'instance_initiated_shutdown_behavior' "$2" | tr '\n' '|')"
    fi

    # `up`'s gone branch, read as text: the replace has to sit in the arm
    # for terminated | shutting-down | gone.
    blk="$(awk '/^      terminated \| shutting-down \| gone\)$/ { on = 1; next } on && /^        ;;$/ { exit } on' "$1")"
    if grep -q -- '-replace=aws_ec2_fleet.builder\[0\]' <<<"$blk"; then
      ok "up replaces the fleet when the state's instance is terminated, shutting-down or gone"
    else
      bad "up's gone branch" "no -replace=aws_ec2_fleet.builder[0] in [$(tr '\n' '|' <<<"$blk")]"
    fi

    # name_orphans' listing never asks for terminated instances.
    filt="$(grep -o 'Name=instance-state-name,Values=[a-z,-]*' "$1" | head -1)"
    if [ "$filt" = "Name=instance-state-name,Values=pending,running,stopping,stopped" ]; then
      ok "the orphan listing excludes terminated instances: $filt"
    else
      bad "orphan listing" "filter is [$filt]"
    fi

    # The status arm, evaled against stubs.
    arm="$(awk '$0 == "  status)" { on = 1; next } on && /^  [a-z-]+\)$/ { exit } on' "$1")"
    status_of() { # STATE -> $work/out, $work/rc
      (
        die() { echo "die: $*" >&2; exit 1; }
        init() { :; }
        name_orphans() { :; }
        instance_id() { echo i-0abc; }
        instance_state() { echo "$STATE"; }
        describe() { echo "m7a.4xlarge"; }
        ssh_builder() { :; }
        eval "$arm"
      ) >"$work/out" 2>"$work/err"
      echo $? >"$work/rc"
    }
    for s in terminated gone shutting-down; do
      STATE=$s status_of
      if [ "$(cat "$work/rc")" = 0 ] && grep -q "terminated itself when idle" "$work/out" \
        && grep -q 'just box up. makes a new box' "$work/out" && ! grep -qi 'stale' "$work/out"; then
        ok "status, state $s: says the box ended itself when idle and up makes a new one"
      else
        bad "status, state $s" "rc $(cat "$work/rc"), out [$(tr '\n' '|' <"$work/out")]"
      fi
    done
    STATE=stopped status_of
    if grep -q 'stopped' "$work/out" && grep -q 'starts it' "$work/out"; then
      ok "status, state stopped: a box stopped by hand is still said to be stopped, and started by up"
    else
      bad "status, state stopped" "out [$(tr '\n' '|' <"$work/out")]"
    fi

    # AC7: `down` terminates a burl-buildbox AWS holds that the state does
    # not name. An instant fleet is purged by AWS after a few days, so a
    # box that old is in AWS and in no state, and destroying the fleet
    # (apply false) terminates nothing (2026-11-21: `down` printed "box
    # destroyed" over a running box). box.sh is sourced for its functions,
    # with aws and instance_id stubbed: the state names no instance.
    (
      export HOME="$work/home7"
      mkdir -p "$HOME"
      BOX_SH_FUNCTIONS_ONLY=1 source "$1"
      set +e
      aws() {
        printf '%s\n' "$*" >>"$work/aws7.calls"
        case "$*" in
          *describe-instances*) [ -z "${AWS_FAIL:-}" ] || { echo "An error occurred (RequestLimitExceeded)" >&2; return 254; }; printf '%b' "${AWS_LIST:-}" ;;
          *terminate-instances*) printf 'i-x\tshutting-down\n' ;;
        esac
      }
      instance_id() { [ -n "${STATE_ID:-}" ] || return 1; echo "$STATE_ID"; }
      run7() { : >"$work/aws7.calls"; terminate_orphans >"$work/out7" 2>"$work/err7"; echo $? >"$work/rc7"; }
      old=i-0a739afc598fe9cac
      new=i-0aaaaaaaaaaaaaaaa
      just_now="$(date -u -d '-30 seconds' +%Y-%m-%dT%H:%M:%S+00:00)"
      if ! declare -F terminate_orphans >/dev/null; then
        bad "AC7" "box.sh has no terminate_orphans"
      else
        STATE_ID="" AWS_LIST="$old\trunning\tm7a.4xlarge\t2026-11-17T21:20:00+00:00\n" run7
        if [ "$(cat "$work/rc7")" = 0 ] && grep -q "terminate-instances --instance-ids $old " "$work/aws7.calls" \
          && grep -q "^box: terminated $old" "$work/out7"; then
          ok "AC7: a box AWS holds and the state does not name is terminated, and named on stdout"
        else
          bad "AC7 terminate" "rc $(cat "$work/rc7"), calls [$(tr '\n' '|' <"$work/aws7.calls")], out [$(cat "$work/out7")]"
        fi
        STATE_ID="" AWS_LIST="$new\tpending\tr6i.2xlarge\t$just_now\n" run7
        if ! grep -q 'terminate-instances' "$work/aws7.calls"; then
          ok "AC7: a box launched 30 s ago (an up in flight) is left alone"
        else
          bad "AC7 in flight" "terminated: $(cat "$work/aws7.calls")"
        fi
        STATE_ID=$old AWS_LIST="$old\trunning\tm7a.4xlarge\t2026-11-17T21:20:00+00:00\n" run7
        if ! grep -q 'terminate-instances' "$work/aws7.calls"; then
          ok "AC7: the state's own box is never terminated here"
        else
          bad "AC7 own box" "terminated: $(cat "$work/aws7.calls")"
        fi
        STATE_ID="" AWS_FAIL=1 AWS_LIST="" run7
        if [ "$(cat "$work/rc7")" = 0 ] && ! grep -q 'terminate-instances' "$work/aws7.calls" && grep -q 'could not list' "$work/err7"; then
          ok "AC7: a listing that fails terminates nothing, says so, and returns 0"
        else
          bad "AC7 failed listing" "rc $(cat "$work/rc7"), calls [$(tr '\n' '|' <"$work/aws7.calls")]"
        fi
      fi
      exit $failed
    )
    [ $? = 0 ] || failed=1
    # down calls it after apply false (the fleet's destroy), not before.
    blk="$(awk '$0 == "  down)" { on = 1; next } on && /^  [a-z-]+\)$/ { exit } on' "$1")"
    if grep -n 'apply false\|terminate_orphans' <<<"$blk" | awk -F: '/apply false/ { a = $1 } /terminate_orphans/ { t = $1 } END { exit !(a && t && t > a) }'; then
      ok "AC7: down calls terminate_orphans after apply false"
    else
      bad "AC7 down" "terminate_orphans does not follow apply false in [$(tr '\n' '|' <<<"$blk")]"
    fi
    exit $failed
  )
}

if spec "$box_sh" "$main_tf"; then echo "box-terminate-spec: every case holds"; else echo "box-terminate-spec: FAILED"; exit 1; fi
[ "${3:-}" = --mutants ] || exit 0

mutate() { # name file(box|tf) sed-expression
  local src="$box_sh" a="$work/box.sh" b="$main_tf"
  if [ "$2" = tf ]; then src="$main_tf"; a="$box_sh"; b="$work/main.tf"; sed "$3" "$src" >"$b"; else sed "$3" "$src" >"$a"; fi
  if cmp -s "$src" "$work/$([ "$2" = tf ] && echo main.tf || echo box.sh)"; then echo "FAIL: mutant $1 did not land"; return 1; fi
  if spec "$a" "$b" >"$work/mlog" 2>&1; then echo "FAIL: mutant $1 SURVIVED"; return 1; fi
  echo "ok: mutant $1: red ($(grep -m1 '^FAIL' "$work/mlog" | cut -c1-90))"
}
mfailed=0
mutate template tf 's/^\(  instance_initiated_shutdown_behavior = \)"terminate"/\1"stop"/' || mfailed=1
mutate noreplace box 's/^        replace_first=("-replace=aws_ec2_fleet.builder\[0\]")$/        replace_first=()/' || mfailed=1
mutate orphanterminated box 's/Values=pending,running,stopping,stopped/Values=pending,running,stopping,stopped,terminated/' || mfailed=1
mutate statuswording box 's/terminated itself when idle/is stale/' || mfailed=1
mutate nodowncall box 's/^    terminate_orphans || die .*$/    true/' || mfailed=1
mutate freshkilled box 's/-lt 600 \]; then # rule:inflight$/-lt 0 ]; then # rule:inflight/' || mfailed=1
mutate ownkilled box 's/^    \[ "\$id" != "\$own" \] || continue # rule:ownbox$/    true # rule:ownbox/' || mfailed=1
mutate silent box 's/^    echo "box: terminated \$id, .*$/    true/' || mfailed=1
exit $mfailed

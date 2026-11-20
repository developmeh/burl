#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034,SC2329
# (box.sh is sourced from an argument, and aws, stubbed here, is called
# from it.)
#
# box-types-spec.sh BOX_SH [--mutants]: box.sh's use_types, for the
# `just box up [type...]` leftovers of plan 281 BUILDBOX
# (checks.burl-buildbox-types). box.sh is sourced for its functions only,
# under a HOME of the spec's own, and aws is a shell function here that
# answers describe-instance-types from a table: nothing reaches AWS, tofu
# or a box.
#
#   - N4: a type with a hyphen after the dot (`c7i.metal-24xl`) is taken;
#     a name that is no instance type is still refused;
#   - N3: a type outside the Standard quota's families (g5, and the
#     own-quota families that share a letter with it: inf, hpc, mac) is
#     refused, naming L-1216C47A; m, r, i, t and z types are taken;
#   - N1: types of different vCPU counts are refused in one message that
#     names each type with its count; types of one count are taken;
#   - if AWS cannot be asked for the counts, it says so and goes on
#     (main.tf refuses the list at plan time);
#   - the running box's types, read back for `down`, are judged by none of
#     these, and AWS is not asked about them.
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
    types_file="$work/types"
    rm -f "$types_file"
    # describe-instance-types, from a table, in AWS's own order (not the
    # one asked); AWS_FAIL makes it fail. Every call is kept.
    aws() {
      printf '%s\n' "$*" >>"$work/aws.calls"
      [ -z "${AWS_FAIL:-}" ] || { echo "An error occurred (UnauthorizedOperation)" >&2; return 254; }
      local a
      for a in "$@"; do
        case $a in
          m7a.2xlarge) printf 'm7a.2xlarge\t8\n' ;;
          r6i.2xlarge) printf 'r6i.2xlarge\t8\n' ;;
          r6i.4xlarge) printf 'r6i.4xlarge\t16\n' ;;
          m7a.4xlarge) printf 'm7a.4xlarge\t16\n' ;;
        esac
      done | sort
    }
    run() { # TYPE... -> $work/out, $work/err, $work/rc; use_types in a subshell, as die exits
      : >"$work/aws.calls"
      (use_types "$@") >"$work/out" 2>"$work/err"
      echo $? >"$work/rc"
    }
    taken() { [ "$(cat "$work/rc")" = 0 ] && grep -q "^box: instance types: $1 (given)$" "$work/out"; }
    refused() { [ "$(cat "$work/rc")" != 0 ] && grep -q "$1" "$work/err"; }

    # N4.
    run c7i.metal-24xl
    if taken c7i.metal-24xl; then ok "N4: a hyphen after the dot is an instance type"; else bad "N4" "c7i.metal-24xl was not taken: $(cat "$work/err")"; fi
    run r6i.4xlarge_x
    if refused "not an instance type: 'r6i.4xlarge_x'"; then ok "N4: a name that is no instance type is still refused"; else bad "N4 control" "r6i.4xlarge_x was not refused"; fi

    # N3.
    for t in g5.2xlarge inf2.xlarge hpc7a.96xlarge mac2.metal; do
      run "$t"
      if refused "$t is not a standard instance family.*L-1216C47A"; then ok "N3: $t is refused, naming the quota it is not counted by"; else bad "N3 $t" "not refused: rc $(cat "$work/rc"), $(cat "$work/err")"; fi
    done
    for t in m7a.4xlarge m7a.2xlarge r6i.4xlarge i4i.2xlarge t3.2xlarge z1d.2xlarge; do
      run "$t"
      if taken "$t"; then ok "N3: $t, a Standard family, is taken"; else bad "N3 $t" "not taken: $(cat "$work/err")"; fi
    done

    # N1.
    run m7a.2xlarge r6i.4xlarge
    if refused "^box: these instance types have different vCPU counts: m7a.2xlarge 8, r6i.4xlarge 16\. " \
      && [ "$(wc -l <"$work/err")" = 1 ] && grep -q -- '--instance-types m7a.2xlarge r6i.4xlarge' "$work/aws.calls"; then
      ok "N1: a mixed list is refused in one message naming each type's vCPU count"
    else
      bad "N1" "rc $(cat "$work/rc"), err: $(cat "$work/err")"
    fi
    run m7a.2xlarge r6i.2xlarge
    if taken "m7a.2xlarge r6i.2xlarge"; then ok "N1: types of one vCPU count are taken"; else bad "N1 control" "not taken: $(cat "$work/err")"; fi

    # AWS cannot be asked.
    # Its return is asked directly too: box.sh runs under `set -e`, which
    # would end `up` on a nonzero one, and that cannot be reproduced here,
    # because `set -e` is ignored inside the `if` every spec run sits in.
    AWS_FAIL=1 run m7a.2xlarge r6i.4xlarge
    (AWS_FAIL=1 one_vcpu_count m7a.2xlarge r6i.4xlarge) 2>/dev/null
    lookup_rc=$?
    if taken "m7a.2xlarge r6i.4xlarge" && [ "$lookup_rc" = 0 ] && grep -q "could not read the types' vCPU counts" "$work/err"; then
      ok "an unanswered vCPU lookup is said and left to main.tf"
    else
      bad "lookup failure" "rc $(cat "$work/rc"), err: $(cat "$work/err")"
    fi

    # The running box's types: what `down` reads.
    printf '%s\n' g5.2xlarge r6i.4xlarge >"$types_file"
    run
    if [ "$(cat "$work/rc")" = 0 ] && grep -q "^box: instance types: g5.2xlarge r6i.4xlarge (the running box's" "$work/out" && [ ! -s "$work/aws.calls" ]; then
      ok "the running box's types are not judged, and AWS is not asked"
    else
      bad "running box's types" "rc $(cat "$work/rc"), err: $(cat "$work/err"), aws: $(cat "$work/aws.calls")"
    fi
    rm -f "$types_file"
    exit $failed
  )
}

if spec "$box_sh"; then echo "box-types-spec: every case holds"; else echo "box-types-spec: FAILED"; exit 1; fi
[ "${2:-}" = --mutants ] || exit 0

# One mutant per rule, each in a copy of box.sh.
mutate() { # name sed-expression
  sed "$2" "$box_sh" >"$work/box.sh"
  if cmp -s "$box_sh" "$work/box.sh"; then echo "FAIL: mutant $1 did not land"; return 1; fi
  if spec "$work/box.sh" >"$work/mlog" 2>&1; then echo "FAIL: mutant $1 SURVIVED"; return 1; fi
  echo "ok: mutant $1: red ($(grep -m1 '^FAIL' "$work/mlog" | cut -c1-90))"
}
mfailed=0
mutate dotted 's/\\\.\[a-z0-9-\]+\$ \]\]/\\.[a-z0-9]+$ ]]/' || mfailed=1
mutate family 's/^    \[acdhimrtz\]\*) return 0 ;;$/    *) return 0 ;;/' || mfailed=1
mutate ownquota 's/^    hpc\* | dl\* | inf\* | trn\* | mac\*) return 1 ;;$/    hpc* | dl* | trn*) return 1 ;;/' || mfailed=1
mutate mixed 's/^  die "these instance types have different vCPU counts/  return 0; die "x/' || mfailed=1
mutate given 's/^  if \[ "\$from" = given \]; then$/  if true; then/' || mfailed=1
mutate fatal '/could not read the types/{n;s/return 0/return 1/}' || mfailed=1
exit $mfailed

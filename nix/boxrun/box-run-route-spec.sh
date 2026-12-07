#!/usr/bin/env bash
# box-run-route-spec.sh BOX_RUN_SH BOX_FETCH_SH: `just box-judge`,
# `just box-control` and `just box-spec` build where burl-route routes a
# boxbuild, the desktop or the AWS box, and not only when
# ~/.ssh/buildbox.addr exists (plan 281 BOXRUN-DESK: with the AWS box down
# and its address file gone, every judge was refused while the desktop
# stood free).
#
# Nothing is built and no builder is asked. Four stubs stand in: the
# build-slot wrapper (records its argv and BURL_BUILD_KIND, prints an
# output path), `burl-route` (prints a plan: the desktop pinned to its own
# store, the AWS box, a woken AWS box, or nowhere), `nix` (answers `store
# ls`, `store cat` and `path-info` from a directory that plays the
# desktop's store, and builds a `spec` run here), and `ssh` (records the
# session that keeps the AWS box awake). HOME is scratch, so there is no
# ~/.ssh/buildbox.addr in any arm. The AWS arms use the stub router only:
# the real AWS box is reserved while this is written.
set -uo pipefail
box_run=$1 fetch=$2
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME=$T/home
mkdir -p "$HOME/.ssh"
export GIT_AUTHOR_NAME=spec GIT_AUTHOR_EMAIL=spec@example.invalid
export GIT_COMMITTER_NAME=spec GIT_COMMITTER_EMAIL=spec@example.invalid
sh=$(command -v bash)

# box-run.sh finds its repository from its own path; the judge reads the
# picture-oracle pin for its banner, and OLD and NEW are its commits.
repo=$T/repo
mkdir -p "$repo/nix/boxrun" "$repo/plantuml" "$repo/backend/spec"
cp "$box_run" "$repo/nix/boxrun/box-run.sh"
cp "$fetch" "$repo/nix/boxrun/box-fetch.sh"
echo "1.2026.8 stub" > "$repo/plantuml/picture-oracle.pin"
echo 'it "x" { }' > "$repo/backend/spec/x_spec.cr"
git -C "$repo" init -q && git -C "$repo" add -A && git -C "$repo" commit -qm base
rev=$(git -C "$repo" rev-parse HEAD)
src=$T/src
mkdir -p "$src"
echo '@startuml' > "$src/a.puml"
printf '%s\n' "$src/a.puml" > "$T/list"

# The results a run reads back: a judge's, a control's, a spec's.
mkjudge() { mkdir -p "$1" && echo "judge stderr" > "$1/stderr" && echo "EQ a.puml $2" > "$1/verdicts" && echo 0 > "$1/rc"; }
mkcontrol() { mkdir -p "$1" && echo "1 EQ $2" > "$1/tally" && : > "$1/stderr" && echo "EQ a.puml" > "$1/verdicts" && echo 0 > "$1/rc"; }
mkjudge "$T/desk-store/nix/store/res-desk-judge" desk
mkcontrol "$T/desk-store/nix/store/res-desk-control" desk
mkjudge "$T/local/res-aws-judge" aws
mkjudge "$T/local/res-wake-judge" woken

# The slot stub: records its argv and the kind, prints $STUB_OUT, exits
# $STUB_SLOT_RC.
cat > "$T/slot" << STUB
#!$sh
printf 'kind=%s %s\n' "\${BURL_BUILD_KIND-}" "\$*" > "$T/slot.argv"
printf '%s\n' "\${STUB_OUT-}"
exit "\${STUB_SLOT_RC:-0}"
STUB
# The router stub: a plan for STUB_ROUTE, as \`burl-route plan\` prints one.
cat > "$T/route" << STUB
#!$sh
echo "\$*" >> "$T/route.asked"
case \${STUB_ROUTE-} in
  desk) printf '%s\n' 'why: aws: reserved; not used' 'why: desktop: answered "free"' 'route: desktop pool=deskcheck lock=deskcheck1' 'pin: on desktop: NIX_CONFIG+=store = ssh-ng://desk-store' 'exit: 0' ;;
  aws) printf '%s\n' 'why: desktop: answered "busy"' 'route: aws pool=boxcheck lock=wait' 'exit: 0' ;;
  wake) printf '%s\n' 'why: aws: does not answer' 'route: wake aws' 'if-woken-free: aws pool=boxcheck lock=wait' 'exit: 0' ;;
  *) printf '%s\n' 'why: aws: reserved; not used' 'why: desktop: answered "busy"' 'exit: 2' ;;
esac
STUB
# The nix stub: a store named by --store is a directory under \$T; a
# \`build\` is a spec run here; \`config show builders\` names the desktop,
# as /etc/nix/machines does.
cat > "$T/bin-nix" << STUB
#!$sh
echo "\$*" >> "$T/nix.asked"
case "\$1" in
  config) echo "ssh-ng://samuraipanzer@deskbox x86_64-linux"; exit 0 ;;
  build)
    mkdir -p "$T/local/res-spec" && echo "spec ran here" > "$T/local/res-spec/log" && echo 0 > "$T/local/res-spec/rc"
    echo "$T/local/res-spec"; exit 0 ;;
  path-info) shift; [ "\$1" = --store ] && { s=\$2; p=\$3; [ -e "$T/\$(basename "\$s")\$p" ]; exit; }; exit 1 ;;
  store)
    sub=\$2; shift 2; [ "\$1" = --store ] && { s=\$2; shift 2; }
    root="$T/\$(basename "\$s")"
    if [ "\$sub" = cat ]; then cat "\$root\$1"; exit; fi
    if [ "\$sub" = ping ]; then exit 0; fi
    ( cd "\$root\$2" && find . -type f | sort | while read -r f; do printf -- '-r--r--r-- %20d %s\n' "\$(wc -c < "\$f")" "\$f"; done )
    ;;
esac
STUB
cat > "$T/bin-ssh" << STUB
#!$sh
echo "\$*" >> "$T/ssh.asked"
cat > /dev/null
STUB
chmod +x "$T/slot" "$T/route" "$T/bin-nix" "$T/bin-ssh"
mkdir -p "$T/bin"
ln -s "$T/bin-nix" "$T/bin/nix"
ln -s "$T/bin-ssh" "$T/bin/ssh"
export PATH=$T/bin:$PATH BURL_BUILDSLOT=$T/slot BURL_ROUTE=$T/route

ok=0 failed=0
pass() { echo "ok: $1"; ok=$((ok + 1)); }
fail() { echo "not ok: $1"; sed 's/^/    /' "$T/err" >&2; failed=$((failed + 1)); }

# run ROUTE OUT KIND ARGS...: one box-run.sh run; sets rc. The stubs'
# records start empty.
run() {
  export STUB_ROUTE=$1 STUB_OUT=$2
  shift 2
  rm -f "$T/slot.argv" "$T/ssh.asked" "$T/route.asked"
  bash "$repo/nix/boxrun/box-run.sh" "$@" > "$T/stdout" 2> "$T/err"
  rc=$?
}
slot_ran() { [ -f "$T/slot.argv" ]; }

# 1. The desktop free, the AWS box down: a judge builds on the desktop,
# through the wrapper as a boxbuild evaluated here, and its verdicts are
# read back out of the desktop's store.
run desk /nix/store/res-desk-judge judge "$src" "$rev" "$rev"
if [ "$rc" = 0 ] && grep -qx 'EQ a.puml desk' "$T/stdout" && slot_ran &&
  grep -q '^kind=boxbuild nix build -L --eval-store auto ' "$T/slot.argv" && grep -q 'on the desktop' "$T/err"; then
  pass "judge, the AWS box down and the desktop free: built on the desktop, verdicts read from its store"
else
  fail "judge on the desktop (rc $rc)"
fi
if [ ! -e "$T/ssh.asked" ]; then
  pass "judge on the desktop: no session is held open to the AWS box"
else
  fail "judge on the desktop held an AWS session: $(cat "$T/ssh.asked")"
fi

# 2. The same for a control: its tally, and where its verdicts now are.
run desk /nix/store/res-desk-control control "$rev" "$rev" "$T/list"
if [ "$rc" = 0 ] && grep -qx '1 EQ desk' "$T/stdout" && grep -q 'verdicts (control.sh.s OUT) are /' "$T/err" &&
  ! grep -q 'verdicts (control.sh.s OUT) are /nix/store/res-desk-control' "$T/err"; then
  pass "control on the desktop: its tally printed, its verdicts read back to a directory here"
else
  fail "control on the desktop (rc $rc)"
fi

# 3. The AWS box (stub router only): built there, the result here, and a
# session held open so the box cannot stop mid-run.
run aws "$T/local/res-aws-judge" judge "$src" "$rev" "$rev"
if [ "$rc" = 0 ] && grep -qx 'EQ a.puml aws' "$T/stdout" && grep -q 'on the AWS box' "$T/err" && grep -q 'buildbox' "$T/ssh.asked" 2> /dev/null; then
  pass "judge routed to the AWS box: built there, with the keep-awake session"
else
  fail "judge on the AWS box (rc $rc)"
fi

# 4. A stopped AWS box the router wakes is a route too.
run wake "$T/local/res-wake-judge" judge "$src" "$rev" "$rev"
if [ "$rc" = 0 ] && grep -qx 'EQ a.puml woken' "$T/stdout" && slot_ran; then
  pass "judge routed to a woken AWS box: built"
else
  fail "judge on a woken AWS box (rc $rc)"
fi

# 5. Neither builder can take it: a judge and a control are refused (exit
# 2) before any build, naming why and the laptop command.
run none /nix/store/never judge "$src" "$rev" "$rev"
if [ "$rc" = 2 ] && ! slot_ran && grep -q 'no build box can take this run' "$T/err" &&
  grep -q 'desktop: answered "busy"' "$T/err" && grep -q 'svg-judge/judge.sh' "$T/err"; then
  pass "judge with no builder: refused, exit 2, with the router's reasons and the laptop command"
else
  fail "judge with no builder (rc $rc)"
fi
run none /nix/store/never control "$rev" "$rev" "$T/list"
if [ "$rc" = 2 ] && ! slot_ran && grep -q 'svg-judge/control.sh' "$T/err"; then
  pass "control with no builder: refused, exit 2"
else
  fail "control with no builder (rc $rc)"
fi

# 6. A spec run with no builder is built here, as before.
run none /nix/store/never spec "$rev" backend/spec/x_spec.cr
if [ "$rc" = 0 ] && grep -qx 'spec ran here' "$T/stdout" && ! slot_ran; then
  pass "spec with no builder: built on this machine, not refused"
else
  fail "spec with no builder (rc $rc)"
fi

# 7. The wrapper refusing at run time (the desktop taken between the plan
# and the run) is a refusal, exit 2, not a failed build.
STUB_SLOT_RC=2 run desk /nix/store/never judge "$src" "$rev" "$rev"
if [ "$rc" = 2 ]; then
  pass "judge the wrapper refuses at run time: exit 2"
else
  fail "judge the wrapper refuses (rc $rc)"
fi

echo "$ok ok, $failed not ok"
[ "$failed" = 0 ] && [ "$ok" = 9 ]

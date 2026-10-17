#!/usr/bin/env bash
# Drives `raygui-state-check.sh` over two fixtures: one that must fail,
# naming exactly its two live call sites, and one that must pass.
#
# The failing fixture also carries everything the check has to leave
# alone -- a comment quoting the call, a backticked mention,
# `Raygui.disable_tooltip` and `Raygui.is_locked?` -- so an over-eager
# pattern fails here by naming one of them. The passing fixture is the
# shape the check tells you to use, so a check that refused everything
# fails here too.
#
#   bash ui/raygui-state-check-selftest.sh ui/raygui-state-check.sh
set -uo pipefail

check="${1:?usage: $0 <path to raygui-state-check.sh>}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
rc=0

mkdir -p "$work/bad" "$work/good"
cat >"$work/bad/fixture.cr" <<'EOF'
def draw(live)
  # Raygui.disable is a comment, not a call
  # quoted as `Raygui.enable` in prose
  Raygui.disable unless live
  Raygui.disable_tooltip
  locked = Raygui.is_locked?
  Raygui.enable unless live
end
EOF
cat >"$work/good/fixture.cr" <<'EOF'
def draw(live)
  Raygui.set_state(Raygui::State::Disabled.value) unless live
  Raygui.disable_tooltip
  Raygui.set_state(Raygui::State::Normal.value) unless live
end
EOF

bash "$check" "$work/bad" >"$work/bad.out" 2>"$work/bad.err"
bad_rc=$?
bash "$check" "$work/good" >"$work/good.out" 2>"$work/good.err"
good_rc=$?

expect() { # description, expected, actual
  if [ "$2" = "$3" ]; then
    echo "  PASS $1"
  else
    echo "  FAIL $1: expected $2, got $3"
    rc=1
  fi
}

expect "the refused fixture exits 1" 1 "$bad_rc"
expect "it names line 4's disable" 1 "$(grep -c 'fixture.cr:4: Raygui.disable is refused' "$work/bad.err")"
expect "it names line 7's enable" 1 "$(grep -c 'fixture.cr:7: Raygui.enable is refused' "$work/bad.err")"
expect "it names nothing else" 2 "$(grep -c 'is refused$' "$work/bad.err")"
expect "the refusal names the binding" 1 "$(grep -c 'fun disable = GuiEnable' "$work/bad.err")"
expect "the set_state fixture exits 0" 0 "$good_rc"
expect "and says ok" 1 "$(grep -c '^raygui-state-check: ok' "$work/good.out")"

[ "$rc" -eq 0 ] && echo "raygui-state-check-selftest: ok" || echo "raygui-state-check-selftest: FAILED"
exit "$rc"

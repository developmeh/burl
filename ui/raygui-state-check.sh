#!/usr/bin/env bash
# Refuses `Raygui.disable` and `Raygui.enable` anywhere under the roots
# it is given (plan 285 backlog, "Raygui.disable does not grey a raygui
# control").
#
# ## Why
#
# The raylib-cr binding burl pins (efaf862, `src/raylib-cr/raygui.cr`
# lines 412-413) declares:
#
#     fun enable = GuiEnable
#     fun disable = GuiEnable
#
# So `Raygui.disable` calls `GuiEnable`. It never sets
# `STATE_DISABLED`, and the control under it draws in its live colours
# and still takes the press. The todo panel's PRIORITY dropdown had
# looked and behaved live on a line-less section since it was written.
# A call site cannot show this; only the binding's source can, which is
# why it is refused here rather than left for a reader to notice.
#
# Use `Raygui.set_state(Raygui::State::Disabled.value)` and
# `Raygui.set_state(Raygui::State::Normal.value)`, which bind
# `GuiSetState` directly. `#draw_todo_priority_dropdown`
# (ui/src/burl_ui/app_todo_context.cr) is the one caller today.
#
# `enable` is refused along with `disable`. It is correct, but it only
# has a use as the other half of a `disable`, and a lone `enable` is a
# call that reads as though something was disabled before it.
#
# ## Run it by hand
#
#   bash ui/raygui-state-check.sh ui/src raylib-widgets/src raylib-compose/src
#
# from the repo root, with the roots `checks.burl-raygui-state` passes.
# `ui/raygui-state-check-selftest.sh` drives a fixture through it.
#
# Comments are stripped the way `gl-primitive-check.sh` strips them,
# backticked spans first and then a `#` with the rest of its line, so
# the explanation above and the comments that quote it are not call
# sites. Every verdict is read off a file, never a pipe (#233).
#
# ## What it misses, on purpose
#
# Two spellings get past it, and neither is in the tree (grepped
# 2026-10-16, each pattern controlled on a line that has it):
#
#   - A call reached through another name: `alias R = Raygui`,
#     `include Raygui`, or a constant holding the module, then
#     `R.disable` or a bare `disable`.
#   - A call after a string holding ` #` on the same line, such as
#     `x = " #"; Raygui.disable`. The comment strip reads from the ` #`
#     to the end of the line as a comment.
#
# Masking strings first would close the second, and was tried with
# `mutation/mask.awk`'s `mk_line`. It was worse: a char literal holding
# `{` or `"` inside an interpolation desyncs that mask for the rest of
# the file, and it blanks the darwin branch of every
# `{% if flag?(:darwin) %}`, which is dead code to a Linux mutant and
# live code in the Mac app. Either miss is a real call going unread,
# where this one needs a spelling nobody writes.
set -uo pipefail

if [ "$#" -eq 0 ]; then
  echo "usage: $0 <source-root> [source-root...]" >&2
  exit 2
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
hits="$work/hits"
: >"$hits"

find "$@" -type f -name '*.cr' -print0 |
  sort -z >"$work/files"

while IFS= read -r -d '' file; do
  awk -v file="$file" '
    {
      line = $0
      gsub(/#\{/, "\001", line)      # interpolation is code, not a comment
      gsub(/`[^`]*`/, " ", line)     # backticked prose in a comment
      sub(/^[ \t]*#.*$/, "", line)   # a whole-line comment
      sub(/[ \t]#.*$/, "", line)     # a trailing comment
      work = line
      while (match(work, /Raygui[.](disable|enable)([^A-Za-z0-9_?!]|$)/)) {
        tok = substr(work, RSTART, RLENGTH)
        sub(/^Raygui[.]/, "", tok)
        sub(/[^A-Za-z]$/, "", tok)
        printf "%s:%d:%s\n", file, NR, tok
        work = substr(work, RSTART + RLENGTH)
      }
    }
  ' "$file" >>"$hits"
done <"$work/files"

sort "$hits" >"$work/hits.sorted"
count="$(grep -c . "$work/hits.sorted")"

if [ "$count" -ne 0 ]; then
  while IFS= read -r hit; do
    path="${hit%%:*}"
    rest="${hit#*:}"
    echo "raygui-state-check: $path:${rest%%:*}: Raygui.${rest#*:} is refused" >&2
  done <"$work/hits.sorted"
  cat >&2 <<'EOF'

  raylib-cr efaf862 binds `fun disable = GuiEnable` (raygui.cr:412-413),
  so `Raygui.disable` enables: the control draws live and takes presses.
  Use Raygui.set_state(Raygui::State::Disabled.value) and
  Raygui.set_state(Raygui::State::Normal.value) instead.

EOF
  exit 1
fi

echo "raygui-state-check: ok -- no Raygui.disable or Raygui.enable"
exit 0

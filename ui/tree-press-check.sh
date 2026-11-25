#!/usr/bin/env bash
# Refuses any call to `PressRoute.tree_press` outside `App#tree_press_route`
# (#510; moved from `#update_tree` by plan 285, REVIEW 1698), refuses any
# caller of `#tree_press_route` outside `#update_tree` and the two scripted
# steps, and refuses the absence of the call that belongs there.
#
# ## Where the call lives, and why it moved (plan 285, REVIEW 1698)
#
# Until 2026-11-25 the one call to `PressRoute.tree_press` sat in
# `#update_tree`. A scripted `click:` called `#handle_click` directly, so a
# target the table did not offer passed every scenario while a real press
# did nothing (the path row's ancestors, found on a real display). The fix
# is that a script asks the table a real press asks, which needs the call
# in a method both can reach: `#tree_press_route`. The decision is a
# decision about where the gating lives, so it is written here.
#
# The rule below is the same rule one hop out. `#tree_press_route` holds
# the only call to the table; `#update_tree` (the real press, reached only
# from the registry's Mode::Tree arm, as the hops below assert) and
# `#scripted_click` / `#scripted_right_click` (script steps, which are not
# a second gating site: they apply the answer only after checking
# `@mode == Mode::Tree`) are the only callers of `#tree_press_route`. A
# fourth caller -- above all one in `#update`, before the mode dispatch --
# is the hoist this script exists to refuse, and goes RED on the
# "callers of #tree_press_route" assertion at the end.
#
# ## The rule, which is the whole point of the script
#
#   `PressRoute.tree_press` is consulted from `App#update_tree` and
#   from nowhere else -- never from `App#update`, before the mode
#   dispatch.
#
# The search drawer's strip outlives `Mode::Search` by design, and until
# #510 nothing in `Mode::Tree` offered a press in it to any router, so
# every gesture the drawer has was inert there. The obvious fix is to
# hoist the decision to `App#update`, above the `case @mode`, where one
# arm would serve every mode at once. That fix is wrong, and wrong in a
# way nothing else in this tree can catch.
#
# **Fifteen modes are modal overlays** -- the settings panel, the theme
# editor, the context and view menus, the section menu, the icon and
# spell pickers, the file menu, the file browser, the conflict resolver,
# the merge editor, the line conflict, help, serve and the merge
# preview. A press on furniture behind a modal belongs to the modal. An
# arm above the dispatch would make the drawer clickable under all
# fifteen, and every existing gate would stay green while it happened.
#
# ## Why this is a source check and not a spec or a scenario
#
# Two reasons, of different kinds, and either alone would be enough.
#
# **A render scenario would have inverted polarity.** `App#handle_click`
# has no mode gating of its own; its drawer arm fires in whatever mode it
# is called in, and all of the gating lives in *who calls it*. A
# `BURL_UI_SCRIPT` step reaches `#handle_click` directly, skipping the
# dispatch that does the gating -- so a scenario that opened the settings
# panel with the strip up and clicked the `any`/`all` chip would see the
# toggle flip **today, against code everyone agrees is correct**, and
# would go green on the broken hoist. A test that is red on correct code
# and green on the bug is worse than no test.
#
# **And a Crystal spec cannot reach the method at all.** `app_*.cr` is
# not in the spec binary's require graph; only the `burl-ui` build type-
# checks it. So the runtime instrument does not merely point the wrong
# way, it has no access.
#
# That is what leaves the text. `help-keys-check.sh` (#242) and
# `gl-primitive-check.sh` (#349) exist for the same reason one directory
# over: a property that is readable off the source and has no runtime
# form.
#
# ## Which way it fails -- including the direction it fails confident
#
# Worth stating, because a check whose blind spot is in its own header
# can be trusted and one whose blind spot is found later cannot.
#
#   * The call hoisted to `App#update`, or into any other method: RED,
#     naming the line. This is the case the script exists for.
#   * The method renamed, or the call deleted: RED. Zero references is a
#     failure here, not a pass -- an allowlist with nothing behind it is
#     #205's shape, and a rule that is satisfied by its subject
#     disappearing is not a rule.
#   * A second legitimate caller, say a fourth mode that wants the same
#     table: RED, and it should be. That is a decision about where the
#     gating lives, and it belongs in this file's header rather than in
#     a diff nobody reviewed.
#   * A second caller of `#update_tree` itself, say a mode's arm written
#     `in Mode::Whatever then update_whatever; update_tree`: RED, on the
#     second assertion below. That one is worth its own line because the
#     other two guards are both blind to it -- `tree_press` stays
#     referenced exactly once inside `#update_tree`, and the exhaustive
#     `case @mode` constrains which arms exist, never what an arm calls.
#
# Two directions it fails **confident**, which is the half worth having
# in the header rather than discovering later.
#
#   * **Somebody reimplementing the dispatch inline, without calling
#     `PressRoute.tree_press` at all: GREEN, while the constraint is
#     broken.** Inherent to every allowlist-shaped check -- they can
#     only see what they are named after -- which is why the enum and
#     the call site both carry the argument in prose as well. If the
#     drawer's arm is ever open-coded back into a mode's update method,
#     nothing here will say so.
#   * The enclosing-method tracker keys on `App`'s own six-space
#     indentation. A `def` written at any other indentation is not
#     recognised, so the lines after it inherit the *previous* method's
#     name -- and a call placed there, following `#update_tree` in the
#     same file, would be attributed to `#update_tree` and excused. A
#     rare shape, and it fails quiet rather than loud, so it is written
#     down here instead of being guessed at in code.
#
# ## Run it by hand
#
#   bash ui/tree-press-check.sh ui/src
#
# from the repo root -- the same argument `checks.burl-tree-press`
# passes. Needs no display, no shard and no `lib/`.
#
# ## Comments are prose, not call sites
#
# `app.cr`'s own comment on the arm quotes `PressRoute.tree_press` in
# backticks while explaining it, and `press_route.cr` names the method
# throughout its own documentation. So the same two strips
# `gl-primitive-check.sh` uses are applied in the same order: backtick-
# quoted spans go first (this repo's comments quote code that way
# without exception), then a `#` at line-start or after whitespace takes
# the rest of the line. `#{` is protected first, so string interpolation
# does not truncate a line of real code.
#
# ## Exit codes off files, never off a pipe
#
# Every verdict below is read out of a file. No `producer | grep -q`
# anywhere, for #233's reason -- `grep -q` exits on its first match,
# SIGPIPEs the producer, and under `pipefail` turns a *successful* match
# into exit 141. The polarity here makes that worth naming: a match is
# the GOOD outcome for both of this script's assertions, so a SIGPIPE
# would be a spurious failure. Safe, loud, and it would still cost
# somebody an afternoon hunting a hoist that never happened.
set -uo pipefail

if [ "$#" -eq 0 ]; then
  echo "usage: $0 <source-root> [source-root...]" >&2
  exit 2
fi

readonly CALL='PressRoute[.]tree_press'
readonly HOME_METHOD='tree_press_route'
# The second assertion, and it closes a hole the first cannot see. The
# compiler holds *exhaustiveness*; it says nothing about what an arm
# calls. `in Mode::Whatever then update_whatever; update_tree` keeps
# `tree_press` referenced exactly once inside `#update_tree`, keeps the
# `case` exhaustive, and puts the drawer live under that mode -- green
# on both guards while the constraint is broken. So `#update_tree`
# itself is allowed exactly one caller, and it has to be the dispatch's
# own Tree arm.
#
# **Since #571 slice 5 that arm is one hop further out, and the check
# follows it hop by hop.** The mode dispatch is `App#mode_answer`, the one
# registry (app_kit.cr): it answers `Mode::Tree` with
# `host_mode(HostMode::Id::Tree)`, `App#update_after_layout` calls
# `#update_mode_answer` where the `case @mode` stood, that calls
# `HostMode#update` for a mode that opens no panel, and that calls
# `#host_mode_update`, whose `.tree?` arm is `#update_tree`'s one caller.
# Measured when it moved: each hop has exactly one caller, and every
# modal mode answers a panel, never a HostMode. The invariant #510 wants
# -- tree_press only in Tree mode, only after the dispatch, never under a
# modal -- holds through that chain, and each hop is asserted below, so
# that no single edit can reroute it: a mode arm answering
# `HostMode::Id::Tree` for a modal, a second caller of any hop, or the
# dispatch called from anywhere but `#update_after_layout`.
readonly HOME_CALL='update_tree'
readonly HOME_CALLER='host_mode_update'

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
hits="$work/hits"
: >"$hits"

# One pass per file, emitting `path:line:enclosing-method` for every live
# call site. The enclosing method is tracked by watching `def` at
# `App`'s own indentation as the file is read, which is what lets the
# script distinguish "called from `#update_tree`" from "called from
# `#update`" -- the entire question, and one a bare grep cannot answer.
find "$@" -type f -name '*.cr' -print0 | sort -z >"$work/files"

while IFS= read -r -d '' file; do
  awk -v file="$file" -v pat="$CALL" '
    {
      line = $0
      gsub(/#\{/, "\001", line)      # interpolation is code, not a comment
      gsub(/`[^`]*`/, " ", line)     # backticked prose in a comment
      sub(/^[ \t]*#.*$/, "", line)   # a whole-line comment
      sub(/[ \t]#.*$/, "", line)     # a trailing comment

      # `def` inside `class App`, which this tree indents by six. The
      # name is kept without its `?`/`!` so the report reads as the
      # method does in prose.
      if (match(line, /^      (private |protected )?def [a-z_]/)) {
        rest = substr(line, RSTART + RLENGTH - 1)
        sub(/^def[ \t]+/, "", rest)
        sub(/[^A-Za-z0-9_?!].*$/, "", rest)
        current = rest
      }
      if (line ~ pat) {
        printf "%s:%d:%s\n", file, NR, (current == "" ? "(top level)" : current)
      }
    }
  ' "$file" >>"$hits"
done <"$work/files"

sort "$hits" >"$work/hits.sorted"
found="$(grep -c . "$work/hits.sorted")"

rc=0
print_rule() {
  cat >&2 <<EOF

tree-press-check: the rule this enforces (#510)

  PressRoute.tree_press is consulted from App#$HOME_METHOD and from
  nowhere else -- never from App#update, before the mode dispatch.

  Fifteen modes are modal overlays, and a press on furniture behind a
  modal belongs to the modal. An arm above the case @mode would make the
  search drawer clickable under all fifteen, and nothing else in this
  tree would go red: App#handle_click has no mode gating of its own, so
  a scripted click:x:y already reaches the drawer in every mode.

  If a second mode genuinely needs this table, that is a decision about
  where the gating lives. Make it in ui/tree-press-check.sh's header,
  with the argument, and then change HOME_METHOD.

EOF
}

if [ "$found" -eq 0 ]; then
  print_rule
  echo "tree-press-check: no call to PressRoute.tree_press anywhere under $*." >&2
  echo "  Zero references is a failure, not a pass: either the arm was" >&2
  echo "  deleted, or the method was renamed and this check now guards" >&2
  echo "  a name nothing uses." >&2
  rc=1
fi

while IFS= read -r hit; do
  [ -z "$hit" ] && continue
  path="${hit%%:*}"
  rest="${hit#*:}"
  lineno="${rest%%:*}"
  method="${rest#*:}"
  if [ "$method" != "$HOME_METHOD" ]; then
    print_rule
    echo "tree-press-check: $path:$lineno: called from #$method," \
      "not #$HOME_METHOD." >&2
    rc=1
  fi
done <"$work/hits.sorted"

if [ "$found" -gt 1 ] && [ "$rc" -eq 0 ]; then
  print_rule
  echo "tree-press-check: $found calls to PressRoute.tree_press, all in" \
    "#$HOME_METHOD. Expected exactly one -- a second call site in the" \
    "same method is a decision being made twice." >&2
  rc=1
fi

# --- the second assertion: `#update_tree` has exactly one caller ------
#
# Collected the same way and with the same comment stripping, then
# filtered to calls made from somewhere *other* than the method itself
# (its own body mentions nothing by that name today, but a recursive
# call would not be a second entry point and should not read as one).
calls="$work/calls"
: >"$calls"
while IFS= read -r -d '' file; do
  awk -v file="$file" -v pat="(^|[^A-Za-z0-9_.])$HOME_CALL([^A-Za-z0-9_]|\$)" '
    {
      line = $0
      gsub(/#\{/, "\001", line)
      gsub(/`[^`]*`/, " ", line)
      sub(/^[ \t]*#.*$/, "", line)
      sub(/[ \t]#.*$/, "", line)
      if (match(line, /^      (private |protected )?def [a-z_]/)) {
        rest = substr(line, RSTART + RLENGTH - 1)
        sub(/^def[ \t]+/, "", rest)
        sub(/[^A-Za-z0-9_?!].*$/, "", rest)
        current = rest
      }
      # The definition line itself is not a call.
      if (line ~ /^      (private |protected )?def [a-z_]/) next
      if (line ~ pat && current != "" && current != file_home) {
        printf "%s:%d:%s\n", file, NR, current
      }
    }
  ' file_home="$HOME_CALL" "$file" >>"$calls"
done <"$work/files"
sort -o "$calls" "$calls"
call_count="$(grep -c . "$calls")"

if [ "$call_count" != "1" ]; then
  print_rule
  echo "tree-press-check: #$HOME_CALL has $call_count caller(s), expected 1." >&2
  sed 's/^/    /' "$calls" >&2
  echo "  A second caller puts the search drawer live in that method's" >&2
  echo "  mode without moving the PressRoute.tree_press call, so neither" >&2
  echo "  this check's first assertion nor the exhaustive case @mode can" >&2
  echo "  see it. Exhaustiveness constrains the arms, not what they call." >&2
  rc=1
else
  caller="$(cut -d: -f3 "$calls")"
  if [ "$caller" != "$HOME_CALLER" ]; then
    print_rule
    echo "tree-press-check: #$HOME_CALL's one caller is #$caller," \
      "expected #$HOME_CALLER, which holds the mode dispatch." >&2
    rc=1
  fi
fi

# --- the hops between the dispatch and `#update_tree` (#571 slice 5) --
#
# `path:line:enclosing-method` for every code line matching `pat`,
# comment-stripped exactly as above, definition lines excluded.
code_sites() { # pat, out
  : >"$2"
  while IFS= read -r -d '' file; do
    awk -v file="$file" -v pat="$1" '
      {
        line = $0
        gsub(/#\{/, "\001", line)
        gsub(/`[^`]*`/, " ", line)
        sub(/^[ \t]*#.*$/, "", line)
        sub(/[ \t]#.*$/, "", line)
        if (match(line, /^      (private |protected )?def [a-z_]/)) {
          rest = substr(line, RSTART + RLENGTH - 1)
          sub(/^def[ \t]+/, "", rest)
          sub(/[^A-Za-z0-9_?!].*$/, "", rest)
          current = rest
        }
        if (line ~ /^[ \t]*(private |protected )?(abstract )?def [a-z_]/) next
        if (line ~ pat) printf "%s:%d:%s:%s\n", file, NR, (current == "" ? "(top level)" : current), line
      }
    ' "$file" >>"$2"
  done <"$work/files"
  sort -o "$2" "$2"
}

# One site, in the named method (and, if given, the named file).
expect_one_site() { # what, sites-file, method, file-suffix-or-empty, why
  local n method file
  n="$(grep -c . "$2")"
  if [ "$n" != "1" ]; then
    print_rule
    echo "tree-press-check: $1 has $n site(s), expected 1 in #$3." >&2
    cut -d: -f1-3 "$2" | sed 's/^/    /' >&2
    echo "  $5" >&2
    rc=1
    return
  fi
  method="$(cut -d: -f3 "$2")"
  file="$(cut -d: -f1 "$2")"
  if [ "$method" != "$3" ] || { [ -n "$4" ] && [ "${file%"$4"}" = "$file" ]; }; then
    print_rule
    echo "tree-press-check: $1 is at $(cut -d: -f1-2 "$2") in #$method," \
      "expected #$3${4:+ in $4}." >&2
    echo "  $5" >&2
    rc=1
  fi
}

code_sites '(^|[^A-Za-z0-9_])host_mode_update([^A-Za-z0-9_]|$)' "$work/hop-host"
expect_one_site "a call to #host_mode_update" "$work/hop-host" "update" "host_mode.cr" \
  "Only HostMode#update may reach it: any other caller runs #update_tree without the registry having answered Mode::Tree."

code_sites '(^|[^A-Za-z0-9_.])update_mode_answer([^A-Za-z0-9_]|$)' "$work/hop-dispatch"
expect_one_site "a call to #update_mode_answer" "$work/hop-dispatch" "update_after_layout" "" \
  "The dispatch runs where the case @mode always did; called anywhere else it runs outside the order the offers and the link cursor depend on."

code_sites 'HostMode::Id::Tree' "$work/hop-tree"
expect_one_site "HostMode::Id::Tree" "$work/hop-tree" "mode_answer" "" \
  "Only the registry's Mode::Tree arm may answer it; a modal mode answering it would put the drawer live under that modal."
if [ "$(grep -c . "$work/hop-tree")" = "1" ] &&
  ! grep -qE ':[ \t]+in Mode::Tree[ \t]+then host_mode\(HostMode::Id::Tree\)[ \t]*$' "$work/hop-tree"; then
  print_rule
  echo "tree-press-check: HostMode::Id::Tree is in #mode_answer but not as the" \
    "whole of its 'in Mode::Tree' arm:" >&2
  cut -d: -f4- "$work/hop-tree" | sed 's/^/    /' >&2
  rc=1
fi

# --- the callers of the one home (plan 285, REVIEW 1698) --------------
#
# `#tree_press_route` is called by the real press and by the two scripted
# steps, and by nothing else. A caller in `#update` (before the mode
# dispatch) would put the table above the modal overlays, the hoist the
# first assertion exists to refuse, one hop out.
code_sites '(^|[^A-Za-z0-9_.])tree_press_route([^A-Za-z0-9_]|$)' "$work/route-callers"

stray="$(cut -d: -f3 "$work/route-callers" | sort -u | grep -vxE "update_tree|scripted_click|scripted_right_click" | tr "\n" " ")"
if [ -n "$stray" ]; then
  print_rule
  echo "tree-press-check: callers of #tree_press_route include: ${stray}" \
    "-- only update_tree, scripted_click and scripted_right_click may call it." >&2
  cut -d: -f1-3 "$work/route-callers" | sed 's/^/    /' >&2
  echo "  A caller anywhere else asks the table outside the mode dispatch." >&2
  rc=1
fi
if [ "$(grep -c ':update_tree:' "$work/route-callers")" != "1" ]; then
  print_rule
  echo "tree-press-check: #update_tree must call #tree_press_route exactly once." >&2
  rc=1
fi

if [ "$rc" -eq 0 ]; then
  echo "tree-press-check: ok -- PressRoute.tree_press called once from #$HOME_METHOD, whose callers are #update_tree and the scripted steps; #update_tree has one caller (#$HOME_CALLER), reached only from the registry's Mode::Tree arm"
fi
exit "$rc"

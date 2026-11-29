# lib.sh -- the stub world the fleet-*.sh selftests run in. Sourced.
#
# The world holds NO real zellij, ps or socket tool: a stub `zellij` on PATH
# logs every call it gets, answers only the listing, and does nothing else, so
# a script that reached for write-chars or close-pane is caught by the log and
# cannot touch a real pane. /proc is a fake tree (BURL_PROC_DIR) and the
# messaging sockets are real sockets in a scratch folder (FLEET_SOCK_DIR).
#
# A selftest records every guarantee it checks with `ok <name>` or
# `bad <name> <why>`, runs all of them, and exits 1 if any was bad. A mutant
# run (see mutants_run) must make a NAMED guarantee go bad: that is how a
# guarantee is shown to be tested and not merely stated.

failures=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1: ${2-}"; failures=$((failures + 1)); }
finish() {
  if [ "$failures" -gt 0 ]; then echo "$failures guarantee(s) FAILED"; exit 1; fi
  echo "all guarantees hold"
}

# world_new <dir>: stubs, fake /proc, socket folder, an installed burl-mcp.
# The world is removed when the selftest exits, however it exits: each
# selftest makes its world with `mktemp -d`, and one left per run, and
# one more per mutant, is how /tmp came to hold over a thousand of them
# (plan 281, TMPLEAK, 2026-11-29).
world_new() {
  W=$1; rm -rf "$W"; mkdir -p "$W/bin" "$W/proc" "$W/socks" "$W/store" "$W/profile/bin"
  trap 'rm -rf "$W"' EXIT
  : >"$W/zellij.log"; : >"$W/panes.txt"; : >"$W/sqlite.log"
  # zellij: logs every call. It answers the listing, and models one prompt
  # for the typing tests: dump-screen prints screen.txt with its PROMPT line
  # replaced by the typed text; write-chars appends, `write 127` deletes one
  # character, and `write 13` (Enter) of "/clear" swaps in screen_cleared.txt.
  { echo "#!$BASH"; cat <<'ZSTUB'
echo "$*" >> "$W_DIR/zellij.log"
case "$1 $2" in
  "action list-panes") [ "$3" = --tab ] && cat "$W_DIR/panes.txt" ;;
  "action dump-screen")
    nb=$(printf '\302\240'); t=$(cat "$W_DIR/typed" 2>/dev/null)
    while IFS= read -r l; do if [ "$l" = PROMPT ]; then printf '\342\235\257%s%s\n' "$nb" "$t"; else printf '%s\n' "$l"; fi; done < "$W_DIR/screen.txt" ;;
  "action write-chars") for a; do l=$a; done; printf %s "$l" >> "$W_DIR/typed" ;;
  "action write")
    for a; do l=$a; done
    case $l in
      127) t=$(cat "$W_DIR/typed"); printf %s "${t%?}" > "$W_DIR/typed" ;;
      13) [ -f "$W_DIR/noenter" ] && exit 0; if [ "$(cat "$W_DIR/typed")" = "/clear" ] && [ -f "$W_DIR/screen_cleared.txt" ]; then cp "$W_DIR/screen_cleared.txt" "$W_DIR/screen.txt"; fi; : > "$W_DIR/typed" ;;
    esac ;;
esac
ZSTUB
  } >"$W/bin/zellij"
  : >"$W/typed"
  # sqlite3: records its arguments, then runs the real one.
  real=$(command -v sqlite3 || true)
  printf '%s\n' "#!$BASH" 'echo "$*" >> "$W_DIR/sqlite.log"' "exec ${real:-false} \"\$@\"" >"$W/bin/sqlite3"
  chmod +x "$W/bin/zellij" "$W/bin/sqlite3"
  W_DIR=$W; export W_DIR
  export BURL_PROC_DIR=$W/proc FLEET_SOCK_DIR=$W/socks
  mkdir -p "$W/proc/self"
  PATH="$W/bin:$PATH"; export PATH
  SOCKPIDS=""
}

# panes_add <tab id> <tab name> <pane number> <title>: a row of list-panes.
panes_add() {
  [ -s "$W/panes.txt" ] || echo "TAB_ID  TAB_POS  TAB_NAME  PANE_ID  TYPE  TITLE" >"$W/panes.txt"
  echo "$1  $1  $2  terminal_$3  terminal  $4" >>"$W/panes.txt"
}

# store_add <hash> <version>: a fake burl-mcp build whose binary, if it is ever
# EXECUTED, leaves a marker. Prints its path.
store_add() {
  d=$W/store/$1-burl-mcp-$2/bin; mkdir -p "$d"
  printf '%s\n' "#!$BASH" "echo ran >> \"$W/burl-mcp-ran\"" >"$d/burl-mcp"
  chmod +x "$d/burl-mcp"; echo "$d/burl-mcp"
}

# proc_add <pid> <pane> <cmdline words...>: a fake /proc/<pid>.
proc_add() {
  p=$1; z=$2; shift 2
  mkdir -p "$W/proc/$p"
  printf 'ZELLIJ_PANE_ID=%s\0HOME=/x\0' "$z" >"$W/proc/$p/environ"
  [ -z "${MODENV-}" ] || printf 'BURL_MOD_NOTEBOOK=/x\0' >>"$W/proc/$p/environ"
  printf '%s\0' "$@" >"$W/proc/$p/cmdline"
  echo "$p (x) S 1 1 1 0 -1 4194560 1 0 0 0 0 0 0 0 20 0 1 0 ${START:-1} 1 1" >"$W/proc/$p/stat"
}

# sock_add <pid>: a real unix socket named <pid>.sock, held open by a perl
# listener that world_end stops.
sock_add() {
  perl -MIO::Socket::UNIX -e 'IO::Socket::UNIX->new(Local => $ARGV[0], Listen => 1) or die "no socket: $!"; sleep 600' "$W/socks/$1.sock" &
  SOCKPIDS="$SOCKPIDS $!"
  n=0; while [ ! -S "$W/socks/$1.sock" ] && [ $n -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
  [ -S "$W/socks/$1.sock" ] || { echo "harness could not make a socket"; exit 3; }
}
world_end() {
  for k in $SOCKPIDS ${LIVEPID-}; do kill "$k" 2>/dev/null; done
  wait 2>/dev/null
}

# no_side_effects <name>: the stub zellij saw nothing but the listing.
no_side_effects() {
  other=$(grep -v '^action list-panes --tab$' "$W/zellij.log" || true)
  if [ -z "$other" ]; then ok "$1"; else bad "$1" "zellij was called with: $other"; fi
}

# mutants_run <selftest> <script dir> <script name>... : for each spec on
# stdin, "script|sed expression|guarantee that must go bad", copy the
# scripts, apply the mutation, run the selftest against the copy and require
# a failure NAMING that guarantee. A mutation that changes nothing is itself
# a failure (the sed pattern no longer matches the script).
mutants_run() {
  self=$1; src=$2; n=0; miss=0
  while IFS='~' read -r script expr want; do
    [ -n "$script" ] || continue
    m=$(mktemp -d); cp "$src"/*.sh "$m"/
    sed "$expr" "$src/$script" >"$m/$script"
    if cmp -s "$src/$script" "$m/$script"; then echo "FAIL mutant '$expr' on $script changed nothing"; miss=$((miss + 1)); rm -rf "$m"; continue; fi
    out=$(FLEET_SCRIPT_DIR=$m bash "$self" 2>&1); rc=$?
    if [ $rc -ne 0 ] && printf '%s\n' "$out" | grep -q "^FAIL $want:"; then echo "ok   mutant killed: $want ($script)"
    else echo "FAIL mutant '$expr' on $script was not killed by '$want' (rc=$rc)"; printf '%s\n' "$out" | sed 's/^/     | /' | head -8; miss=$((miss + 1)); fi
    rm -rf "$m"; n=$((n + 1))
  done
  [ "$miss" = 0 ] || exit 1
  echo "all $n mutants killed"
}

# screen_set busy|idle|unknown: what the stub pane shows. The footer is the
# part the scripts read (see fleet_screen_state in fleet-lib.sh).
screen_set() {
  case $1 in
    busy) foot='  ⏵⏵ auto mode on (shift+tab to cycle) · esc to interrupt' ;;
    idle) foot='  ⏵⏵ auto mode on (shift+tab to cycle)' ;;
    *) foot='  something no known Claude Code footer says' ;;
  esac
  printf '%s\n' 'old conversation line' '────' PROMPT '────' "$foot" >"$W/screen.txt"
}
# screen_cleared_set idle|busy: what the pane shows after /clear is entered.
screen_cleared_set() {
  case $1 in busy) foot='  ⏵⏵ auto mode on · esc to interrupt' ;; *) foot='  ⏵⏵ auto mode on (shift+tab to cycle)' ;; esac
  printf '%s\n' '✻ fresh banner' '────' PROMPT '────' "$foot" >"$W/screen_cleared.txt"
}
# no_typing <name>: the stub zellij saw no write-chars and no write.
no_typing() {
  if grep -qE '^action write' "$W/zellij.log"; then bad "$1" "something was typed: $(grep -E '^action write' "$W/zellij.log" | tr '\n' ';')"; else ok "$1"; fi
}
# cc_send_stub: a socket tool that records its socket, its text (one file per
# call), its flags and whether a messaging token was in its environment.
cc_send_stub() {
  { echo "#!$BASH"; cat <<'CSTUB'
n=$(ls "$W_DIR"/sent.* 2>/dev/null | wc -l | tr -d ' ')
echo CCSEND >> "$W_DIR/zellij.log"
printf '%s' "$2" > "$W_DIR/sent.$n"
echo "sock=$1 flags=${*:3} token=${CLAUDE_CODE_MESSAGING_TOKEN:-none}" >> "$W_DIR/ccsend.log"
CSTUB
  } >"$W/bin/cc-send"
  chmod +x "$W/bin/cc-send"; : >"$W/ccsend.log"
  FLEET_CC_SEND=$W/bin/cc-send; export FLEET_CC_SEND
}
sends() { wc -l <"$W/ccsend.log" | tr -d ' '; }

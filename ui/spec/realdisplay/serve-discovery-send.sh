# realdisplay: case
# Send by diff from the Serve panel (plan 247, Diff sync review item 7,
# Paul: (a)). A changed notebook is sent to a second `burl-backend serve`
# on the same LAN through the real binary, a real pointer and real keys:
# the panel says it sends the notebook's changes, with no size, and the
# send moves only those changes, over `POST /sync/up`, never the whole
# file over `/receive`. The network is serve-discovery-pull.sh's:
#
#     ns A  10.97.0.1  veth-a  <--->  veth-b  10.97.0.2  ns B
#     Xvfb, burl-ui                   burl-backend serve --receive=true
#
# Three launches, because the manifest is written only when the app quits:
#
#   1. the hold: the panel open, nothing pressed; it seeds the demo, B
#      serves a copy of it, and B's row is measured for the clicks.
#   2. the check: a line typed into the open note (Ctrl+E), B's row
#      clicked, B's code typed, Send pressed. The panel reads Send now and
#      "sends <file>'s changes to ...", no size; nothing has moved.
#   3. the send: the same edit, the same check, then Send now. B logs a
#      200 for /sync/up and none for /receive, the panel's answer counts
#      a few KB, and B's notebook holds the typed line.
#
# Beside `just check`, never in it, as every real-display case.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"

die() { echo "FAIL: $*" >&2; exit 1; }

if [ "${1:-}" != "--inside" ]; then
  for tool in ip unshare nsenter perl; do
    command -v "$tool" >/dev/null || die "$tool is not on PATH"
  done
  if [ -z "${BURL_BACKEND:-}" ]; then
    out="$(nix build --no-link --print-out-paths "$here/../../..#burl-backend")" \
      || die "set BURL_BACKEND to a built burl-backend (nix build .#burl-backend)"
    BURL_BACKEND="$out/bin/burl-backend"
  fi
  [ -x "$BURL_BACKEND" ] || die "BURL_BACKEND=$BURL_BACKEND is not executable"
  unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc true 2>/dev/null \
    || die "this machine will not give an unprivileged user namespace with a network namespace in it. REFUSING rather than skipping."
  # PID 1 of its own PID namespace, as netns-serve.sh runs: however this
  # ends, SIGKILL included, the kernel ends every process it started.
  BURL_BACKEND="$(readlink -f "$BURL_BACKEND")" \
    exec unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc \
    bash "$0" --inside
fi

# ---- inside: this shell is namespace A, root over its own stack ----

. "$here/lib.sh"

OUT="$(mktemp -d)"
"$(command -v unshare)" --net sleep 600 &
bpid=$!
for _ in $(seq 1 50); do [ -e "/proc/$bpid/ns/net" ] && break; sleep 0.1; done
[ -e "/proc/$bpid/ns/net" ] || die "the second namespace never appeared"
inb() { nsenter --net="/proc/$bpid/ns/net" --preserve-credentials "$@"; }

ip link add veth-a type veth peer name veth-b || die "veth"
ip link set veth-b netns "$bpid" || die "veth into B"
ip addr add 10.97.0.1/24 dev veth-a && ip link set veth-a up && ip link set lo up || die "A's addresses"
ip route add 224.0.0.0/4 dev veth-a || die "A's multicast route"
inb ip addr add 10.97.0.2/24 dev veth-b && inb ip link set veth-b up && inb ip link set lo up || die "B's addresses"
inb ip route add 224.0.0.0/4 dev veth-b || die "B's multicast route"

mkdir -p "$OUT/b/config"
URL="http://10.97.0.2:7373"

# B serves a copy of the notebook the first launch seeded, because Pull's
# first step refuses two files that share no root, and two empty
# notebooks share only the empty tree (measured: `burl-backend related`
# says "no shared root" between a `create`d file and its copy). Later
# launches open copies of the same seed.
start_b() {
  rd_sql ".backup '$OUT/seed.burl'" || die "could not back up the seeded notebook"
  [ "$(sqlite3 "file:$OUT/seed.burl?mode=ro" 'SELECT COUNT(*) FROM notes')" -gt 0 ] \
    || die "the seed has no notes, so Pull would refuse it for sharing no root"
  cp "$OUT/seed.burl" "$OUT/b/notes.burl"
  # nsenter by name, not through `inb`, so `$!` is the server and not a
  # subshell (netns-serve.sh's arm 7 says how that was measured).
  XDG_CONFIG_HOME="$OUT/b/config" nsenter --net="/proc/$bpid/ns/net" --preserve-credentials \
    "$BURL_BACKEND" serve "$OUT/b/notes.burl" --print-code --bind=0.0.0.0 --receive=true >"$OUT/b/serve.log" 2>&1 &
  serve_pid=$!
  # A serve shows a code only when asked, for 5 minutes.
  for _ in $(seq 1 100); do XDG_CONFIG_HOME="$OUT/b/config" "$BURL_BACKEND" code "$OUT/b/notes.burl" >/dev/null 2>&1 && break; sleep 0.1; done
  for _ in $(seq 1 100); do grep -q '^code ' "$OUT/b/serve.log" 2>/dev/null && break; sleep 0.1; done
  fp_b="$(sed -n 's/^host \(v2:[^ ]*\).*/\1/p' "$OUT/b/serve.log")"
  [ -n "$fp_b" ] || die "B never printed its host line: $(cat "$OUT/b/serve.log")"
  rd_note "B serves $URL as $fp_b"
}

# B's code changes every 30 s (`code NNNNNN  (30s)` in its log), so a
# code read early is stale by the time it is typed. This waits for the
# next one to be printed and answers with it, leaving 30 s to use it in.
# No new code within 35 s is a failure: the old one could expire mid-type.
# It runs inside $(...), where rd_die ends only the subshell, so the
# caller has to exit too.
fresh_code() {
  local n; n="$(grep -c '^code ' "$OUT/b/serve.log")"
  for _ in $(seq 1 350); do
    if [ "$(grep -c '^code ' "$OUT/b/serve.log")" -gt "$n" ]; then
      sed -n 's/^code \([0-9]*\).*/\1/p' "$OUT/b/serve.log" | tail -n 1
      return 0
    fi
    sleep 0.1
  done
  rd_die "B printed no new code in 35 s; the last one may expire before it is typed"
}

final_cleanup() {
  rd_cleanup
  kill "${serve_pid:-}" "$bpid" 2>/dev/null
  if [ -n "${RD_KEEP:-}" ]; then cp -r "$OUT" "$RD_KEEP/discsend-out"; fi
  rm -rf "$OUT"
}

# The app's side: an empty config and cache, so no recent host is probed,
# nothing is pinned yet, and the person's settings are neither read nor
# written. Each launch gets fresh ones. The first seeds the demo; the
# rest open a copy of it.
launch() { # name
  rd_cleanup
  mkdir -p "$OUT/$1/config" "$OUT/$1/cache"
  export XDG_CONFIG_HOME="$OUT/$1/config" XDG_CACHE_HOME="$OUT/$1/cache"
  export BURL_UI_MANIFEST="$OUT/$1/manifest.json"
  if [ "$1" = hold ]; then
    RD_MENU_PROBE=1 RD_WINDOW=1280x800 rd_start
  else
    RD_MENU_PROBE=1 RD_SEED="$OUT/seed.burl" RD_WINDOW=1280x800 rd_start
  fi
  trap final_cleanup EXIT
  APP_CFG="$OUT/$1/config"
  MANIFEST="$OUT/$1/manifest.json"
}

# File > Serve, reached by its label: `rd_file_menu` counts the Downs to
# the row named Serve in the rows `RD_MENU_PROBE` read for this launch.
# Every manifest below asserts `mode` is Serve, so a wrong row fails by
# name.
#
# The pointer is parked first, away from the panel: Xvfb starts it in
# the middle of the screen, which is over the first row, and the first
# run of this case read `hover` for a row nothing had touched.
open_serve() {
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" 5 5
  sleep 0.3
  rd_file_menu Serve
}

# Ctrl+Q quits from every mode (#579), and the manifest is written on the
# way out. Waits for the app to be gone, by its pid.
quit_app() {
  # The chord's key-ups land after the window has gone, which xdotool
  # reports as BadWindow. That is the quit working, so stderr is dropped
  # here and only here.
  rd_chord ctrl q 2>/dev/null
  for _ in $(seq 1 60); do [ -e "/proc/$RD_APP_PID" ] || break; sleep 0.25; done
  [ -e "/proc/$RD_APP_PID" ] && die "the app outlived Ctrl+Q by 15 s"
  [ -s "$MANIFEST" ] || die "no manifest at $MANIFEST -- every check that reads it would read nothing"
}

# One value out of the manifest, by a Perl expression over `$j`.
mf() { perl -MJSON::PP -e 'local $/; open my $f, "<", $ARGV[0] or die; my $j = decode_json(<$f>); my $v = eval $ARGV[1]; print defined $v ? $v : "<absent>"' "$MANIFEST" "$1"; }
row_count() { mf 'scalar @{ $j->{discovery}{rows} // [] }'; }
region()    { mf "join ' ', @{ (grep { \$_->{name} eq '$1' } @{ \$j->{regions} })[0]{bbox} // [] }"; }
type_text() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" type --window "$RD_WIN" --delay 120 "$1"; sleep 0.5; }


# A line typed into the note the app opens on: Ctrl+E is the editor, the
# words go at its caret, Escape leaves. Send now saves the editor's typing
# before it sends (`send_now!`'s flush).
WORDS="sentbydiff"
edit_note() {
  rd_chord ctrl e
  type_text " $WORDS"
  rd_key Escape
  sleep 0.5
}

# ---------------------------------------------------------------------
# 1. The no-input hold, which seeds the demo and starts B on a copy.
launch hold
start_b
rd_assert_hold_margin
open_serve
sleep 6
quit_app
rd_check_eq "1 the panel was open (mode)" Serve "$(mf '$j->{mode}')"
rd_check_eq "1 one row, for B" 1 "$(row_count)"
ROW="$(region panel.serve.disc.row)"
PANEL="$(region panel.serve)"
WIN_W="$(mf '$j->{window}{w}')"; WIN_H="$(mf '$j->{window}{h}')"
[ -n "$ROW" ] || die "the manifest has no panel.serve.disc.row region, so there is no row to click"
[ -n "$PANEL" ] || die "the manifest has no panel.serve region, so there is no Send button to click"
read -r rx ry rw rh <<<"$ROW"
CLICK_X=$((rx + rw / 2)); CLICK_Y=$((ry + rh / 2))
read -r px py pw ph <<<"$PANEL"
# `draw_serve_buttons`: four equal parts under the band (Start, Pull,
# Send, Pair), padded 10, 28 high; Send is the third, and reads Send now
# once the check has answered.
quarter=$(((pw - 20 - 3 * 10) / 4))
SEND_X=$((px + 10 + 2 * (quarter + 10) + quarter / 2)); SEND_Y=$((py + ph - 10 - 14))
rd_note "row at $ROW, clicked at ($CLICK_X,$CLICK_Y); Send at ($SEND_X,$SEND_Y); window ${WIN_W}x${WIN_H}"

assert_geometry() {
  local g w h
  g="$(DISPLAY="$RD_DISP" "$RD_XDOTOOL" getwindowgeometry --shell "$RD_WIN")"
  w="$(sed -n 's/^WIDTH=//p' <<<"$g")"; h="$(sed -n 's/^HEIGHT=//p' <<<"$g")"
  [ "$w" = "$WIN_W" ] && [ "$h" = "$WIN_H" ] \
    || die "window is ${w}x${h}, the row was measured in ${WIN_W}x${WIN_H}; refusing to click"
}

# The check: an edit, B's row, B's code, Send.
check_send() {
  edit_note
  open_serve
  sleep 6
  assert_geometry
  rd_click "$CLICK_X" "$CLICK_Y"
  code="$(fresh_code)" || exit 1
  type_text "$code"
  rd_click "$SEND_X" "$SEND_Y"
  sleep 2
}

# 2. The check, and nothing sent.
launch check
rd_assert_hold_margin
check_send
quit_app
rd_check_eq "2 the check answered (stage)" related "$(mf '$j->{send}{stage}')"
rd_check_eq "2 the button reads Send now" 1 "$(mf 'scalar grep { $_ eq q(Send now) } @{ $j->{send}{buttons} }')"
line="$(mf '(grep { /^sends / } @{ $j->{send}{lines} })[0]')"
rd_check_eq "2 the line says it sends the changes, with no size" 1 "$( [[ "$line" =~ ^sends\ .+\'s\ changes\ to\ \" ]] && echo 1 || echo "0: $line")"
rd_check_eq "2 nothing reached B yet" 0 "$(command grep -cE '^burl-serve: 200 /(sync/up|receive)' "$OUT/b/serve.log")"
# The control for 3's last check: B does not hold the typed words yet.
rd_check_eq "2 B's notebook does not hold the typed line yet" 0 \
  "$(sqlite3 "file:$OUT/b/notes.burl?mode=ro" "SELECT COUNT(*) > 0 FROM notes WHERE body LIKE '%$WORDS%'")"
rd_note "the line before Send: $line"

# 3. The send.
launch send
rd_assert_hold_margin
check_send
rd_click "$SEND_X" "$SEND_Y"
for _ in $(seq 1 80); do command grep -qE '^burl-serve: [0-9]+ /(sync/up|receive)' "$OUT/b/serve.log" && break; sleep 0.25; done
sleep 2
rd_shot after_send
quit_app
rd_check_eq "3 B drained the send by diff" 1 "$(command grep -c '^burl-serve: 200 /sync/up ' "$OUT/b/serve.log")"
rd_check_eq "3 and was never sent the whole file" 0 "$(command grep -c '^burl-serve: [0-9]* /receive' "$OUT/b/serve.log")"
rd_check "3 the send ended without a refusal" no "$(rd_count_red after_send)"
note="$(mf '$j->{send}{note}')"
bytes="$(sed -n 's/^sent \([0-9]*\) bytes.*/\1/p' <<<"$note")"
rd_note "the panel's answer: $note"
size="$(stat -c %s "$OUT/seed.burl")"
rd_check_eq "3 the panel counts the changes, under a tenth of the file" 1 "$( [ -n "$bytes" ] && [ "$bytes" -lt $((size / 10)) ] && echo 1 || echo "0: ${bytes:-none} of $size")"
# B saves after the drain; the typed words are in its notebook.
rd_check_eq "3 B's notebook holds the typed line" 1 \
  "$(sqlite3 "file:$OUT/b/notes.burl?mode=ro" "SELECT COUNT(*) > 0 FROM notes WHERE body LIKE '%$WORDS%'")"

exit "$RD_RC"

# realdisplay: case
# A found row is clicked, and Pull with that server's code answers
# (plan 411, BUG DISCPULL). The Serve panel's list, its click and the
# pull behind it, through the real binary, a real pointer and real keys,
# against a second `burl-backend serve` on the same LAN:
#
#     ns A  10.97.0.1  veth-a  <--->  veth-b  10.97.0.2  ns B
#     Xvfb, burl-ui                   burl-backend serve
#
# B is a network namespace, as in `backend/spec/discovery/netns-serve.sh`,
# with its own config directory and so its own host key: the panel hides
# a server by this machine's fingerprint, and B's is not A's. Unlike
# that script, the private Xvfb and burl-ui run INSIDE A, because a veth
# into the namespace the desktop runs in needs privilege this user does
# not have. A is a user namespace with a network namespace of its own,
# so nothing here touches a real interface or the person's display.
#
# Four launches, because the manifest is written only when the app quits
# (`App#write_manifest`), so each one is a statement about the frame the
# app quit on:
#
#   1. the no-input hold: the panel open, nothing pressed. The row for B
#      appears, and its rectangle is read off the manifest for the click.
#      Nothing is filled and nothing is selected.
#   2. a click on that row: the address reads B's `http://address:port`,
#      the row draws selected, and a key typed next lands in the code
#      field (`text_field` is the focused field).
#   2c. the control for 2: with no click, the same key lands in the
#      address, which has the keyboard when the panel opens.
#   3. the wrong code: Pull refuses in red, B logs the 401, nothing is
#      pinned and nothing is fetched.
#   4. B's code: Pull answers and pins B's key, and Fetch writes a copy
#      under `.pulls/` and opens the merge preview.
#
# Beside `just check`, never in it: this is a real-display case, and the
# realdisplay recipe's header says why those stay out (timing-bound by
# construction). Its namespace half alone could join
# `checks.burl-discovery-netns`, but that half is what netns-serve.sh's
# arm 3 already covers; what this case adds is the pointer.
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
    "$BURL_BACKEND" serve "$OUT/b/notes.burl" --print-code --bind=0.0.0.0 >"$OUT/b/serve.log" 2>&1 &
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
  if [ -n "${RD_KEEP:-}" ]; then cp -r "$OUT" "$RD_KEEP/discpull-out"; fi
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

# ---------------------------------------------------------------------
# 1. The no-input hold.
launch hold
start_b
rd_assert_hold_margin
open_serve
# One look is three seconds (netns-serve.sh's arm 3 reads B within it);
# the hold is twice that, with no input at all.
sleep 6
quit_app
rd_check_eq "1 the panel was open (mode)" Serve "$(mf '$j->{mode}')"
rd_check_eq "1 one row, for B" 1 "$(row_count)"
rd_check_eq "1 the row names B's address" "10.97.0.2:7373" "$(mf '$j->{discovery}{rows}[0]{detail}')"
rd_check_eq "1 the row carries B's fingerprint suffix" "(${fp_b:3:4})" "$(mf '($j->{discovery}{rows}[0]{name} =~ /(\(\S+\))$/)[0]')"
rd_check_eq "1 with no input, nothing is filled" "" "$(mf '$j->{discovery}{address}')"
rd_check_eq "1 and the row is drawn plain" plain "$(mf '$j->{discovery}{rows}[0]{look}')"
ROW="$(region panel.serve.disc.row)"
PANEL="$(region panel.serve)"
WIN_W="$(mf '$j->{window}{w}')"; WIN_H="$(mf '$j->{window}{h}')"
[ -n "$ROW" ] || die "the manifest has no panel.serve.disc.row region, so there is no row to click"
[ -n "$PANEL" ] || die "the manifest has no panel.serve region, so there is no Pull button to click"
read -r rx ry rw rh <<<"$ROW"
CLICK_X=$((rx + rw / 2)); CLICK_Y=$((ry + rh / 2))
read -r px py pw ph <<<"$PANEL"
# `draw_serve_buttons`: four equal parts under the band (Start, Pull,
# Send, Pair), padded 10, 28 high, Pull the second. Measured off the
# disc-pulling golden: Pull's label spans x 538-636 in a panel at x 419,
# 442 wide.
quarter=$(((pw - 20 - 3 * 10) / 4))
PULL_X=$((px + 10 + quarter + 10 + quarter / 2)); PULL_Y=$((py + ph - 10 - 14))
rd_note "row at $ROW, clicked at ($CLICK_X,$CLICK_Y); panel at $PANEL, Pull at ($PULL_X,$PULL_Y); window ${WIN_W}x${WIN_H}"

# Asserted before the first click of every later launch: the window is
# the size the row's rectangle was read at.
assert_geometry() {
  local g w h
  g="$(DISPLAY="$RD_DISP" "$RD_XDOTOOL" getwindowgeometry --shell "$RD_WIN")"
  w="$(sed -n 's/^WIDTH=//p' <<<"$g")"; h="$(sed -n 's/^HEIGHT=//p' <<<"$g")"
  [ "$w" = "$WIN_W" ] && [ "$h" = "$WIN_H" ] \
    || die "window is ${w}x${h}, the row was measured in ${WIN_W}x${WIN_H}; refusing to click"
  rd_note "geometry ${w}x${h} matches run 1"
}

# 2. A click on the row, then one key.
launch click
rd_assert_hold_margin
open_serve
sleep 6
assert_geometry
rd_click "$CLICK_X" "$CLICK_Y"
rd_key 7
quit_app
rd_check_eq "2 the panel was open (mode)" Serve "$(mf '$j->{mode}')"
rd_check_eq "2 the click filled B's address" "$URL" "$(mf '$j->{discovery}{address}')"
rd_check_eq "2 and the next key went to the code field" 7 "$(mf '$j->{text_field}{text}')"
rd_check_eq "2 the row draws selected" selected "$(mf '$j->{discovery}{rows}[0]{look}')"
rd_check_eq "2 the row clicked is still where it was measured" "$ROW" "$(region panel.serve.disc.row)"

# 2c. The control for the code-field check.
launch noclick
rd_assert_hold_margin
open_serve
sleep 6
assert_geometry
rd_key 7
quit_app
rd_check_eq "2c control: without the click, the key lands in the address" 7 "$(mf '$j->{discovery}{address}')"

# 3 and 4: the wrong code, then B's code, in one launch.
launch pull
rd_assert_hold_margin
open_serve
sleep 6
assert_geometry
rd_click "$CLICK_X" "$CLICK_Y"
code="$(fresh_code)" || exit 1
wrong=$(( (10#$code + 1) % 1000000 )); wrong="$(printf '%06d' "$wrong")"
type_text "$wrong"
RD_PANE_CROP="${pw}x${ph}+${px}+${py}"
rd_shot before_wrong
rd_click "$PULL_X" "$PULL_Y"
sleep 2
rd_shot after_wrong
rd_note "red in the panel: $(rd_count_red before_wrong) before Pull, $(rd_count_red after_wrong) after"
rd_check "3 control: no red before Pull" no "$(rd_count_red before_wrong)"
rd_check "3 the wrong code: Pull refuses in red" yes "$(rd_count_red after_wrong)"
rd_check_eq "3 B refused it (a 401 for /host in its log)" 1 "$(command grep -c '^burl-serve: 401 /host' "$OUT/b/serve.log")"
rd_check_eq "3 nothing is pinned" absent "$( [ -s "$APP_CFG/burl/known_hosts" ] && echo present || echo absent)"
rd_check_eq "3 nothing is fetched" 0 "$(find "$RD_WORK" -path '*/.pulls/*' -type f | wc -l)"

# B's code: select the wrong one and type over it. It was read at most a
# few seconds ago, so it is still current.
rd_chord ctrl a
type_text "$code"
rd_click "$PULL_X" "$PULL_Y"
sleep 2
rd_shot after_right
rd_check "4 B's code: the refusal is gone" no "$(rd_count_red after_right)"
rd_check_eq "4 Pull answered, and pinned the key B printed" "10.97.0.2 $fp_b" \
  "$(head -1 "$APP_CFG/burl/known_hosts" 2>/dev/null)"
# The same button is Fetch now.
rd_click "$PULL_X" "$PULL_Y"
pulled=""
for _ in $(seq 1 40); do
  pulled="$(find "$RD_WORK" -path '*/.pulls/*.burl' -type f | head -1)"
  [ -n "$pulled" ] && break; sleep 0.25
done
rd_check_eq "4 Fetch wrote a copy under .pulls" "10.97.0.2-7373.burl" "$(basename "${pulled:-<none>}")"
sleep 2
rd_shot after_fetch
rd_check "4 and the fetch ended without a refusal" no "$(rd_count_red after_fetch)"
quit_app
# A pull by diff (plan 247 slice B, Diff sync review item 6): B sends only
# what A lacks, over /sync/tree, never its whole /burl, and A rebuilds B's
# copy under .pulls. A rebuilt copy names the B roots it brings in
# `sync_peer_roots` under the scope `pulled:*` (`SyncExchange::PULLED_SCOPE`).
rd_check_eq "4 B answered the fetch by diff" 1 "$(command grep -c '^burl-serve: 200 /sync/tree ' "$OUT/b/serve.log")"
rd_check_eq "4 and never sent its whole snapshot" 0 "$(command grep -c '^burl-serve: 200 /burl' "$OUT/b/serve.log")"
marked="$(sqlite3 "file:${pulled:-/nonexistent}?mode=ro" "SELECT COUNT(*) > 0 FROM sync_peer_roots WHERE scope = 'pulled:*'" 2>&1)"
rd_check_eq "4 the copy is a rebuilt one" 1 "$marked"
# The merge preview opens only when the copy brings something, and this
# one is the same notebook: `preview_copy!` says "no changes" and the
# panel stays up. So the mode is Serve, and the preview is not this
# case's to show.
rd_check_eq "4 an identical copy leaves the panel up (mode)" Serve "$(mf '$j->{mode}')"
rd_check_eq "4 the copy holds the notes B serves" \
  "$(sqlite3 "file:$OUT/b/notes.burl?mode=ro" 'SELECT COUNT(*) FROM notes')" \
  "$(sqlite3 "file:${pulled:-/nonexistent}?mode=ro" 'SELECT COUNT(*) FROM notes' 2>&1)"

exit "$RD_RC"

#!/usr/bin/env bash
# realdisplay: case
# Adding a person by pairing, between two real burls on one network (plan
# 411, PAIR-PERSON; REVIEW 2187 frames trust-p2 to trust-p4; the
# coordinator's real-display ask). lenovo shows a code; dana-mbp types it.
#
#     ns A  10.97.0.1  veth-a  <--->  veth-b  10.97.0.2  ns B
#     Xvfb :A, Xvfb :B,               burl-ui "lenovo" (Show a code)
#     burl-ui "dana-mbp" (types)
#
# The two namespaces are serve-discovery-pull.sh's. Here both sides are a
# burl-ui, because each presses its own Allow (question 13), and a
# headless `burl-backend serve` has no Allow. Each burl has its own Xvfb:
# B's burl-ui runs in B's network namespace (`RD_RUN_IN`) and draws on a
# display whose Xvfb runs in A, reached through the socket file under
# /tmp/.X11-unix, which no network namespace separates.
#
# ## Its own world, and nothing of this account's
#
# Each side has its own HOME, config, cache and runtime folder, its own
# key (no passphrase, so burl signs from the file and no ssh-agent is
# asked: SSH_AUTH_SOCK is unset), its own router socket path and TMPDIR.
# No live router, burl-mcp or notebook of this account is reached. The
# whole case runs as PID 1 of its own PID namespace, so however it ends,
# the kernel ends everything it started. No root: an unprivileged user
# namespace, as serve-discovery-pull.sh runs.
#
# ## What a person does, and what is scripted
#
# A `BURL_UI_SCRIPT` opens Settings > Identity > Add a person... and
# presses Show a code (B) or Type their code (A), as every gesture case
# sets up its window. A script turns the network list off (`harness_run=`),
# so A types B's address rather than picking B from the list; the list's
# "code on" is the backend's `Advert` spec. The code a person reads off
# B's screen is read off B's clipboard: the `person-copy-code` step copies
# it, and only a step can. Everything after is real input: the address and
# the code typed, Pair, a level, and each Allow pressed with a real pointer.
#
# ## The runs
#
# 0. Three measuring launches, quit at once, read where the fields and
#    buttons are off their manifests (P2's card, P3, P4), at 1280x800.
# 1. One side: a wrong code is refused in red and B holds no request; B's
#    code pairs; A picks Verified and allows. A's file holds one record for
#    lenovo at verified, B's holds none, and neither holds a link half.
# 2. Both: B allows at Trusted, A at Verified. Each file holds one record
#    for the other at its own level, both screens showed the same two rows
#    of words, sides swapped, and each says both have allowed.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"

die() { echo "FAIL: $*" >&2; exit 1; }

if [ "${1:-}" != "--inside" ]; then
  for tool in ip unshare nsenter perl ssh-keygen base64 xclip; do
    command -v "$tool" >/dev/null || die "$tool is not on PATH"
  done
  [ -n "${BURL_UI:-}" ] && [ -x "$BURL_UI" ] || die "set BURL_UI to the built binary (nix build .#burl-ui)"
  unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc true 2>/dev/null \
    || die "this machine will not give an unprivileged user namespace with a network namespace in it. REFUSING rather than skipping."
  BURL_UI="$(readlink -f "$BURL_UI")" \
    exec unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc \
    bash "$0" --inside
fi

# ---- inside: this shell is namespace A, root over its own stack ----

. "$here/lib.sh"

OUT="$(mktemp -d)"
"$(command -v unshare)" --net sleep 900 &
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
B_ADDRESS="10.97.0.2:7373"
IN_B="nsenter --net=/proc/$bpid/ns/net --preserve-credentials"

# Every app this case started, by side: display, window, pid, Xvfb, work.
declare -A CTX
final_cleanup() {
  for side in A B; do
    [ -n "${CTX[$side.pid]:-}" ] && kill "${CTX[$side.pid]}" 2>/dev/null
    [ -n "${CTX[$side.xvfb]:-}" ] && kill "${CTX[$side.xvfb]}" 2>/dev/null
  done
  kill "$bpid" 2>/dev/null
  if [ -n "${RD_KEEP:-}" ]; then cp -r "$OUT" "$RD_KEEP/personpair-out"; fi
  rm -rf "$OUT"
}
trap final_cleanup EXIT

# Each side's own home, key and identity.json, made once.
make_side() { # side name
  local d="$OUT/$1" pub key fp
  mkdir -p "$d/home/.ssh" "$d/home/.config/burl" "$d/cache" "$d/run" "$d/tmp"
  chmod 700 "$d/home/.ssh" "$d/run"
  ssh-keygen -q -t ed25519 -N "" -C "$2" -f "$d/home/.ssh/burl_ed25519" || die "ssh-keygen for $2"
  pub="$(cut -d' ' -f2 "$d/home/.ssh/burl_ed25519.pub")"
  key="$(printf %s "$pub" | base64 -d | tail -c 32 | base64 -w0)"
  fp="$(ssh-keygen -l -E sha256 -f "$d/home/.ssh/burl_ed25519.pub" | awk '{print $2}')"
  printf '{"global":{"fingerprint":"%s","public_key":"%s","name":"%s","key_path":"%s"},"pins":{}}\n' \
    "$fp" "$key" "$2" "$d/home/.ssh/burl_ed25519" > "$d/home/.config/burl/identity.json"
  CTX[$1.fp]="$fp"
  CTX[$1.name]="$2"
}
make_side A dana-mbp
make_side B lenovo
rd_note "A is ${CTX[A.name]} ${CTX[A.fp]}; B is ${CTX[B.name]} ${CTX[B.fp]} at $B_ADDRESS"

OPEN="settings,identity-machines,identity-trust-add"

# Launches one side's burl with `script`, as launch `tag`, and makes it the
# side every lib.sh gesture acts on.
launch() { # side tag script
  local d="$OUT/$1"
  unset SSH_AUTH_SOCK
  export HOME="$d/home" XDG_CONFIG_HOME="$d/home/.config" XDG_CACHE_HOME="$d/cache"
  export XDG_RUNTIME_DIR="$d/run" TMPDIR="$d/tmp" BURL_ROUTER_SOCKET="$d/run/burl-router.sock"
  export BURL_HOSTNAME="${CTX[$1.name]}" BURL_UI_MANIFEST="$d/$2.json" BURL_UI_SCRIPT="$3"
  RD_XVFB_PID="" RD_APP_PID=""
  if [ "$1" = B ]; then RD_RUN_IN="$IN_B" RD_WINDOW=1280x800 rd_start; else RD_RUN_IN="" RD_WINDOW=1280x800 rd_start; fi
  trap final_cleanup EXIT
  CTX[$1.disp]="$RD_DISP" CTX[$1.win]="$RD_WIN" CTX[$1.pid]="$RD_APP_PID" CTX[$1.xvfb]="$RD_XVFB_PID"
  CTX[$1.db]="$RD_DB" CTX[$1.manifest]="$BURL_UI_MANIFEST"
}

# Makes `side` the one lib.sh's gestures act on.
use() { # side
  RD_DISP="${CTX[$1.disp]}" RD_WIN="${CTX[$1.win]}" RD_APP_PID="${CTX[$1.pid]}"
}

# Ctrl+Q, then the app gone and its manifest written. Xvfb goes too.
quit_side() { # side
  use "$1"
  rd_chord ctrl q 2>/dev/null
  for _ in $(seq 1 60); do [ -e "/proc/$RD_APP_PID" ] || break; sleep 0.25; done
  [ -e "/proc/$RD_APP_PID" ] && die "$1's burl outlived Ctrl+Q by 15 s"
  [ -s "${CTX[$1.manifest]}" ] || die "no manifest at ${CTX[$1.manifest]}"
  kill "${CTX[$1.xvfb]}" 2>/dev/null
  CTX[$1.pid]="" CTX[$1.xvfb]=""
}

# One value out of a manifest, by a Perl expression over `$j`.
mf() { # manifest expr
  perl -MJSON::PP -e 'local $/; open my $f, "<", $ARGV[0] or die; my $j = decode_json(<$f>); my $v = eval $ARGV[1]; print defined $v ? $v : "<absent>"' "$1" "$2"
}
idf() { mf "$1" "\$j->{identity}{$2}"; }
# The centre of the nth rectangle named `region`, as "x y".
centre() { # manifest region n
  mf "$1" "my @r = grep { \$_->{name} eq '$2' } @{ \$j->{regions} }; my \$b = \$r[${3:-0}]{bbox}; \$b ? join(' ', \$b->[0] + int(\$b->[2] / 2), \$b->[1] + int(\$b->[3] / 2)) : undef"
}
click_at() { local x y; read -r x y <<<"$1"; [ -n "$x" ] || die "no point to click"; rd_click "$x" "$y"; }
type_text() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" type --window "$RD_WIN" --delay 120 "$1"; sleep 0.5; }
records() { # db -> "signer>subject:level" lines
  sqlite3 "file:$1?mode=ro" "SELECT signer_fingerprint || '>' || subject_fingerprint || ':' || level FROM trust_records ORDER BY rowid" 2>&1
}
halves() { sqlite3 "file:$1?mode=ro" "SELECT COUNT(*) FROM cross_signatures" 2>&1; }

# ---------------------------------------------------------------------
# 0. Where things are, read off three manifests.
launch B measure-card "$OPEN,person-pin:show-request"
quit_side B
M="$OUT/B/measure-card.json"
B_ALLOW="$(centre "$M" panel.identity.pair_allow)"
B_TRUSTED="$(centre "$M" panel.identity.pair_level 0)"
launch A measure-type "$OPEN,person-pin:type"
quit_side A
M="$OUT/A/measure-type.json"
A_CODE="$(centre "$M" panel.identity.pair_code_field)"
A_ADDR="$(centre "$M" panel.identity.pair_addr_field)"
A_PAIR="$(centre "$M" panel.identity.pair_go)"
launch A measure-typer "$OPEN,person-pin:typer"
quit_side A
M="$OUT/A/measure-typer.json"
A_ALLOW="$(centre "$M" panel.identity.pair_allow)"
A_VERIFIED="$(centre "$M" panel.identity.pair_level 1)"
for p in B_ALLOW B_TRUSTED A_CODE A_ADDR A_PAIR A_ALLOW A_VERIFIED; do
  [ -n "${!p}" ] && [ "${!p}" != "<absent>" ] || die "$p was not measured: a region is missing from the manifest"
done
rd_note "B: Allow $B_ALLOW, Trusted $B_TRUSTED; A: code $A_CODE, address $A_ADDR, Pair $A_PAIR, Allow $A_ALLOW, Verified $A_VERIFIED"

# B shows a code, and its code is read off its clipboard.
show_code() {
  launch B "$1" "$OPEN,identity-trust-pair-show,frame:8,person-copy-code"
  sleep 2
  CODE="$(DISPLAY="${CTX[B.disp]}" xclip -o -selection clipboard 2>/dev/null)"
  [[ "$CODE" =~ ^[0-9]{6}$ ]] || die "B's clipboard holds no code (read ${CODE:-nothing}): $(tail -3 "$RD_WORK/app.log")"
  rd_note "B shows a code, Serve on $B_ADDRESS"
}

# A types B's address and `code`, and presses Pair.
type_code() { # code [shot]
  use A
  click_at "$A_ADDR"
  type_text "$B_ADDRESS"
  click_at "$A_CODE"
  type_text "$1"
  [ -n "${2:-}" ] && rd_shot "$2-before"
  click_at "$A_PAIR"
  sleep 2
  [ -n "${2:-}" ] && rd_shot "$2-after"
  return 0
}

# ---------------------------------------------------------------------
# 1. One side allows.
show_code one-b
launch A one-a "$OPEN,identity-trust-pair-type"
rd_assert_hold_margin
wrong=$(( (10#$CODE + 1) % 1000000 )); wrong="$(printf '%06d' "$wrong")"
type_code "$wrong" wrong
# The P3 box over the dialog at 1280x800 (people-person-type-wrong).
RD_PANE_CROP="420x460+430+120"
RED_BEFORE="$(rd_count_red wrong-before)" RED_AFTER="$(rd_count_red wrong-after)"
rd_note "A: a wrong code typed and Pair pressed; red $RED_BEFORE before, $RED_AFTER after"
# Over the wrong code: select it, type B's, Pair again.
click_at "$A_CODE"
rd_chord ctrl a
type_text "$CODE"
click_at "$A_PAIR"
sleep 2
click_at "$A_VERIFIED"
click_at "$A_ALLOW"
sleep 3
quit_side A
quit_side B
MA="$OUT/A/one-a.json" MB="$OUT/B/one-b.json"
rd_check_eq "1 A paired and reached P4" typer "$(idf "$MA" person_stage)"
rd_check_eq "1 A allowed, and B has not (waiting)" waiting "$(idf "$MA" person_status)"
rd_check_eq "1 B holds the request, unanswered" "${CTX[A.name]}" "$(idf "$MB" person_card)"
rd_check_eq "1 B's card is not allowed" false "$(idf "$MB" person_card_allowed)"
rd_check_eq "1 A's file: one record, lenovo at verified" "${CTX[A.fp]}>${CTX[B.fp]}:verified" "$(records "${CTX[A.db]}")"
rd_check_eq "1 B's file: no record" "" "$(records "${CTX[B.db]}")"
rd_check_eq "1 no link half in A's file" 0 "$(halves "${CTX[A.db]}")"
rd_check_eq "1 no link half in B's file" 0 "$(halves "${CTX[B.db]}")"
rd_check "1 control: no red before Pair" no "$RED_BEFORE"
rd_check "1 the wrong code: P3 refuses it in red" yes "$RED_AFTER"

# ---------------------------------------------------------------------
# 2. Both allow: B at Trusted, A at Verified.
show_code both-b
launch A both-a "$OPEN,identity-trust-pair-type"
rd_assert_hold_margin
type_code "$CODE"
use B
sleep 1
click_at "$B_TRUSTED"
click_at "$B_ALLOW"
sleep 1
use A
click_at "$A_VERIFIED"
click_at "$A_ALLOW"
# A's poll reads B's answer within a second or two; B reads A's at once.
sleep 4
quit_side A
quit_side B
MA="$OUT/A/both-a.json" MB="$OUT/B/both-b.json"
rd_check_eq "2 A read that B allowed too" accepted "$(idf "$MA" person_status)"
rd_check_eq "2 B's card says both have allowed" true "$(idf "$MB" person_card_both)"
rd_check_eq "2 B's card level was Trusted" trusted "$(idf "$MB" person_card_level)"
rd_check_eq "2 the same two rows: B's first row is A's own" "$(idf "$MA" person_words_mine)" "$(idf "$MB" person_words_theirs)"
rd_check_eq "2 the same two rows: A's first row is B's own" "$(idf "$MB" person_words_mine)" "$(idf "$MA" person_words_theirs)"
rd_check_eq "2 A's file: one record, lenovo at verified" "${CTX[A.fp]}>${CTX[B.fp]}:verified" "$(records "${CTX[A.db]}")"
rd_check_eq "2 B's file: one record, dana-mbp at trusted" "${CTX[B.fp]}>${CTX[A.fp]}:trusted" "$(records "${CTX[B.db]}")"
rd_check_eq "2 no link half in A's file" 0 "$(halves "${CTX[A.db]}")"
rd_check_eq "2 no link half in B's file" 0 "$(halves "${CTX[B.db]}")"

exit "$RD_RC"

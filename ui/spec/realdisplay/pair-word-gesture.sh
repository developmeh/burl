#!/usr/bin/env bash
# realdisplay: case
# Pair asks for one of home's words before it sends anything (plan 2583
# PF9; REVIEW 2558 item 4, B; frames f3-desk-asker-check-typed-word,
# f3-desk-asker-sent-waiting and f3-desk-asker-words-differ), between two
# real burls on one private network. nixos serves; pauls-mbp pairs with it.
#
#     ns A  10.97.0.1  veth-a  <--->  veth-b  10.97.0.2  ns B
#     Xvfb :A, burl-ui "nixos"        burl-ui "pauls-mbp" (draws on Xvfb :B)
#     Serve started, network on
#
# Built on person-pair-gesture.sh's world: two network namespaces, each
# burl with its own HOME, config, cache, runtime folder, TMPDIR, router
# socket and passphrase-less key (SSH_AUTH_SOCK unset), its own Xvfb and
# a notebook the case makes. The whole case runs as PID 1 of its own PID
# namespace, so the kernel ends everything it started however it ends.
#
# ## Nothing of this account's
#
# burl takes a second, account-wide save lock under the account's home in
# the user database, whatever HOME says (`Database.account_lock_dir`). So
# before anything starts, an empty tmpfs is mounted over this account's
# real `~/.cache/burl/locks` inside the case's own mount namespace, and
# the case refuses to go on unless it is there. No live burl, router or
# notebook of this account can see a lock this case takes.
#
# ## What is real input, and what is scripted
#
# A `BURL_UI_SCRIPT` opens Serve on both sides, and on A turns the network
# on, starts Serve, signs A's key (no computer pairs with one that is not
# signed) and copies the code (only a step can read it). After
# that everything is real input on B: the address and the code typed, Pair
# clicked, the word typed with real keys and Continue clicked.
#
# ## The runs
#
# 0. One measuring launch of B, quit at once, reads the fields, the word
#    field, Continue and the panel off its manifest at 1280x800.
# 1. Absence control: after Pair, two seconds with no input, then quit. B
#    still asks for a word, and A holds no request.
# 2. A wrong word: "Pairing stopped" on B, its code field empty, its
#    button Pair again, and no request on A.
# 3. The word B asks for, computed from A's key as burl computes it:
#    B reads "Sent." and waits, and A shows one request.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"

die() { echo "FAIL: $*" >&2; exit 1; }

if [ "${1:-}" != "--inside" ]; then
  for tool in ip unshare nsenter perl ssh-keygen base64 xclip curl findmnt getent; do
    command -v "$tool" >/dev/null || die "$tool is not on PATH"
  done
  [ -n "${BURL_UI:-}" ] && [ -x "$BURL_UI" ] || die "set BURL_UI to the built binary (nix build .#burl-ui)"
  # Read before the user namespace, where this account is root and its
  # home in the user database is no longer this account's.
  account_home="$(getent passwd "$(id -u)" | cut -d: -f6)"
  [ -n "$account_home" ] && [ -d "$account_home" ] || die "no home for uid $(id -u) in the user database"
  unshare --user --map-root-user --net --pid --mount --fork --kill-child --mount-proc true 2>/dev/null \
    || die "this machine will not give an unprivileged user namespace with network and mount namespaces in it. REFUSING rather than skipping."
  BURL_UI="$(readlink -f "$BURL_UI")" PW_ACCOUNT_LOCKS="$account_home/.cache/burl/locks" \
    exec unshare --user --map-root-user --net --pid --mount --fork --kill-child --mount-proc \
    bash "$0" --inside
fi

# ---- inside: this shell is namespace A, root over its own stack ----

# The account's lock folder, hidden first, before any burl starts.
mkdir -p "$PW_ACCOUNT_LOCKS" || die "could not make $PW_ACCOUNT_LOCKS to cover it"
mount -t tmpfs -o size=1m,mode=0700 burl-pair-word-locks "$PW_ACCOUNT_LOCKS" || die "could not mount a tmpfs over $PW_ACCOUNT_LOCKS"
[ "$(findmnt -no FSTYPE --target "$PW_ACCOUNT_LOCKS")" = tmpfs ] || die "$PW_ACCOUNT_LOCKS is not a tmpfs in this namespace: REFUSING"
[ -z "$(ls -A "$PW_ACCOUNT_LOCKS")" ] || die "$PW_ACCOUNT_LOCKS is not empty after the mount: REFUSING"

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
A_ADDRESS="http://10.97.0.1:7373"
IN_B="nsenter --net=/proc/$bpid/ns/net --preserve-credentials"

# Every app this case started, by side: display, window, pid, Xvfb, work.
declare -A CTX
final_cleanup() {
  for side in A B; do
    [ -n "${CTX[$side.pid]:-}" ] && kill "${CTX[$side.pid]}" 2>/dev/null
    [ -n "${CTX[$side.xvfb]:-}" ] && kill "${CTX[$side.xvfb]}" 2>/dev/null
  done
  kill "$bpid" 2>/dev/null
  if [ -n "${RD_KEEP:-}" ]; then cp -r "$OUT" "$RD_KEEP/pairword-out"; fi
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
make_side A nixos
make_side B pauls-mbp
rd_note "A is ${CTX[A.name]} ${CTX[A.fp]} at $A_ADDRESS; B is ${CTX[B.name]} ${CTX[B.fp]}"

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
# The nth rectangle named `region`, as "x y w h".
region() { # manifest region n
  mf "$1" "my @r = grep { \$_->{name} eq '$2' } @{ \$j->{regions} }; my \$b = \$r[${3:-0}]{bbox}; \$b ? join(' ', @\$b) : undef"
}
centre() { # manifest region n
  local x y w h
  read -r x y w h <<<"$(region "$@")"
  [ -n "${h:-}" ] && echo "$((x + w / 2)) $((y + h / 2))"
}
count() { # manifest region
  mf "$1" "scalar grep { \$_->{name} eq '$2' } @{ \$j->{regions} }"
}
click_at() { local x y; read -r x y <<<"$1"; [ -n "$x" ] || die "no point to click"; rd_click "$x" "$y"; }
type_text() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" type --window "$RD_WIN" --delay 120 "$1"; sleep 0.5; }
requests_on_a() { # manifest of A
  count "$1" panel.serve.pair-request
}

# The word at `position` (0 to 4) of `fingerprint`, as Identity::Words
# spells it: 11 bits at a time of the fingerprint's 32 bytes, from the
# BIP-39 English list burl compiles in.
word_of() { # fingerprint position
  perl -MMIME::Base64 -e '
    my ($fp, $pos, $list) = @ARGV;
    open my $f, "<", $list or die "no word list at $list";
    chomp(my @w = <$f>);
    (my $b64 = $fp) =~ s/^SHA256://;
    $b64 .= "=" x ((4 - length($b64) % 4) % 4);
    my $bits = unpack("B*", decode_base64($b64));
    print $w[oct("0b" . substr($bits, $pos * 11, 11))];
  ' "$1" "$2" "$repo/backend/src/burl/bip39_english.txt"
}

OPEN_B="file-menu,serve"
OPEN_A="file-menu,serve,serve-lan-toggle,serve-start,serve-sign-key,frame:8,serve-copy-code"

# ---------------------------------------------------------------------
# 0. Where things are on B, read off one manifest.
launch B measure "$OPEN_B,pair-pin-check"
quit_side B
M="$OUT/B/measure.json"
B_URL="$(centre "$M" panel.serve.field 0)"
B_WORD="$(centre "$M" panel.serve.pair-word)"
B_CONTINUE="$(centre "$M" panel.serve.pair-continue)"
read -r px py pw ph <<<"$(region "$M" panel.serve)"
for p in B_URL B_WORD B_CONTINUE ph; do
  [ -n "${!p:-}" ] && [ "${!p}" != "<absent>" ] || die "$p was not measured: a region is missing from the manifest"
done
# `draw_serve_buttons`: four equal parts under the band, padded 10, 28
# high, Pair the fourth (serve-discovery-pull.sh measures Pull the same way).
quarter=$(((pw - 20 - 3 * 10) / 4))
B_PAIR="$((px + 10 + 3 * (quarter + 10) + quarter / 2)) $((py + ph - 10 - 14))"
rd_note "B: address $B_URL, word $B_WORD, Continue $B_CONTINUE, Pair $B_PAIR"
rd_check_eq "0 the pinned check asks for nixos's third word, as drawn" \
  "2|Type the third word nixos shows beside its code:" "$(mf "$M" '$j->{pair_check}{position} . "|" . $j->{pair_check}{prompt}')"

# A serves with the network on, and its code is read off its clipboard.
serve_a() { # tag
  launch A "$1" "$OPEN_A"
  sleep 2
  CODE="$(DISPLAY="${CTX[A.disp]}" xclip -o -selection clipboard 2>/dev/null)"
  [[ "$CODE" =~ ^[0-9]{6}$ ]] || die "A's clipboard holds no code (read ${CODE:-nothing}): $(tail -3 "$RD_WORK/app.log")"
  inb curl -s -o /dev/null -w '%{http_code}' "$A_ADDRESS/" | grep -q '^200$' || die "B cannot reach A's Serve at $A_ADDRESS"
  rd_note "A serves on $A_ADDRESS"
}

# B types A's address, Tab, then `code`, and clicks Pair. A click on the
# code field does not move the keyboard there; Tab does (`#pull_focus_next!`).
pair_from_b() { # code
  use B
  click_at "$B_URL"
  type_text "$A_ADDRESS"
  rd_key Tab
  type_text "$1"
  click_at "$B_PAIR"
  sleep 2
}

# ---------------------------------------------------------------------
# 1. Absence control: Pair, then two seconds with no input, then quit.
serve_a hold-a
launch B hold-b "$OPEN_B"
rd_assert_hold_margin
pair_from_b "$CODE"
sleep 2
quit_side B
quit_side A
MA="$OUT/A/hold-a.json" MB="$OUT/B/hold-b.json"
rd_check_eq "1 B still asks for a word" 1 "$(count "$MB" panel.serve.pair-word)"
rd_check_eq "1 B's Continue is drawn" 1 "$(count "$MB" panel.serve.pair-continue)"
rd_check_eq "1 B's button is Cancel while it asks" "Start|Pull|Send|Cancel" "$(mf "$MB" 'join("|", map { s/^[!~]//r } @{ $j->{send}{buttons} })')"
rd_check_eq "1 B asks for the word it says it does" "$(mf "$MB" '$j->{pair_check}{position}')" \
  "$(mf "$MB" 'my %o = (first => 0, second => 1, third => 2, fourth => 3, fifth => 4); $j->{pair_check}{prompt} =~ /^Type the (\w+) word nixos / ? $o{$1} : undef')"
rd_check_eq "1 with no input, A holds no request" 0 "$(requests_on_a "$MA")"

# ---------------------------------------------------------------------
# 2. A wrong word.
serve_a wrong-a
launch B wrong-b "$OPEN_B"
rd_assert_hold_margin
pair_from_b "$CODE"
click_at "$B_WORD"
type_text "zzzz"
click_at "$B_CONTINUE"
sleep 1
quit_side B
quit_side A
MA="$OUT/A/wrong-a.json" MB="$OUT/B/wrong-b.json"
rd_check_eq "2 B stopped" 1 "$(count "$MB" panel.serve.pair-stopped)"
rd_check_eq "2 B asks for no word now" 0 "$(count "$MB" panel.serve.pair-word)"
# A field's text is a region only when it has some (`#draw_pull_field`):
# the address has text, the cleared code has none.
rd_check_eq "2 B's code field is empty, its address is not" 1 "$(count "$MB" panel.serve.field_text)"
rd_check_eq "2 B's address is A's" "$A_ADDRESS" "$(mf "$MB" '$j->{discovery}{address}')"
rd_check_eq "2 B's button is Pair again" "Start|Pull|Send|Pair" "$(mf "$MB" 'join("|", map { s/^[!~]//r } @{ $j->{send}{buttons} })')"
rd_check_eq "2 A holds no request" 0 "$(requests_on_a "$MA")"

# ---------------------------------------------------------------------
# 3. The word B asks for.
# The manifest is written only when burl quits, so B cannot be asked mid-run
# which word it wants. `pair-pin-word:<n>` makes every check ask for word
# n; the case picks n at random. Run 1 checked that the prompt names the word asked for.
POSITION=$((RANDOM % 5))
ORDINALS=(first second third fourth fifth)
serve_a right-a
launch B right-b "$OPEN_B,pair-pin-word:$POSITION"
rd_assert_hold_margin
pair_from_b "$CODE"
WORD="$(word_of "${CTX[A.fp]}" "$POSITION")"
[ -n "$WORD" ] || die "no word $POSITION for ${CTX[A.fp]}"
rd_note "B asks for A's ${ORDINALS[$POSITION]} word: $WORD"
click_at "$B_WORD"
type_text "$WORD"
click_at "$B_CONTINUE"
sleep 3
quit_side B
quit_side A
MA="$OUT/A/right-a.json" MB="$OUT/B/right-b.json"
rd_check_eq "3 B waits for Allow" 0 "$(count "$MB" panel.serve.pair-word)"
rd_check_eq "3 B shows no stop" 0 "$(count "$MB" panel.serve.pair-stopped)"
rd_check_eq "3 B's button is Cancel" "Start|Pull|Send|Cancel" "$(mf "$MB" 'join("|", map { s/^[!~]//r } @{ $j->{send}{buttons} })')"
rd_check_eq "3 A holds one request" 1 "$(requests_on_a "$MA")"

exit "$RD_RC"

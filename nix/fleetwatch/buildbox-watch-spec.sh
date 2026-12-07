#!/usr/bin/env bash
# shellcheck disable=SC1090,SC1091,SC2034,SC2016
# buildbox-watch-spec.sh WATCH_SH [--mutants]: the fleet pane's build-box
# line (nix/fleetwatch/claude-buildbox-watch.sh, poll_box and
# stream_ctl; plan 1352 S4d-1, checks.burl-fleetwatch). The
# script is sourced for its functions only (FLEET_WATCH_FUNCTIONS_ONLY),
# under a HOME and XDG_CACHE_HOME of the spec's own, with aws a stub that
# prints a canned describe-instances answer and box-stream a stub that
# marks it ran: nothing reaches AWS, a box or nix.
#
#   - 2026-11-17's case: AWS lists the stopped m7a.2xlarge orphan before
#     the running box. The line shows the running box, and box-stream is
#     started for it.
#   - one running box, one stopped box: the line as before the fix.
#   - pending listed after stopped: pending wins.
#   - no box, and an aws error: as before.
#
# The right column, one section per remote builder in builders.toml
# (plan 1352 S4d-2; Paul's answers in REVIEW note 1452):
#   - today's pane, unchanged: right_col's bytes in four worlds
#     (right-col-world.sh), with no builders.toml and with today's, equal
#     the goldens in testdata/, captured from the script before S4d-2;
#   - the file's order is the pane's: the desktop listed first is drawn
#     first (and so differs from the golden);
#   - a third builder, `attic`, gets a section in the desktop's form after
#     the desktop and before "next check": up with its stats and jobs,
#     down with neither, and not set up without its certificate;
#   - its reader is started with BOX_TRUST_NAME=attic and the address
#     `ssh -G attic` gives, and ssh is never asked anything but -G.
#   - the desktop, and any other builder, draw a gpu line when their
#     stat has one, and none when it has none (plan 281, FLEETGPU).
# With --mutants: the ranking replaced by the old `head -1`, and today's
# case must fail; builders.toml ignored (the two built-in sections
# always), and the third-builder case must fail.
set -uo pipefail
watch_sh="$(readlink -f "${1:?claude-buildbox-watch.sh}")"
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

spec() { # watch.sh -> 0 when every case holds
  (
    failed=0
    ok() { echo "ok: $1"; }
    bad() { echo "FAIL: $1: $2"; failed=1; }
    export HOME="$work/home" XDG_CACHE_HOME="$work/cache"
    mkdir -p "$HOME" "$work/cache/claude-buildbox-watch/box-stream/bin" "$work/bin"
    # aws: describe-instances prints $work/rows (or fails with AWS_FAIL);
    # spot prices print nothing.
    cat >"$work/bin/aws" <<A
#!$BASH
case "\$*" in
  *Values=burl-\\**) [ ! -e "$work/fail-others" ] || { echo "An error occurred (RequestLimitExceeded)" >&2; exit 254; }; cat "$work/others" 2>/dev/null ;;
  *describe-instances*) [ ! -e "$work/fail" ] || { echo "An error occurred (RequestLimitExceeded)" >&2; exit 254; }; cat "$work/rows" ;;
esac
A
    printf '#!%s\ntouch "%s/stream.ran"; exec sleep 30\n' "$BASH" "$work" >"$work/cache/claude-buildbox-watch/box-stream/bin/box-stream"
    chmod +x "$work/bin/aws" "$work/cache/claude-buildbox-watch/box-stream/bin/box-stream"
    FLEET_WATCH_FUNCTIONS_ONLY=1 source "$1"
    set +e
    AWS_BIN="$work/bin/aws"
    plain() { sed 's/\x1b\[[0-9;]*m//g'; }
    box() { # rows -> BOX_STATE, $work/line
      printf '%b' "$1" >"$work/rows"
      rm -f "$work/fail"
      [ -z "${2:-}" ] || touch "$work/fail"
      BOX_STATE=""; BOX_LINE=""
      poll_box
      printf '%s\n' "$BOX_LINE" | plain >"$work/line"
    }
    up=2026-11-17T21:20:00+00:00

    # 2026-11-17: the stopped orphan listed first, the running box second.
    box "stopped\tm7a.2xlarge\tNone\t2026-11-17T11:08:00+00:00\nrunning\tm7a.4xlarge\t13.58.80.159\t$up\n"
    rm -f "$work/stream.ran"; STREAM_PID=""
    stream_ctl
    for _ in $(seq 50); do [ -e "$work/stream.ran" ] && break; sleep 0.1; done
    if [ "$BOX_STATE" = running ] && grep -q '^running m7a.4xlarge 13.58.80.159 up ' "$work/line" && [ -e "$work/stream.ran" ]; then
      ok "a stopped orphan listed before the running box: the line shows the running box, and box-stream starts"
    else
      bad "a stopped orphan listed first" "state $BOX_STATE, line [$(cat "$work/line")], box-stream $([ -e "$work/stream.ran" ] && echo started || echo 'not started')"
    fi
    [ -z "$STREAM_PID" ] || { kill "$STREAM_PID" 2>/dev/null; wait "$STREAM_PID" 2>/dev/null; STREAM_PID=""; }

    # One box, running, then stopped: the lines they had before the fix.
    box "running\tm7a.8xlarge\t13.58.80.159\t$up\n"
    if [ "$BOX_STATE" = running ] && grep -q '^running m7a.8xlarge 13.58.80.159 up ' "$work/line"; then ok "one running box: running, its type, address and age"; else bad "one running box" "[$(cat "$work/line")]"; fi
    box "stopped\tm7a.8xlarge\tNone\t$up\n"
    if [ "$BOX_STATE" = stopped ] && [ "$(cat "$work/line")" = "stopped m7a.8xlarge (disk only)" ]; then ok "one stopped box: stopped (disk only)"; else bad "one stopped box" "[$(cat "$work/line")]"; fi

    # Pending listed after stopped: the one starting is the one to show.
    box "stopped\tm7a.2xlarge\tNone\t$up\npending\tm7a.8xlarge\tNone\t$up\n"
    if [ "$BOX_STATE" = pending ]; then ok "a pending box listed after a stopped one: pending"; else bad "pending after stopped" "state $BOX_STATE"; fi

    # No box; an aws error.
    box ""
    if [ "$BOX_STATE" = none ] && [ "$(cat "$work/line")" = "not created" ]; then ok "no box: not created"; else bad "no box" "state $BOX_STATE, [$(cat "$work/line")]"; fi
    box "" fail
    if [ "$BOX_STATE" = unknown ] && grep -q '^aws error' "$work/line"; then ok "an aws error: says so, never no box"; else bad "an aws error" "state $BOX_STATE, [$(cat "$work/line")]"; fi

    # --- the right column, from builders.toml (S4d-2) -------------------
    source "$here/right-col-world.sh"
    export TZ=UTC
    # Today's file, header comment and all: its comment names [[builder]]
    # too, and the reader must take tables, not text.
    cat >"$work/today.toml" <<'T'
# To add a builder, add one [[builder]] entry.
slot_dir = "/x"
[[builder]]
name = "aws"
kind = "remote"
host = "buildbox"
gate = "none"
wake = "aws"
[[builder]]
name = "desktop"
kind = "remote"
host = "deskbox"
gate = "login"
wake = "wol"
[[builder]]
name = "laptop"
kind = "local"
T
    for w in $WORLDS; do
      for f in "$work/none.toml" "$work/today.toml"; do
        BUILDERS_TOML="$f"; world "$w"
        if right_col | cmp -s - "$here/testdata/right-col-$w.golden"; then ok "today's pane unchanged: $w, $(basename "$f")"
        else bad "today's pane: $w, $(basename "$f")" "right_col differs from testdata/right-col-$w.golden"; fi
      done
    done
    BUILDERS_TOML="$work/today.toml"
    if [ "$(builders_remote | cut -f1,3 | tr '\t\n' ':,')" = "aws:aws,desktop:login," ]; then ok "today's file is read, not defaulted: aws then desktop"; else bad "today's file read" "[$(builders_remote | tr '\t\n' ':,')]"; fi

    # The file's order: the desktop listed first is drawn first.
    { echo '[[builder]]'; echo 'name = "desktop"'; echo 'kind = "remote"'; echo 'host = "deskbox"'; echo 'gate = "login"'
      echo '[[builder]]'; echo 'name = "aws"'; echo 'kind = "remote"'; echo 'host = "buildbox"'; echo 'wake = "aws"'; } >"$work/swapped.toml"
    BUILDERS_TOML="$work/swapped.toml"; world free
    if [ "$(right_col | plain | head -1)" = desktop ] && ! right_col | cmp -s - "$here/testdata/right-col-free.golden"; then ok "the file's order is the pane's: desktop first"; else bad "file order" "first line [$(right_col | plain | head -1)]"; fi

    # Legal TOML forms (burl-support's F1 on S4d-2): each must still show
    # the third builder; a file all in single quotes must be read, not
    # defaulted; a table the reader cannot read is a row of its own.
    q="'"
    forms() { # form -> a builders.toml: today's two, then mini on host mac
      local h='[[builder]]' n='name = "mini"' k='kind = "remote"' o='host = "mac"'
      case $1 in
        sq)  n="name = ${q}mini${q}"; k="kind = ${q}remote${q}"; o="host = ${q}mac${q}" ;;
        sp)  h='[[ builder ]]' ;;
        hc)  h='[[builder]] # the mac' ;;
        qk)  n='"name" = "mini"'; o="${q}host${q} = \"mac\"" ;;
      esac
      cat "$work/today.toml"; printf '%s\n%s\n%s\n%s\n' "$h" "$n" "$k" "$o"
    }
    for form in sq sp hc qk; do
      forms $form >"$work/form.toml"; BUILDERS_TOML="$work/form.toml"
      got="$(builders_remote | tr '\t\n' ',|')"
      if [ "$got" = "aws,buildbox,aws|desktop,deskbox,login|mini,mac,plain|" ]; then ok "legal TOML form $form: the third builder is read"; else bad "form $form" "[$got]"; fi
    done
    tr '"' "$q" <"$work/today.toml" >"$work/allsq.toml"; BUILDERS_TOML="$work/allsq.toml"
    if [ "$(builders_remote | tr '\t\n' ',|')" = "aws,buildbox,aws|desktop,deskbox,login|" ] && [ "$(builders_remote | wc -l)" = 2 ]; then
      # Read, not defaulted: the same answer, so swap the order to tell them apart.
      sed 's/"desktop"/"zz"/' "$work/today.toml" | tr '"' "$q" >"$work/allsq.toml"
      if [ "$(builders_remote | sed -n 2p | cut -f1)" = zz ]; then ok "a file all in single quotes is read, not defaulted"
      else bad "all single quotes" "[$(builders_remote | tr '\t\n' ',|')]"; fi
    else bad "all single quotes" "[$(builders_remote | tr '\t\n' ',|')]"; fi
    { cat "$work/today.toml"; printf '[[builder]]\nname = """mini"""\nkind = "remote"\n'; } >"$work/unread.toml"
    BUILDERS_TOML="$work/unread.toml"; world free
    # Captured first: `grep -q` under pipefail would SIGPIPE right_col and
    # read a match as a failure.
    drawn="$(right_col | plain)"
    if [ "$(builders_remote | sed -n 3p | tr '\t' ,)" = "builder 4,-,unread" ] && grep -qx 'not read write its name, kind and host as plain strings in builders.toml' <<<"$drawn"; then
      ok "a table the pane cannot read: a line of its own, never dropped"
    else bad "an unreadable table" "[$(builders_remote | tr '\t\n' ',|')]"; fi

    # An escaped quote and a tab inside a name (burl-support's re-read):
    # the whole name, one row of three fields.
    { cat "$work/today.toml"; printf '[[builder]]\nname = "mi\\"ni"\nkind = "remote"\nhost = "mac"\n[[builder]]\nname = "ta\tb"\nkind = "remote"\nhost = "tab"\n'; } >"$work/esc.toml"
    BUILDERS_TOML="$work/esc.toml"
    got="$(builders_remote | sed -n '3,4p' | while IFS=$'\t' read -r n h r; do printf '[%s|%s|%s]' "$n" "$h" "$r"; done)"
    if [ "$got" = '[mi"ni|mac|plain][ta b|tab|plain]' ]; then ok "an escaped quote and a tab in a name: read whole, three fields"; else bad "escapes" "$got"; fi

    # A remote builder with no host: a section saying so, and no reader.
    { cat "$work/today.toml"; printf '[[builder]]\nname = "mini"\nkind = "remote"\n'; } >"$work/nohost.toml"
    BUILDERS_TOML="$work/nohost.toml"; world free; poll_xb
    drawn="$(right_col | plain)"
    if [ "$(builders_remote | sed -n 3p | tr '\t' ,)" = "mini,-,plain" ] && grep -qx 'not set up yet (no host in builders.toml)' <<<"$drawn"; then ok "a builder with no host: not set up yet, by name"
    else bad "no host" "[$(builders_remote | tr '\t\n' ',|')] [$(tr '\n' '|' <<<"$drawn")]"; fi

    # A second login builder and a second aws one (F2): drawn from their
    # own streams, never under the desktop's or the box's state.
    { cat "$work/today.toml"
      printf '[[builder]]\nname = "den"\nkind = "remote"\nhost = "den"\ngate = "login"\n'
      printf '[[builder]]\nname = "aws2"\nkind = "remote"\nhost = "box2"\nwake = "aws"\n'; } >"$work/two.toml"
    BUILDERS_TOML="$work/two.toml"
    if [ "$(builders_remote | cut -f1,3 | tr '\t\n' ':,')" = "aws:aws,desktop:login,den:plain,aws2:plain," ]; then ok "a second login or aws builder is plain: only the first takes the desktop's or the box's section"
    else bad "second login and aws" "[$(builders_remote | cut -f1,3 | tr '\t\n' ':,')]"; fi

    # A third builder. Its reader and its `show` are one stub, keyed on
    # BOX_STREAM_DIR; ssh is a stub that answers -G and logs every call.
    mkdir -p "$work/tls/trusted"; export BOX_KWIKE_TLS="$work/tls"
    printf '#!%s\n# knows BOX_TRUST_NAME\nif [ "${1:-}" = show ]; then [ -e "%s/$(basename "$BOX_STREAM_DIR").stat" ] && exec cat "%s/$(basename "$BOX_STREAM_DIR").stat"; exit 1; fi\nprintf "%%s %%s\\n" "$BOX_TRUST_NAME" "$(cat "$BOX_ADDR_FILE")" >>"%s/readers"; exec sleep 30\n' "$BASH" "$work" "$work" "$work" >"$work/bin/xstream"
    printf '#!%s\necho "$*" >>"%s/ssh.log"\n[ "$1" = -G ] && echo "hostname 10.0.0.9"\n' "$BASH" "$work" >"$work/bin/ssh"
    chmod +x "$work/bin/xstream" "$work/bin/ssh"; PATH="$work/bin:$PATH"; DESK_STREAM_BIN="$work/bin/xstream"
    cp "$work/today.toml" "$work/three.toml"
    printf '[[builder]]\nname = "attic"\nkind = "remote"\nhost = "attic"\ngate = "none"\n' >>"$work/three.toml"
    BUILDERS_TOML="$work/three.toml"; world free
    attic_section() { right_col | plain | awk '/^attic$/ { on = 1 } /^next check/ { on = 0 } on'; }

    echo cert >"$work/tls/trusted/attic.pem"
    printf 'age 12\nload 0.50 0.40 0.30\nmem 7G avail of 15G\ndisk 80G free (20%% used)\njob burl-ui-spec\n' >"$work/builder-attic.stat"
    poll_xb
    want="$(printf 'attic\nup taking work\nload 0.50 0.40 0.30\nmem 7G avail of 15G\ndisk 80G free (20%% used)\njobs\n  burl-ui-spec')"
    order="$(right_col | plain | grep -nE '^(desktop|attic|next check)' | cut -d: -f2 | tr '\n' ,)"
    if [ "$(attic_section)" = "$want" ] && [ "$order" = "desktop,attic,next check desktop," ]; then ok "a third builder, up: its own section in the desktop's form, after the desktop"
    else bad "a third builder, up" "section [$(attic_section | tr '\n' '|')], order [$order]"; fi

    rm "$work/builder-attic.stat"; poll_xb
    if [ "$(attic_section)" = "$(printf 'attic\nno stat: down or off')" ]; then ok "a third builder, no stat: down or off, no stats or jobs"; else bad "a third builder, no stat" "[$(attic_section | tr '\n' '|')]"; fi
    printf 'age 400\nload 0.50 0.40 0.30\n' >"$work/builder-attic.stat"; poll_xb
    if [ "$(attic_section)" = "$(printf 'attic\ndown or off (last stat 6m ago)')" ]; then ok "a third builder, stale stat: down or off, with its age"; else bad "a third builder, stale" "[$(attic_section | tr '\n' '|')]"; fi

    rm "$work/tls/trusted/attic.pem"; poll_xb
    if [ "$(attic_section)" = "$(printf 'attic\nnot set up yet (no attic.pem trusted)')" ]; then ok "a third builder, no certificate: not set up yet"; else bad "a third builder, unset" "[$(attic_section | tr '\n' '|')]"; fi

    # Its reader: started once, named by host, at the -G address; no ssh.
    echo cert >"$work/tls/trusted/attic.pem"; : >"$work/ssh.log"; rm -f "$work/readers"
    # The address is cached beside its directory; a run before this one
    # (the mutants reuse $work) would leave it, and ssh would not be asked.
    rm -f "$work/cache/claude-buildbox-watch/builder-attic.addr"
    XDG_CACHE_HOME="$work/cache"; xb_ctl
    for _ in $(seq 50); do [ -s "$work/readers" ] && break; sleep 0.1; done
    xb_ctl; poll_xb
    if [ "$(cat "$work/readers" 2>/dev/null)" = "attic 10.0.0.9" ] && [ "$(cat "$work/ssh.log")" = "-G attic" ]; then ok "its reader: BOX_TRUST_NAME attic at ssh -G's address, started once; ssh asked only -G"
    else bad "its reader" "readers [$(tr '\n' '|' <"$work/readers" 2>/dev/null)], ssh [$(tr '\n' '|' <"$work/ssh.log")]"; fi
    for p in "${XB_PID[@]}"; do kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; done

    # --- the desktop's GPU (plan 281, FLEETGPU) --------------------------
    # The desktop's `show`, from the same stub: a gpu line when its stat
    # has gpu fields. With none (no nvidia-smi, or one that failed, which
    # stat.sh sends the same way), show prints no gpu line, and neither
    # does the pane.
    BUILDERS_TOML="$work/three.toml"; world free
    DESK_TRUST="$work/tls/trusted/deskbox.pem"; echo cert >"$DESK_TRUST"
    desk_section() { right_col | plain | awk '/^desktop$/ { on = 1 } /^attic$/ { on = 0 } on'; }
    printf 'age 12\nload 3.10 2.00 1.00\nmem 20G avail of 31G\ndisk 400G free (40%% used)\ngpu 37%% 2.1/12.0 GiB\njob burl-ui-spec\nlogin free\n' >"$work/deskbox-stream.stat"
    poll_desk
    want="$(printf 'desktop\nfree nobody logged in, taking work\nload 3.10 2.00 1.00\nmem 20G avail of 31G\ndisk 400G free (40%% used)\ngpu 37%% 2.1/12.0 GiB\njobs\n  burl-ui-spec\n')"
    if [ "$(desk_section)" = "$want" ]; then ok "the desktop with a GPU: its gpu line after disk"
    else bad "the desktop with a GPU" "[$(desk_section | tr '\n' '|')]"; fi
    sed -i '/^gpu /d' "$work/deskbox-stream.stat"; poll_desk
    if [ "$(desk_section)" = "$(grep -v '^gpu ' <<<"$want")" ]; then ok "the desktop with no gpu fields: no gpu line"
    else bad "the desktop with no gpu fields" "[$(desk_section | tr '\n' '|')]"; fi
    # A third builder with a GPU gets the line too.
    printf 'age 12\nload 0.50 0.40 0.30\nmem 7G avail of 15G\ndisk 80G free (20%% used)\ngpu 5%% 0.3/8.0 GiB\n' >"$work/builder-attic.stat"; poll_xb
    if grep -qx 'gpu 5% 0.3/8.0 GiB' <<<"$(attic_section)"; then ok "a third builder with a GPU: its gpu line"
    else bad "a third builder with a GPU" "[$(attic_section | tr '\n' '|')]"; fi
    rm -f "$work/deskbox-stream.stat" "$work/builder-attic.stat"

    # --- other burl boxes: the v1.75.0 mutation box (plan 281) ----------
    # poll_other_boxes answers from $work/others; the build box's line,
    # from $work/rows, is set by `box`, after `world` set the rest.
    others() { # rows [fail] -> OTHER_LINES
      printf '%b' "$1" >"$work/others"
      rm -f "$work/fail-others"
      [ -z "${2:-}" ] || touch "$work/fail-others"
      OTHER_LINES=""
      poll_other_boxes
    }
    BUILDERS_TOML="$work/today.toml"
    # Both boxes listed by the burl-* query: the build box keeps its own
    # section, and the mutation box gets one line after it.
    world free; box "running\tm7a.4xlarge\t13.58.80.159\t$up\n"
    others "burl-buildbox\trunning\tm7a.4xlarge\t$up\nburl-mutbox\trunning\tm7a.8xlarge\t$up\n"
    drawn="$(right_col | plain)"
    if grep -q '^running m7a.4xlarge 13.58.80.159 up ' <<<"$drawn" && [ "$(grep -c '^burl-mutbox running m7a.8xlarge up ' <<<"$drawn")" = 1 ] \
      && ! grep -q '^burl-buildbox' <<<"$drawn"; then
      ok "two boxes: the build box's section as before, and one burl-mutbox line"
    else bad "two boxes" "[$(tr '\n' '|' <<<"$drawn")]"; fi
    # Only the mutation box: the build box still reads "not created".
    world free; box ""
    others "burl-mutbox\tpending\tm7a.8xlarge\t$up\n"
    drawn="$(right_col | plain)"
    if grep -qx 'not created' <<<"$drawn" && grep -qx 'burl-mutbox pending m7a.8xlarge' <<<"$drawn"; then
      ok "only the mutation box: the build box reads not created, and the mutation box has its line"
    else bad "only the mutation box" "[$(tr '\n' '|' <<<"$drawn")]"; fi
    # No other box: the section is today's, byte for byte.
    world free; others ""
    if right_col | cmp -s - "$here/testdata/right-col-free.golden"; then ok "no other box: the pane is the golden, unchanged"
    else bad "no other box" "right_col differs from testdata/right-col-free.golden"; fi
    # The query failing says so, and is never read as no other box.
    world free; others "" fail
    if grep -qx 'other boxes: aws error' <<<"$(right_col | plain)"; then ok "an aws error on the other-box query says so"
    else bad "other-box aws error" "[$(right_col | plain | tr '\n' '|')]"; fi
    OTHER_LINES=""
    exit $failed
  )
}

if spec "$watch_sh"; then echo "buildbox-watch-spec: every case holds"; else echo "buildbox-watch-spec: FAILED"; exit 1; fi
[ "${2:-}" = --mutants ] || exit 0

# The old ranking: the first row AWS lists.
awk '/^    row="\$\(printf .%s\\n. "\$row" \| awk -F/ { print "    row=\"$(printf '"'"'%s\\n'"'"' \"$row\" | head -1)\""; skip = 1; next }
     skip && /cut -f2-\)"$/ { skip = 0; next } !skip' "$watch_sh" >"$work/mutant.sh"
if cmp -s "$watch_sh" "$work/mutant.sh" || ! grep -q '"\$row" | head -1)"$' "$work/mutant.sh"; then echo "FAIL: mutant headone did not land"; exit 1; fi
if spec "$work/mutant.sh" >"$work/mlog" 2>&1; then echo "FAIL: mutant headone SURVIVED"; exit 1; fi
echo "ok: mutant headone: red ($(grep -m1 '^FAIL' "$work/mlog" | cut -c1-100))"

# builders.toml ignored: the two built-in sections, whatever the file says.
awk '/^    \[ -r "\$BUILDERS_TOML" \] && rows=/ { sub(/\[ -r "\$BUILDERS_TOML" \]/, "false") } { print }' "$watch_sh" >"$work/mutant2.sh"
if cmp -s "$watch_sh" "$work/mutant2.sh" || ! grep -q 'false && rows=' "$work/mutant2.sh"; then echo "FAIL: mutant notoml did not land"; exit 1; fi
if spec "$work/mutant2.sh" >"$work/mlog2" 2>&1; then echo "FAIL: mutant notoml SURVIVED"; exit 1; fi
echo "ok: mutant notoml: red ($(grep -m1 '^FAIL' "$work/mlog2" | cut -c1-100))"

# Mutants for burl-support's F1 and F2. Each must land, and must be red.
mutant() { # name, sed expression, the literal the mutant must leave behind
  sed "$2" "$watch_sh" >"$work/m-$1.sh"
  if cmp -s "$watch_sh" "$work/m-$1.sh" || ! grep -qF "$3" "$work/m-$1.sh"; then echo "FAIL: mutant $1 did not land"; exit 1; fi
  if spec "$work/m-$1.sh" >"$work/m-$1.log" 2>&1; then echo "FAIL: mutant $1 SURVIVED"; exit 1; fi
  echo "ok: mutant $1: red ($(grep -m1 '^FAIL' "$work/m-$1.log" | cut -c1-100))"
}
# F2: every login builder takes the desktop's section.
mutant onlyfirst 's/gate == "login" \&\& !had_login/gate == "login"/' 'else if (gate == "login") {'
# F1: double-quoted values only, as the first reader had them.
mutant dquote 's/|" q "\[^" q "\]\*" q ")" }/)" }/' '|\\\\.)*\")" }'
# The mutation box (plan 281): the build box listed again as an other box,
# and the other boxes never drawn.
mutant otherskip 's/^        \[ "\$name" != burl-buildbox \] || continue # rule:otherskipbuildbox$/        true # rule:otherskipbuildbox/' 'true # rule:otherskipbuildbox'
mutant otherhidden 's/\[ -z "\$OTHER_LINES" \] || { echo; printf/true || { echo; printf/' 'true || { echo; printf'
# FLEETGPU (plan 281): the stat filters drop the gpu line again, and the
# desktop-with-a-GPU case must fail.
mutant nogpu 's/(load|mem|disk|gpu) /(load|mem|disk) /g' "grep -E '^(load|mem|disk) ')"

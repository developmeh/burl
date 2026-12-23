#!/usr/bin/env bash
# box-store-spec.sh BOX_GOLDENS_SH BOX_RENDER_SH BOX_FETCH_SH: `just
# box-goldens` and `just box-render` while the desktop is reserved. The
# router then pins the build to the box's own store, which needs
# `--eval-store auto` on the build and leaves the result only in that store
# (plan 281, BOXEVALSTORE; box-fetch.sh says why).
#
# Nothing is built and no builder is asked. Three stubs stand in: the
# build-slot wrapper (records its argv, prints an output path), `burl-route`
# (prints a plan's `pin:` line, or none), and `nix` with `nix-store` (answer
# `path-info`, `store dump-path`, `ls` and `cat`, `hash path` and
# `--restore` from a directory that plays the box's store).
#
# Arms: a reserved desktop, where the output path exists only in the stub
# store; a desktop not reserved, where the output path is a local directory
# and neither the router nor the store may be asked (the absence control);
# and a pin naming a store that does not hold the path, which must fail and
# copy nothing.
set -uo pipefail
goldens=$1 render=$2 fetch=$3
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME=$T/home
mkdir -p "$HOME"
export GIT_AUTHOR_NAME=spec GIT_AUTHOR_EMAIL=spec@example.invalid
export GIT_COMMITTER_NAME=spec GIT_COMMITTER_EMAIL=spec@example.invalid

# The result a run builds: what box-goldens and box-render read back.
mkresult() { # dir
  mkdir -p "$1/golden" "$1/out"
  printf 'GOLDEN-A' >"$1/golden/a.png"
  printf 'RENDER-A' >"$1/out/a.png"
  printf 'renderer-block\n' >"$1/golden.renderer"
  printf 'FAIL a: pixels differ\n' >"$1/log"
  printf '0\n' >"$1/rc"
}
mkresult "$T/box/nix/store/res-remote"
mkresult "$T/local/res-local"

mkrepo() { # dir
  mkdir -p "$1/nix/boxrun" "$1/ui/spec/render/golden"
  printf 'a\t-\t4\t40x20\n' >"$1/ui/spec/render/scenarios.tsv"
  printf 'old\n' >"$1/ui/spec/render/golden.renderer"
  cp "$goldens" "$1/nix/boxrun/box-goldens.sh"
  cp "$render" "$1/nix/boxrun/box-render.sh"
  cp "$fetch" "$1/nix/boxrun/box-fetch.sh"
  git -C "$1" init -q && git -C "$1" add -A && git -C "$1" commit -qm base
}

# The slot stub: records its argv, prints $STUB_OUT.
cat >"$T/slot" <<STUB
#!$BASH
printf '%s\n' "\$*" >"$T/slot.argv"
printf '%s\n' "\$STUB_OUT"
STUB
# The router stub: records that it was asked; prints a pin line when told.
cat >"$T/route" <<STUB
#!$BASH
echo asked >>"$T/route.asked"
[ -z "\${STUB_PIN-}" ] || echo "pin: on aws: NIX_CONFIG+=store = \$STUB_PIN"
STUB
# The nix stub: the store named by --store is a directory under $T. A tree's
# hash is that of its files' names and bytes, and a NAR is a tar of it.
# STUB_STREAM=cut ends the stream early; `other` streams one byte wrong;
# STUB_NOCAT names a file that does not come; STUB_NOLS fails the listing.
cat >"$T/tree-hash" <<STUB
#!$BASH
cd "\$1" && find . -type f | sort | while read -r f; do echo "\$f"; cat "\$f"; done | sha256sum | cut -d' ' -f1
STUB
cat >"$T/bin-nix" <<STUB
#!$BASH
echo "\$*" >>"$T/nix.asked"
case "\$1" in
  path-info)
    shift; json=; [ "\$1" = --json ] && { json=1; shift; }
    [ "\$1" = --store ] || exit 1
    p="$T/\$(basename "\$2")\$3"; [ -e "\$p" ] || exit 1
    [ -z "\$json" ] || printf '{"%s":{"narHash": "sha256-%s"}}\n' "\$3" "\$($T/tree-hash "\$p")" ;;
  hash) echo "sha256-\$($T/tree-hash "\$4")" ;;
  store)
    sub=\$2; shift 2; [ "\$1" = --store ] && { s=\$2; shift 2; }
    root="$T/\$(basename "\$s")"
    case "\$sub" in
      cat) case "\$1" in *"\${STUB_NOCAT:-//}") exit 1 ;; esac; cat "\$root\$1" ;;
      dump-path)
        case "\${STUB_STREAM-}" in
          cut) printf 'half'; exit 1 ;;
          other) rm -rf "$T/bad"; cp -r "\$root\$1" "$T/bad"; printf x >>"$T/bad/golden/a.png"; tar -C "$T/bad" -cf - . ;;
          *) tar -C "\$root\$1" -cf - . ;;
        esac ;;
      ls)
        [ -z "\${STUB_NOLS-}" ] || exit 1
        # ls -lR PATH: regular files only, in nix's own column layout.
        ( cd "\$root\$2" && find . -type f | sort | while read -r f; do printf -- '-r--r--r-- %20d %s\n' "\$(wc -c <"\$f")" "\$f"; done ) ;;
    esac ;;
esac
STUB
cat >"$T/bin-nix-store" <<STUB
#!$BASH
[ "\$1" = --restore ] && mkdir "\$2" && tar -C "\$2" -xf - 2>/dev/null
STUB
chmod +x "$T/slot" "$T/route" "$T/bin-nix" "$T/bin-nix-store" "$T/tree-hash"
mkdir -p "$T/bin"; ln -s "$T/bin-nix" "$T/bin/nix"; ln -s "$T/bin-nix-store" "$T/bin/nix-store"
export PATH=$T/bin:$PATH BURL_BUILDSLOT=$T/slot BURL_ROUTE=$T/route

ok=0 notok=0
is() { # name, wanted, got
  if [ "$2" = "$3" ]; then echo "ok   $1"; ok=$((ok + 1)); else echo "not ok $1: wanted \"$2\", got \"$3\""; notok=$((notok + 1)); fi
}
run() { # script; leaves rc in $rc and output in $T/out.log
  rm -f "$T/slot.argv" "$T/route.asked" "$T/nix.asked"
  ( cd "$repo" && bash nix/boxrun/$1 a >"$T/out.log" 2>&1 ); rc=$?
}

# Arm 1: reserved desktop. The path exists only in the stub box store.
repo=$T/r1; mkrepo "$repo"
export STUB_OUT=/nix/store/res-remote STUB_PIN=ssh-ng://box
run box-goldens.sh
is "reserved: goldens exits with the recording's status" 0 "$rc"
is "reserved: the build asks for --eval-store auto" 1 "$(grep -c -- '--eval-store auto' "$T/slot.argv" 2>/dev/null)"
is "reserved: the golden is copied back byte for byte" GOLDEN-A "$(cat "$repo/ui/spec/render/golden/a.png" 2>/dev/null)"
is "reserved: golden.renderer is copied back" renderer-block "$(cat "$repo/ui/spec/render/golden.renderer")"
repo=$T/r1b; mkrepo "$repo"
run box-render.sh
is "reserved: render exits with the harness's status" 0 "$rc"
dest=$(sed -n 's/.*copied [0-9]* file(s) for them, with log and rc, to //p' "$T/out.log")
is "reserved: the failing scenario's PNG is copied back" RENDER-A "$(cat "$dest/a.png" 2>/dev/null)"
rm -rf "$dest"

# The result comes as one stream, asked for once and no file by file.
repo=$T/s1; mkrepo "$repo"
run box-goldens.sh
is "stream: one dump-path" 1 "$(grep -c '^store dump-path ' "$T/nix.asked")"
is "stream: no file is read on its own" 0 "$(grep -c '^store cat ' "$T/nix.asked")"
# A stream that ends early, and one that gives other bytes, are not taken:
# the files are read one by one instead, and the run says so.
for how in cut other; do
  repo=$T/s-$how; mkrepo "$repo"
  export STUB_STREAM=$how
  run box-goldens.sh
  is "$how stream: goldens still exits 0" 0 "$rc"
  is "$how stream: the golden is the store's" GOLDEN-A "$(cat "$repo/ui/spec/render/golden/a.png" 2>/dev/null)"
  is "$how stream: it says it reads file by file" 1 "$(grep -c 'reading it file by file' "$T/out.log")"
done
# Where neither road brings it all, nothing is copied and the run says the
# copy is incomplete: one file that does not come, or no listing at all.
for how in NOCAT NOLS; do
  repo=$T/i-$how; mkrepo "$repo"
  export STUB_STREAM=cut
  [ $how = NOCAT ] && export STUB_NOCAT=golden.renderer || export STUB_NOLS=1
  run box-goldens.sh
  is "incomplete $how: the run fails" 2 "$rc"
  is "incomplete $how: it says so" 1 "$(grep -c 'is incomplete; nothing of it is kept' "$T/out.log")"
  is "incomplete $how: no golden is copied" "" "$(ls "$repo/ui/spec/render/golden")"
  unset STUB_NOCAT STUB_NOLS
done
unset STUB_STREAM

# Arm 2, the absence control: not reserved. The path is local, so nothing
# asks the router or any store, and the result is the same.
repo=$T/r2; mkrepo "$repo"
export STUB_OUT=$T/local/res-local STUB_PIN=
run box-goldens.sh
is "unreserved: goldens exits 0" 0 "$rc"
is "unreserved: the golden is copied back" GOLDEN-A "$(cat "$repo/ui/spec/render/golden/a.png" 2>/dev/null)"
is "unreserved: the router was never asked" "" "$(cat "$T/route.asked" 2>/dev/null)"
is "unreserved: no store was asked" "" "$(cat "$T/nix.asked" 2>/dev/null)"

# Arm 3: a pin naming a store that lacks the path. It must fail, naming
# that, and copy nothing.
repo=$T/r3; mkrepo "$repo"
export STUB_OUT=/nix/store/res-absent STUB_PIN=ssh-ng://box
run box-goldens.sh
is "absent: the run fails" 2 "$rc"
is "absent: no golden is copied" "" "$(ls "$repo/ui/spec/render/golden")"

# Plan 281, MUTANTNAMES: on the pinned route `nix log` reads nothing, so
# box-mutant names a kill's examples from the tail nix quotes in the
# build's own output. The fixture is that block as nix 2.34.8 wrote it for
# a killed burl-backend-spec (a kept box-mutant log, 2026-11-27), with a
# second derivation's block after it, whose lines must not be read as the
# first's.
cat >"$T/build.log" <<'EOF'
building '/nix/store/cnfjp4hzjb6kbibz5p01i8wn0ivwiz56-burl-backend-spec.drv'...
error: Cannot build '/nix/store/cnfjp4hzjb6kbibz5p01i8wn0ivwiz56-burl-backend-spec.drv'.
       Reason: builder failed with exit code 1.
       Output paths:
         /nix/store/4fm1sg5cm7llbk1yflsjrj8jgdaramj4-burl-backend-spec
       Last 25 log lines:
       >      # spec/sync_up_spec.cr:462
       >
       > 4992 examples, 1 failures, 0 errors, 3 pending
       >
       > crystal spec spec/sync_up_spec.cr:447 # the up direction by diff refuses a hash sent twice
       For full logs, run:
         nix-store -l /nix/store/cnfjp4hzjb6kbibz5p01i8wn0ivwiz56-burl-backend-spec.drv
error: Cannot build '/nix/store/zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-burl-other-spec.drv'.
       Reason: builder failed with exit code 1.
       Last 25 log lines:
       > crystal spec spec/other_spec.cr:1 # belongs to the other derivation
EOF
tail_of() { (. "$fetch" && nix_tail "$T/build.log" "$1") 2>&1; }
is "nix_tail: a killed check's quoted lines, unprefixed" \
  "4992 examples, 1 failures, 0 errors, 3 pending|crystal spec spec/sync_up_spec.cr:447 # the up direction by diff refuses a hash sent twice" \
  "$(tail_of /nix/store/cnfjp4hzjb6kbibz5p01i8wn0ivwiz56-burl-backend-spec.drv | grep -E 'examples,|crystal spec' | paste -sd '|')"
is "nix_tail: the next derivation's lines are not read as this one's" "" \
  "$(tail_of /nix/store/cnfjp4hzjb6kbibz5p01i8wn0ivwiz56-burl-backend-spec.drv | grep other_spec)"
is "nix_tail: a derivation the log never names reads nothing" "" \
  "$(tail_of /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-absent.drv)"
echo "$ok ok, $notok not ok"
[ "$notok" = 0 ]

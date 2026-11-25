#!/usr/bin/env bash
# Selftest for nix/dist/mac-dist.sh: no Mac, no network, no real nix.
#
#   bash nix/dist/mac-dist-selftest.sh
#   BURL_MAC_DIST_SCRIPT=/path/to/mutant.sh bash nix/dist/mac-dist-selftest.sh
#
# The second form runs the same examples against another copy of the script,
# which is how a refusal is proved to be tested: neuter one guard in a copy and
# the example that names it must go red (see the commit message for the runs).
#
# What stands in for what:
#   nix   a stub first on PATH. It answers `store info`, `build` and `store cat`
#         from a fixture directory, and logs every call to $STUB_LOG, so an
#         example can say "the build never started" as well as "it was refused".
#   hut   a stub that records the call and exits 99. mac-dist.sh must only PRINT
#         the upload line; every example asserts the stub was never called.
#   git   the real git, on a throwaway repository with a local bare "origin".
#   zip   built here, from 16-byte stand-ins for 64-bit Mach-O headers: enough
#         for the script's cputype check, which reads bytes 4 to 7 of each file.
#
# Each refusal is paired with an example that is identical except for the one
# thing refused, and that passes. Without the pair, "it refused" could mean the
# fixture was wrong.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
script=${BURL_MAC_DIST_SCRIPT:-$here/mac-dist.sh}
[ -f "$script" ] || { echo "no script to test at $script" >&2; exit 1; }

for tool in git flock unzip zip sha256sum od dd awk; do
  command -v "$tool" >/dev/null || {
    echo "cannot run: $tool is not on PATH." >&2
    [ "$tool" = zip ] && echo "  nix shell nixpkgs#zip -c bash $0" >&2
    exit 1
  }
done

work=$(mktemp -d "${TMPDIR:-/tmp}/mac-dist-selftest.XXXXXX")
trap 'rm -rf "$work"' EXIT

# ---- the stubs ------------------------------------------------------------
stubbin=$work/bin; mkdir -p "$stubbin"
# A stub's shebang names the bash running THIS selftest, never /usr/bin/env:
# the nix build sandbox has no /usr/bin/env, so `timeout nix ...` found no
# interpreter and 31 examples failed there while all passed on a laptop that
# has one (checks.burl-mac-dist-selftest on the build host, 2026-11-20).
stub() { # stub NAME -- the script is read from stdin
  { printf '#!%s\n' "$BASH"; cat; } >"$stubbin/$1"
  chmod +x "$stubbin/$1"
}
stub nix <<'EOF'
echo "nix $*" >>"$STUB_LOG"
case "$1 $2" in
  "store info")
    echo "Store URL: ssh-ng://macbuilder"
    echo "Version: 2.25.4"
    [ "${STUB_TRUSTED:-1}" = 1 ] && echo "Trusted: 1"
    exit "${STUB_INFO_RC:-0}" ;;
  "store cat")
    cat "$STUB_FIXTURE/$(basename "${!#}")"
    exit $? ;;
  "build "*)
    echo "building on the stub Mac" >&2
    # a command to run DURING the build, for what can change while a build takes minutes
    [ -z "${STUB_BUILD_HOOK:-}" ] || eval "$STUB_BUILD_HOOK"
    # a build for ONE system can be made to fail: the Intel half of `all`
    case "${!#}" in *"packages.${STUB_BUILD_FAIL_ON:-none}."*) echo "the stub Mac cannot build ${STUB_BUILD_FAIL_ON}" >&2; exit 1 ;; esac
    # each system has its own out path (fixture writes out.<system>); STUB_OUT is the one-arch fallback
    sys=${!#}; sys=${sys#*packages.}; sys=${sys%%.*}
    if [ -f "$STUB_FIXTURE/out.$sys" ]; then out=$(cat "$STUB_FIXTURE/out.$sys"); else out=${STUB_OUT:-}; fi
    [ "${STUB_BUILD_RC:-0}" = 0 ] && echo "$out"
    exit "${STUB_BUILD_RC:-0}" ;;
esac
exit 64
EOF
stub hut <<'EOF'
echo "hut $*" >>"$STUB_HUT_LOG"
exit 99
EOF
# rm is stubbed only so that it can be made to fail on one named path; every other call is the real rm
STUB_REAL_RM=$(command -v rm); export STUB_REAL_RM
stub rm <<'EOF'
for a in "$@"; do
  if [ -n "${STUB_RM_FAIL:-}" ] && [ "$a" = "$STUB_RM_FAIL" ]; then
    echo "rm: cannot remove '$a': Permission denied (stub)" >&2
    exit 1
  fi
done
exec "$STUB_REAL_RM" "$@"
EOF

# ---- the throwaway repository --------------------------------------------
repo=$work/repo; origin=$work/origin.git
git init -q -b main "$repo"; git init -q --bare "$origin"
g() { git -C "$repo" -c user.name=selftest -c user.email=selftest@example.invalid "$@"; }
echo 9.9.7 >"$repo/VERSION"; echo one >"$repo/notes.txt"
g add VERSION notes.txt; g commit -q -m seven; g tag -a v9.9.7 -m v9.9.7           # local only: not on origin
c7=$(g rev-parse HEAD)
echo 9.9.9 >"$repo/VERSION"; g commit -q -am nine; c9=$(g rev-parse HEAD)
g tag -a v9.9.9 -m v9.9.9; t9=$(g rev-parse v9.9.9)
g tag -a v9.9.8 -m 'named 9.9.8 but VERSION says 9.9.9'
g branch feature
g remote add origin "$origin"; g push -q origin main v9.9.9 v9.9.8
# a commit whose VERSION is not safe in a file name; one with no VERSION at all;
# and a LIGHTWEIGHT tag on origin, named for its VERSION, so only its kind is wrong
g checkout -q -b badversion main; echo '1.0/../x' >"$repo/VERSION"; g commit -q -am badversion
g checkout -q -b noversion main; g rm -q VERSION; g commit -q -m noversion
g checkout -q -b five main; echo 9.9.5 >"$repo/VERSION"; g commit -q -am five; g tag v9.9.5; g push -q origin v9.9.5
g checkout -q main
short=${c9:0:8}
blob_ref=HEAD:VERSION

# ---- fixtures -------------------------------------------------------------
macho() { # macho FILE arm64|x86_64 -- a stand-in for a 64-bit Mach-O header
  local cpu
  case "$2" in arm64) cpu='\x0c\x00\x00\x01' ;; x86_64) cpu='\x07\x00\x00\x01' ;; esac
  printf '%b' '\xcf\xfa\xed\xfe'"$cpu"'\x00\x00\x00\x00\x00\x00\x00\x00' >"$1"
}
mkzip() { # mkzip OUT KIND VERSION -- KIND: arm64 | x86_64 | mixed | fat | text (no Mach-O at all)
  local out=$1 kind=$2 ver=$3 src f
  src=$(mktemp -d "$work/zipsrc.XXXXXX")
  # The router's own app (ROUTER-9d) is in every zip but the ones made to lack it or to get it wrong: KIND norouter,
  # routernoui (its plist does not say LSUIElement) and routerbadver (its plist says another version) are burl.app arm64.
  local ak=$kind
  case "$kind" in norouter | routernoui | routerbadver | nohelper) ak=arm64 ;; esac
  mkdir -p "$src/burl.app/Contents/MacOS" "$src/burl.app/Contents/Frameworks"
  case "$kind" in
    arm64 | x86_64 | norouter | routernoui | routerbadver | nohelper) for f in MacOS/burl MacOS/burl-backend MacOS/burl-mcp Frameworks/libz.dylib; do macho "$src/burl.app/Contents/$f" "$ak"; done ;;
    mixed) for f in MacOS/burl MacOS/burl-backend MacOS/burl-mcp; do macho "$src/burl.app/Contents/$f" arm64; done
           macho "$src/burl.app/Contents/Frameworks/libz.dylib" x86_64 ;;
    fat) for f in MacOS/burl-backend MacOS/burl-mcp Frameworks/libz.dylib; do macho "$src/burl.app/Contents/$f" arm64; done
         printf '\xca\xfe\xba\xbe\x00\x00\x00\x02' >"$src/burl.app/Contents/MacOS/burl" ;;
    text) for f in MacOS/burl MacOS/burl-backend MacOS/burl-mcp Frameworks/libz.dylib; do echo "not a Mach-O" >"$src/burl.app/Contents/$f"; done ;;
  esac
  # the real plist's shape: the key on one line, its <string> on the next
  printf '<plist version="1.0">\n<dict>\n  <key>CFBundleShortVersionString</key>\n  <string>%s</string>\n</dict>\n</plist>\n' "$ver" >"$src/burl.app/Contents/Info.plist"
  echo "burl $ver for macOS" >"$src/INSTALL.txt"
  local apps=(burl.app)
  if [ "$kind" != norouter ]; then
    local r="$src/burl router.app/Contents" rk=arm64 rver=$ver ui="<key>LSUIElement</key><true/>"
    [ "$kind" = x86_64 ] && rk=x86_64
    [ "$kind" = routerbadver ] && rver=0.0.1
    [ "$kind" = routernoui ] && ui=""
    mkdir -p "$r/MacOS"
    for f in burl-router-helper burl-router burl-backend; do
      [ "$kind" = nohelper ] && [ "$f" = burl-router-helper ] && continue
      if [ "$kind" = text ]; then echo "not a Mach-O" >"$r/MacOS/$f"; else macho "$r/MacOS/$f" "$rk"; fi
    done
    echo "#!/bin/sh" >"$r/MacOS/router-agent"
    printf '<plist version="1.0">\n<dict>\n  <key>CFBundleShortVersionString</key>\n  <string>%s</string>\n  %s\n</dict>\n</plist>\n' "$rver" "$ui" >"$r/Info.plist"
    apps+=("burl router.app")
  fi
  (cd "$src" && zip -qry -X "$out" "${apps[@]}" INSTALL.txt)
}
fixture() { # fixture ARCH KIND VERSION [VERSION_INSIDE] -- what the stub Mac holds at its out path
  local name=burl-$3-macos-$1
  mkzip "$cdir/fixture/$name.zip" "$2" "${4:-$3}"
  (cd "$cdir/fixture" && sha256sum "$name.zip" >"$name.zip.sha256")
  echo "burl $3 for macOS" >"$cdir/fixture/INSTALL.txt"
  export STUB_OUT=/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-$name
  [ -n "${STUB_PERSYS:-}" ] && case "$1" in
    arm64) echo "$STUB_OUT" >"$cdir/fixture/out.aarch64-darwin" ;;
    x86_64) echo "$STUB_OUT" >"$cdir/fixture/out.x86_64-darwin" ;;
  esac
}

# ---- the harness ----------------------------------------------------------
pass=0; fail=0; case_name=; cdir=; out=; rc=
newcase() { # newcase NAME -- a fresh sandbox for one example
  case_name=$1
  # The output folder's name has a space in it on purpose: every example then
  # shows that the script quotes the paths it uses and the paths it prints.
  cdir=$(mktemp -d "$work/case.XXXXXX"); mkdir -p "$cdir/fixture" "$cdir/out dir" "$cdir/tmp"
  : >"$cdir/nix.log"
  export STUB_LOG=$cdir/nix.log STUB_FIXTURE=$cdir/fixture STUB_HUT_LOG=$cdir/hut.log
  unset STUB_TRUSTED STUB_INFO_RC STUB_BUILD_RC STUB_BUILD_FAIL_ON STUB_OUT STUB_RM_FAIL STUB_BUILD_HOOK
  export BURL_MAC_REPO=$repo "BURL_MAC_OUT=$cdir/out dir" BURL_MAC_LOCK=$cdir/lock
}
run() { out=$(TMPDIR="$cdir/tmp" PATH="$stubbin:$PATH" bash "$script" "$@" 2>&1); rc=$?; }
check() { # check DESCRIPTION COMMAND... -- true is a pass
  local d=$1; shift
  if "$@"; then
    pass=$((pass + 1)); printf 'PASS  %s: %s\n' "$case_name" "$d"
  else
    fail=$((fail + 1)); printf 'FAIL  %s: %s\n' "$case_name" "$d"
    printf '%s\n' "$out" | head -8 | sed 's/^/          | /'
  fi
}
has() { printf '%s' "$out" | grep -qF -- "$1"; }
lacks() { ! has "$1"; }
rc_is() { [ "$rc" = "$1" ]; }
rc_nonzero() { [ "$rc" -ne 0 ]; }
nix_built() { grep -q '^nix build ' "$STUB_LOG"; }
nix_not_built() { ! nix_built; }
never_hut() { [ ! -e "$STUB_HUT_LOG" ]; }
dest() { echo "$cdir/out dir/$1-$short"; }
nothing_left() { [ -z "$(ls -A "$cdir/out dir")" ]; }      # no partial folder either: it would hold the zip
scratch_clean() { [ -z "$(ls -A "$cdir/tmp")" ]; }
upload_line() { echo "hut git artifact upload -r '~ninjapanzer/burl' --rev $1"; }

# ===========================================================================
# The examples that must PASS on any sane script: they prove the stubs and
# fixtures work, and they are the presence half of each pair below.
# ===========================================================================

newcase "arm64 at a pushed release tag"
fixture arm64 arm64 9.9.9
run arm64 v9.9.9
check "exits 0" rc_is 0
check "built the commit the tag names, for aarch64-darwin" grep -q "rev=$c9.*packages.aarch64-darwin.burl-dist-macos" "$STUB_LOG"
check "built on the Mac's store, with the eval store local" grep -q -e '--eval-store auto' -e '--store ssh-ng://macbuilder' "$STUB_LOG"
check "read the zip back into a folder named for version, arch and commit" test -f "$(dest burl-9.9.9-macos-arm64)/burl-9.9.9-macos-arm64.zip"
check "read the checksum back too" test -f "$(dest burl-9.9.9-macos-arm64)/burl-9.9.9-macos-arm64.zip.sha256"
check "prints the zip's sha256" has "$(cut -d' ' -f1 "$cdir/fixture/burl-9.9.9-macos-arm64.zip.sha256")"
check "prints the upload line for the tag" has "$(upload_line v9.9.9)"
check "never ran hut" never_hut
check "left no scratch folder behind" scratch_clean
check "quotes the zip's path in the upload line, though the folder's name has a space" has "'$(dest burl-9.9.9-macos-arm64)/burl-9.9.9-macos-arm64.zip'"
check "quotes the checksum's path too" has "'$(dest burl-9.9.9-macos-arm64)/burl-9.9.9-macos-arm64.zip.sha256'"

newcase "x86_64 at a pushed release tag"
fixture x86_64 x86_64 9.9.9
run x86_64 v9.9.9
check "exits 0" rc_is 0
check "built for x86_64-darwin" grep -q 'packages.x86_64-darwin.burl-dist-macos' "$STUB_LOG"
check "prints the upload line for the tag" has "$(upload_line v9.9.9)"

newcase "a branch is built, and no upload line is offered"
fixture arm64 arm64 9.9.9
run arm64 feature
check "exits 0" rc_is 0
check "built the branch's commit" grep -q "rev=$c9" "$STUB_LOG"
check "says it is not a release tag" has "not a release tag"
check "prints NO upload line" lacks "hut git artifact upload"
check "never ran hut" never_hut

newcase "a tag that is not on origin gets no upload line"
fixture arm64 arm64 9.9.7
run arm64 v9.9.7
check "exits 0" rc_is 0
check "says the tag is not on origin" has "not on origin"
check "prints NO upload line" lacks "hut git artifact upload"

newcase "a tag whose name disagrees with VERSION gets no upload line"
fixture arm64 arm64 9.9.9
run arm64 v9.9.8
check "exits 0" rc_is 0
check "says the tag and VERSION disagree" has "does not match"
check "prints NO upload line" lacks "hut git artifact upload"

newcase "a lightweight tag, on origin and named for its VERSION, gets no upload line"
fixture arm64 arm64 9.9.5
run arm64 v9.9.5
check "exits 0" rc_is 0
check "says the tag is not annotated" has "not an annotated tag"
check "prints NO upload line" lacks "hut git artifact upload"

# ===========================================================================
# Refusals before any build: the Mac is Paul's working machine, so a refusal
# must come before it is asked to do anything.
# ===========================================================================

newcase "builder not trusted"
fixture arm64 arm64 9.9.9; export STUB_TRUSTED=0
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says what the builder did not say" has "Trusted: 1"
check "never started a build" nix_not_built
check "never ran hut" never_hut

newcase "builder unreachable"
fixture arm64 arm64 9.9.9; export STUB_TRUSTED=0 STUB_INFO_RC=1
run arm64 v9.9.9
check "refuses" rc_nonzero
check "never started a build" nix_not_built

newcase "REF that does not exist"
fixture arm64 arm64 9.9.9
run arm64 no-such-ref
check "refuses" rc_nonzero
check "says the ref is not one commit" has "does not resolve to one commit"
check "never started a build" nix_not_built

newcase "REF that is a file, not a commit"
fixture arm64 arm64 9.9.9
run arm64 "$blob_ref"
check "refuses" rc_nonzero
check "says the ref is not one commit" has "does not resolve to one commit"
check "never started a build" nix_not_built

newcase "a commit with no VERSION file"
fixture arm64 arm64 9.9.9
run arm64 noversion
check "refuses" rc_nonzero
check "says there is no VERSION" has "no VERSION file"
check "never started a build" nix_not_built

newcase "a VERSION that is not safe in a file name"
fixture arm64 arm64 9.9.9
run arm64 badversion
check "refuses" rc_nonzero
check "says the VERSION is unusable in a file name" has "not usable in a file name"
check "never started a build" nix_not_built

newcase "uncommitted changes, then the same run clean"
fixture arm64 arm64 9.9.9
echo changed >>"$repo/notes.txt"
run arm64
check "refuses a dirty HEAD" rc_nonzero
check "says the changes would not be in the build" has "uncommitted changes"
check "never started a build" nix_not_built
g checkout -q -- notes.txt
: >"$cdir/nix.log"
run arm64
check "the same run on a clean tree builds" rc_is 0
check "and does start the build" nix_built

newcase "an architecture that is not built"
fixture arm64 arm64 9.9.9
run sparc v9.9.9
check "refuses with the usage exit status" rc_is 2
check "prints the usage" has "usage:"
check "never started a build" nix_not_built

newcase "another mac-dist holds the lock, then it lets go"
fixture arm64 arm64 9.9.9
exec 8>"$cdir/lock"; flock -n 8
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says another run is going" has "another mac-dist is running"
check "never started a build" nix_not_built
exec 8>&-
run arm64 v9.9.9
check "the same run with the lock free builds" rc_is 0

# ===========================================================================
# Refusals after the build: the build ran, so these are about what came back.
# Nothing may be left in the destination that could be uploaded by mistake.
# ===========================================================================

newcase "the read-back zip does not match its checksum"
fixture arm64 arm64 9.9.9
printf '%064d  %s\n' 0 burl-9.9.9-macos-arm64.zip >"$cdir/fixture/burl-9.9.9-macos-arm64.zip.sha256"
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says the sha256 does not match" has "sha256 mismatch"
check "left nothing in the output folder" nothing_left
check "prints NO upload line" lacks "hut git artifact upload"

newcase "the checksum file names another file"
fixture arm64 arm64 9.9.9
printf '%s  %s\n' "$(cut -d' ' -f1 "$cdir/fixture/burl-9.9.9-macos-arm64.zip.sha256")" some-other-file.zip >"$cdir/fixture/burl-9.9.9-macos-arm64.zip.sha256"
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says the .sha256 names another file" has "names 'some-other-file.zip'"
check "left nothing in the output folder" nothing_left

newcase "a Mach-O kind the check does not read"
fixture arm64 fat 9.9.9
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says which kind it could not read" has "a Mach-O kind this check does not read"
check "left nothing in the output folder" nothing_left

newcase "a binary of the wrong architecture"
fixture arm64 mixed 9.9.9
run arm64 v9.9.9
check "refuses" rc_nonzero
check "names the wrong-architecture file" has "libz.dylib"
check "says it is the wrong architecture" has "wrong architecture"
check "left no scratch folder behind" scratch_clean
check "left nothing in the output folder" nothing_left
check "prints NO upload line" lacks "hut git artifact upload"

newcase "a zip with no Mach-O file at all"
fixture arm64 text 9.9.9
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says there were no Mach-O files" has "no Mach-O files"
check "left nothing in the output folder" nothing_left

newcase "the app inside the zip is another version"
fixture arm64 arm64 9.9.9 9.9.1
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says the Info.plist version is not VERSION" has "Info.plist says 9.9.1"
check "left nothing in the output folder" nothing_left
check "prints NO upload line" lacks "hut git artifact upload"

newcase "a zip without the router app is refused"
fixture arm64 norouter 9.9.9
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says the router's own app is missing" has "no 'burl router.app' beside burl.app"
check "left nothing in the output folder" nothing_left
check "prints NO upload line" lacks "hut git artifact upload"

newcase "a router app whose Info.plist does not say LSUIElement is refused"
fixture arm64 routernoui 9.9.9
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says it would have a Dock icon" has "LSUIElement"
check "left nothing in the output folder" nothing_left

newcase "a router app without its menu bar helper is refused"
fixture arm64 nohelper 9.9.9
run arm64 v9.9.9
check "refuses" rc_nonzero
check "names the missing program" has "Contents/MacOS/burl-router-helper"
check "left nothing in the output folder" nothing_left

newcase "a router app of another version is refused"
fixture arm64 routerbadver 9.9.9
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says the router app's Info.plist version" has "burl router.app's Info.plist says 0.0.1"
check "left nothing in the output folder" nothing_left

newcase "an earlier read-back that cannot be removed, then the same run with one that can"
fixture arm64 arm64 9.9.9
d=$(dest burl-9.9.9-macos-arm64); mkdir -p "$d"; echo old >"$d/burl-9.9.9-macos-arm64.zip"
export STUB_RM_FAIL=$d
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says it cannot replace the earlier read-back" has "cannot replace"
check "prints NO upload line, which would name the OLD zip" lacks "hut git artifact upload"
check "left the earlier folder as it was" test "$(ls -A "$d")" = burl-9.9.9-macos-arm64.zip
check "left no other folder in the output folder" test "$(ls -A "$cdir/out dir")" = "$(basename "$d")"
unset STUB_RM_FAIL
run arm64 v9.9.9
check "the same run with the earlier folder removable exits 0" rc_is 0
check "and replaces it with the zip just checked" cmp -s "$d/burl-9.9.9-macos-arm64.zip" "$cdir/fixture/burl-9.9.9-macos-arm64.zip"
check "and prints the upload line" has "$(upload_line v9.9.9)"

newcase "the tag moves on origin while the Mac builds"
fixture arm64 arm64 9.9.9
export STUB_BUILD_HOOK="git -C '$origin' update-ref refs/tags/v9.9.9 $c7"
run arm64 v9.9.9
git -C "$origin" update-ref refs/tags/v9.9.9 "$t9"          # put origin's tag back for the examples after this one
check "exits 0" rc_is 0
check "says origin has the tag on another commit" has "another commit"
check "prints NO upload line" lacks "hut git artifact upload"

newcase "the build fails"
fixture arm64 arm64 9.9.9; export STUB_BUILD_RC=1
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says the build failed" has "the build failed"
check "says the Mac must be awake" has "awake"
check "prints NO upload line" lacks "hut git artifact upload"

newcase "an out path outside the nix store"
fixture arm64 arm64 9.9.9; export STUB_OUT=/tmp/not-a-store-path
run arm64 v9.9.9
check "refuses" rc_nonzero
check "says the out path is unexpected" has "unexpected out path"
check "read nothing back, and left nothing in the output folder" nothing_left

# ===========================================================================
# `all`: both Mac zips from one commit in one run, and ONE upload line for the
# four files (plan 282, Paul on REVIEW 1800). The line is all or nothing: a
# release never gets half its zips.
# ===========================================================================

both() { export STUB_PERSYS=1; fixture arm64 arm64 9.9.9; fixture x86_64 x86_64 9.9.9; }
hut_lines() { printf '%s\n' "$out" | grep -c '^  hut git artifact upload'; }
one_hut_line() { [ "$(hut_lines)" = 1 ]; }
no_hut_line() { [ "$(hut_lines)" = 0 ]; }
builds_in_order() { # the arm64 build starts, then the x86_64 one
  [ "$(grep '^nix build ' "$STUB_LOG" | sed -n 's/.*packages\.\([a-z0-9_]*-darwin\)\..*/\1/p' | tr '\n' ' ')" = "aarch64-darwin x86_64-darwin " ]
}
built_once() { [ "$(grep -c "^nix build .*packages\.$1\." "$STUB_LOG")" = 1 ]; }
upload_names() { # the line names the zip and the .sha256 of both arches, in their own folders, and nothing else
  local l d1 d2 f
  l=$(printf '%s\n' "$out" | grep '^  hut git artifact upload')
  d1=$(dest burl-9.9.9-macos-arm64); d2=$(dest burl-9.9.9-macos-x86_64)
  for f in "$d1/burl-9.9.9-macos-arm64.zip" "$d1/burl-9.9.9-macos-arm64.zip.sha256" \
           "$d2/burl-9.9.9-macos-x86_64.zip" "$d2/burl-9.9.9-macos-x86_64.zip.sha256"; do
    case "$l" in *"'$f'"*) ;; *) return 1 ;; esac
  done
  [ "$(printf '%s' "$l" | grep -o "\.zip\(\.sha256\)\?'" | wc -l)" = 4 ]
}

newcase "all at a pushed release tag: both zips, one upload line"
both
run all v9.9.9
check "exits 0" rc_is 0
check "built arm64 first and x86_64 second" builds_in_order
check "built arm64 once" built_once aarch64-darwin
check "built x86_64 once" built_once x86_64-darwin
check "built the tag's commit both times" test "$(grep -c "rev=$c9" "$STUB_LOG")" = 2
check "read the arm64 zip back" test -f "$(dest burl-9.9.9-macos-arm64)/burl-9.9.9-macos-arm64.zip"
check "read the x86_64 zip back" test -f "$(dest burl-9.9.9-macos-x86_64)/burl-9.9.9-macos-x86_64.zip"
check "prints exactly one upload line" one_hut_line
check "the line names the tag" has "$(upload_line v9.9.9)"
check "the line names all four files, quoted" upload_names
check "never ran hut" never_hut
check "left no scratch folder behind" scratch_clean
check "left no partial folder: only the two read-backs" test "$(ls -A "$cdir/out dir" | wc -l)" = 2

newcase "all at a branch: both built, no upload line"
both
run all feature
check "exits 0" rc_is 0
check "built both" builds_in_order
check "says it is not a release tag" has "not a release tag"
check "prints NO upload line" no_hut_line

newcase "all, the Intel build fails: no upload line, and it says which"
both; export STUB_BUILD_FAIL_ON=x86_64-darwin
run all v9.9.9
check "fails" rc_nonzero
check "built arm64 first" built_once aarch64-darwin
check "names the architecture that failed" has "x86_64 failed"
check "says there is no upload line" has "No upload line"
check "prints NO upload line" no_hut_line
check "never ran hut" never_hut
check "left no partial folder: only the arm64 read-back" test "$(ls -A "$cdir/out dir")" = "$(basename "$(dest burl-9.9.9-macos-arm64)")"

newcase "all, the arm64 build fails: Intel is never started"
both; export STUB_BUILD_FAIL_ON=aarch64-darwin
run all v9.9.9
check "fails" rc_nonzero
check "names the architecture that failed" has "arm64 failed"
check "never started the Intel build, which would only load the Mac" test "$(grep -c 'packages.x86_64-darwin' "$STUB_LOG")" = 0
check "prints NO upload line" no_hut_line
check "left nothing in the output folder" nothing_left

newcase "all, the Intel zip comes back the wrong architecture: no upload line"
export STUB_PERSYS=1; fixture arm64 arm64 9.9.9; fixture x86_64 arm64 9.9.9
run all v9.9.9
check "fails" rc_nonzero
check "names the architecture that failed" has "x86_64 failed"
check "says it is the wrong architecture" has "wrong architecture"
check "prints NO upload line" no_hut_line

newcase "all, the tag moves on origin while the Mac builds: no upload line"
both
export STUB_BUILD_HOOK="git -C '$origin' update-ref refs/tags/v9.9.9 $c7"
run all v9.9.9
git -C "$origin" update-ref refs/tags/v9.9.9 "$t9"          # put origin's tag back for the examples after this one
check "exits 0" rc_is 0
check "says origin has the tag on another commit" has "another commit"
check "prints NO upload line" no_hut_line

newcase "all, a branch that moves between the two builds: both zips are still one commit"
both
g branch -f mover "$c9"
export STUB_BUILD_HOOK="git -C '$repo' branch -f mover $c7"
run all mover
g branch -D mover >/dev/null
check "exits 0" rc_is 0
check "built the commit the branch named at the start, twice" test "$(grep -c "rev=$c9" "$STUB_LOG")" = 2
check "never built the commit it moved to" test "$(grep -c "rev=$c7" "$STUB_LOG")" = 0

newcase "all, another mac-dist holds the lock, then it lets go"
both
exec 8>"$cdir/lock"; flock -n 8
run all v9.9.9
check "refuses" rc_nonzero
check "says another run is going" has "another mac-dist is running"
check "never started a build" nix_not_built
exec 8>&-
run all v9.9.9
check "the same run with the lock free builds both" rc_is 0
check "and prints the one line" one_hut_line

newcase "all, a dirty HEAD: refused before either build"
both
echo changed >>"$repo/notes.txt"
run all
g checkout -q -- notes.txt
check "refuses" rc_nonzero
check "says the changes would not be in the build" has "uncommitted changes"
check "never started a build" nix_not_built

newcase "a single architecture is unchanged: x86_64 alone prints its own two-file line"
both
run x86_64 v9.9.9
check "exits 0" rc_is 0
check "built only x86_64" test "$(grep -c '^nix build ' "$STUB_LOG")" = 1
check "prints the two-file line" has "$(upload_line v9.9.9) '$(dest burl-9.9.9-macos-x86_64)/burl-9.9.9-macos-x86_64.zip' '$(dest burl-9.9.9-macos-x86_64)/burl-9.9.9-macos-x86_64.zip.sha256'"

total=$((pass + fail))
echo
echo "mac-dist selftest: $pass passed, $fail failed ($total checks)"
# Every example above runs unconditionally; a count below what is written means one was cut.
[ "$total" -ge 162 ] || { echo "only $total checks ran; some example did not run" >&2; exit 1; }
[ "$fail" = 0 ]

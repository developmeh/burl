#!/usr/bin/env bash
# mac-dist.sh ARCH [REF] -- build the Mac zip for ARCH from REF through the Mac
# builder, read it back, check it, and print the line that uploads it.
#
#   just mac-dist all v1.79.0        BOTH zips from the tag, one upload line for all four files
#   just mac-dist arm64 v1.75.0      one zip, built from the tag itself
#   just mac-dist x86_64 lane-intel  a trial build of a branch (no upload line)
#
# ARCH is all, arm64 or x86_64. REF is any git ref in this checkout and defaults
# to HEAD. Tests: nix/dist/mac-dist-selftest.sh (`just mac-dist-selftest`).
#
# WHY THROUGH THE BUILDER. There is no Mac under this desk. Paul's Mac is a nix
# remote builder for this laptop (note 1603 under plan 282 has the setup and the
# undo). The laptop evaluates the flake and the Mac compiles. The Mac key can
# only speak to nix-daemon, so there is no shell to run `package-macos-app` in:
# the result stays in the Mac's store and is read back with `nix store cat`.
#
# WHAT IS BUILT. The commit REF names, read from git's own objects through a
# `git+file://...?rev=<commit>` flake URL. Not the working tree, and not a
# checkout, so there is nothing to make or to clean up. That is also why it
# refuses a dirty HEAD: your edits would not be in the build.
#
# WHAT IT NEVER DOES. It does not upload, and it does not sign. The Mac zip
# ships with its .sha256 only, until Apple signing (Paul's ruling on plan 282,
# "No, SHA-256 only for the Mac zip until Apple signing"). It prints the `hut`
# line for you to run, and only when REF is an annotated tag named for the
# VERSION it carries and that tag is on origin. A branch build never gets one:
# a zip attached to a tag has to be a build of that tag (Paul, 2026-11-20: "if
# we built master then its wrong").
#
# ALL. `all` builds arm64, then x86_64, one after the other, of ONE commit: the
# commit REF names when it starts, so a branch that moves between the two builds
# cannot give a release two different zips. Each zip is read back and checked
# exactly as a single-arch run checks it. The upload line is printed once, at the
# end, naming both zips and both .sha256 files, and only if both builds and both
# checks passed and REF is still a release tag then. If one fails it says which,
# prints no upload line, and does not start the build after it. A zip that
# already passed stays in its folder; nothing is attached to anything.
#
# THE MAC IS PAUL'S WORKING MACHINE. It must be awake, a build is CPU heavy, and
# he should be told before a long one. Builds run one at a time, behind a lock
# file shared by every checkout on this machine.
#
# Environment, mostly for the selftest:
#   BURL_MAC_REPO     the checkout to read (default: this one)
#   BURL_MAC_STORE    the builder (default ssh-ng://macbuilder)
#   BURL_MAC_OUT      where the folder with the read-back files goes (default ~/Downloads)
#   BURL_MAC_LOCK     the lock file (default $XDG_RUNTIME_DIR/burl-mac-dist.lock)
#   BURL_MAC_ORIGIN   the remote that must hold the tag (default origin)
#
# Exit status: 0 done, 1 refused or failed, 2 usage.
set -uo pipefail

usage() { echo "usage: mac-dist.sh all|arm64|x86_64 [REF]   (REF defaults to HEAD)" >&2; exit 2; }
note() { echo "mac-dist: $*" >&2; }
refuse() { echo "mac-dist: refusing: $*" >&2; exit 1; }
die() { echo "mac-dist: $*" >&2; exit 1; }
# shq STRING: STRING as one shell word, for a line that is meant to be copied
# and run. ~/Downloads paths can hold spaces.
shq() { printf "'%s'" "${1//\'/\'\\\'\'}"; }

[ $# -ge 1 ] && [ $# -le 2 ] || usage
arch=$1
ref=${2:-HEAD}
case "$arch" in
  all) system= cpu= ;;                 # both: the arm64 run, then the x86_64 run, below
  arm64) system=aarch64-darwin cpu=0c000001 ;;
  x86_64) system=x86_64-darwin cpu=07000001 ;;
  *) echo "mac-dist: unknown architecture '$arch'" >&2; usage ;;
esac

for tool in git nix flock unzip sha256sum od dd awk timeout mktemp; do
  command -v "$tool" >/dev/null || die "$tool is not on PATH"
done

repo=${BURL_MAC_REPO:-$(git rev-parse --show-toplevel 2>/dev/null || true)}
[ -n "$repo" ] || die "run this inside the burl checkout, or set BURL_MAC_REPO"
store=${BURL_MAC_STORE:-ssh-ng://macbuilder}
outbase=${BURL_MAC_OUT:-$HOME/Downloads}
lock=${BURL_MAC_LOCK:-${XDG_RUNTIME_DIR:-/tmp}/burl-mac-dist.lock}
origin=${BURL_MAC_ORIGIN:-origin}

# ---- the commit: one, and the one you meant -------------------------------
sha=$(git -C "$repo" rev-parse --verify --quiet --end-of-options "$ref^{commit}") ||
  refuse "'$ref' does not resolve to one commit in $repo"
head_sha=$(git -C "$repo" rev-parse --verify --quiet 'HEAD^{commit}' || true)
if [ "$sha" = "$head_sha" ] && [ -n "$(git -C "$repo" status --porcelain --untracked-files=no)" ]; then
  refuse "$ref is the checked-out commit and the tree has uncommitted changes. The build is of the commit, not of the working tree, so those changes would not be in it. Commit them, or name another REF."
fi
version=$(git -C "$repo" show "$sha:VERSION" 2>/dev/null | tr -d '[:space:]')
[ -n "$version" ] || refuse "there is no VERSION file at $ref"
[[ $version =~ ^[0-9A-Za-z._-]+$ ]] || refuse "VERSION at $ref is '$version', which is not usable in a file name"
name=burl-$version-macos-$arch
short=${sha:0:8}

# ---- is this a release? asked at the END, not here -------------------------
# decide_upload sets upload_ok and why_no_upload. It is called once, right
# before the upload line would be printed, and not before the build: a build
# can take minutes, and origin's tag can move in that time.
decide_upload() {
  upload_ok=no
  why_no_upload="$ref is not a release tag (a tag named v<VERSION>)"
  git -C "$repo" rev-parse --verify --quiet "refs/tags/$ref" >/dev/null || return 0
  if [ "$(git -C "$repo" cat-file -t "refs/tags/$ref")" != tag ]; then
    why_no_upload="the tag $ref is not an annotated tag, which is what \`just release\` makes"
  elif [ "$ref" != "v$version" ]; then
    why_no_upload="the tag $ref does not match VERSION $version at that commit"
  else
    remote=$(git -C "$repo" ls-remote "$origin" "refs/tags/$ref" "refs/tags/$ref^{}" 2>/dev/null || true)
    rsha=$(printf '%s\n' "$remote" | awk -v p="refs/tags/$ref^{}" '$2 == p { print $1 }')
    [ -n "$rsha" ] || rsha=$(printf '%s\n' "$remote" | awk -v p="refs/tags/$ref" '$2 == p { print $1 }')
    if [ "$rsha" = "$sha" ]; then
      upload_ok=yes
    else
      why_no_upload="the tag $ref is not on $origin (or $origin has it on another commit)"
    fi
  fi
}

# ---- one build at a time, and only on a builder that will take it ---------
# An `all` run holds the lock for both builds and starts each as a child with
# BURL_MAC_DIST_CHILD set, which does not take it again: it would be refused by
# its own parent.
if [ -z "${BURL_MAC_DIST_CHILD:-}" ]; then
  exec 9>"$lock" || die "cannot open the lock file $lock"
  flock -n 9 || refuse "another mac-dist is running (it holds $lock). The Mac builds one thing at a time."
fi

info=$(timeout "${BURL_MAC_PROBE_TIMEOUT:-30}" nix store info --store "$store" 2>&1)
info_rc=$?
printf '%s\n' "$info" | grep -qx 'Trusted: 1' ||
  refuse "the Mac builder did not say 'Trusted: 1' ($store, exit $info_rc). Is the Mac awake and on the network? Its answer: $(printf '%s' "$info" | head -3 | tr '\n' ' ')"

# ---- all: arm64, then x86_64, of the one commit ----------------------------
if [ "$arch" = all ]; then
  results=$(mktemp -d "${TMPDIR:-/tmp}/mac-dist-all.XXXXXX") || die "cannot make a scratch folder"
  trap 'rm -rf "$results"' EXIT
  for a in arm64 x86_64; do
    note "all: $a (arm64 first, then x86_64, of $short)"
    # The child gets the commit, not REF, so a branch that moves in between cannot change what the second build is of.
    if ! BURL_MAC_DIST_CHILD=1 BURL_MAC_DIST_DEST_FILE="$results/$a" bash "$0" "$a" "$sha"; then
      note "all: $a failed (the reason is above)."
      [ "$a" = arm64 ] && note "all: the x86_64 build was not started."
      [ "$a" = x86_64 ] && note "all: the arm64 zip passed its checks and stays where it was read back; nothing is attached to anything."
      note "No upload line: a release never gets half its zips."
      exit 1
    fi
  done
  echo
  echo "both zips built from $sha ($ref), each checked"
  files=()
  for a in arm64 x86_64; do
    d=$(cat "$results/$a")
    echo "folder:   $d"
    files+=("$(shq "$d/burl-$version-macos-$a.zip")" "$(shq "$d/burl-$version-macos-$a.zip.sha256")")
  done
  echo
  decide_upload
  if [ "$upload_ok" = yes ]; then
    echo "To attach both zips to the tag (this does not upload them for you):"
    echo "  hut git artifact upload -r '~ninjapanzer/burl' --rev $ref ${files[*]}"
    echo "Artifact names are unique per repository: check that none of the four names is already an artifact, on every page of references, before you run it."
  else
    echo "No upload line: $why_no_upload."
  fi
  exit 0
fi

# ---- build ----------------------------------------------------------------
url="git+file://$repo?rev=$sha&allRefs=1#packages.$system.burl-dist-macos"
note "building $name from $short ($ref) on $store."
note "the Mac is Paul's working machine: it must stay awake, and he should be told before a long build."
out=$(nix build --no-update-lock-file --eval-store auto --store "$store" -L --no-link --print-out-paths "$url") ||
  die "the build failed (nix exited $?). If the log above ends in a connection error, the Mac may have gone to sleep: it must be awake. Wake it and run this again; what it already built is kept."
if ! [[ $out =~ ^/nix/store/[a-z0-9]{32}-(.+)$ ]] || [ "${BASH_REMATCH[1]}" != "$name" ]; then
  refuse "unexpected out path from the build: '$out' (wanted /nix/store/<hash>-$name)"
fi

# ---- read back, into a partial folder that is removed unless all is well ---
mkdir -p "$outbase" || die "cannot make $outbase"
partial=$(mktemp -d "$outbase/.mac-dist.XXXXXX") || die "cannot make a folder in $outbase"
xdir=
cleanup() { [ -z "$partial" ] || rm -rf "$partial"; [ -z "$xdir" ] || rm -rf "$xdir"; }
trap cleanup EXIT

for f in "$name.zip" "$name.zip.sha256"; do
  nix store cat --store "$store" "$out/$f" >"$partial/$f" || die "could not read $f back from $store"
done
nix store cat --store "$store" "$out/INSTALL.txt" >"$partial/INSTALL.txt" 2>/dev/null ||
  { rm -f "$partial/INSTALL.txt"; note "no INSTALL.txt beside the zip at the out path; the copy inside the zip is the one that ships"; }

# ---- check what came back -------------------------------------------------
want=$(awk 'NR == 1 { print $1 }' "$partial/$name.zip.sha256")
named=$(awk 'NR == 1 { print $2 }' "$partial/$name.zip.sha256")
got=$(sha256sum "$partial/$name.zip" | awk '{ print $1 }')
[ "$named" = "$name.zip" ] || refuse "the .sha256 file names '$named', not $name.zip"
[ "$want" = "$got" ] || refuse "sha256 mismatch: the .sha256 file says $want, the zip read back is $got"

xdir=$(mktemp -d "${TMPDIR:-/tmp}/mac-dist-x.XXXXXX") || die "cannot make a scratch folder"
unzip -q "$partial/$name.zip" -d "$xdir" || refuse "the zip does not unzip"
n=0
bad=
while IFS= read -r -d '' f; do
  magic=$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')
  case "$magic" in
    cffaedfe) ;;                                           # a 64-bit Mach-O, the only kind burl ships
    cafebabe | bebafeca | feedface | cefaedfe | feedfacf) bad="$bad ${f#"$xdir"/}(a Mach-O kind this check does not read: $magic)"; continue ;;
    *) continue ;;                                         # not a Mach-O: a plist, an icon, a man page
  esac
  n=$((n + 1))
  file_cpu=$(dd if="$f" bs=1 skip=4 count=4 2>/dev/null | od -An -tx1 | tr -d ' \n')
  [ "$file_cpu" = "$cpu" ] || bad="$bad ${f#"$xdir"/}(cputype $file_cpu)"
done < <(find "$xdir" -type f -print0)
[ "$n" -gt 0 ] || refuse "no Mach-O files in the zip. A check that looked at nothing would pass any zip."
[ -z "$bad" ] || refuse "wrong architecture, not $arch:$bad"
plist=$(grep -A1 CFBundleShortVersionString "$xdir/burl.app/Contents/Info.plist" 2>/dev/null |
  tail -1 | sed -n 's|.*<string>\(.*\)</string>.*|\1|p')
[ "$plist" = "$version" ] || refuse "the app's Info.plist says ${plist:-nothing} but VERSION at $ref is $version"
# The router is its own app, beside burl.app (Paul, 2026-11-22: "It's a second app"): a zip without it, or
# with one that is not what the launchd agents and the menu item expect, is refused.
rapp="$xdir/burl router.app"
[ -d "$rapp" ] || refuse "the zip has no 'burl router.app' beside burl.app: the router ships as its own app"
for program in burl-router-helper burl-router burl-backend router-agent; do
  [ -f "$rapp/Contents/MacOS/$program" ] || refuse "burl router.app has no Contents/MacOS/$program"
done
rplist=$(grep -A1 CFBundleShortVersionString "$rapp/Contents/Info.plist" 2>/dev/null |
  tail -1 | sed -n 's|.*<string>\(.*\)</string>.*|\1|p')
[ "$rplist" = "$version" ] || refuse "burl router.app's Info.plist says ${rplist:-nothing} but VERSION at $ref is $version"
grep -q "<key>LSUIElement</key><true/>" "$rapp/Contents/Info.plist" || refuse "burl router.app's Info.plist does not mark it LSUIElement, so it would have a Dock icon"

# ---- all well: put it in place and say what it is -------------------------
dest=$outbase/$name-$short
rm -rf "$dest"
# rm's status is not read, and `mv` into a folder that survived it does not fail:
# it puts the new files INSIDE the old folder, and the upload line below would
# then name the OLD zip.
[ ! -e "$dest" ] || refuse "cannot replace the earlier read-back at $dest. Remove it by hand, then run this again."
mv "$partial" "$dest" || die "cannot move the result to $dest"
partial=
echo "built:    $name"
echo "commit:   $sha ($ref)"
echo "folder:   $dest"
echo "sha256:   $got"
echo "checked:  $n Mach-O files, all $arch; the app's Info.plist says $version"
echo
# An `all` run is the parent's to decide: it names both zips in one line, once, after both builds.
if [ -n "${BURL_MAC_DIST_DEST_FILE:-}" ]; then
  printf '%s\n' "$dest" >"$BURL_MAC_DIST_DEST_FILE" || die "cannot record where $name went"
  exit 0
fi
decide_upload
if [ "$upload_ok" = yes ]; then
  echo "To attach it to the tag (this does not upload it for you):"
  echo "  hut git artifact upload -r '~ninjapanzer/burl' --rev $ref $(shq "$dest/$name.zip") $(shq "$dest/$name.zip.sha256")"
  echo "Artifact names are unique per repository: check that neither name is already an artifact, on every page of references, before you run it."
else
  echo "No upload line: $why_no_upload."
fi

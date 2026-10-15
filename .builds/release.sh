#!/usr/bin/env bash
# The release steps `.builds/release.yml` runs on a tag (plan 282 slice B),
# kept here rather than inline in the manifest so each one can be run,
# and its refusals tested, on a laptop.
#
#   release.sh check TAG               refuse unless TAG is an annotated
#                                      v<VERSION> tag
#   release.sh assemble TAG DIST OUT   the tarball and .sha256 from DIST,
#                                      plus this tag's pinned install.sh
#   release.sh sign OUT KEYFILE        sign the tarball and install.sh;
#                                      refuse, signing nothing, without a key
#
# Run from the repository root. Nothing here uploads; the manifest
# uploads only after every step has passed, so a refusal anywhere means
# nothing is published.
set -euo pipefail

die() {
  echo "release: $*" >&2
  exit 1
}

pubkey_of() { # the public key install.sh embeds, or nothing
  sed -n 's/^BURL_MINISIGN_PUBKEY="\(.*\)"$/\1/p' "$1"
}

cmd=${1:-}
shift || true
case "$cmd" in
check)
  tag=${1:?usage: release.sh check TAG}
  case "$tag" in v*) ;; *) die "$tag is not a v* tag" ;; esac
  version=$(cat VERSION)
  [ "$tag" = "v$version" ] || die "tag $tag does not match VERSION ($version); nothing was built"
  # Annotated, not lightweight: `just release` makes annotated tags with
  # the notes in them, and a lightweight one is usually a mistake.
  kind=$(git cat-file -t "refs/tags/$tag" 2>/dev/null) || die "no tag $tag in this clone"
  [ "$kind" = tag ] || die "$tag is a lightweight tag (a $kind); releases are annotated tags. Nothing was built."
  echo "release: $tag is an annotated tag matching VERSION"
  ;;

assemble)
  tag=${1:?usage: release.sh assemble TAG DIST OUT}
  dist=${2:?usage: release.sh assemble TAG DIST OUT}
  out=${3:?usage: release.sh assemble TAG DIST OUT}
  name="burl-${tag#v}-linux-x86_64.tar.gz"
  mkdir -p "$out"
  [ -f "$dist/$name" ] || die "no $name in $dist"
  cp "$dist/$name" "$dist/$name.sha256" "$out/"
  (cd "$out" && sha256sum -c "$name.sha256" >/dev/null) || die "$name does not match its own .sha256"

  # This tag's install.sh is the tagged commit's own, with exactly one
  # line changed: the pinned version. So it cannot drift from master's.
  pinned_line="BURL_PINNED_VERSION=\"$tag\""
  grep -qx 'BURL_PINNED_VERSION=""' install.sh || die "install.sh has no empty BURL_PINNED_VERSION line to pin"
  sed "s/^BURL_PINNED_VERSION=\"\"\$/$pinned_line/" install.sh >"$out/install.sh"
  changed=$(diff install.sh "$out/install.sh" | grep -c '^[<>]' || true)
  [ "$changed" = 2 ] || die "pinning changed $changed diff lines in install.sh, not 1 line (2 diff lines)"
  grep -qx "$pinned_line" "$out/install.sh" || die "pinned install.sh lacks $pinned_line"
  echo "release: assembled $name, its .sha256, and install.sh pinned to $tag"
  ;;

sign)
  out=${1:?usage: release.sh sign OUT KEYFILE}
  key=${2:?usage: release.sh sign OUT KEYFILE}
  command -v minisign >/dev/null || die "minisign is not installed in the build image; nothing was signed or uploaded"
  # builds.sr.ht withholds secrets from builds it did not trigger itself
  # (patches, other users' pushes), and an unset secret in the manifest
  # also lands here. Either way: refuse, never publish unsigned.
  if [ ! -s "$key" ]; then
    die "no signing key at $key (the builds.sr.ht secret is absent or not configured); refusing to publish an unsigned release. Nothing was uploaded."
  fi
  pub=$(pubkey_of "$out/install.sh")
  case "$pub" in
  "" | REPLACE_WITH_*) die "install.sh carries no public key (BURL_MINISIGN_PUBKEY); users could not verify this release. Nothing was uploaded." ;;
  esac
  tag=$(sed -n 's/^BURL_PINNED_VERSION="\(.*\)"$/\1/p' "$out/install.sh")
  for f in "$out"/burl-*-linux-x86_64.tar.gz "$out/install.sh"; do
    minisign -S -s "$key" -m "$f" -t "burl $tag $(basename "$f")" </dev/null >/dev/null ||
      die "minisign could not sign $(basename "$f") (a key made without -W asks for a password, which a build cannot give). Nothing was uploaded."
    # Verified against the key install.sh will verify with: a release
    # signed by a key its own installer does not trust is refused here,
    # not discovered by a user.
    minisign -Vq -P "$pub" -m "$f" >/dev/null ||
      die "$(basename "$f") was signed with a key that does not match install.sh's BURL_MINISIGN_PUBKEY. Nothing was uploaded."
  done
  echo "release: signed and verified against install.sh's public key:"
  (cd "$out" && ls -1)
  ;;

*)
  sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2
  exit 2
  ;;
esac

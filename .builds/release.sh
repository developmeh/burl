#!/usr/bin/env bash
# The release steps `.builds/release.yml` runs on a tag (plan 282 slice B),
# kept here rather than inline in the manifest so each one can be run,
# and its refusals tested, on a laptop.
#
#   release.sh check TAG               refuse unless TAG is an annotated
#                                      v<VERSION> tag
#   release.sh assemble TAG DIST OUT   the tarball and its .sha256 from DIST
#   release.sh sign OUT KEYFILE        sign the tarball, against the public
#                                      key install.sh embeds; refuse,
#                                      signing nothing, without a key
#   release.sh upload OUT TAG          refuse, uploading nothing, if any
#                                      name in OUT is already an artifact
#                                      anywhere in the repository; then
#                                      upload every file in OUT to TAG
#
# Run from the repository root. The manifest runs `upload` only after
# every other step has passed, and `upload` checks every name before the
# first byte leaves, so a refusal anywhere means nothing is published.
#
# **A release is three files: the tarball, its .sha256 and its .minisig**
# (Paul, 2026-10-15, plan 282). There is no installer artifact. sr.ht
# artifact names are unique per REPOSITORY, not per tag: v1.64.0
# uploaded `install.sh`, so v1.64.1's was refused ("an artifact by this
# name already exists for this repository") after the tarball had gone
# up -- a release left half-published, its pinned install line a 404.
# A release is pinned instead with master's script and BURL_VERSION:
#   curl -fsSL .../blob/master/install.sh | BURL_VERSION=vX.Y.Z sh
# and the tarball carries its own install.sh (lib/burl/) for an offline
# --uninstall.
set -euo pipefail

die() {
  echo "release: $*" >&2
  exit 1
}

pubkey_of() { # the public key install.sh embeds, or nothing
  sed -n 's/^BURL_MINISIGN_PUBKEY="\(.*\)"$/\1/p' "$1"
}

# Every artifact filename in the repository, one per line, across every
# reference. Dies if the list cannot be read: a check that could not
# look must not read as "no collisions".
#
# **Not `hut git artifact list`.** It asks for the repository's
# references without a cursor and so reads only the first page of them
# (25); measured 2026-10-15, burl has 85 refs and every artifact sits on
# the fourth page, so that command printed nothing at all. This walks
# every page.
existing_artifacts() { # existing_artifacts ~user/repo
  local spec=${1#\~} user name cursor="" page=0 out q
  user=${spec%%/*}
  name=${spec#*/}
  q="query(\$c: Cursor) { user(username: \"$user\") { repository(name: \"$name\") {
       references(cursor: \$c) { results { name artifacts { results { filename } cursor } } cursor } } } }"
  while :; do
    page=$((page + 1))
    [ "$page" -le 200 ] || die "more than 200 pages of references in $1; refusing rather than guessing. Nothing was uploaded."
    if [ -z "$cursor" ]; then
      out=$(hut graphql git <<<"$q") || die "could not list the artifacts of $1. Nothing was uploaded."
    else
      out=$(hut graphql git -v c="$cursor" <<<"$q") || die "could not list the artifacts of $1. Nothing was uploaded."
    fi
    grep -q '"references"' <<<"$out" || die "no references in the answer for $1. Nothing was uploaded."
    # One pass over the answer, as hut prints it (one field a line):
    # every filename, a FULL line for any reference whose artifacts
    # filled a page (25) and so may hide more, and the references' own
    # cursor, which is the only "cursor" outside an artifacts block. An
    # artifacts block always carries a cursor, even an empty one, so a
    # cursor cannot say whether a reference has more.
    parsed=$(printf '%s\n' "$out" | awk '
      /"artifacts": \{/ { inart = 1; n = 0; next }
      inart && /"filename": / { n++; sub(/^ *"filename": "/, ""); sub(/",?$/, ""); print "NAME " $0; next }
      inart && /"cursor"/ { inart = 0; if (n >= 25) print "FULL"; next }
      /"cursor": "/ { sub(/^ *"cursor": "/, ""); sub(/",?$/, ""); print "NEXT " $0 }
    ')
    grep -qx FULL <<<"$parsed" &&
      die "a reference in $1 has a full page of artifacts, so some may be hidden; refusing rather than checking only the first page. Nothing was uploaded."
    printf '%s\n' "$parsed" | sed -n 's/^NAME //p'
    cursor=$(printf '%s\n' "$parsed" | sed -n 's/^NEXT //p' | tail -1)
    [ -n "$cursor" ] || break
  done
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
  # The offline uninstaller travels inside the tarball, not beside it.
  # Every `grep -q` here reads a here-string, never a pipe: under
  # pipefail, `tar | grep -q` failed when grep stopped at the first match
  # and tar died of SIGPIPE -- refusing a tarball that does carry the
  # file (found by the dry run, 2026-10-15). A printf into grep -q is the
  # same bug once its input outgrows the pipe buffer.
  listing=$(tar -tzf "$out/$name") || die "cannot list $name. Nothing was uploaded."
  grep -qx "${name%.tar.gz}/lib/burl/install.sh" <<<"$listing" ||
    die "$name carries no lib/burl/install.sh, so its --uninstall would need the network. Nothing was uploaded."
  echo "release: assembled $name and its .sha256"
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
  # The key the tagged commit's install.sh verifies with, which is the
  # one master's install.sh -- the one users pipe -- carries too.
  pub=$(pubkey_of install.sh)
  case "$pub" in
  "" | REPLACE_WITH_*) die "install.sh carries no public key (BURL_MINISIGN_PUBKEY); users could not verify this release. Nothing was uploaded." ;;
  esac
  tag="v$(cat VERSION)"
  set -- "$out"/burl-*-linux-x86_64.tar.gz
  [ $# -eq 1 ] && [ -f "$1" ] || die "expected exactly one tarball in $out, found $#; nothing was signed or uploaded"
  f=$1
  minisign -S -s "$key" -m "$f" -t "burl $tag $(basename "$f")" </dev/null >/dev/null ||
    die "minisign could not sign $(basename "$f") (a key made without -W asks for a password, which a build cannot give). Nothing was uploaded."
  # Verified against the key install.sh will verify with: a release
  # signed by a key its own installer does not trust is refused here,
  # not discovered by a user.
  minisign -Vq -P "$pub" -m "$f" >/dev/null ||
    die "$(basename "$f") was signed with a key that does not match install.sh's BURL_MINISIGN_PUBKEY. Nothing was uploaded."
  echo "release: signed and verified against install.sh's public key:"
  (cd "$out" && ls -1)
  ;;

upload)
  out=${1:?usage: release.sh upload OUT TAG}
  tag=${2:?usage: release.sh upload OUT TAG}
  repo=${BURL_RELEASE_REPO:-"~ninjapanzer/burl"}
  # Exactly the three files a release is, every name carrying the tag's
  # version so it can never belong to another release; anything else in
  # OUT is a mistake upstream, refused rather than published.
  name="burl-${tag#v}-linux-x86_64.tar.gz"
  want=$(printf '%s\n' "$name" "$name.minisig" "$name.sha256" | sort)
  have=$(cd "$out" && ls -1A | sort)
  [ "$have" = "$want" ] || die "$out must hold exactly $name, its .minisig and its .sha256; it holds: $(echo $have). Nothing was uploaded."
  files=("$out/$name" "$out/$name.minisig" "$out/$name.sha256")
  # A plain assignment, so `set -e` stops here if the list cannot be
  # read (`existing_artifacts` dies inside the substitution).
  existing=$(existing_artifacts "$repo")
  taken=()
  for f in "${files[@]}"; do
    if grep -qxF "$(basename "$f")" <<<"$existing"; then
      taken+=("$(basename "$f")")
    fi
  done
  [ ${#taken[@]} -eq 0 ] || die "already artifacts in $repo: ${taken[*]}. Nothing was uploaded."
  echo "release: none of the ${#files[@]} names exists in $repo; uploading to $tag"
  for f in "${files[@]}"; do
    echo "uploading $(basename "$f")"
    hut git artifact upload -r "$repo" --rev "$tag" "$f"
  done
  ;;

*)
  sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2
  exit 2
  ;;
esac

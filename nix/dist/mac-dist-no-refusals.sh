#!/usr/bin/env bash
# THE CONTROL for nix/dist/mac-dist-selftest.sh (checks.burl-mac-dist-selftest). Do not build anything with it.
#
# A deliberately bad mac-dist.sh: it builds and reads back the way the real one does, refuses nothing, and
# prints an upload line for any ref. The selftest is run over it, and it must pass the examples that need
# only the happy path and fail the ones that need a refusal. If it did not, the selftest could not tell a
# script that guards from one that does not, and a green result over the real script would mean nothing.
arch=$1
ref=${2:-HEAD}
repo=${BURL_MAC_REPO:-$(git rev-parse --show-toplevel)}
store=${BURL_MAC_STORE:-ssh-ng://macbuilder}
outbase=${BURL_MAC_OUT:-$HOME/Downloads}
sha=$(git -C "$repo" rev-parse "$ref^{commit}")
case "$arch" in arm64) system=aarch64-darwin ;; x86_64) system=x86_64-darwin ;; esac
version=$(git -C "$repo" show "$sha:VERSION")
name=burl-$version-macos-$arch
url="git+file://$repo?rev=$sha&allRefs=1#packages.$system.burl-dist-macos"
out=$(nix build --eval-store auto --store "$store" -L --no-link --print-out-paths "$url")
dest=$outbase/$name-${sha:0:8}
mkdir -p "$dest"
for f in "$name.zip" "$name.zip.sha256" INSTALL.txt; do
  nix store cat --store "$store" "$out/$f" >"$dest/$f"
done
echo "sha256: $(cut -d' ' -f1 "$dest/$name.zip.sha256")"
echo "hut git artifact upload -r '~ninjapanzer/burl' --rev $ref $dest/$name.zip $dest/$name.zip.sha256"

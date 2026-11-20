#!/usr/bin/env bash
# burl-android-sign: signs burl's APK with the one release key, so every
# update installs over the app already on the phone and keeps its copy
# (plan 1507, REVIEW 1585: Paul, "Sign after the build").
#
#   burl-android-sign --init        make the key, once
#   burl-android-sign APK [OUT]     sign APK (an unsigned build) into OUT
#
# The key is a PKCS12 keystore with its password in a file beside it, both
# mode 600, in $BURL_ANDROID_KEYDIR (default ~/.config/burl/android). It is
# never in the nix store, which every user can read, and never in a git
# work tree, where it could be committed: a key directory in either is
# refused. Back the directory up the way you back up ssh keys. A lost key
# means the next update needs one last uninstall, after a sync.
#
# Android refuses an update signed by a different key, and uninstalling
# deletes the app's files, so before this every build's throwaway key
# cost the phone's copy at each update (measured on the S24, 2026-11-19).
#
# APKSIGNER and KEYTOOL name the tools; the nix wrapper sets both.
set -euo pipefail

apksigner=${APKSIGNER:-apksigner}
keytool=${KEYTOOL:-keytool}
keydir=${BURL_ANDROID_KEYDIR:-${XDG_CONFIG_HOME:-$HOME/.config}/burl/android}
keystore=$keydir/release.keystore
passfile=$keydir/release.pass
alias=burl-release

die() { echo "burl-android-sign: $*" >&2; exit 2; }

# Refuses a key directory in the nix store or inside a git work tree.
check_place() {
  local dir
  dir=$(realpath -m "$keydir")
  case $dir in /nix/store/*) die "refusing a key in the nix store ($dir): every user can read it" ;; esac
  while [ "$dir" != / ]; do
    [ -e "$dir/.git" ] && die "refusing a key inside the git work tree at $dir: it could be committed"
    dir=$(dirname "$dir")
  done
}

# The SHA-256 of the release key's certificate, as keytool prints it.
key_digest() {
  "$keytool" -list -v -keystore "$keystore" -storetype PKCS12 -storepass:file "$passfile" -alias "$alias" \
    | sed -n 's/^[[:space:]]*SHA256: *//p' | tr -d ':' | tr 'A-F' 'a-f'
}

# The SHA-256 of the certificate an APK is signed with, or nothing (and a
# failure) when apksigner does not verify it.
apk_digest() {
  "$apksigner" verify --print-certs "$1" | sed -n 's/.*certificate SHA-256 digest: *//p' | head -n 1
}

case ${1:-} in
  --init)
    check_place
    [ -e "$keystore" ] && die "a key is already at $keystore; refusing to replace it (a new key would stop every update installing over the app)"
    mkdir -p "$keydir"
    chmod 700 "$keydir"
    umask 077
    head -c 32 /dev/urandom | base64 | tr -d '/+=\n' >"$passfile"
    "$keytool" -genkeypair -keystore "$keystore" -storetype PKCS12 \
      -storepass:file "$passfile" -alias "$alias" -keyalg RSA -keysize 4096 \
      -validity 36500 -dname "CN=burl release" >/dev/null 2>&1 || die "keytool could not make the key"
    chmod 600 "$keystore" "$passfile"
    echo "burl-android-sign: made the release key at $keystore"
    echo "burl-android-sign: its certificate is SHA-256 $(key_digest)"
    echo "burl-android-sign: back up $keydir; without it the next update needs an uninstall"
    ;;
  "" | -h | --help)
    sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *)
    in=$1
    out=${2:-${XDG_DATA_HOME:-$HOME/.local/share}/burl/android/burl.apk}
    check_place
    [ -f "$keystore" ] && [ -f "$passfile" ] || die "no release key at $keystore: run burl-android-sign --init once"
    [ -f "$in" ] || die "no APK at $in"
    mkdir -p "$(dirname "$out")"
    "$apksigner" sign --ks "$keystore" --ks-type PKCS12 --ks-pass "file:$passfile" \
      --ks-key-alias "$alias" --out "$out" "$in" || die "apksigner could not sign $in"
    got=$(apk_digest "$out") || die "apksigner does not verify $out"
    want=$(key_digest)
    [ -n "$want" ] && [ "$got" = "$want" ] || die "$out is signed by '$got', not the release key $want; apksigner says: $("$apksigner" verify --print-certs "$out" 2>&1 | head -n 8 | tr '\n' '|')"
    echo "burl-android-sign: signed $out"
    echo "burl-android-sign: certificate SHA-256 $got"
    ;;
esac

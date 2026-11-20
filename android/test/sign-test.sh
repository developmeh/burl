#!/usr/bin/env bash
# sign-test.sh SIGNER BUILD_TOOLS ANDROID_JAR: burl-android-sign's harness,
# run by the signer's own build (android/flake-module.nix), so a failure
# stops the signer from being built. Every key and APK lives in $TMPDIR.
#
# The property (REVIEW 1585): two different builds signed by the recipe
# carry the same certificate, so the second installs over the first. The
# controls: an unsigned APK is refused by the verifier the recipe relies on,
# and a different key gives a different certificate, so the equality
# above is a comparison that can fail.
set -uo pipefail
signer=$1 bt=$2 jar=$3
work=${TMPDIR:-/tmp}/sign-test
rm -rf "$work"
mkdir -p "$work"
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; failed=1; }

# Two builds that differ: the same tiny app at two version names.
apk() { # name version
  mkdir -p "$work/$1"
  cat >"$work/$1/AndroidManifest.xml" <<EOF
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="co.burl.signtest"
  android:versionName="$2" android:versionCode="$2"><application android:label="t"/></manifest>
EOF
  "$bt/aapt2" link -o "$work/$1/base.apk" -I "$jar" --manifest "$work/$1/AndroidManifest.xml" \
    --min-sdk-version 35 --target-sdk-version 35 >/dev/null
  "$bt/zipalign" -P 16 -f 4 "$work/$1/base.apk" "$work/$1.apk"
}
apk one 1
apk two 2
cmp -s "$work/one.apk" "$work/two.apk" && bad "the two builds are identical, so the test proves nothing"

digest() { "$bt/apksigner" verify --print-certs "$1" 2>/dev/null | sed -n 's/.*certificate SHA-256 digest: *//p' | head -n 1; }

export BURL_ANDROID_KEYDIR=$work/keys
"$signer" --init >"$work/init.log" 2>&1 && [ -f "$work/keys/release.keystore" ] \
  && ok "--init makes the release key" || bad "--init: $(cat "$work/init.log")"
mode=$(stat -c %a "$work/keys/release.keystore" "$work/keys/release.pass" | sort -u)
[ "$mode" = 600 ] && ok "the keystore and its password file are mode 600" || bad "modes: $mode"
before=$(sha256sum "$work/keys/release.keystore")
if "$signer" --init >/dev/null 2>&1; then bad "a second --init was not refused"; else ok "a second --init is refused"; fi
[ "$(sha256sum "$work/keys/release.keystore")" = "$before" ] && ok "and the key is unchanged" || bad "the key changed"

"$signer" "$work/one.apk" "$work/one-signed.apk" >"$work/s1.log" 2>&1 || bad "signing build one: $(cat "$work/s1.log")"
"$signer" "$work/two.apk" "$work/two-signed.apk" >"$work/s2.log" 2>&1 || bad "signing build two: $(cat "$work/s2.log")"
d1=$(digest "$work/one-signed.apk") d2=$(digest "$work/two-signed.apk")
[ -n "$d1" ] && [ "$d1" = "$d2" ] && ok "two builds signed by the recipe share a certificate ($d1)" \
  || bad "certificates differ: '$d1' and '$d2'"

# Controls.
if "$bt/apksigner" verify "$work/one.apk" >/dev/null 2>&1; then bad "the verifier accepted an unsigned APK"
else ok "control: the verifier refuses an unsigned APK"; fi
BURL_ANDROID_KEYDIR=$work/other "$signer" --init >/dev/null 2>&1
BURL_ANDROID_KEYDIR=$work/other "$signer" "$work/one.apk" "$work/one-other.apk" >/dev/null 2>&1
d3=$(digest "$work/one-other.apk")
[ -n "$d3" ] && [ "$d3" != "$d1" ] && ok "control: a different key gives a different certificate" \
  || bad "a second key gave '$d3' against '$d1'"

# Refusals.
if BURL_ANDROID_KEYDIR=$work/none "$signer" "$work/one.apk" "$work/x.apk" >/dev/null 2>&1; then
  bad "signing with no key was not refused"; else ok "signing with no key is refused"; fi
mkdir -p "$work/repo/.git"
if BURL_ANDROID_KEYDIR=$work/repo/keys "$signer" --init >/dev/null 2>&1; then
  bad "a key inside a git work tree was not refused"; else ok "a key inside a git work tree is refused"; fi
if BURL_ANDROID_KEYDIR=/nix/store/burl-android-keys "$signer" --init >/dev/null 2>&1; then
  bad "a key in the nix store was not refused"; else ok "a key in the nix store is refused"; fi

if [ "$failed" -ne 0 ]; then echo "sign test failed"; exit 1; fi
echo "all signing checks passed"

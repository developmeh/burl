#!/usr/bin/env bash
# Make a burl.app self-contained (plan 282, the macOS distributable):
# every dynamic library its executables load from the nix store is
# copied into Contents/Frameworks, and every reference to one is
# rewritten to @executable_path/../Frameworks/<name>.
#
# usage: relocate.sh APP
#   OTOOL, INSTALL_NAME_TOOL  default llvm-otool, llvm-install-name-tool.
#                             LLVM's, so the same script runs, and is
#                             tested, on Linux over synthetic Mach-O.
#   STORE_DIR                 default /nix/store; a fixture points it
#                             elsewhere.
#   SYSTEM_DYLIBS             default "libiconv.2.dylib libcharset.1.dylib":
#                             store libraries that are NOT copied; every
#                             reference to one is rewritten to
#                             /usr/lib/<name>, the copy macOS ships.
#
# Why libiconv is left to the system (lane-macbundle, 2026-10-15, Paul's
# first package-macos-app run failed on it). nixpkgs' darwin libiconv is
# Apple's own libiconv-115 release, the library /usr/lib/libiconv.2.dylib
# is, and burl needs only POSIX iconv_open/iconv/iconv_close from it
# (Crystal's lib_c/aarch64-darwin/c/iconv.cr, and libxml2's imports).
# Copying it is wrong twice over: libiconv.2.dylib re-exports libcharset
# (LC_REEXPORT_DYLIB, 0x8000001f), which llvm-install-name-tool refuses
# to rewrite at all ("unsupported load command"), and it bakes its own
# store path in as strings, to dlopen its converters from lib/i18n and
# read share/i18n/esdb -- paths a copy in Frameworks would still look
# in, on a Mac with no /nix, and which no load command shows the gate.
#
# A Mach-O the caller placed in Contents/Frameworks beforehand (a
# plugin, opened at run time) is walked as well, and renamed to its
# place there.
#
# Every executable lives in Contents/MacOS, so @executable_path means
# the same directory for each of them, and for every library they load.
# A reference by @loader_path, or by @rpath through an rpath that uses
# it, is resolved from the store directory the library was copied out
# of, and what it names is copied too.
#
# Signing is not done here: rewriting a load command invalidates the
# signature, and arm64 macOS refuses to run an unsigned binary, so the
# caller re-signs every Mach-O afterwards (nixpkgs' signIfRequired).
#
# Refuses, naming the library, when a store reference cannot be
# resolved, when one resolves outside both the app and the store, when
# two different store libraries share a file name (one Frameworks/
# directory cannot hold both), and when a library it would copy carries
# LC_REEXPORT_DYLIB (llvm-install-name-tool cannot rewrite it).
set -euo pipefail

app=${1:?usage: relocate.sh APP}
OTOOL=${OTOOL:-llvm-otool}
INT=${INSTALL_NAME_TOOL:-llvm-install-name-tool}
STORE_DIR=${STORE_DIR:-/nix/store}
SYSTEM_DYLIBS=${SYSTEM_DYLIBS-libiconv.2.dylib libcharset.1.dylib}
fw="$app/Contents/Frameworks"
mkdir -p "$fw"

die() {
  echo "relocate: $*" >&2
  exit 1
}
command -v "$OTOOL" >/dev/null || die "$OTOOL is not on PATH"
command -v "$INT" >/dev/null || die "$INT is not on PATH"

is_macho() { # 64-bit Mach-O, little-endian: cf fa ed fe
  [ -f "$1" ] && [ "$(head -c 4 "$1" | od -An -tx1 | tr -d ' \n')" = cffaedfe ]
}
load_names() { # every dylib a Mach-O loads (its own id excluded)
  local id
  id=$("$OTOOL" -D "$1" | sed -n '2p')
  "$OTOOL" -L "$1" | sed -n '2,$p' | sed -E 's/^[[:space:]]+//; s/ \(compatibility version.*$//' |
    while IFS= read -r n; do [ "$n" = "$id" ] || echo "$n"; done
}
rpaths() {
  "$OTOOL" -l "$1" | awk '/cmd LC_RPATH/{r=1; next} r && /^ *path /{print $2; r=0}'
}

queue=()
while IFS= read -r f; do is_macho "$f" && queue+=("$f"); done < <(find "$app/Contents/MacOS" -type f | sort)
[ "${#queue[@]}" -gt 0 ] || die "no Mach-O executables in $app/Contents/MacOS"
# Mach-O files the caller put in Contents/Frameworks before this run are
# walked too: Graphviz's plugins (plan 1591 slice 4), which dot opens at
# run time, so no load command names them. Each is renamed to where it
# sits, as a library copied here is.
while IFS= read -r f; do
  is_macho "$f" || continue
  "$INT" -id "@executable_path/../Frameworks/${f#"$fw"/}" "$f"
  queue+=("$f")
done < <(find "$fw" -type f | sort)

realapp=$(cd "$app" && pwd -P)
declare -A origin # Frameworks name -> the store path it was copied from
declare -A from   # Frameworks name -> the directory it was loaded from there
declare -A system=() # SYSTEM_DYLIBS names pointed at /usr/lib
# What @loader_path meant for F where it came from: the store directory
# of a library copied into Frameworks, and F's own directory otherwise.
loaddir() {
  local n
  n=$(basename "$1")
  if [ "$1" = "$fw/$n" ] && [ -n "${from[$n]:-}" ]; then echo "${from[$n]}"; else dirname "$1"; fi
}
expand() { # expand PATH F: PATH with @loader_path and @executable_path made absolute, for F
  case "$1" in
  @loader_path/*) echo "$(loaddir "$2")/${1#@loader_path/}" ;;
  @executable_path/*) echo "$app/Contents/MacOS/${1#@executable_path/}" ;;
  *) echo "$1" ;;
  esac
}
i=0
while [ "$i" -lt "${#queue[@]}" ]; do
  f=${queue[$i]}
  i=$((i + 1))
  mapfile -t rp < <(rpaths "$f")
  while IFS= read -r ref; do
    src=
    case "$ref" in
    "$STORE_DIR"/*) src=$ref ;;
    # Relative to the library's own store directory, which it is about to
    # leave (burl-3a: this was skipped, and a library it named was never
    # copied).
    @loader_path/*)
      src=$(expand "$ref" "$f")
      [ -e "$src" ] || die "$(basename "$f"): cannot resolve $ref (as $src)"
      ;;
    @rpath/*)
      for r in "${rp[@]}"; do
        r=$(expand "$r" "$f")
        if [ -e "$r/${ref#@rpath/}" ]; then src="$r/${ref#@rpath/}"; break; fi
      done
      # An @rpath reference with no rpath to resolve it is either
      # system-provided or already ours (Frameworks); anything else is a
      # library this app would fail to load.
      if [ -z "$src" ]; then
        [ -e "$fw/${ref#@rpath/}" ] || die "$(basename "$f"): cannot resolve $ref (rpaths: ${rp[*]:-none})"
        src="$fw/${ref#@rpath/}"
      fi
      ;;
    *) continue ;; # /usr/lib, /System, @executable_path: not ours to move
    esac
    name=$(basename "$src")
    real=$(readlink -f "$src")
    case "$real" in
    "$realapp"/Contents/Frameworks/*) src="$fw/$name" ;; # already ours
    "$realapp"/*) continue ;;                           # inside the app, and found there at run time too
    "$STORE_DIR"/* | "$(readlink -f "$STORE_DIR")"/*) ;;
    *) die "$(basename "$f"): $ref resolves to $real, which is neither in the app nor in $STORE_DIR" ;;
    esac
    if [[ " $SYSTEM_DYLIBS " == *" $name "* ]]; then
      "$INT" -change "$ref" "/usr/lib/$name" "$f"
      system[$name]=1
      continue
    fi
    if [ -n "${origin[$name]:-}" ]; then
      [ "${origin[$name]}" = "$real" ] ||
        die "two libraries named $name: ${origin[$name]} and $real; one Frameworks/ cannot hold both"
    elif [ "$src" != "$fw/$name" ]; then
      ! "$OTOOL" -l "$src" | grep -q 'cmd LC_REEXPORT_DYLIB' ||
        die "$name ($real) re-exports a library (LC_REEXPORT_DYLIB), which $INT cannot rewrite; leave it to the system with SYSTEM_DYLIBS if macOS ships it, or relink it"
      origin[$name]=$real
      from[$name]=$(dirname "$src")
      cp -L "$src" "$fw/$name"
      chmod u+w "$fw/$name"
      "$INT" -id "@executable_path/../Frameworks/$name" "$fw/$name"
      queue+=("$fw/$name")
    fi
    [ "$ref" = "@executable_path/../Frameworks/$name" ] ||
      "$INT" -change "$ref" "@executable_path/../Frameworks/$name" "$f"
  done < <(load_names "$f")
  for r in "${rp[@]}"; do
    case "$r" in "$STORE_DIR"/*) "$INT" -delete_rpath "$r" "$f" ;; esac
  done
done
echo "relocate: ${#queue[@]} Mach-O file(s) rewritten; ${#origin[@]} librar(ies) copied into Contents/Frameworks; left to the system: ${!system[*]}"

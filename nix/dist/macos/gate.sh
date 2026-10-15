#!/usr/bin/env bash
# The macOS distributable's gate (plan 282): every Mach-O in the app must
# load its libraries from inside the app or from the system, never from
# the nix store or anywhere else. The Mac it is sent to has no /nix.
#
# usage: gate.sh APP
#   OTOOL      default llvm-otool
#   STORE_DIR  default /nix/store
#
# Refuses, naming each file and line, when:
#   - `otool -L` (load commands, and a library's own id) or an LC_RPATH
#     names the store;
#   - a load by @executable_path, @loader_path or @rpath does not resolve
#     to a file inside the app. "Names no store path" alone passed a
#     library whose @loader_path neighbour was never copied (burl-3a);
#   - a load by absolute path is not in /usr/lib or /System;
#   - a Mach-O is not thin 64-bit (fat, fat64, 32-bit): it is not read.
# Refuses rather than passes when otool is missing or the app holds no
# Mach-O at all, the two ways the Linux gate's first version passed
# silently. `checks.burl-macos-relocate` runs it over an unrelocated app,
# a fat and a fat64 one, and one missing a library, and requires each
# refusal.
set -euo pipefail

app=${1:?usage: gate.sh APP}
OTOOL=${OTOOL:-llvm-otool}
STORE_DIR=${STORE_DIR:-/nix/store}
command -v "$OTOOL" >/dev/null || { echo "gate: $OTOOL is not on PATH; refusing rather than passing" >&2; exit 2; }
realapp=$(cd "$app" && pwd -P)

# inside PATH: PATH exists and is in the app
inside() {
  local real
  [ -e "$1" ] || return 1
  real=$(readlink -f "$1")
  case "$real" in "$realapp"/*) return 0 ;; *) return 1 ;; esac
}

checked=0
bad=()
while IFS= read -r -d '' f; do
  # Only a thin 64-bit Mach-O is inspected. Any other Mach-O kind (fat,
  # fat64, 32-bit, big-endian) is refused rather than skipped: skipping it
  # was this gate's first version, and would have passed a universal
  # binary whose x86_64 slice still loaded from the store.
  case "$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')" in
  cffaedfe) ;;
  cefaedfe | feedface | feedfacf | cafebabe | bebafeca | cafebabf | bfbafeca)
    bad+=("${f#"$app"/}: a Mach-O this gate does not inspect (fat or 32-bit); burl ships thin arm64 only")
    continue
    ;;
  *) continue ;;
  esac
  checked=$((checked + 1))
  name=${f#"$app"/}
  if ! loads=$("$OTOOL" -L "$f" 2>&1); then echo "gate: otool -L failed on $name: $loads" >&2; exit 2; fi
  if ! cmds=$("$OTOOL" -l "$f" 2>&1); then echo "gate: otool -l failed on $name: $cmds" >&2; exit 2; fi
  mapfile -t rp < <(awk '/cmd LC_RPATH/{r=1; next} r && /^ *path /{print $2; r=0}' <<<"$cmds")
  for r in "${rp[@]}"; do
    case "$r" in *"$STORE_DIR"*) bad+=("$name: LC_RPATH $r") ;; esac
  done
  while IFS= read -r line; do
    case "$line" in
    *"$STORE_DIR"*) bad+=("$name: loads $line"); continue ;;
    @executable_path/*) p="$app/Contents/MacOS/${line#@executable_path/}" ;;
    @loader_path/*) p="$(dirname "$f")/${line#@loader_path/}" ;;
    @rpath/*)
      p=
      for r in "${rp[@]}"; do
        case "$r" in
        @executable_path/*) r="$app/Contents/MacOS/${r#@executable_path/}" ;;
        @loader_path/*) r="$(dirname "$f")/${r#@loader_path/}" ;;
        esac
        if inside "$r/${line#@rpath/}"; then p="$r/${line#@rpath/}"; break; fi
      done
      [ -n "$p" ] || { bad+=("$name: loads $line, and no rpath (${rp[*]:-none}) finds it inside the app"); continue; }
      ;;
    /usr/lib/* | /System/*) continue ;;
    *) bad+=("$name: loads $line, which is neither in the app nor in the system"); continue ;;
    esac
    inside "$p" || bad+=("$name: loads $line, which is not in the app")
  done < <(sed -n '2,$p' <<<"$loads" | sed -E 's/^[[:space:]]+//; s/ \(compatibility.*$//')
done < <(find "$app" -type f -print0)

[ "$checked" -gt 0 ] || [ "${#bad[@]}" -gt 0 ] || { echo "gate: no Mach-O files in $app; refusing rather than passing" >&2; exit 2; }
if [ "${#bad[@]}" -gt 0 ]; then
  echo "gate: REFUSED -- ${#bad[@]} problem(s) in $checked Mach-O file(s):" >&2
  printf '  %s\n' "${bad[@]}" >&2
  exit 1
fi
echo "gate: $checked Mach-O file(s), each loading only from inside the app or the system"

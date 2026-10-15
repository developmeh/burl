#!/bin/sh
# burl.app/Contents/MacOS/install-cli (plan 282, the macOS distributable):
# put burl-mcp and burl-backend on PATH as symlinks into this app.
#
#   /Applications/burl.app/Contents/MacOS/install-cli [DIR]
#
# DIR defaults to /usr/local/bin when it exists and is writable, else
# ~/.local/bin. The links name this app's path, not its contents, so
# dragging a newer burl.app over this one keeps them working.
#
# An existing burl-mcp or burl-backend in DIR is replaced only when it is
# a link into an app whose Contents/Info.plist says CFBundleIdentifier
# ht.sr.ninjapanzer.burl: burl.app moved, renamed or copied ("burl
# 2.app", ~/Applications), whose links follow it here. Anything else --
# a file, a link into another vendor's app, a link whose app is gone or
# has no Info.plist it can read -- is refused, by name, and left alone.
# For a link whose app is gone, the refusal prints the `rm` that clears it.
set -eu

BURL_BUNDLE_ID=ht.sr.ninjapanzer.burl

die() {
  echo "install-cli: $*" >&2
  exit 1
}

here=$(cd "$(dirname "$0")" && pwd -P)
app=${here%/Contents/MacOS}
case "$app" in
*.app) ;;
*) die "this script belongs inside burl.app/Contents/MacOS (it is in $here)" ;;
esac

# bundle_id APP: APP's CFBundleIdentifier, or nothing. plutil where macOS
# has it; burl's own Info.plist is XML, and is read without it too.
bundle_id() {
  p="$1/Contents/Info.plist"
  [ -f "$p" ] || return 0
  if command -v plutil >/dev/null 2>&1 && plutil -extract CFBundleIdentifier raw -o - "$p" 2>/dev/null; then return 0; fi
  tr -d ' \t\r\n' <"$p" | sed -n 's|.*<key>CFBundleIdentifier</key><string>\([^<]*\)</string>.*|\1|p'
}

shell_quote() { # a path as one word a shell reads back unchanged
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

dir=${1:-}
if [ -z "$dir" ]; then
  if [ -d /usr/local/bin ] && [ -w /usr/local/bin ]; then dir=/usr/local/bin; else dir="$HOME/.local/bin"; fi
fi
mkdir -p "$dir"

# Both are checked before either is touched, so a refusal changes nothing.
for n in burl-mcp burl-backend; do
  [ -x "$app/Contents/MacOS/$n" ] || die "$app has no Contents/MacOS/$n"
  t="$dir/$n"
  if [ -L "$t" ]; then
    target=$(readlink "$t")
    case "$target" in /*) ;; *) target="$(dirname "$t")/$target" ;; esac
    case "$target" in
    */Contents/MacOS/"$n") other=${target%/Contents/MacOS/"$n"} ;;
    *) die "$t is a link to $target, not into an app; not replacing it" ;;
    esac
    # The usual way here is an older burl.app since moved to the Trash.
    # Whose it was can no longer be read, so it is still refused, with the
    # one command that clears it.
    if [ ! -e "$other" ]; then
      die "$t is a link into $other, which no longer exists; not replacing it. If it was an older burl, remove the link and run this again:
    rm $(shell_quote "$t")"
    fi
    id=$(bundle_id "$other")
    [ "$id" = "$BURL_BUNDLE_ID" ] ||
      die "$t is a link into $other, whose bundle identifier is '${id:-unreadable}', not burl's ($BURL_BUNDLE_ID); not replacing it"
  elif [ -e "$t" ]; then
    die "$t exists and is not a link into a burl.app; not replacing it"
  fi
done
for n in burl-mcp burl-backend; do
  t="$dir/$n"
  rm -f "$t"
  ln -s "$app/Contents/MacOS/$n" "$t"
  echo "install-cli: $t -> $app/Contents/MacOS/$n"
done

"$dir/burl-mcp" --version
case ":$PATH:" in
*":$dir:"*) ;;
*) echo "install-cli: $dir is not on your PATH; add it (e.g. in ~/.zprofile: export PATH=\"$dir:\$PATH\")" >&2 ;;
esac
echo "install-cli: an MCP client runs it as: $dir/burl-mcp /path/to/notebook.burl"

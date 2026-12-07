#!/bin/sh
# burl.app/Contents/MacOS/uninstall (plan 282, the macOS distributable;
# Paul, 2026-10-14).
#
#   /Applications/burl.app/Contents/MacOS/uninstall [--purge] [DIR...]
#
# Removes the program only:
#   - the recipe timer, when it runs this app's burl-backend, and its list
#     of notebooks;
#   - the burl-mcp and burl-backend links install-cli made, in
#     /usr/local/bin, ~/.local/bin and any DIR given, and ONLY where the
#     link points into THIS app;
#   - LaunchServices' registration of this app (lsregister -u);
#   - the app itself, moved to the Trash.
# --purge also removes burl's settings, caches and logs
# (~/Library/{Application Support,Caches,Logs}/burl), after listing them
# and asking. Notebooks are NEVER touched, by either, wherever they
# are, including inside those directories: any file named *.burl* in
# any case, and any SQLite database whatever its name.
set -eu

die() {
  echo "uninstall: $*" >&2
  exit 1
}
say() { echo "uninstall: $*"; }

# A notebook is any file named *.burl* in any case (x.burl, its -wal and
# -shm, UPPER.BURL, x.burl.bak), any SQLite database whatever its name
# (burl opens any path as a notebook), and the -wal, -shm or -journal
# beside such a database. `notebooks keep|delete DIR`: print every
# notebook under DIR, or delete everything under DIR that is not one.
# Through find -exec, so a name holding a newline is still one name.
notebooks() {
  find "$2" ! -type d -exec sh -c '
    action=$1
    shift
    sqlite() { [ -f "$1" ] && [ "$(head -c 16 "$1" 2>/dev/null | tr "\000" @)" = "SQLite format 3@" ]; }
    for f in "$@"; do
      nb=no
      case "$(printf "%s" "${f##*/}" | tr "[:upper:]" "[:lower:]")" in
      *.burl*) nb=yes ;;
      *-wal | *-shm | *-journal) sqlite "${f%-*}" && nb=yes ;;
      esac
      [ $nb = yes ] || ! sqlite "$f" || nb=yes
      if [ "$action" = keep ]; then
        [ $nb = no ] || printf "%s\n" "$f"
      else
        [ $nb = yes ] || rm -f "$f"
      fi
    done
  ' sh "$1" {} +
}

here=$(cd "$(dirname "$0")" && pwd -P)
app=${here%/Contents/MacOS}
case "$app" in
*.app) ;;
*) die "this script belongs inside burl.app/Contents/MacOS (it is in $here)" ;;
esac

purge=no
dirs="/usr/local/bin
$HOME/.local/bin"
for a in "$@"; do
  case "$a" in
  --purge) purge=yes ;;
  -*) die "unknown option $a" ;;
  *) dirs="$dirs
$a" ;;
  esac
done

echo "$dirs" | while IFS= read -r d; do
  for n in burl-mcp burl-backend; do
    t="$d/$n"
    if [ -L "$t" ] && [ "$(readlink "$t")" = "$app/Contents/MacOS/$n" ]; then
      rm -f "$t"
      say "removed $t"
    fi
  done
done

# The recipe timer this app installed (plan 430 RECIPE-TIMERS T3), while
# the burl-backend that knows its agent is still here. That burl-backend
# leaves a timer that runs another burl alone.
backend="$app/Contents/MacOS/burl-backend"
if [ -x "$backend" ]; then
  "$backend" recipes timer remove --only-for="$backend" || say "could not remove the recipe timer; see above"
fi

lsregister=${LSREGISTER:-/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister}
if [ -x "$lsregister" ]; then
  "$lsregister" -u "$app" || say "lsregister -u failed; Finder may list burl under Open With until the next reboot"
fi

trash="$HOME/.Trash"
mkdir -p "$trash"
dest="$trash/$(basename "$app")"
[ -e "$dest" ] && dest="$trash/$(basename "$app" .app) $(date +%Y-%m-%d\ %H.%M.%S).app"
# A shell reads its script as it goes, from the open file; moving the app
# (and this file with it) within one volume keeps that file intact.
mv "$app" "$dest" || die "could not move $app to the Trash (an app in /Applications may need an admin: drag it to the Trash in Finder)"
say "moved $app to the Trash"

[ "$purge" = yes ] || exit 0

lib="$HOME/Library"
found=$(for d in "$lib/Application Support/burl" "$lib/Caches/burl" "$lib/Logs/burl"; do [ -e "$d" ] && echo "$d"; done || true)
if [ -z "$found" ]; then
  say "no settings, caches or logs to remove"
  exit 0
fi
echo "uninstall: --purge would delete these (settings, caches, logs):"
echo "$found" | sed 's/^/    /'
kept=$(echo "$found" | while IFS= read -r d; do notebooks keep "$d" 2>/dev/null; done)
if [ -n "$kept" ]; then
  echo "uninstall: except these notebooks inside them, which are kept:"
  echo "$kept" | sed 's/^/    /'
fi
echo "uninstall: notebooks (*.burl* files and SQLite databases) are not touched, wherever they are."
if ! (true </dev/tty) 2>/dev/null; then
  die "no terminal to ask on; deleted nothing. Re-run from Terminal to purge."
fi
printf 'uninstall: delete them? [y/N] ' >/dev/tty
read -r answer </dev/tty || answer=
case "$answer" in
y | Y | yes | YES)
  echo "$found" | while IFS= read -r d; do
    notebooks delete "$d"
    find "$d" -depth -type d -empty -exec rmdir {} \;
  done
  if [ -n "$kept" ]; then say "deleted settings, caches and logs; kept the notebooks listed above"
  else say "deleted settings, caches and logs"; fi
  ;;
*) say "deleted nothing" ;;
esac

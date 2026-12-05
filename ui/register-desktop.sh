#!/usr/bin/env bash
#
# Register burl's file type and launcher with this user's desktop
# (ticket #520, the `nix profile` half).
#
# ## Why this exists at all, measured rather than argued
#
# `ui/flake-module.nix` installs `share/mime/packages/burl.xml` and
# `share/applications/burl.desktop`, and the comment above them says
# home-manager collects those "so nothing has to be configured on the
# consumer's side". **That is true and it is not a statement about every
# install path.** `nix profile` symlinks the output and runs no
# activation hooks.
#
# `share/mime/packages/burl.xml` is a **source file, not a
# registration**: the freedesktop database is *compiled* out of
# `packages/` by `update-mime-database`, and nothing in the flake or in
# `nix profile` runs it. Reproduced in an isolated profile
# (`nix profile add --profile <tmpdir>`), with `XDG_DATA_HOME` empty:
#
#     plain nix-profile install    .burl -> application/vnd.sqlite3
#     no burl installed at all     .burl -> application/vnd.sqlite3
#     after update-mime-database   .burl -> application/x-burl
#
# The middle line is the control, and it is what makes the other two
# mean anything: without it, "the type is wrong after installing burl"
# is satisfied by a type that was always wrong.
#
# ## What is missing is the TYPE, not the association
#
# On the broken profile `xdg-mime query default application/x-burl`
# already answers `burl.desktop`, with no `mimeinfo.cache` anywhere. The
# launcher half works. The file simply never *becomes*
# `application/x-burl`, so that association is never consulted.
#
# ## Why it writes to XDG_DATA_HOME rather than into the profile
#
# Three reasons and the first two are measurements:
#
#   * **A package cannot ship the compiled cache.** `shared-mime-info`
#     ships `share/mime/mime.cache` itself, so a second provider
#     collides in `buildEnv`.
#   * **Installing `shared-mime-info` does not rescue it.** Measured:
#     `packages/` merges both XMLs correctly, but the profile's
#     `mime.cache` becomes a *symlink to shared-mime-info's prebuilt
#     cache*, which knows nothing about burl. The profile's cache is
#     stale with respect to its own `packages/` directory, by
#     construction.
#   * **`XDG_DATA_HOME` is searched unconditionally.** Whether
#     `~/.nix-profile/share` is on `XDG_DATA_DIRS` depends on the
#     machine, and that was **not** measured -- this project's box is
#     NixOS, where it is on the path, and nix's own `nix.sh` does not
#     set it. Registering here holds either way rather than depending on
#     an answer nobody has.
#
# The launcher is copied here too, for that third reason alone.
#
# ## The launcher points at the PROFILE, never at a build (Open, 2026-09-26)
#
# The flake used to substitute `Exec=` with the build's own store path,
# and this script copied that line as it stood. So the launcher in
# `XDG_DATA_HOME` named the build that registered it, and after
# `nix profile upgrade` the menu kept launching the OLD version until
# somebody re-ran this. Paul hit it on his laptop. The package's own
# entry now names a bare `burl` (plan 282, BUG DESKTOPPIN), and only
# the program's name is read from it below.
#
# Paul's ruling: `Exec=` and `TryExec=` are rewritten to the directory this
# script was INVOKED from, which is the profile's `bin/` when it was found
# on PATH (`~/.nix-profile/bin/burl-register-desktop`). That path is
# derived from `$0` UNRESOLVED -- never `readlink -f`, which would walk
# the profile's symlinks straight back into the store and rebuild the bug.
# Only the directory changes; the entry's own binary name stays.
#
# And the launcher half is REFUSED, by name, when that directory is in the
# store (the script was run by its store path, so no profile path exists
# to point at). The MIME half still happens: the type does not go stale on
# an upgrade, because it names no path at all. It is also refused if the
# named binary is not beside this script, or if the path holds whitespace
# or a quote, which a desktop entry's Exec= cannot carry unescaped.
#
# ## It verifies rather than reports
#
# The last thing it does is ask the desktop what a `.burl` is. This
# ticket is three tickets old because every previous claim in the area
# has been about what is *declared*; a script that prints "registered"
# without asking would be one more.
set -uo pipefail

prefix="${1:-@prefix@}"
mime_db="@update_mime_database@"
desktop_db="@update_desktop_database@"
store_dir="@store_dir@"

if [ ! -d "$prefix/share" ]; then
  echo "burl-register-desktop: no such directory: $prefix/share" >&2
  echo "  Pass the prefix holding burl's share/ as the first argument." >&2
  exit 2
fi

data_home="${XDG_DATA_HOME:-$HOME/.local/share}"

src_mime="$prefix/share/mime/packages/burl.xml"
src_desktop="$prefix/share/applications/burl.desktop"
for f in "$src_mime" "$src_desktop"; do
  if [ ! -f "$f" ]; then
    echo "burl-register-desktop: missing $f" >&2
    echo "  This is a burl packaging problem rather than something you" >&2
    echo "  can fix here; please report it with this message." >&2
    exit 2
  fi
done

install -Dm644 "$src_mime" "$data_home/mime/packages/burl.xml"

if ! "$mime_db" "$data_home/mime" >/dev/null 2>&1; then
  echo "burl-register-desktop: update-mime-database failed on $data_home/mime." >&2
  echo "  The type is NOT registered; nothing below is a claim that it is." >&2
  exit 1
fi

# --- the launcher, pointed at the profile (see the header) ---------------
# `$0` as invoked, made absolute against $PWD but NOT resolved.
bin_dir="$(dirname -- "$0")"
case "$bin_dir" in /*) ;; *) bin_dir="$PWD/$bin_dir" ;; esac
exe_name="$(sed -n 's/^Exec=\([^ ]*\).*/\1/p' "$src_desktop" | head -1)"
exe_name="${exe_name##*/}"
launcher_refused=""
router_registered=""
case "$bin_dir/" in
  "$store_dir"/*) launcher_refused="it was run from the nix store ($0), so there is no profile path to point Exec= at; run the burl-register-desktop in your profile's bin/ instead" ;;
esac
if [ -z "$launcher_refused" ] && [ -z "$exe_name" ]; then
  launcher_refused="the shipped burl.desktop has no Exec= line to rewrite"
fi
if [ -z "$launcher_refused" ] && [ ! -x "$bin_dir/$exe_name" ]; then
  launcher_refused="there is no $exe_name beside this script in $bin_dir"
fi
case "$bin_dir" in
  *[[:space:]\"\'\&\|]*) launcher_refused="$bin_dir holds whitespace, a quote, & or |, which this rewrite cannot carry into Exec= safely" ;;
esac
if [ -n "$launcher_refused" ]; then
  echo "burl-register-desktop: launcher NOT registered -- $launcher_refused." >&2
  echo "  The file type below is registered regardless." >&2
else
  mkdir -p "$data_home/applications"
  sed -e "s|^Exec=[^ ]*|Exec=$bin_dir/$exe_name|" -e "s|^TryExec=.*|TryExec=$bin_dir/$exe_name|" \
    "$src_desktop" >"$data_home/applications/burl.desktop"
  chmod 644 "$data_home/applications/burl.desktop"

  # --- the router window's launcher (v1.77.1) ------------------------------
  # The same rewrite, to the profile's burl-router. It is not required: a package from before the window had
  # a launcher has no such entry, and then there is nothing to register and nothing to say.
  src_router="$prefix/share/applications/burl-router.desktop"
  if [ -f "$src_router" ]; then
    if [ -x "$bin_dir/burl-router" ]; then
      sed -e "s|^Exec=[^ ]*|Exec=$bin_dir/burl-router|" -e "s|^TryExec=.*|TryExec=$bin_dir/burl-router|" \
        "$src_router" >"$data_home/applications/burl-router.desktop"
      chmod 644 "$data_home/applications/burl-router.desktop"
      router_registered=1
    else
      echo "burl-register-desktop: note -- the router window's launcher was not registered: there is no burl-router beside this script in $bin_dir." >&2
    fi
  fi
fi

# Not needed for the type to resolve -- measured -- but a file manager
# reads `mimeinfo.cache` to build its "Open With" list, and a launcher
# copied into a directory with no cache is a launcher some of them will
# not offer. Non-fatal: the type is what this ticket is about, and it is
# already registered by the time this runs.
if [ -z "$launcher_refused" ] && ! "$desktop_db" "$data_home/applications" >/dev/null 2>&1; then
  echo "burl-register-desktop: note -- update-desktop-database failed on" >&2
  echo "  $data_home/applications. The file type IS registered; some file" >&2
  echo "  managers may not list burl under 'Open With' until that runs." >&2
fi

# --- and now ask, rather than announce -----------------------------------
probe="$(mktemp -d)"
trap 'rm -rf "$probe"' EXIT
printf 'SQLite format 3\000' >"$probe/probe.burl"

got=""
if command -v xdg-mime >/dev/null 2>&1; then
  got="$(xdg-mime query filetype "$probe/probe.burl" 2>/dev/null)"
fi

if [ -z "$got" ]; then
  echo "burl-register-desktop: registered into $data_home, and could not" >&2
  echo "  verify it -- no xdg-mime on PATH. Everything above happened; this" >&2
  echo "  script simply cannot tell you whether your desktop agrees." >&2
  if [ -z "$launcher_refused" ]; then
    echo "  If an entry does not appear in your menu, log out and back in, or restart your desktop's panel." >&2
  fi
  [ -n "$launcher_refused" ] && exit 3
  exit 0
fi

if [ "$got" != "application/x-burl" ]; then
  echo "burl-register-desktop: registered into $data_home, and your desktop" >&2
  echo "  still reads a .burl as '$got' rather than 'application/x-burl'." >&2
  echo "  A running session may need to be logged out and back in before it" >&2
  echo "  re-reads the database. If it persists, this is a bug worth" >&2
  echo "  reporting with that type name in it." >&2
  exit 1
fi

echo "burl-register-desktop: ok -- a .burl now reads as application/x-burl."
echo "  registered in: $data_home"
if [ -n "$launcher_refused" ]; then
  echo "  launcher:      NOT registered -- $launcher_refused."
  exit 3
fi
echo "  launcher:      $data_home/applications/burl.desktop"
echo "  Exec=          $bin_dir/$exe_name"
if [ -n "$router_registered" ]; then
  echo "  router window: $data_home/applications/burl-router.desktop"
  echo "  Exec=          $bin_dir/burl-router"
fi
echo
echo "  The launcher runs whatever your profile holds at $bin_dir, so it"
echo "  follows \`nix profile upgrade\` without being registered again."
echo "  If an entry does not appear in your menu, log out and back in, or restart your desktop's panel."

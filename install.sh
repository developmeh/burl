#!/bin/sh
# Install burl on Linux x86_64 without nix (plan 282 slice C).
#
#   curl -fsSL https://git.sr.ht/~ninjapanzer/burl/blob/master/install.sh | sh
#
# This installs the newest release tag. To install exactly one release:
#
#   curl -fsSL https://git.sr.ht/~ninjapanzer/burl/blob/master/install.sh | BURL_VERSION=vX.Y.Z sh
#
# Every release also carries a copy of this file in its tarball, which the
# install puts at PREFIX/lib/burl/install.sh, so --uninstall and --purge
# work offline from there. (No release uploads an installer of its own:
# sr.ht artifact names are unique per repository, so a per-release
# install.sh could upload only once. Paul, 2026-10-15, plan 282.)
#
#   sh install.sh               install, or upgrade in place
#   sh install.sh --uninstall   remove exactly what the install wrote
#   sh install.sh --purge       --uninstall, and also burl's settings,
#                               caches and logs, after listing them and
#                               asking. Notebooks are never touched, by
#                               either: any file named *.burl* (any case)
#                               and any SQLite database, whatever its name.
#
# Environment:
#   BURL_VERSION   the tag to install, e.g. v1.63.0 (default: the newest
#                  release)
#   PREFIX         where to install (default: /usr/local if writable,
#                  else ~/.local). Libraries go in $PREFIX/lib/burl.
#   BURL_NO_DESKTOP=1   do not register .burl and burl://
#
# What it checks before anything is installed:
#   - glibc is 2.39 or newer, the floor the release is built to;
#   - the download's SHA-256 matches its .sha256. This is never skipped:
#     no checksum tool, no .sha256, or a mismatch, and nothing is
#     installed;
#   - with minisign on PATH, the download's signature, against the
#     public key below. Without minisign the install goes ahead on the
#     checksum alone and says so on stderr: the checksum catches a
#     corrupt download, not a forged one.
#
# An install that fails part-way (a full disk, Ctrl-C, a directory it
# cannot write) can always be re-run or uninstalled: the manifest of what
# it wrote is on disk before the first file is copied.
#
# POSIX sh. Needs curl and tar.
set -eu

# burl's release signing key (minisign, key id 8E362C9F2648BBC0). The
# release build signs each tarball with its secret half; this public half
# checks that signature when minisign is on PATH.
BURL_MINISIGN_PUBKEY="RWTAu0gmnyw2jsOXKjmUCcuHrioPSGpr9dpLf9Lt9QOj9saiq/G2PUjF"

GLIBC_FLOOR=2.39 # nix/dist/flake-module.nix's glibcFloorMinor
REPO_URL="${BURL_REPO_URL:-https://git.sr.ht/~ninjapanzer/burl}"

say() { echo "burl install: $*"; }
warn() { echo "burl install: $*" >&2; }
die() {
	echo "burl install: $*" >&2
	exit 1
}

mode=install
for arg in "$@"; do
	case "$arg" in
	--uninstall) [ "$mode" = purge ] || mode=uninstall ;;
	--purge) mode=purge ;;
	-h | --help)
		sed -n '2,/^set -eu$/p' "$0" 2>/dev/null | sed '$d' | sed 's/^# \{0,1\}//'
		exit 0
		;;
	*) die "unknown argument: $arg (try --help)" ;;
	esac
done

# Run as the copy an install left at PREFIX/lib/burl/install.sh (the
# offline --uninstall), the default PREFIX is the one it was installed
# into, read from where this file is: beside its own INSTALLED manifest.
# Piped into sh, $0 is the shell, so this never applies there.
if [ -z "${PREFIX:-}" ] && [ "$(basename "$0")" = install.sh ]; then
	here=$(cd "$(dirname "$0")" 2>/dev/null && pwd -P) || here=
	case "$here" in */lib/burl) [ ! -f "$here/INSTALLED" ] || PREFIX=${here%/lib/burl} ;; esac
fi
if [ -z "${PREFIX:-}" ]; then
	if [ -w /usr/local ] || { [ ! -e /usr/local ] && [ -w / ]; }; then PREFIX=/usr/local; else PREFIX="$HOME/.local"; fi
fi
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
MANIFEST="$PREFIX/lib/burl/INSTALLED"

refresh_desktop_databases() { # refresh_desktop_databases DATA: the mime and desktop databases under DATA
	# `packages/` has to exist: update-mime-database fails without it and
	# leaves the stale cache claiming .burl (measured).
	if [ -d "$1/mime" ]; then mkdir -p "$1/mime/packages" 2>/dev/null || true; fi
	if command -v update-mime-database >/dev/null 2>&1 && [ -d "$1/mime" ]; then
		update-mime-database "$1/mime" >/dev/null 2>&1 || warn "update-mime-database failed on $1/mime"
	fi
	if command -v update-desktop-database >/dev/null 2>&1 && [ -d "$1/applications" ]; then
		update-desktop-database "$1/applications" >/dev/null 2>&1 || true
	fi
}

# Every data directory the manifest registered .burl under, or created
# mime/ or applications/ in, read from the manifest itself: XDG_DATA_HOME
# now need not be what it was then, and an upgrade that died part-way
# can hold the old one's directories and the new one's files.
manifest_data_homes() {
	{
		grep '^f .*/mime/packages/burl\.xml$' "$MANIFEST" | cut -c3- | sed 's|/mime/packages/burl\.xml$||'
		grep -E '^d .*/(mime|applications)$' "$MANIFEST" | cut -c3- | sed -E 's#/(mime|applications)$##'
	} | sort -u
}

# Remove every path the manifest lists, files first and then the
# directories the install created, deepest first, and only when empty: a
# file somebody else put there keeps its directory.
#
# With `refresh` (an uninstall) the mime and desktop databases are
# rebuilt between the two, so they stop naming burl, and where the
# install created `mime/` or `applications/` itself, the generated files
# left in them now describe nothing and go too. Without it (an upgrade's
# first half) the rebuild is left to the install, which does it however
# it ends (`finish`), and the directories stay for it.
remove_manifest() {
	[ -f "$MANIFEST" ] || return 0
	homes=$(manifest_data_homes || true)
	grep '^f ' "$MANIFEST" | cut -c3- | while IFS= read -r p; do
		if [ -L "$p" ] || [ -f "$p" ]; then rm -f "$p"; fi
	done
	if [ -n "$homes" ] && [ "${1:-}" = refresh ]; then
		echo "$homes" | while IFS= read -r data; do
			refresh_desktop_databases "$data"
			if grep -qxF "d $data/mime" "$MANIFEST" && [ -z "$(ls -A "$data/mime/packages" 2>/dev/null)" ]; then
				rm -rf "$data/mime"
			fi
			if grep -qxF "d $data/applications" "$MANIFEST" && [ "$(ls -A "$data/applications" 2>/dev/null)" = mimeinfo.cache ]; then
				rm -f "$data/applications/mimeinfo.cache"
			fi
		done
	elif [ -n "$homes" ]; then
		stale_data=$homes
	fi
	# Twice: the manifest lives in $PREFIX/lib/burl, so that directory,
	# and any above it the install created, can only go after it has.
	dirs=$(grep '^d ' "$MANIFEST" | cut -c3- | sort -r || true)
	remove_dirs
	rm -f "$MANIFEST"
	rmdir "$PREFIX/lib/burl" 2>/dev/null || true
	remove_dirs
}
remove_dirs() {
	[ -n "$dirs" ] || return 0
	echo "$dirs" | while IFS= read -r p; do rmdir "$p" 2>/dev/null || true; done
}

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

if [ "$mode" != install ]; then
	if [ -f "$MANIFEST" ]; then
		remove_manifest refresh
		say "removed burl from $PREFIX"
	else
		say "no install manifest at $MANIFEST; nothing of burl's to remove there"
	fi

	if [ "$mode" = purge ]; then
		cfg="${XDG_CONFIG_HOME:-$HOME/.config}/burl"
		cache="${XDG_CACHE_HOME:-$HOME/.cache}/burl"
		state="${XDG_STATE_HOME:-$HOME/.local/state}/burl"
		# One directory per line, never word-split: a HOME with a space in
		# it must not turn one path into two.
		found=$(for d in "$cfg" "$cache" "$state"; do [ -e "$d" ] && echo "$d"; done || true)
		if [ -z "$found" ]; then
			say "no settings, caches or logs to remove"
			exit 0
		fi
		echo "burl install: --purge would delete these (settings, caches, logs):"
		echo "$found" | sed 's/^/    /'
		# A notebook saved inside these directories stays, and so do the
		# directories holding it.
		kept=$(echo "$found" | while IFS= read -r d; do notebooks keep "$d" 2>/dev/null; done)
		if [ -n "$kept" ]; then
			echo "burl install: except these notebooks inside them, which are kept:"
			echo "$kept" | sed 's/^/    /'
		fi
		echo "burl install: notebooks (*.burl* files and SQLite databases) are not touched, wherever they are."
		# The script itself may be arriving on stdin (curl | sh), so the
		# answer has to come from the terminal.
		# `true`, in a subshell, not `:`: a failed redirection on a special
		# builtin exits the whole of dash (measured: exit 2, no message).
		if ! (true </dev/tty) 2>/dev/null; then
			die "no terminal to ask on; deleted nothing. Re-run from a terminal to purge."
		fi
		printf 'burl install: delete them? [y/N] ' >/dev/tty
		read -r answer </dev/tty || answer=
		case "$answer" in
		y | Y | yes | YES)
			# Everything that is not a notebook, then every directory left
			# empty; never `rm -rf`, which cannot spare a notebook.
			echo "$found" | while IFS= read -r d; do
				notebooks delete "$d"
				find "$d" -depth -type d -empty -exec rmdir {} \;
			done
			if [ -n "$kept" ]; then say "deleted settings, caches and logs; kept the notebooks listed above"
			else say "deleted settings, caches and logs"; fi
			;;
		*) say "deleted nothing" ;;
		esac
	fi
	exit 0
fi

# --- can this machine run burl at all? Asked before any download. -----------
[ "$(uname -s)" = Linux ] || die "this release is Linux-only (on macOS, see the README)"
case "$(uname -m)" in x86_64 | amd64) ;; *) die "this release is x86_64-only, and this machine is $(uname -m)" ;; esac
glibc=$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{print $2}')
[ -n "$glibc" ] || die "this system's C library is not glibc (musl?); burl needs glibc $GLIBC_FLOOR or newer"
lowest=$(printf '%s\n%s\n' "$glibc" "$GLIBC_FLOOR" | sort -V | head -1)
[ "$lowest" = "$GLIBC_FLOOR" ] ||
	die "glibc $glibc is older than $GLIBC_FLOOR, which burl needs (Ubuntu 24.04+, Debian 13+, Fedora 40+, Arch, openSUSE Tumbleweed). Nothing was installed."
# The desktop entry's Exec line is PREFIX/bin/burl, written in by sed. A
# desktop entry reserves a space, quotes, `\`, `%`, `$`, `&`, `|`, `;`
# and more, and sed's replacement reads `&` as the match and `|` as its
# delimiter (burl-3a: PREFIX=p&q installed `Exec=p@exec@q/bin/burl`), so
# the characters allowed are listed, not the ones refused.
if [ -z "${BURL_NO_DESKTOP:-}" ]; then
	case "$PREFIX" in *[!A-Za-z0-9/._+-]*)
		die "PREFIX ($PREFIX) holds a character a desktop entry cannot carry as it is (only letters, digits and / . _ + - can be). Choose another PREFIX, or set BURL_NO_DESKTOP=1 to install without registering .burl files. Nothing was installed."
		;;
	esac
fi

command -v curl >/dev/null 2>&1 || die "curl is required"
command -v tar >/dev/null 2>&1 || die "tar is required"
if command -v sha256sum >/dev/null 2>&1; then sha_check="sha256sum -c"
elif command -v shasum >/dev/null 2>&1; then sha_check="shasum -a 256 -c"
else die "no sha256sum or shasum, so the download cannot be verified. Nothing was installed."; fi

# --- which release ------------------------------------------------------------
VERSION="${BURL_VERSION:-}"
if [ -z "$VERSION" ]; then
	VERSION=$(curl -fsSL "$REPO_URL/refs" | grep -oE 'refs/v[0-9]+\.[0-9]+\.[0-9]+' | sed 's|^refs/||' | sort -uV | tail -1) || true
	[ -n "$VERSION" ] || die "could not find the newest release at $REPO_URL/refs; set BURL_VERSION=vX.Y.Z"
fi
case "$VERSION" in v*) ;; *) VERSION="v$VERSION" ;; esac
BARE="${VERSION#v}"
NAME="burl-${BARE}-linux-x86_64"
ARCHIVE="$NAME.tar.gz"
BASE="${BURL_BASE_URL:-$REPO_URL/refs/download/$VERSION}"

# However the install ends: the temporary tree goes, and if an upgrade
# took the old registration out, the databases it fed are rebuilt (unless
# the new one already did that, for the same directory), so a failed
# upgrade does not leave .burl claimed by a burl that is gone.
stale_data=
refreshed=
TMP=$(mktemp -d)
finish() {
	rm -rf "$TMP"
	[ -z "$stale_data" ] || echo "$stale_data" | while IFS= read -r d; do
		if [ "$d" != "$refreshed" ]; then refresh_desktop_databases "$d"; fi
	done
}
trap finish EXIT
# An INT or TERM trap that does not exit lets the script carry on after
# it; these exit, and the EXIT trap then runs.
trap 'exit 130' INT
trap 'exit 143' TERM

say "fetching burl $VERSION"
curl -fsSL -o "$TMP/$ARCHIVE" "$BASE/$ARCHIVE" ||
	die "burl $VERSION has no Linux archive at $BASE/$ARCHIVE (its release build may still be running, or may have failed). Set BURL_VERSION to another release."
curl -fsSL -o "$TMP/$ARCHIVE.sha256" "$BASE/$ARCHIVE.sha256" ||
	die "no checksum at $BASE/$ARCHIVE.sha256, so the download cannot be verified. Nothing was installed."

# --- verify: checksum always, signature when minisign is here -------------------
(
	cd "$TMP"
	grep -q " \*\{0,1\}$ARCHIVE\$" "$ARCHIVE.sha256" || exit 1
	$sha_check "$ARCHIVE.sha256" >/dev/null 2>&1
) || die "checksum verification FAILED for $ARCHIVE. Nothing was installed."
say "SHA-256 verified"

case "$BURL_MINISIGN_PUBKEY" in
REPLACE_WITH_*) pubkey="" ;;
*) pubkey="$BURL_MINISIGN_PUBKEY" ;;
esac
if command -v minisign >/dev/null 2>&1 && [ -n "$pubkey" ]; then
	curl -fsSL -o "$TMP/$ARCHIVE.minisig" "$BASE/$ARCHIVE.minisig" ||
		die "no signature at $BASE/$ARCHIVE.minisig. Nothing was installed."
	minisign -Vq -P "$pubkey" -m "$TMP/$ARCHIVE" -x "$TMP/$ARCHIVE.minisig" >/dev/null 2>&1 ||
		die "signature verification FAILED for $ARCHIVE. Nothing was installed."
	say "minisign signature verified"
else
	warn "WARNING: the download's AUTHENTICITY was NOT verified -- only its SHA-256, which"
	warn "WARNING: catches corruption but not a forged release."
	if [ -z "$pubkey" ]; then
		warn "WARNING: this copy of install.sh carries no signing key."
	else
		warn "WARNING: minisign is not installed. To verify signatures, install it and re-run:"
		warn "WARNING:   Debian/Ubuntu: sudo apt install minisign   Fedora: sudo dnf install minisign"
		warn "WARNING:   Arch: sudo pacman -S minisign"
	fi
fi

# --- unpack into a staging tree, then install from it ---------------------------
tar -xzf "$TMP/$ARCHIVE" -C "$TMP"
SRC="$TMP/$NAME"
[ -x "$SRC/libexec/burl/burl-ui" ] || die "the archive has no libexec/burl/burl-ui. Nothing was installed."

# Every path the new install will write, relative to PREFIX. Refuse to
# overwrite anything a previous burl install did not write: a foreign
# /usr/local/bin/burl stays where it is, and stays out of our manifest.
(cd "$SRC" && find bin libexec/burl lib/burl share/burl ! -type d) | grep -v '^share/burl/desktop/' >"$TMP/files"
sed "s|^|$PREFIX/|" "$TMP/files" >"$TMP/dests"
if [ -z "${BURL_NO_DESKTOP:-}" ]; then
	# The per-user registration too: `burl-register-desktop` (the nix
	# install's) writes these same names, and they are not ours to take.
	{
		echo "$DATA_HOME/applications/burl.desktop"
		echo "$DATA_HOME/mime/packages/burl.xml"
		(cd "$SRC/share/burl/desktop" && find icons -type f) | sed "s|^|$DATA_HOME/|"
	} >>"$TMP/dests"
fi
while IFS= read -r dst; do
	if [ -e "$dst" ] || [ -L "$dst" ]; then
		grep -qxF "f $dst" "$MANIFEST" 2>/dev/null ||
			die "$dst exists and was not installed by burl's install.sh; not overwriting it. Nothing was installed."
	fi
done <"$TMP/dests"

# An upgrade: take the old install out first, from its own manifest.
# Directories it created that outlive that (a mime/ kept alive by its
# generated cache) are still ours, so their records carry over.
: >"$TMP/olddirs"
if [ -f "$MANIFEST" ]; then grep '^d ' "$MANIFEST" >"$TMP/olddirs" || true; fi
remove_manifest

# The manifest is on disk before the first file is copied, and each line
# goes in BEFORE what it names is written: whatever stops the install,
# every file it wrote is listed, so a re-run takes them as its own and
# --uninstall removes them. A line for a file never written costs
# nothing; a file written and not listed would be there for good.
record_dirs() { # every directory from $1 up to (not including) $2 that does not exist yet
	d=$1
	while [ "$d" != "$2" ] && [ ! -d "$d" ]; do
		echo "d $d"
		d=$(dirname "$d")
	done
}
newdirs=$(record_dirs "$PREFIX/lib/burl" "$PREFIX")
mkdir -p "$PREFIX/lib/burl"
{
	[ -z "$newdirs" ] || echo "$newdirs"
	while IFS= read -r line; do
		if [ -d "${line#d }" ]; then echo "$line"; fi
	done <"$TMP/olddirs"
} >"$MANIFEST"
put() { # put SRC DST TOP: copy a file or symlink, listing it and any directory it needs below TOP first
	record_dirs "$(dirname "$2")" "$3" >>"$MANIFEST"
	echo "f $2" >>"$MANIFEST"
	mkdir -p "$(dirname "$2")"
	cp -P "$1" "$2"
}
while IFS= read -r rel; do
	put "$SRC/$rel" "$PREFIX/$rel" "$PREFIX"
done <"$TMP/files"

# --- .burl and burl://, for the user running this ----------------------------
if [ -z "${BURL_NO_DESKTOP:-}" ]; then
	sed "s|@exec@|$PREFIX/bin/burl|g" "$SRC/share/burl/desktop/burl.desktop" >"$TMP/burl.desktop"
	put "$TMP/burl.desktop" "$DATA_HOME/applications/burl.desktop" "$HOME"
	put "$SRC/share/burl/desktop/burl-mime.xml" "$DATA_HOME/mime/packages/burl.xml" "$HOME"
	(cd "$SRC/share/burl/desktop" && find icons -type f) | while IFS= read -r rel; do
		put "$SRC/share/burl/desktop/$rel" "$DATA_HOME/$rel" "$HOME"
	done
	# The databases these feed are rebuilt rather than listed: they are
	# shared with every other application, so uninstall rebuilds them too.
	refresh_desktop_databases "$DATA_HOME"
	refreshed=$DATA_HOME
	command -v update-mime-database >/dev/null 2>&1 ||
		warn "no update-mime-database (shared-mime-info): .burl files will not be recognised until it is installed and this is re-run"
fi

say "installed burl $VERSION in $PREFIX (libraries in $PREFIX/lib/burl)"
[ -n "${BURL_NO_DESKTOP:-}" ] || say "registered .burl files and burl:// links for $(id -un)"

# Through the launcher, which names a missing system libGL before the
# binary's loader can fail on it.
"$PREFIX/bin/burl-ui" --version || die "burl is installed in $PREFIX, but cannot start on this machine yet: see above"
case ":$PATH:" in
*":$PREFIX/bin:"*) ;;
*) warn "$PREFIX/bin is not on your PATH; add it to run burl as 'burl'" ;;
esac

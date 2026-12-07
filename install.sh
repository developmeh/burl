#!/bin/sh
# Install burl on Linux: x86_64 from a signed release tarball, or through nix when it is found (plan 282).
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
# On Linux, when `nix` is on PATH and a terminal is there to answer, it
# offers `nix profile install` of the release instead of the tarball (the
# tarball is the default, and on NixOS it prints a configuration snippet
# instead). It then prints the two lines that point Nix at burl's cache,
# https://burl.cachix.org, and where they go; it never writes a Nix
# configuration file, and --uninstall leaves them in place and says which
# to delete. With no terminal it installs the tarball and says Nix was found.
#
# Environment:
#   BURL_VERSION   the tag to install, e.g. v1.63.0 (default: the newest
#                  release)
#   PREFIX         where to install (default: /usr/local if writable,
#                  else ~/.local). Libraries go in $PREFIX/lib/burl.
#   BURL_NO_DESKTOP=1   do not register .burl and burl://
#   BURL_INSTALL   nix or tarball: choose without asking when Nix is found
#                  (nix prints the cache lines and never asks)
#   BURL_NO_NIX=1  do not look for Nix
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
PREFIX_WAS_SET=${PREFIX:+1} # the Nix route defaults to ~/.local, the tarball to /usr/local when writable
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

# --- Nix: found on this machine, offered as another way to install burl -------
# Nothing here changes a Nix configuration file. The cache's two lines are
# printed for the person to add (Paul, 2026-11-22), and uninstall prints
# which lines to remove, and from which file, without touching them.
# BURL_NIX_STORE and BURL_OS_RELEASE are for the spec, which points them at a
# fixture; they default to the real paths.
CACHE_URL=https://burl.cachix.org
CACHE_KEY="burl.cachix.org-1:ewYCyu4A3UHWdalT3iTl0/9cfXQsu6sb36I9WqCYXUg="

have_tty() { (true </dev/tty) 2>/dev/null; } # `true`, not `:`: see --purge below
ask() { # ask PROMPT: the answer, from the terminal, in $answer
	printf '%s' "$1" >/dev/tty
	read -r answer </dev/tty || answer=
}
nix_conf_single() { echo "${XDG_CONFIG_HOME:-$HOME/.config}/nix/nix.conf"; }
print_cache_lines() {
	echo "    extra-substituters = $CACHE_URL"
	echo "    extra-trusted-public-keys = $CACHE_KEY"
}
nix_profile_remove() {
	if have_tty; then
		ask "burl install: this install used a nix profile entry \"burl\". Remove it with \`nix profile remove burl\`? [y/N] "
	else
		answer=
	fi
	case "$answer" in
	y | Y | yes | YES)
		nix --extra-experimental-features 'nix-command flakes' profile remove burl ||
			die "\`nix profile remove burl\` failed; the nix profile entry is still there and so are burl's files. Nothing else was removed."
		say "removed the nix profile entry \"burl\""
		;;
	*) say "left the nix profile entry \"burl\" alone; remove it yourself with: nix profile remove burl" ;;
	esac
}
nix_cache_clue() { # nix_cache_clue KIND: where the cache lines the person added are, to remove them
	say "burl's cache stays in your Nix configuration; this installer never added it and does not remove it."
	case "$1" in
	nixos) say "if you added burl.cachix.org under nix.settings, remove those two settings and run \`sudo nixos-rebuild switch\`." ;;
	daemon) say "if an administrator added burl.cachix.org to /etc/nix/nix.conf, remove its extra-substituters and extra-trusted-public-keys lines there and restart nix-daemon." ;;
	*)
		say "if you added these two lines to $(nix_conf_single), delete them there:"
		print_cache_lines
		;;
	esac
}

if [ "$mode" != install ]; then
	if [ -f "$MANIFEST" ]; then
		# The recipe timer this burl installed (plan 430 RECIPE-TIMERS T3) goes
		# first, while the burl-backend that knows its units is still here.
		# Asked of that burl-backend, which leaves a timer that runs another
		# install's burl alone.
		backend="$PREFIX/bin/burl-backend"
		if grep -q '^n ' "$MANIFEST"; then backend="$HOME/.nix-profile/bin/burl-backend"; fi
		if [ -x "$backend" ]; then
			"$backend" recipes timer remove --only-for="$backend" || warn "could not remove the recipe timer; see above"
		fi
		# An install made through `nix profile install` (the manifest's `n`
		# line) has a profile entry no file here describes.
		nix_kind=
		if grep -q '^n ' "$MANIFEST"; then
			nix_kind=$(sed -n 's/^k //p' "$MANIFEST" | head -n 1)
			nix_profile_remove
		fi
		remove_manifest refresh
		say "removed burl from $PREFIX"
		[ -z "$nix_kind" ] || nix_cache_clue "$nix_kind"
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

resolve_version() { # sets VERSION, BARE, from BURL_VERSION or the newest release tag
	VERSION="${BURL_VERSION:-}"
	if [ -z "$VERSION" ]; then
		command -v curl >/dev/null 2>&1 || die "curl is required"
		VERSION=$(curl -fsSL "$REPO_URL/refs" | grep -oE 'refs/v[0-9]+\.[0-9]+\.[0-9]+' | sed 's|^refs/||' | sort -uV | tail -1) || true
		[ -n "$VERSION" ] || die "could not find the newest release at $REPO_URL/refs; set BURL_VERSION=vX.Y.Z"
	fi
	case "$VERSION" in v*) ;; *) VERSION="v$VERSION" ;; esac
	BARE="${VERSION#v}"
}

# Which Nix this is: nixos, single (Nix runs as the user, /nix/store is theirs),
# trusted (a daemon, and the user may set substituters), or daemon (it will
# not take a substituter from the user).
nix_kind_of() {
	if grep -qx 'ID=nixos' "${BURL_OS_RELEASE:-/etc/os-release}" 2>/dev/null; then echo nixos
	elif [ -O "${BURL_NIX_STORE:-/nix/store}" ]; then echo single
	else
		me=$(id -un)
		groups=$(id -Gn 2>/dev/null || true)
		trusted=$(nix config show trusted-users 2>/dev/null || true)
		for t in $trusted; do
			case "$t" in
			"$me") echo trusted; return ;;
			@*) for g in $groups; do [ "@$g" != "$t" ] || { echo trusted; return; }; done ;;
			esac
		done
		echo daemon
	fi
}
nix_cache_configured() {
	{ nix config show substituters 2>/dev/null; nix config show extra-substituters 2>/dev/null; } | grep -q 'burl\.cachix\.org'
}

# The Nix route, on Linux only (macOS has its own, in the README). Chosen by
# a person at a terminal, or by BURL_INSTALL=nix; BURL_INSTALL=tarball and
# BURL_NO_NIX=1 never look for Nix. With no terminal and no BURL_INSTALL, a
# machine with Nix installs the tarball, as a pipe always has.
nix_route=
case "${BURL_INSTALL:-}" in
"" | nix | tarball) ;;
*) die "BURL_INSTALL is '$BURL_INSTALL'; it is nix or tarball" ;;
esac
if [ -z "${BURL_NO_NIX:-}" ] && [ "${BURL_INSTALL:-}" != tarball ] && [ "$(uname -s)" = Linux ] && command -v nix >/dev/null 2>&1; then
	nix_kind=$(nix_kind_of)
	nix_version=$(nix --version 2>/dev/null | head -n 1 | sed 's/^nix (Nix) //')
	nix_conf=$(nix_conf_single)
	if ! have_tty && [ "${BURL_INSTALL:-}" != nix ]; then
		warn "found Nix $nix_version; no terminal to ask on, so installing the tarball."
		warn "to use Nix instead, run this from a terminal, or: BURL_INSTALL=nix sh install.sh"
	else
		case "$nix_kind" in
		nixos) say "found NixOS. This installer never edits /etc/nixos." ;;
		single) say "found Nix $nix_version (single-user: /nix is owned by $(id -un))" ;;
		trusted) say "found Nix $nix_version (multi-user daemon; $(id -un) is in trusted-users)" ;;
		*) say "found Nix $nix_version (multi-user daemon; $(id -un) is not in trusted-users)" ;;
		esac
		resolve_version
		choice=
		if [ "${BURL_INSTALL:-}" = nix ]; then
			choice=nix
		elif [ "$nix_kind" = nixos ]; then
			say "install burl $VERSION how?"
			echo "    1) nix profile   \`nix profile install\`, for this user"
			echo "    2) NixOS config  print what to add to your configuration, install nothing"
			echo "    3) tarball       files under $HOME/.local (NixOS may not run it; see the README)"
			ask "  choose [1/2/3, default 2]: "
			case "$answer" in
			1) choice=nix ;;
			"" | 2) choice=print ;;
			3) choice=tarball ;;
			*) die "'$answer' is not a choice. Nothing was installed." ;;
			esac
		else
			say "install burl $VERSION how?"
			echo "    1) tarball  copy burl's files under ${PREFIX}; no Nix involved"
			echo "    2) nix      \`nix profile install\`; upgrade with \`nix profile upgrade burl\`, remove with \`nix profile remove burl\`"
			ask "  choose [1/2, default 1]: "
			case "$answer" in
			"" | 1) choice=tarball ;;
			2) choice=nix ;;
			*) die "'$answer' is not a choice. Nothing was installed." ;;
			esac
		fi

		case "$choice" in
		print)
			say "add this to your NixOS configuration, then \`sudo nixos-rebuild switch\`:"
			echo
			echo "    nix.settings = {"
			echo "      extra-substituters = [ \"$CACHE_URL\" ];"
			echo "      extra-trusted-public-keys = ["
			echo "        \"$CACHE_KEY\""
			echo "      ];"
			echo "    };"
			echo
			echo "  and, to install burl system-wide, a flake input and package:"
			echo
			echo "    inputs.burl.url = \"git+$REPO_URL?ref=refs/tags/$VERSION\";"
			# shellcheck disable=SC2016 # the text is Nix, ${pkgs.system} is not ours to expand
			echo '    environment.systemPackages = [ inputs.burl.packages.${pkgs.system}.default ];'
			echo
			say "nothing was written. Re-run and choose 1 for a per-user install."
			exit 0
			;;
		nix)
			if [ "$nix_kind" = nixos ]; then
				say "this is NixOS, where /etc/nix/nix.conf is generated from the configuration, so burl's cache is a configuration change. Add this under nix.settings:"
				echo "    extra-substituters = [ \"$CACHE_URL\" ];"
				echo "    extra-trusted-public-keys = [ \"$CACHE_KEY\" ];"
			elif nix_cache_configured; then
				say "burl's cache is already configured"
			elif [ "$nix_kind" = daemon ]; then
				say "this Nix will not take burl's cache from your own nix.conf: with the daemon, only trusted users may add a substituter. An administrator adds it:"
				# printf, not echo: dash's echo would read the \n in the command it prints
				printf '    sudo sh -c '\''printf "%%s\\n" "extra-substituters = %s" "extra-trusted-public-keys = %s" >> /etc/nix/nix.conf'\''\n' "$CACHE_URL" "$CACHE_KEY"
				echo "    sudo systemctl restart nix-daemon"
				say "this installer does not run sudo or edit /etc."
			else
				say "burl's cache, $CACHE_URL, lets Nix download burl and the Crystal compiler instead of compiling them."
				say "this installer does not change your Nix configuration. To use the cache, add these two lines to $nix_conf:"
				print_cache_lines
			fi
			# Asked only of a person at a terminal, and only when the cache is not
			# in effect: Enter must never start a compile.
			if [ "${BURL_INSTALL:-}" != nix ] && [ "$nix_kind" != nixos ] && ! nix_cache_configured; then
				ask "burl install: without them, Nix compiles burl and the Crystal compiler here, which is slow. Install with nix now? [y/N] "
				case "$answer" in
				y | Y | yes | YES) ;;
				*)
					if [ "$nix_kind" = daemon ]; then
						say "nothing was installed. Run the two commands above, then re-run this, or choose 1 (tarball)."
					else
						say "nothing was installed. Add the two lines above, then re-run this, or choose 1 (tarball)."
					fi
					exit 0
					;;
				esac
			fi
			nix_route=1
			;;
		esac
	fi
fi

# --- can this machine run burl at all? Asked before any download. -----------
if [ -n "$nix_route" ]; then
	# Nix builds it for this machine, so the Linux, x86_64 and glibc checks
	# below do not apply. The files written here are only install.sh and its
	# manifest, so that --uninstall works offline (Paul, 2026-11-22).
	[ -n "${PREFIX_WAS_SET:-}" ] || PREFIX="$HOME/.local"
	MANIFEST="$PREFIX/lib/burl/INSTALLED"
	if [ -f "$MANIFEST" ] && ! grep -q '^n ' "$MANIFEST"; then
		die "burl is already installed from the tarball in $PREFIX; run \`sh $PREFIX/lib/burl/install.sh --uninstall\` first. Nothing was changed."
	fi
	if [ -f "$MANIFEST" ]; then
		die "burl is already installed through nix; run \`sh $PREFIX/lib/burl/install.sh --uninstall\` first. Nothing was changed."
	fi
	flake="git+$REPO_URL?ref=refs/tags/$VERSION"
	newdirs=$(d="$PREFIX/lib/burl"; while [ "$d" != "$PREFIX" ] && [ ! -d "$d" ]; do echo "d $d"; d=$(dirname "$d"); done)
	mkdir -p "$PREFIX/lib/burl"
	{
		[ -z "$newdirs" ] || echo "$newdirs"
		echo "f $PREFIX/lib/burl/install.sh"
		echo "k $nix_kind"
		echo "n burl"
	} >"$MANIFEST"
	if [ -f "$0" ] && [ "$(basename "$0")" = install.sh ]; then
		cp "$0" "$PREFIX/lib/burl/install.sh"
	else
		# From master, where this script came from: a release tag older than this
		# change carries an install.sh that does not read the manifest lines a nix
		# install writes, and would leave the profile entry behind.
		curl -fsSL -o "$PREFIX/lib/burl/install.sh" "${BURL_INSTALL_SH_URL:-$REPO_URL/blob/master/install.sh}" ||
			{ remove_manifest; die "could not fetch install.sh for $VERSION, which --uninstall needs. Nothing was installed."; }
	fi
	chmod 755 "$PREFIX/lib/burl/install.sh"
	say "running: nix profile install '$flake'"
	if ! nix --extra-experimental-features 'nix-command flakes' profile install "$flake"; then
		remove_manifest
		die "\`nix profile install\` failed. Nothing of burl's was left in $PREFIX."
	fi
	say "installed burl $VERSION as the nix profile entry \"burl\""
	say "to remove it later: sh $PREFIX/lib/burl/install.sh --uninstall"
	exit 0
fi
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
[ -n "${VERSION:-}" ] || resolve_version # the Nix offer may have done it already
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

# A nix install owns this manifest too, and replacing its files would leave
# its profile entry behind.
if [ -f "$MANIFEST" ] && grep -q '^n ' "$MANIFEST"; then
	die "burl is installed through nix in $PREFIX; run \`sh $PREFIX/lib/burl/install.sh --uninstall\` first. Nothing was changed."
fi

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
		# The router window's launcher (v1.77.1); an older release has none.
		[ ! -f "$SRC/share/burl/desktop/burl-router.desktop" ] || echo "$DATA_HOME/applications/burl-router.desktop"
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
	if [ -f "$SRC/share/burl/desktop/burl-router.desktop" ]; then
		sed "s|@exec@|$PREFIX/bin/burl-router|g" "$SRC/share/burl/desktop/burl-router.desktop" >"$TMP/burl-router.desktop"
		put "$TMP/burl-router.desktop" "$DATA_HOME/applications/burl-router.desktop" "$HOME"
	fi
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

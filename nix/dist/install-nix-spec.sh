#!/usr/bin/env bash
# install-nix-spec.sh INSTALL_SH: what install.sh does when it finds Nix
# (checks.burl-install-nix; plan 282, slice NIXCACHE; the transcripts are
# REVIEW 1645). Every case runs the real install.sh, under dash, against a
# STUBBED nix, and against stubbed sudo, systemctl and nixos-rebuild that
# only record that they were called. Nothing real is touched: HOME,
# the store and the os-release are fixtures, and every stub's firing (or
# silence) is asserted, because a stub that never fires proves nothing.
# Terminal cases go through a real pty (`script`); the rest are detached
# from any controlling terminal (`setsid -w`), since /dev/tty would
# otherwise open on a developer's own terminal.
#
# Needs on PATH: dash, curl, getconf, tar, sha256sum, script, setsid,
# timeout. Exits 1 at the first failed assertion, naming it.
set -uo pipefail
install_sh=$1
export LC_ALL=C
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
fail() { echo "FAIL: $*"; [ ! -f "$W/out" ] || { echo "--- output:"; cat "$W/out"; }; exit 1; }
[ -x /bin/sh ] || fail "no /bin/sh for the stubs' shebang"
[ ! -O / ] || fail "/ is owned by this user, so the daemon fixture (a store the user does not own) cannot be built"
me=$(id -un)
VER=9.9.9
REPO=https://example.invalid/burl
FLAKE="git+$REPO?ref=refs/tags/v$VER"
KEY='burl.cachix.org-1:ewYCyu4A3UHWdalT3iTl0/9cfXQsu6sb36I9WqCYXUg='

# --- a fake release, served by file:// ------------------------------------------
n=burl-$VER-linux-x86_64
r=$W/build/$n
mkdir -p "$r/bin" "$r/libexec/burl" "$r/lib/burl" "$r/share/burl/desktop/icons/hicolor/256x256/apps"
printf '#!/bin/sh\necho "burl-ui %s"\n' "$VER" >"$r/bin/burl-ui"
chmod 755 "$r/bin/burl-ui"
ln -s burl-ui "$r/bin/burl"
cp "$r/bin/burl-ui" "$r/libexec/burl/burl-ui"
echo x >"$r/lib/burl/libfake.so.1"
cp "$install_sh" "$r/lib/burl/install.sh"
chmod 755 "$r/lib/burl/install.sh"
printf '[Desktop Entry]\nType=Application\nName=burl\nExec=@exec@ %%u\n' >"$r/share/burl/desktop/burl.desktop"
echo '<mime-info xmlns="http://www.freedesktop.org/standards/shared-mime-info"/>' >"$r/share/burl/desktop/burl-mime.xml"
echo png >"$r/share/burl/desktop/icons/hicolor/256x256/apps/burl.png"
mkdir -p "$W/rel/v$VER"
tar -C "$W/build" -czf "$W/rel/v$VER/$n.tar.gz" "$n"
(cd "$W/rel/v$VER" && sha256sum "$n.tar.gz" >"$n.tar.gz.sha256")

# --- the stubs ---------------------------------------------------------------------
mkdir -p "$W/bin"
cat >"$W/bin/nix" <<'EOF'
#!/bin/sh
echo "$*" >>"$STUB_DIR/nix.log"
case "$*" in
"--version") echo "nix (Nix) 2.34.8" ;;
"config show substituters") cat "$STUB_DIR/substituters" 2>/dev/null ;;
"config show extra-substituters") : ;;
"config show trusted-users") cat "$STUB_DIR/trusted" 2>/dev/null ;;
*"profile install "*) exit "$(cat "$STUB_DIR/install_rc" 2>/dev/null || echo 0)" ;;
*"profile remove burl") : ;;
*) echo "nix stub: unexpected call: $*" >&2; exit 99 ;;
esac
EOF
for t in sudo systemctl nixos-rebuild; do
	printf '#!/bin/sh\necho "%s $*" >>"$STUB_DIR/trap.log"\nexit 1\n' "$t" >"$W/bin/$t"
done
chmod 755 "$W/bin"/*
# A closed PATH: exactly the tools install.sh needs, so a developer's own nix and
# minisign cannot change what a case means, and the sandbox and a laptop agree.
mkdir -p "$W/tools"
for t in dash curl tar gzip sha256sum find sed grep awk head tail sort cut basename dirname mktemp rm mkdir cp ln chmod uname getconf id cat tr ls rmdir tee date wc readlink env timeout script setsid; do
	p=$(command -v "$t") || fail "the spec needs $t on PATH"
	ln -s "$p" "$W/tools/$t"
done
ln -s "$(command -v dash)" "$W/tools/sh"
# The same PATH without nix, for the machine that has none.
mkdir -p "$W/bin-nonix"
for t in sudo systemctl nixos-rebuild; do cp "$W/bin/$t" "$W/bin-nonix/$t"; done

# --- one case = one fresh HOME and one fresh stub state --------------------------
begin() { # begin NAME: a fresh HOME, stub state, os-release and store fixture
	C=$W/$1
	rm -rf "$C"
	mkdir -p "$C/home" "$C/stub" "$C/ownedstore"
	HOME_=$C/home
	STUB=$C/stub
	: >"$STUB/nix.log"
	echo ID=ubuntu >"$C/os-release"
	STORE=$C/ownedstore # single-user: a store this user owns
	NIXPATH=$W/bin
	PREFIX_ENV=
}
nixos() { echo ID=nixos >"$C/os-release"; }
daemon() { STORE=/; echo root >"$STUB/trusted"; }
envs() {
	printf '%s\n' "HOME=$HOME_" "PATH=$NIXPATH:$W/tools" "STUB_DIR=$STUB" "BURL_VERSION=v$VER" \
		"BURL_BASE_URL=file://$W/rel/v$VER" "BURL_REPO_URL=$REPO" "BURL_NIX_STORE=$STORE" \
		"BURL_OS_RELEASE=$C/os-release" "XDG_DATA_HOME=$HOME_/.local/share" "XDG_CONFIG_HOME=" \
		"BURL_INSTALL_SH_URL=file://$install_sh"
}
tty_run() { # tty_run ANSWERS ARGS [VAR=VAL...]: through a pty; output in $W/out, status in $rc
	ans=$1 args=$2
	shift 2
	rc=0
	# shellcheck disable=SC2046 # one assignment per line, none with a space
	printf '%b' "$ans" | env $(envs) "$@" timeout 60 script -qec "dash ${SCRIPT:-$install_sh} $args" /dev/null >"$W/out.raw" 2>&1 || rc=$?
	tr -d '\r' <"$W/out.raw" >"$W/out"
}
pipe_run() { # pipe_run ARGS [VAR=VAL...]: no terminal at all; output in $W/out, status in $rc
	args=$1
	shift
	rc=0
	# shellcheck disable=SC2046
	env $(envs) "$@" setsid -w timeout 60 dash "${SCRIPT:-$install_sh}" $args </dev/null >"$W/out" 2>&1 || rc=$?
}
piped_script() { # the installer arriving on stdin, as in curl | sh
	rc=0
	# shellcheck disable=SC2046
	env $(envs) "$@" setsid -w timeout 60 dash <"$install_sh" >"$W/out" 2>&1 || rc=$?
}
has() { grep -qF -- "$1" "$W/out" || fail "$CASE: output lacks: $1"; }
lacks() { ! grep -qF -- "$1" "$W/out" || fail "$CASE: output has: $1"; }
logged() { grep -qF -- "$1" "$STUB/nix.log" || fail "$CASE: the nix stub was never called with: $1 (calls: $(tr '\n' '|' <"$STUB/nix.log"))"; }
notlogged() { ! grep -qF -- "$1" "$STUB/nix.log" || fail "$CASE: the nix stub WAS called with: $1"; }
installed_call() { echo "--extra-experimental-features nix-command flakes profile install $FLAKE"; }
untouched_traps() { [ ! -e "$STUB/trap.log" ] || fail "$CASE: a stub that must never run ran: $(cat "$STUB/trap.log")"; }
no_nix_config() { [ ! -e "$HOME_/.config/nix" ] && [ ! -e "$HOME_/.config" ] || fail "$CASE: a Nix config was written under $HOME_/.config"; }
nothing_left() { left=$(find "$HOME_/.local" -mindepth 1 2>/dev/null | sort | tr '\n' ' '); [ -z "$left" ] || fail "$CASE: left behind: $left"; }
installed_tarball() { [ -x "$HOME_/.local/bin/burl-ui" ] || fail "$CASE: the tarball was not installed"; }
nix_manifest() { grep -qxF 'n burl' "$HOME_/.local/lib/burl/INSTALLED" || fail "$CASE: no 'n burl' in the manifest"; }

# The address the piped case fetches install.sh from, by default, is master's:
# an older tag's install.sh would not understand the manifest this one writes.
grep -qF '${BURL_INSTALL_SH_URL:-$REPO_URL/blob/master/install.sh}' "$install_sh" || fail "the default install.sh address is not master's"

# ===== 1. Nix absent: today's path, with no word of Nix =============================
CASE="nix absent"
begin absent
NIXPATH=$W/bin-nonix
tty_run '' '' PREFIX="$HOME_/.local"
[ $rc = 0 ] || fail "$CASE: exit $rc"
installed_tarball
has "installed burl v$VER in $HOME_/.local"
if grep -qiw nix "$W/out"; then fail "$CASE: the output mentions Nix"; fi
[ ! -e "$STUB/nix.log" ] || [ ! -s "$STUB/nix.log" ] || fail "$CASE: nix was called"
tty_run '' --uninstall PREFIX="$HOME_/.local"
has "removed burl from $HOME_/.local"
lacks "cache stays"
nothing_left
untouched_traps

# ===== 2. single-user, at a terminal: choose nix, say yes ==========================
CASE="single-user, nix, yes"
begin single
tty_run '2\ny\n' ''
[ $rc = 0 ] || fail "$CASE: exit $rc"
has "found Nix 2.34.8 (single-user: /nix is owned by $me)"
has "install burl v$VER how?"
has "    1) tarball  copy burl's files under"
has "    2) nix      \`nix profile install\`; upgrade with \`nix profile upgrade burl\`, remove with \`nix profile remove burl\`"
has "burl's cache, https://burl.cachix.org, lets Nix download burl and the Crystal compiler instead of compiling them."
has "this installer does not change your Nix configuration. To use the cache, add these two lines to $HOME_/.config/nix/nix.conf:"
has "    extra-substituters = https://burl.cachix.org"
has "    extra-trusted-public-keys = $KEY"
has "Install with nix now? [y/N]"
has "running: nix profile install '$FLAKE'"
has "installed burl v$VER as the nix profile entry \"burl\""
has "to remove it later: sh $HOME_/.local/lib/burl/install.sh --uninstall"
logged "$(installed_call)"
no_nix_config # the presence arm is the manifest just below: this install did write files
nix_manifest
grep -qxF 'k single' "$HOME_/.local/lib/burl/INSTALLED" || fail "$CASE: no 'k single' in the manifest"
grep -qxF "f $HOME_/.local/lib/burl/install.sh" "$HOME_/.local/lib/burl/INSTALLED" || fail "$CASE: install.sh is not in the manifest"
cmp -s "$HOME_/.local/lib/burl/install.sh" "$install_sh" || fail "$CASE: the installed install.sh is not this one"
[ ! -e "$HOME_/.local/bin/burl-ui" ] || fail "$CASE: the nix route also copied the tarball"
untouched_traps
# uninstall, at a terminal, yes
SCRIPT=$HOME_/.local/lib/burl/install.sh tty_run 'y\n' --uninstall PREFIX=
[ $rc = 0 ] || fail "$CASE: uninstall exit $rc"
has "this install used a nix profile entry \"burl\". Remove it with \`nix profile remove burl\`? [y/N]"
has "removed the nix profile entry \"burl\""
has "removed burl from $HOME_/.local"
has "burl's cache stays in your Nix configuration; this installer never added it and does not remove it."
has "if you added these two lines to $HOME_/.config/nix/nix.conf, delete them there:"
has "    extra-substituters = https://burl.cachix.org"
has "    extra-trusted-public-keys = $KEY"
logged "--extra-experimental-features nix-command flakes profile remove burl"
nothing_left
no_nix_config
untouched_traps

# ===== 3. single-user, say no at the last question: nothing installed ===============
CASE="single-user, nix, no"
begin singleno
tty_run '2\nn\n' ''
[ $rc = 0 ] || fail "$CASE: exit $rc"
has "nothing was installed. Add the two lines above, then re-run this, or choose 1 (tarball)."
notlogged "profile install"
[ ! -e "$HOME_/.local" ] || fail "$CASE: something was written under ~/.local"
no_nix_config
untouched_traps
logged "--version" # the stub did answer: the silence above is not a stub that never ran

# Enter at the last question is a no as well: it must never start a compile.
CASE="single-user, nix, Enter"
begin singleenter
tty_run '2\n\n' ''
has "nothing was installed."
notlogged "profile install"
[ ! -e "$HOME_/.local" ] || fail "$CASE: something was written under ~/.local"

# ===== 4. single-user, Enter at the menu: the tarball, no cache question ===========
CASE="single-user, Enter at the menu"
begin singletar
tty_run '\n' '' PREFIX="$HOME_/.local"
[ $rc = 0 ] || fail "$CASE: exit $rc"
installed_tarball
has "installed burl v$VER in $HOME_/.local"
lacks "Install with nix now?"
lacks "burl's cache"
notlogged "profile install"
untouched_traps
tty_run '' --uninstall PREFIX="$HOME_/.local"
lacks "cache stays"
nothing_left

# ===== 5. the cache is already in effect: no lines, no question =====================
CASE="single-user, cache configured"
begin singlecfg
echo "https://cache.nixos.org https://burl.cachix.org" >"$STUB/substituters"
tty_run '2\n' '' # no answer to a last question: asking one would stop the install here
[ $rc = 0 ] || fail "$CASE: exit $rc"
has "burl's cache is already configured"
lacks "Install with nix now?"
lacks "add these two lines"
logged "$(installed_call)"
nix_manifest

# ===== 6. a daemon, a user it does not trust ======================================
CASE="daemon, untrusted, no"
begin daemonno
daemon
tty_run '2\nn\n' ''
[ $rc = 0 ] || fail "$CASE: exit $rc"
has "found Nix 2.34.8 (multi-user daemon; $me is not in trusted-users)"
has "this Nix will not take burl's cache from your own nix.conf: with the daemon, only trusted users may add a substituter. An administrator adds it:"
has "    sudo sh -c 'printf \"%s\\n\" \"extra-substituters = https://burl.cachix.org\" \"extra-trusted-public-keys = $KEY\" >> /etc/nix/nix.conf'"
has "    sudo systemctl restart nix-daemon"
has "this installer does not run sudo or edit /etc."
has "nothing was installed. Run the two commands above, then re-run this, or choose 1 (tarball)."
notlogged "profile install"
untouched_traps # the sudo and systemctl stubs exist to be proven silent
no_nix_config
[ ! -e "$HOME_/.local" ] || fail "$CASE: something was written under ~/.local"

CASE="daemon, untrusted, yes"
begin daemonyes
daemon
tty_run '2\ny\n' ''
[ $rc = 0 ] || fail "$CASE: exit $rc"
logged "$(installed_call)"
grep -qxF 'k daemon' "$HOME_/.local/lib/burl/INSTALLED" || fail "$CASE: no 'k daemon' in the manifest"
untouched_traps
SCRIPT=$HOME_/.local/lib/burl/install.sh tty_run 'y\n' --uninstall PREFIX=
has "if an administrator added burl.cachix.org to /etc/nix/nix.conf, remove its extra-substituters and extra-trusted-public-keys lines there and restart nix-daemon."
lacks "delete them there:"
nothing_left
untouched_traps

# ===== 7. a daemon, a user it trusts: the single-user text =========================
CASE="daemon, trusted user"
begin daemontrusted
STORE=/
echo "root $me" >"$STUB/trusted"
tty_run '2\nn\n' ''
has "(multi-user daemon; $me is in trusted-users)"
has "this installer does not change your Nix configuration. To use the cache, add these two lines to $HOME_/.config/nix/nix.conf:"
lacks "sudo"
untouched_traps

# ===== 8. NixOS ====================================================================
CASE="NixOS, Enter"
begin nixos
nixos
tty_run '\n' ''
[ $rc = 0 ] || fail "$CASE: exit $rc"
has "found NixOS. This installer never edits /etc/nixos."
has "    1) nix profile   \`nix profile install\`, for this user"
has "    2) NixOS config  print what to add to your configuration, install nothing"
has "    3) tarball       files under $HOME_/.local (NixOS may not run it; see the README)"
has "add this to your NixOS configuration, then \`sudo nixos-rebuild switch\`:"
has "    nix.settings = {"
has "      extra-substituters = [ \"https://burl.cachix.org\" ];"
has "        \"$KEY\""
has "    inputs.burl.url = \"$FLAKE\";"
has 'environment.systemPackages = [ inputs.burl.packages.${pkgs.system}.default ];'
has "nothing was written. Re-run and choose 1 for a per-user install."
notlogged "profile install"
untouched_traps # nixos-rebuild is printed, never run
[ ! -e "$HOME_/.local" ] || fail "$CASE: something was written under ~/.local"
no_nix_config

CASE="NixOS, per-user nix profile"
begin nixos1
nixos
tty_run '1\n' ''
[ $rc = 0 ] || fail "$CASE: exit $rc"
has "this is NixOS, where /etc/nix/nix.conf is generated from the configuration, so burl's cache is a configuration change. Add this under nix.settings:"
lacks "Install with nix now?"
logged "$(installed_call)"
grep -qxF 'k nixos' "$HOME_/.local/lib/burl/INSTALLED" || fail "$CASE: no 'k nixos' in the manifest"
untouched_traps
SCRIPT=$HOME_/.local/lib/burl/install.sh tty_run 'y\n' --uninstall PREFIX=
has "if you added burl.cachix.org under nix.settings, remove those two settings and run \`sudo nixos-rebuild switch\`."
nothing_left
untouched_traps

CASE="NixOS, tarball"
begin nixos3
nixos
tty_run '3\n' '' PREFIX="$HOME_/.local"
installed_tarball
notlogged "profile install"

# ===== 9. no terminal ==============================================================
CASE="no terminal, a pipe"
begin pipe
pipe_run '' PREFIX="$HOME_/.local"
[ $rc = 0 ] || fail "$CASE: exit $rc"
has "found Nix 2.34.8; no terminal to ask on, so installing the tarball."
has "to use Nix instead, run this from a terminal, or: BURL_INSTALL=nix sh install.sh"
installed_tarball
notlogged "profile install"
untouched_traps
no_nix_config

CASE="no terminal, BURL_INSTALL=nix"
begin pipenix
piped_script BURL_INSTALL=nix
[ $rc = 0 ] || fail "$CASE: exit $rc"
has "running: nix profile install '$FLAKE'"
has "    extra-substituters = https://burl.cachix.org" # printed, never written
lacks "Install with nix now?"
logged "$(installed_call)"
nix_manifest
cmp -s "$HOME_/.local/lib/burl/install.sh" "$install_sh" || fail "$CASE: install.sh, fetched because it came on stdin, is not this one"
no_nix_config
untouched_traps
# and uninstall with no terminal leaves the profile entry, and says how to remove it
SCRIPT=$HOME_/.local/lib/burl/install.sh pipe_run --uninstall PREFIX=
[ $rc = 0 ] || fail "$CASE: uninstall exit $rc"
has "left the nix profile entry \"burl\" alone; remove it yourself with: nix profile remove burl"
notlogged "profile remove"
nothing_left

# ===== 10. the switches ============================================================
CASE="BURL_INSTALL=tarball"
begin forcetar
tty_run '' '' PREFIX="$HOME_/.local" BURL_INSTALL=tarball
installed_tarball
[ ! -s "$STUB/nix.log" ] || fail "$CASE: nix was called"
lacks "found Nix"

CASE="BURL_NO_NIX"
begin nonix
tty_run '' '' PREFIX="$HOME_/.local" BURL_NO_NIX=1
installed_tarball
[ ! -s "$STUB/nix.log" ] || fail "$CASE: nix was called"

CASE="BURL_INSTALL bad value"
begin badenv
pipe_run '' BURL_INSTALL=snap
[ $rc != 0 ] || fail "$CASE: accepted"
has "BURL_INSTALL is 'snap'"

# ===== 11. refusals and failure ====================================================
CASE="invalid menu answer"
begin badanswer
tty_run '7\n' ''
[ $rc != 0 ] || fail "$CASE: exit 0"
has "'7' is not a choice. Nothing was installed."
[ ! -e "$HOME_/.local" ] || fail "$CASE: something was written"

CASE="nix over a tarball install"
begin overtar
tty_run '' '' PREFIX="$HOME_/.local" BURL_INSTALL=tarball
installed_tarball
tty_run '2\ny\n' '' PREFIX="$HOME_/.local"
[ $rc != 0 ] || fail "$CASE: exit 0"
has "burl is already installed from the tarball in $HOME_/.local"
notlogged "profile install"
[ -x "$HOME_/.local/bin/burl-ui" ] || fail "$CASE: the tarball install was disturbed"

CASE="tarball over a nix install"
begin overnix
tty_run '2\ny\n' ''
nix_manifest
tty_run '1\n' '' PREFIX="$HOME_/.local"
[ $rc != 0 ] || fail "$CASE: exit 0"
has "burl is installed through nix in $HOME_/.local"
nix_manifest # still the nix install's, untouched

CASE="nix profile install fails"
begin failinst
echo 1 >"$STUB/install_rc"
tty_run '2\ny\n' ''
[ $rc != 0 ] || fail "$CASE: exit 0"
has "\`nix profile install\` failed. Nothing of burl's was left in $HOME_/.local."
logged "$(installed_call)"
nothing_left

echo "install.sh's Nix paths held, over stubbed nix, sudo, systemctl and nixos-rebuild: each stub fired where it should and stayed silent where it must; no Nix config file was ever written; every uninstall left nothing and named the lines to remove"

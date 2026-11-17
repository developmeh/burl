#!/usr/bin/env bash
# Usage: bash nix/deskbox/install-spec.sh <install.sh> [--mutants]
#
# install.sh's boxd and unboxd modes (plan 1352, S4b), run against a
# HOME of its own, with systemctl and nix stubbed: nothing here touches
# this machine's units, keys or store. The builder key starts forced to
# deskbox.sh, as `install.sh gate` leaves it, beside two other keys.
#
#   boxd     the builder key's line, and only that line, is forced to the
#            out-link's burl-boxd; the stat drop-in is the repo's; the user
#            manager is reloaded and the stat unit restarted; Paul's root
#            step is printed.
#   unboxd   every file is byte-identical to before boxd, but the backups
#            the two modes leave and the out-link.
#   refused  a key that is not ed25519, a build that leaves no burl-boxd,
#            and unboxd with no deskbox.sh to go back to: exit 1, and no
#            file changes.
#
# With --mutants, each rule of install.sh is broken in a copy, one at a
# time, and the spec must fail against every copy, after passing against
# the unmutated one.
set -uo pipefail
INSTALL=$(cd "$(dirname "${1:?install.sh}")" && pwd)/$(basename "$1")
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

spec() { # <install.sh> -> 0 if every case holds; prints a line per case
  local inst=$1 h=$T/h stub=$T/stub failed=0 key
  rm -rf "$h" "$stub"; mkdir -p "$h/.ssh" "$h/.local/share/burl-deskbox" "$h/.local/state/burl-deskbox" "$h/.config/systemd/user" "$stub"
  key="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBUILDERKEYBUILDERKEYBUILDERKEYBUILDERKEYBUI laptop"
  echo "$key" >"$T/builder.pub"
  echo "ssh-rsa AAAAB3NzaOTHERONE other@x" >"$T/rsa.pub"
  printf '%s\n%s\n%s\n' "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOTHERKEYONEOTHERKEYONEOTHERKEYONEOTHERKEYO paul@laptop" \
    "command=\"$h/.local/share/burl-deskbox/deskbox.sh\",restrict $key" \
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOTHERKEYTWOOTHERKEYTWOOTHERKEYTWOOTHERKEYT paul@phone" >"$h/.ssh/authorized_keys"
  chmod 600 "$h/.ssh/authorized_keys"
  printf '#!/bin/bash\n# the deskbox.sh already on the desktop\n' >"$h/.local/share/burl-deskbox/deskbox.sh"
  chmod 755 "$h/.local/share/burl-deskbox/deskbox.sh"
  echo "[Unit]" >"$h/.config/systemd/user/burl-kwike-stat.service"
  printf '#!/bin/sh\necho "systemctl $*" >>"%s/calls"\n' "$T" >"$stub/systemctl"
  # nix build --out-link <link> ...: the link, with a burl-boxd in it,
  # unless NOBOXD, a build that leaves none.
  printf '#!/bin/sh\necho "nix $*" >>"%s/calls"\nwhile [ $# -gt 0 ]; do [ "$1" = --out-link ] && l=$2; shift; done\n[ -n "${NOBOXD:-}" ] && exit 0\nmkdir -p "$l/bin"; printf "#!/bin/sh\\n" >"$l/bin/burl-boxd"; chmod 755 "$l/bin/burl-boxd"\n' "$T" >"$stub/nix"
  chmod +x "$stub/"*
  run() { env HOME="$h" PATH="$stub:$PATH" NIX="$stub/nix" NOBOXD="${NOBOXD:-}" bash "$inst" "$@" >"$T/out" 2>&1; }
  snap() { (cd "$h" && find . -type f ! -name '*.bak-burl-deskbox*' ! -path './.local/state/burl-deskbox/boxd/*' -print0 | sort -z | xargs -0 sha256sum; find . -type d ! -path './.local/state/burl-deskbox/boxd*' | sort) ; }
  ok() { echo "ok: $1"; }
  bad() { echo "FAIL: $1: $2"; failed=1; }

  local before after ak boxd=$h/.local/state/burl-deskbox/boxd/bin/burl-boxd
  local dropin=$h/.config/systemd/user/burl-kwike-stat.service.d/boxd.conf
  local repo; repo=$(cd "$(dirname "$inst")/../.." && pwd)
  before=$(snap); : >"$T/calls"

  # --- refused, and nothing changes
  run boxd "$T/rsa.pub"; local rc=$?
  if [ "$rc" = 1 ] && [ "$(snap)" = "$before" ]; then ok "boxd with a key that is not ed25519: refused, nothing changed"; else bad "boxd, an rsa key" "rc $rc, changed: $(diff <(echo "$before") <(snap) | head -3 | tr '\n' ' ')"; fi
  # A key file of two lines: the second would be appended as a key of its
  # own, unrestricted. One with an empty or short body would match, and
  # remove, every other key.
  printf '%s\n%s\n' "$key" "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAISECONDKEYSECONDKEY other" >"$T/two-line.pub"
  echo "ssh-ed25519 " >"$T/empty-body.pub"
  echo "ssh-ed25519 AAAA" >"$T/short-body.pub"
  # Every ed25519 body starts with these 25 characters: alone, they match
  # every ed25519 line. The fixture's other keys are ed25519 too.
  echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI" >"$T/prefix-body.pub"
  echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA laptop" >"$T/prefixplus-body.pub"
  local f
  for f in two-line empty-body short-body prefix-body prefixplus-body; do
    run boxd "$T/$f.pub"; rc=$?
    if [ "$rc" = 1 ] && [ "$(snap)" = "$before" ]; then ok "boxd with a $f key file: refused, nothing changed"; else bad "boxd, a $f key file" "rc $rc, changed: $(diff <(echo "$before") <(snap) | head -3 | tr '\n' ' ')"; fi
  done
  NOBOXD=1 run boxd "$T/builder.pub"; rc=$?
  if [ "$rc" = 1 ] && cmp -s <(snap) <(echo "$before") && grep -q 'no .*burl-boxd after the build' "$T/out"; then ok "a build that leaves no burl-boxd: refused, the key untouched"; else bad "boxd, no burl-boxd" "rc $rc: $(tail -1 "$T/out")"; fi

  # --- boxd
  : >"$T/calls"
  run boxd "$T/builder.pub"; rc=$?
  ak=$h/.ssh/authorized_keys
  if [ "$rc" != 0 ]; then bad "boxd" "rc $rc: $(tail -3 "$T/out" | tr '\n' ' ')"; fi
  if grep -qxF "command=\"$boxd\",restrict $key" "$ak" && [ "$(grep -cF "AAAAC3NzaC1lZDI1NTE5AAAAIBUILDER" "$ak")" = 1 ]; then ok "boxd: the builder key is forced to the out-link's burl-boxd, once"; else bad "boxd: the key's line" "$(cat "$ak")"; fi
  if [ "$(grep -vF BUILDERKEY "$ak")" = "$(printf '%s\n%s' "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOTHERKEYONEOTHERKEYONEOTHERKEYONEOTHERKEYO paul@laptop" "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOTHERKEYTWOOTHERKEYTWOOTHERKEYTWOOTHERKEYT paul@phone")" ]; then ok "boxd: every other key is unchanged, in order"; else bad "boxd: the other keys" "$(cat "$ak")"; fi
  if cmp -s "$dropin" "$repo/nix/deskbox/units/burl-kwike-stat.service.d/boxd.conf"; then ok "boxd: the stat drop-in is the repo's"; else bad "boxd: the stat drop-in" "missing or different"; fi
  if grep -qx 'systemctl --user daemon-reload' "$T/calls" && grep -qx 'systemctl --user restart burl-kwike-stat.service' "$T/calls"; then ok "boxd: the user manager reloaded, the stat unit restarted"; else bad "boxd: systemctl" "$(tr '\n' ';' <"$T/calls")"; fi
  if grep -q "sudo install -m 755 $boxd /usr/local/sbin/burl-boxd" "$T/out" && grep -q 'burl-deskbox-idle.service.d/boxd.conf' "$T/out"; then ok "boxd: Paul's root step is printed"; else bad "boxd: the root step" "not printed"; fi

  # --- unboxd
  : >"$T/calls"
  run unboxd "$T/builder.pub"; rc=$?
  after=$(snap)
  if [ "$rc" = 0 ] && [ "$after" = "$before" ]; then ok "unboxd: every file byte-identical to before boxd"; else bad "unboxd" "rc $rc: $(diff <(echo "$before") <(echo "$after") | head -4 | tr '\n' ' ')"; fi
  if grep -qx 'systemctl --user restart burl-kwike-stat.service' "$T/calls"; then ok "unboxd: the stat unit restarted"; else bad "unboxd: systemctl" "$(tr '\n' ';' <"$T/calls")"; fi
  if grep -qF 'sudo rm /etc/systemd/system/burl-deskbox-idle.service.d/boxd.conf' "$T/out"; then ok "unboxd: Paul's root rollback is printed"; else bad "unboxd: the root rollback" "not printed"; fi

  # --- unboxd with nothing to go back to
  mv "$h/.local/share/burl-deskbox/deskbox.sh" "$T/deskbox.sh.away"
  before=$(snap)
  run unboxd "$T/builder.pub"; rc=$?
  if [ "$rc" = 1 ] && [ "$(snap)" = "$before" ]; then ok "unboxd with no deskbox.sh installed: refused, nothing changed"; else bad "unboxd, no deskbox.sh" "rc $rc"; fi
  mv "$T/deskbox.sh.away" "$h/.local/share/burl-deskbox/deskbox.sh"

  # --- gate, which shares the key's rewrite: the line stays where it was,
  # forced to deskbox.sh, and a key not there yet is added at the end.
  run boxd "$T/builder.pub" >/dev/null 2>&1
  run gate "$T/builder.pub"; rc=$?
  if [ "$rc" = 0 ] && [ "$(sed -n 2p "$h/.ssh/authorized_keys")" = "command=\"$h/.local/share/burl-deskbox/deskbox.sh\",restrict $key" ] && [ "$(grep -c . "$h/.ssh/authorized_keys")" = 3 ]; then ok "gate: the key's line forced back to deskbox.sh, in its place"; else bad "gate" "rc $rc: $(tr '\n' '|' <"$h/.ssh/authorized_keys")"; fi
  grep -vF BUILDERKEY "$h/.ssh/authorized_keys" >"$h/.ssh/ak.tmp"; mv "$h/.ssh/ak.tmp" "$h/.ssh/authorized_keys"
  run gate "$T/builder.pub"; rc=$?
  if [ "$rc" = 0 ] && [ "$(tail -n 1 "$h/.ssh/authorized_keys")" = "command=\"$h/.local/share/burl-deskbox/deskbox.sh\",restrict $key" ] && [ "$(grep -c . "$h/.ssh/authorized_keys")" = 3 ]; then ok "gate: a key not there yet is added at the end"; else bad "gate, a new key" "rc $rc: $(tr '\n' '|' <"$h/.ssh/authorized_keys")"; fi
  return $failed
}

if spec "$INSTALL"; then echo "install-spec: every case holds"; else echo "install-spec: FAILED"; exit 1; fi
[ "${2:-}" = --mutants ] || exit 0

# One mutant per rule, each in a copy of the files install.sh reads, at
# their repo paths: its units, deskbox.sh and stat.sh (gate installs them).
mutate() { # <name> <sed expression>; "control" with no expression is the copy alone
  local m=$T/m/nix/deskbox src; src=$(dirname "$INSTALL")
  rm -rf "$T/m"; mkdir -p "$m" "$T/m/nix/buildbox"
  cp -r "$src/units" "$src/deskbox.sh" "$m/"; cp "$src/../buildbox/stat.sh" "$T/m/nix/buildbox/"
  if [ "$1" = control ]; then
    cp "$INSTALL" "$m/install.sh"
    if spec "$m/install.sh" >"$T/mlog" 2>&1; then echo "ok: mutant control: the unmutated copy passes"; return 0; fi
    echo "FAIL: mutant control: the unmutated copy fails, so no mutant's red counts"; grep '^FAIL' "$T/mlog"; return 1
  fi
  sed "$2" "$INSTALL" >"$m/install.sh"
  if cmp -s "$INSTALL" "$m/install.sh"; then echo "FAIL: mutant $1 did not land"; return 1; fi
  if spec "$m/install.sh" >"$T/mlog" 2>&1; then echo "FAIL: mutant $1 SURVIVED"; return 1; fi
  echo "ok: mutant $1: red ($(grep -m1 '^FAIL' "$T/mlog" | cut -c1-80))"
}
mfailed=0
mutate control || exit 1
mutate keyonly 's/if (!done) print ENVIRON\["LINE"\]; done = 1; next/print; next/' || mfailed=1
mutate keyplace 's/{ if (!done) print ENVIRON\["LINE"\]; done = 1; next }/{ done = 1; next }/' || mfailed=1
mutate keytarget 's|force_key "\$state/boxd/bin/burl-boxd"|force_key "$share/deskbox.sh"|' || mfailed=1
mutate buildguard 's#\[ -x "\$state/boxd/bin/burl-boxd" \] ||#true ||#' || mfailed=1
mutate keycheck 's/grep -qxE .ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI\[A-Za-z0-9+\/\]{43}( \.\*)?./grep -qE "^ssh-ed25519"/' || mfailed=1
mutate keylength 's/\[A-Za-z0-9+\/\]{43}/[A-Za-z0-9+\/]+/' || mfailed=1
mutate keyoneline 's/if \[ "\$(printf .%s\\n. "\$key" | wc -l)" != 1 \]; then/if false; then/' || mfailed=1
mutate unboxdroot 's#^  sudo rm /etc/systemd/system/burl-deskbox-idle.service.d/boxd.conf .*#  (nothing printed)#' || mfailed=1
mutate dropin 's|install -D -m 644 "\$repo/nix/deskbox/units/burl-kwike-stat.service.d/boxd.conf"|install -D -m 644 "$repo/nix/deskbox/units/burl-kwike-stat.service"|' || mfailed=1
mutate restart 's/systemctl --user restart burl-kwike-stat.service/true/' || mfailed=1
mutate unboxdrm 's|rm -f "\$units/burl-kwike-stat.service.d/boxd.conf"|true|' || mfailed=1
mutate unboxdback 's|force_key "\$share/deskbox.sh" bak-burl-deskbox-unboxd|force_key "$state/boxd/bin/burl-boxd" bak-burl-deskbox-unboxd|' || mfailed=1
mutate unboxdguard 's#\[ -x "\$share/deskbox.sh" \] ||#true ||#' || mfailed=1
exit $mfailed

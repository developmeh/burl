#!/bin/sh
# burl's launcher in the non-nix Linux distributable (plan 282 slice A).
# `@bin@` is substituted per binary by `burl-dist-linux`.
#
# The binary itself already runs here: it is patchelf'd to the host's
# /lib64/ld-linux-x86-64.so.2 and finds its own libraries through
# RUNPATH, and burl-ui finds its fonts and dictionary relative to itself
# (`Burl::UI::Bundled`). What a binary cannot do for itself is set its
# own environment before it starts, and that is all this does:
#
# - SSL_CERT_FILE: nixpkgs' OpenSSL looks for the CA bundle at Debian's
#   path only; on Fedora and openSUSE it is elsewhere, and burl-backend
#   fails on a missing bundle with an unhandled exception (note 461).
# - burl-ui and burl-router only (the two GLFW windows): LC_ALL=C (the XIM/ibus fix the nix wrapper applies),
#   X11 or XWayland only in v1 (Paul, 2026-10-14), and a check for the
#   system's libGL.so.1 that names the package to install.
set -eu

self=$(readlink -f "$0")
root=$(cd "$(dirname "$self")/.." && pwd)
bin=@bin@

if [ -z "${SSL_CERT_FILE:-}" ]; then
  for f in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt \
           /etc/ssl/ca-bundle.pem /etc/ssl/cert.pem; do
    if [ -r "$f" ]; then SSL_CERT_FILE=$f; export SSL_CERT_FILE; break; fi
  done
fi

# Every library here was built by nix with its data directory compiled
# in as a /nix/store path, which on this machine does not exist. Each one
# has an environment override, and each is pointed at the host's copy
# (or, for OpenSSL's config, at an empty one we ship) only when the user
# has not set it. Found by strace in an Ubuntu 24.04 rootfs, and by
# `strings` over every ELF in the tree for the paths a run did not reach.
#   TZDIR         Crystal's zoneinfo (nixpkgs' tzdata patch puts the store first)
#   SSL_CERT_DIR  OpenSSL's hashed CA directory
#   OPENSSL_CONF  OpenSSL's config; an empty one is what a missing one meant
setdefault() { # setdefault VAR VALUE: export VALUE unless VAR is already set
  eval "[ -n \"\${$1:-}\" ]" || { eval "$1=\$2"; export "${1?}"; }
}
[ -d /usr/share/zoneinfo ] && setdefault TZDIR /usr/share/zoneinfo
for d in /etc/ssl/certs /etc/pki/tls/certs; do
  [ -d "$d" ] && { setdefault SSL_CERT_DIR "$d"; break; }
done
setdefault OPENSSL_CONF "$root/share/burl/openssl.cnf"

case "$bin" in burl-ui|burl-router) is_window=1 ;; *) is_window= ;; esac
if [ -n "$is_window" ]; then
  # libGL.so.1 first: burl-ui is linked against it (through raylib),
  # so without it the loader refuses the binary before it can answer even
  # --version -- which is what install.sh runs last (measured by burl-3a
  # on a host with no libGL: the loader's error, not this message).
  if [ -z "${BURL_SKIP_GL_CHECK:-}" ]; then
    ldconfig=$(command -v ldconfig 2>/dev/null || echo /sbin/ldconfig)
    if ! "$ldconfig" -p 2>/dev/null | grep -q 'libGL\.so\.1 '; then
      echo "burl: no system OpenGL found (burl needs libGL.so.1 from your distribution)." >&2
      echo "      Debian/Ubuntu: sudo apt install libgl1 libgl1-mesa-dri" >&2
      echo "      Fedora:        sudo dnf install mesa-libGL mesa-dri-drivers" >&2
      echo "      Arch:          sudo pacman -S mesa" >&2
      echo "      (BURL_SKIP_GL_CHECK=1 skips this check.)" >&2
      exit 1
    fi
  fi

  # A plain `--version`/`--help` needs no display; answer it without the
  # display checks below, as burl-ui itself does.
  case "${1:-}" in
    -v|--version|-h|--help) exec "$root/libexec/burl/$bin" "$@" ;;
  esac

  if [ -n "${DISPLAY:-}" ]; then
    # XWayland: keep GLFW on X11. Native Wayland is not supported in v1.
    unset WAYLAND_DISPLAY
  elif [ -n "${WAYLAND_DISPLAY:-}" ]; then
    echo "burl: this version needs X11 or XWayland, and DISPLAY is not set." >&2
    echo "      Your Wayland session has no XWayland; install it (Xwayland package) or start burl under X11." >&2
    exit 1
  fi

  LC_ALL=C
  export LC_ALL
  # libX11's locale tables, and libXcursor's theme search path (nixpkgs
  # compiles in only its own store path, so themed cursors went missing).
  [ -d /usr/share/X11/locale ] && setdefault XLOCALEDIR /usr/share/X11/locale
  setdefault XCURSOR_PATH "${XDG_DATA_HOME:-$HOME/.local/share}/icons:$HOME/.icons:/usr/share/icons:/usr/share/pixmaps"
fi

exec "$root/libexec/burl/$bin" "$@"

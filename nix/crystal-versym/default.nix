# VERSYM: `crystal`, wrapped so that every program it links on Linux is
# linked with `-Wl,--no-export-dynamic`.
#
# Why. Crystal links every executable with `-rdynamic` (compiler.cr adds it
# after any `--link-flags`), so every symbol lands in `.dynsym`. Crystal's
# mangled names contain `@` (`*Slice(T)@Slice(T)#[]?<Int32, Int32>:...`),
# and GNU ld reads `name@VER` in an exported symbol as a symbol version:
# each distinct `VER` becomes an entry in `.gnu.version_d`. The versym
# index that ties a symbol to its version is 15 bits; bit 15 is HIDDEN.
# Once the definitions pass 32767, the libraries' own versions (glibc's)
# are numbered past it too, the loader reads index & 0x7fff, and it asks
# for `mlock` at "version Slice(T)#[]?<Int32, Int32>:...". The binary
# links and then dies at load (exit 127).
#
# Measured 2026-11-19 on S2 of REVIEW 1522 (plan 369), the first lane to
# push burl-ui-spec past the wall: 32816 definitions, mlock@GLIBC_2.2.5 at
# versym 32817 = 0x8031, read as HIDDEN + 49, and definition 49 is exactly
# the name the loader printed. burl-identity's LINK hit it the same day.
#
# What the flag costs. Nothing that needs `.dynsym` from our executables:
# - Backtraces: Crystal names a frame from DWARF first
#   (exception/call_stack.cr, `decode_function_name`) and only falls back
#   to `dladdr`, which reads `.dynsym`, when the program has no debug info.
#   Measured 2026-11-19 on a raise-and-rescue probe: debug info and no
#   export names the method; `--no-debug` loses the name whether or not the
#   symbols are exported. So `--no-debug` builds gain nothing from the
#   export and are linked the same way as the rest.
# - `LibC.dlsym(RTLD_DEFAULT, "IsCursorOnScreen")` (app_tree_tooltip.cr)
#   finds raylib's symbol in libraylib.so's own exports, not ours.
# - A shared library (`-shared`) exports by definition and is unaffected
#   by this flag; `--cross-compile` does not link, so it is left alone too.
#
# One place rather than a flag per derivation: this is `pkgs.crystal` for
# the whole flake (flake.nix's overlay), so every `crystal build`,
# `crystal spec` and `crystal run` here, in a check, a package or the dev
# shell, gets it, and a new binary cannot be added without it.
# `checks.burl-versym-guard` is what notices if that ever stops being true.
{ lib, stdenv, runCommand, bash, crystal }:
if !stdenv.hostPlatform.isLinux then crystal else
runCommand "crystal-${crystal.version}" {
  inherit (crystal) version meta;
  passthru = crystal.passthru // { unwrapped = crystal; inherit (crystal) lib bin; };
} ''
  mkdir -p $out/bin
  for entry in ${crystal}/*; do
    name=$(basename "$entry")
    [ "$name" = bin ] || ln -s "$entry" "$out/$name"
  done
  for tool in ${crystal}/bin/*; do
    [ "$(basename "$tool")" = crystal ] || ln -s "$tool" "$out/bin/"
  done
  cat > $out/bin/crystal <<'EOF'
  #!${bash}/bin/bash
  # VERSYM (nix/crystal-versym/default.nix): link without exporting every
  # symbol. Only `build`, `spec` and `run` link, and a cross-compile does
  # not.
  real=${crystal}/bin/crystal
  case "''${1-}" in
    build|spec|run) ;;
    *) exec "$real" "$@" ;;
  esac
  for arg in "$@"; do
    case "$arg" in
      --cross-compile) exec "$real" "$@" ;;
    esac
  done
  exec "$real" "$1" --link-flags=-Wl,--no-export-dynamic "''${@:2}"
  EOF
  chmod 755 $out/bin/crystal
''

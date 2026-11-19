# VERSYM: the guard for nix/crystal-versym/default.nix (which says why).
#
# checks.burl-versym-guard counts `.gnu.version_d` definitions in every
# Crystal executable this flake ships or tests as a binary, and fails any
# above LIMIT, naming it and its count -- so the next binary to approach
# ELF's 15-bit versym wall is a red check with its reason, not a garbled
# "undefined symbol: mlock, version <a Crystal method>" at load.
#
# Two controls first, on a program small enough to build here in seconds:
# 1. linked by the UNWRAPPED compiler it has definitions (> 0), so this
#    count sees what the wall is made of -- a count that read 0 for every
#    binary would otherwise pass for the wrong reason;
# 2. linked by `pkgs.crystal` (the wrapper) it has none, so the wrapper is
#    in force on this flake's compiler.
#
# burl-ui-spec and burl-backend-spec are not packaged binaries (`crystal
# spec` builds and runs a temporary one), so they are not counted here;
# control 2 is what covers them, since they link through the same wrapper.
{ ... }:
{
  perSystem = { config, pkgs, lib, ... }:
    let
      limit = 30000;
      counted = lib.filter (n: config.packages ? ${n}) [
        "burl-ui" "burl-backend" "burl-mcp" "backend-spec-binary"
        "raylib-widgets-spec-binary" "todotxt-spec-binary" "pglite-embed-spec-binary"
      ];
      probe = pkgs.writeText "versym-probe.cr" ''
        # Generic instantiations give Crystal's mangled `Owner@Type#...`
        # names, each of which GNU ld makes a version definition when the
        # symbol is exported.
        words = [1, 2, 3].map(&.to_s) + {"a" => 1}.keys
        puts words.join(",")
      '';
    in
    {
      checks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux { burl-versym-guard = pkgs.runCommand "burl-versym-guard" {
        nativeBuildInputs = [ pkgs.crystal pkgs.binutils ];
      } ''
        export HOME=$TMPDIR
        defs() {
          n=$(readelf -V -W "$1" 2>/dev/null \
            | sed -n "s/^Version definition section '.gnu.version_d' contains \([0-9]*\) entries:/\1/p")
          echo "''${n:-0}"
        }
        cp ${probe} probe.cr

        ${pkgs.crystal.unwrapped}/bin/crystal build probe.cr -o probe-unwrapped
        crystal build probe.cr -o probe-wrapped
        [ "$(./probe-wrapped)" = "1,2,3,a" ] || { echo "the wrapped probe does not run" >&2; exit 1; }
        raw=$(defs probe-unwrapped); wrapped=$(defs probe-wrapped)
        echo "control: probe has $raw version definitions unwrapped, $wrapped wrapped"
        if [ "$raw" -eq 0 ]; then
          echo "FAIL control 1: the unwrapped probe has no version definitions, so this count cannot see the wall" >&2
          exit 1
        fi
        if [ "$wrapped" -ne 0 ]; then
          echo "FAIL control 2: pkgs.crystal still exports every symbol ($wrapped definitions); nix/crystal-versym is not in force" >&2
          exit 1
        fi

        failed=0
        ${lib.concatMapStrings (n: ''
          for b in $(find -L ${config.packages.${n}} -type f -perm -u+x); do
            head -c4 "$b" | grep -q ELF || continue
            d=$(defs "$b")
            echo "${n} ''${b#${config.packages.${n}}/}: $d version definitions (limit ${toString limit}, wall 32767)"
            if [ "$d" -gt ${toString limit} ]; then
              echo "FAIL ${n}: $d version definitions, over ${toString limit}" >&2
              failed=1
            fi
          done
        '') counted}
        [ "$failed" -eq 0 ] || exit 1
        touch $out
      ''; };
    };
}

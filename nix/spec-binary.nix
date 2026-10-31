# One spec binary per suite, compiled once and run twice: the suite's
# own spec check runs it plainly, and checks.burl-coverage runs it under
# kcov. A second compile is the largest avoidable cost in a check: the
# backend one alone peaks at about 5 GiB (plan 281, CHECKMEM fix 2,
# measured 2026-10-30).
#
# The binary is built from a generated entry that requires every
# `*_spec.cr` under `spec/`, which is the set `crystal spec` compiles, so
# a spec check still runs every example and still means "every example
# passed".
{ pkgs, lib }:
rec {
  # A suite's source, rooted at the repository, so the suite sits at
  # `$NIX_BUILD_TOP/source/<dir>` in every derivation that unpacks it.
  # The binary records that directory: its `__DIR__` paths and its line
  # tables name it, so it must run from exactly there.
  suiteSrc = { dir, files }: lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions (map (f: ../. + "/${dir}/${f}") files);
  };

  mkSpecBinary = { dir, src, buildInputs ? [ ], preBuild ? "" }:
    pkgs.stdenv.mkDerivation {
      name = "${dir}-spec-binary";
      inherit src buildInputs;
      nativeBuildInputs = [ pkgs.crystal ];
      buildPhase = ''
        export HOME=$TMPDIR
        cd ${dir}
        ${preBuild}
        find spec -name '*_spec.cr' | sort \
          | sed 's|^|require "./|; s|$|"|' > spec_binary_entry.cr
        # Crystal's default debug level, line tables only, is what kcov
        # reads. -no-pie: see nix/coverage/flake-module.nix's header.
        crystal build --link-flags=-no-pie spec_binary_entry.cr -o spec-binary
      '';
      installPhase = ''
        mkdir -p $out/bin
        cp spec-binary $out/bin/
        printf '%s\n' "$PWD" > $out/compiled-in
      '';
      # Stripping would remove the line tables kcov reads.
      dontStrip = true;
      # What a runner needs to unpack the suite where the binary expects.
      passthru = { inherit dir src; };
    };

  # Shell that refuses to go on unless the working directory is the one
  # the binary was compiled in. Run anywhere else, the binary's fixtures
  # and kcov's source paths would point at a directory that is not there.
  enterCompiledDir = bin: ''
    want="$(cat ${bin}/compiled-in)"
    if [ "$PWD" != "$want" ]; then
      echo "spec binary was compiled in $want but is being run from $PWD." >&2
      echo "Its __DIR__ paths and line tables name the first; unpack the" >&2
      echo "suite source at the same path (see nix/spec-binary.nix)." >&2
      exit 1
    fi
  '';

  # A suite's spec check: the binary's own source, unpacked at the same
  # path, with the binary run in it. The source is taken from the binary
  # rather than passed in, so a check cannot run one tree's binary over
  # another tree's fixtures.
  #
  # Linux only. The shared path depends on the sandbox giving every
  # derivation the same $NIX_BUILD_TOP (/build); darwin has no such
  # sandbox and names each build directory after its derivation, so the
  # guard would refuse every run. There the check compiles with
  # `crystal spec` as before, and nothing needs the shared binary,
  # because burl-coverage is Linux only. A Linux machine with
  # `sandbox = false` has darwin's shape; the guard refuses there too.
  mkSpecCheck = { name, dir, bin, nativeBuildInputs ? [ ], buildInputs ? [ ], preBuild ? "", env ? { } }:
    pkgs.stdenv.mkDerivation ({
      inherit name buildInputs;
      inherit (bin) src;
      nativeBuildInputs = [ pkgs.crystal ] ++ nativeBuildInputs;
      buildPhase = ''
        export HOME=$TMPDIR
        cd ${dir}
        ${preBuild}
      '' + (if pkgs.stdenv.hostPlatform.isLinux then ''
        ${enterCompiledDir bin}
        ${bin}/bin/spec-binary --no-color
      '' else ''
        crystal spec --no-color
      '');
      installPhase = "touch $out";
    } // env);
}

# Spike: genuinely embedded Postgres via ElectricSQL's PGlite WASM build,
# hosted in-process from Crystal via wasmer-crystal. Research track, same
# relationship to the rest of the repo as db/ has — not wired into
# backend/'s actual Postgres connection (ADR-0005/0008, an app-managed
# stock server) unless/until this proves out. See ADR-0009.
{ ... }:
{
  perSystem = { config, pkgs, lib, ... }:
    let
      specBinary = import ../nix/spec-binary.nix { inherit pkgs lib; };
      # ElectricSQL's actual shipped, working WASM artifact — not something
      # built here (that would need emsdk; see db/README.md's own "What this
      # is not"). Pinned by content hash, not by trusting unpkg to keep
      # serving the same bytes for this version forever.
      pglite-wasm = pkgs.fetchurl {
        url = "https://unpkg.com/@electric-sql/pglite@0.5.4/dist/pglite.wasm";
        hash = "sha256-ogo34uswVTrkT3KAAfDq0bMs3NU6sh+B+iEXspR+9Zk=";
      };
      # The Emscripten filesystem image: the Postgres *installation* tree
      # (/pglite/{bin,lib,share,icu} plus /home/postgres/.pgpass) that both
      # WASM modules expect to find already mounted. 699 files concatenated
      # with no framing of their own — the offsets live in index.js, which is
      # what pglite-fs-manifest below extracts.
      #
      # Note this is the read-only *install*, not the database. The database
      # is what initdb writes to /pglite/data, and that is what becomes a
      # .burl file (ADR-0010).
      pglite-data = pkgs.fetchurl {
        url = "https://unpkg.com/@electric-sql/pglite@0.5.4/dist/pglite.data";
        hash = "sha256-45lDwkXsMsNu2JvVAAIpyPOHSYPbk7cIHZSRVarvrr8=";
      };
      # initdb is a *separate* WASM module, not `main()` inside pglite.wasm —
      # easy to assume otherwise, since pglite.wasm does export
      # __main_argc_argv (that one is `postgres --single`). It is an
      # independent main module: 50 imports, all of them the same host
      # syscalls pglite.wasm needs, and not one Postgres symbol. PGlite's JS
      # gives it its own Emscripten instance and PROXYFS-mounts /pglite from
      # the main module's filesystem; hosting from Crystal, one VFS just
      # serves both and the proxying disappears.
      initdb-wasm = pkgs.fetchurl {
        url = "https://unpkg.com/@electric-sql/pglite@0.5.4/dist/initdb.wasm";
        hash = "sha256-qhNP3lyWcz/5q5ZE9AnZM3rns/QqZpFKTa0r7sA4JN8=";
      };
      # ElectricSQL's Emscripten loader for the same pglite.wasm. Not built
      # or shipped — reference material, and the authoritative source for
      # every value the host has to supply that is *not* recorded in the
      # module itself: GLOBAL_BASE (1024), STACK_SIZE (8 MiB), the initial
      # memory and table sizes, the startup call order, and the JS
      # implementation of all ~60 syscalls behind pglite.wasm's imports
      # (HANDOFF.md B2/B3). Pinned so those stay checkable against the exact
      # build pglite.wasm came from.
      #   nix build .#pglite-js  →  grep the result for __memory_base etc.
      pglite-js = pkgs.fetchurl {
        url = "https://unpkg.com/@electric-sql/pglite@0.5.4/dist/index.js";
        hash = "sha256-00ZwjbuKZ+ax4nrnGHsxcsPFHCP9/oIMmh4/XG+OFw8=";
      };
      # `shards install` needs network access, which a nix build sandbox
      # denies — the same gap HANDOFF.md already flags for packages.burl-ui
      # (raylib-cr). Vendored here by hand instead of via shards.lock, pinned
      # to the exact commit v0.2.3 (what `shards install` itself resolved to
      # outside the sandbox) resolves to.
      wasmer-crystal-src = pkgs.fetchFromGitHub {
        owner = "naqvis";
        repo = "wasmer-crystal";
        rev = "258ddd2345c1725aca537c3f56de9f6e2ffc8f17"; # v0.2.3
        hash = "sha256-3PAK+rn20iM0ok71d/DOGE+YVc+tfRtpEtRHA/hK3KA=";
      };

      # pglite.data is a bare concatenation of 699 files with no index in it;
      # the index is an Emscripten file_packager manifest inlined into
      # index.js. Extracted here rather than checked in, so it can never drift
      # from the pinned pglite.data it describes — a wrong offset would show
      # up as a corrupt Postgres install, not as an error.
      #
      # Output is TSV (`path<TAB>start<TAB>end`, byte offsets, end-exclusive)
      # rather than JSON: it is machine-generated and read by exactly one
      # 3-line parser, so the framing may as well be trivial.
      pglite-fs-manifest = pkgs.runCommand "pglite-fs-manifest.tsv"
        { nativeBuildInputs = [ pkgs.python3 ]; } ''
        python3 - "${pglite-js}" "$out" <<'EOF'
        import re, sys
        js = open(sys.argv[1], encoding="utf-8").read()
        entries = re.findall(r'\{filename:"([^"]+)",start:(\d+),end:(\d+)\}', js)
        if not entries:
            sys.exit("no file_packager manifest found in index.js — did PGlite change how it ships pglite.data?")
        total = max(int(e) for _, _, e in entries)
        with open(sys.argv[2], "w", encoding="utf-8") as out:
            out.write(f"# generated from @electric-sql/pglite dist/index.js\n")
            out.write(f"# {len(entries)} files, {total} bytes; path<TAB>start<TAB>end\n")
            for path, start, end in entries:
                out.write(f"{path}\t{start}\t{end}\n")
        EOF
      '';
    in
    {
      # mkShell, not mkShellNoCC — see backend/flake-module.nix's comment on
      # the same bug (no compiler in the shell falls through to the host's
      # /usr/bin/ld, which mismatches glibc against anything nix-built).
      devShells.pglite-embed = pkgs.mkShell {
        # A per-worktree CRYSTAL_CACHE_DIR, as `just` exports (plan 281, 121).
        shellHook = builtins.readFile ../nix/crystal-cache-hook.sh;
        packages = with pkgs; [ crystal shards wasmer wabt ];
        WASMER_DIR = pkgs.wasmer;
        LIBRARY_PATH = "${pkgs.wasmer}/lib";
        C_INCLUDE_PATH = "${pkgs.wasmer}/include";
        LD_LIBRARY_PATH = "${pkgs.wasmer}/lib";
      };

      packages.pglite-wasm = pglite-wasm;
      packages.pglite-data = pglite-data;
      packages.initdb-wasm = initdb-wasm;
      packages.pglite-js = pglite-js;

      packages.pglite-fs-manifest = pglite-fs-manifest;

      # The repo's first automated tests. Wired in as a flake *check*, not
      # just a package, so `nix flake check` runs them — HANDOFF.md F1/F2
      # note that "verified this session" decays silently without that.
      #
      # No wasmer here: nothing under test links against it. The VFS, the tar
      # writer and the .burl format are all plain Crystal, which is what makes
      # them cheap to test — the parts that need a WASM instance are the parts
      # `pglite-embed-spike` covers instead.
      #
      # gnutar is a real dependency of the suite: one spec proves a .burl file
      # is an ordinary archive by making GNU tar list and extract it.
      #
      # Compiled once and also run under kcov by checks.burl-coverage
      # (nix/spec-binary.nix).
      packages.pglite-embed-spec-binary = specBinary.mkSpecBinary {
        dir = "pglite-embed";
        src = specBinary.suiteSrc { dir = "pglite-embed"; files = [ "src" "spec" "shard.yml" ]; };
      };
      checks.pglite-embed-spec = specBinary.mkSpecCheck {
        name = "pglite-embed-spec";
        dir = "pglite-embed";
        bin = config.packages.pglite-embed-spec-binary;
        nativeBuildInputs = [ pkgs.gnutar ];
        env = {
          PGLITE_DATA_PATH = pglite-data;
          PGLITE_FS_MANIFEST_PATH = pglite-fs-manifest;
        };
      };

      # Builds and runs against the pinned pglite.wasm, proving the
      # instantiation and startup results reproducibly rather than relying on
      # a local /tmp spike. `nix run .#pglite-embed-spike`; exits non-zero if
      # any of its own checks fail.
      packages.pglite-embed-spike = pkgs.stdenv.mkDerivation {
        pname = "pglite-embed-spike";
        version = "0.1.0";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.makeWrapper ];
        LIBRARY_PATH = "${pkgs.wasmer}/lib";
        C_INCLUDE_PATH = "${pkgs.wasmer}/include";
        WASMER_DIR = pkgs.wasmer;
        buildPhase = ''
          mkdir -p lib/wasmer
          cp -r ${wasmer-crystal-src}/. lib/wasmer/
          # Deliberately not --release. Crystal hands LLVM the whole program
          # as one module, and optimising this one needs several GB — enough
          # to wedge a developer machine. This binary exists to prove things
          # work, not to be fast; the WASM inside it is compiled by wasmer
          # either way.
          crystal build src/pglite_embed.cr -o pglite-embed-spike
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp pglite-embed-spike $out/bin/
          wrapProgram $out/bin/pglite-embed-spike \
            --prefix LD_LIBRARY_PATH : ${pkgs.wasmer}/lib \
            --set PGLITE_WASM_PATH ${pglite-wasm} \
            --set INITDB_WASM_PATH ${initdb-wasm} \
            --set PGLITE_DATA_PATH ${pglite-data} \
            --set PGLITE_FS_MANIFEST_PATH ${pglite-fs-manifest}
        '';
      };
    };
}

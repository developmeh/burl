# Backend: Crystal service/library talking to SQLite (ADR-0011). Storage
# used to be Postgres (see git history / ADR-0004/0005/0008/0009/0010 for
# that whole arc); SQLite is a linked C library, not a server, so there is
# no postmaster to start/stop and no binaries to wrap onto PATH any more.
#
# `crystal-sqlite3` is vendored by hand, the same way
# pglite-embed/flake-module.nix vendors wasmer-crystal: `shards install`
# needs network access, which a nix build sandbox denies. Pinned to the
# exact commits `shards install` itself resolved to outside the sandbox
# (backend/shard.lock records the same versions) — re-verify both if
# shard.yml's version constraints ever change.
{ ... }:
{
  perSystem = { pkgs, lib, burlVersion, ... }:
    let
      # Ticket #168, the same narrowing ui/flake-module.nix explains at
      # length: `src = ./.` hashed the whole shard, so editing anything
      # under `spec/` or a `db/*_bench.cr` rebuilt every binary here to
      # produce identical bytes.
      #
      # `lib/` is absent for the reason it is absent there --
      # `backend/.gitignore` keeps a local `shards install` out of the
      # flake source, and `vendorShards` below rebuilds it in the sandbox.
      narrowSrc = paths: lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions paths;
      };
      # `db/schema.sql` is a compile-time input, not a data file:
      # `Burl::Database` bakes it into the binary with
      # `{{ read_file(...) }}` so a packaged binary does not need it on
      # disk. The rest of `db/` is benchmarks and reference SQL that
      # nothing compiled here opens.
      backendCode = [ ./src ./shard.yml ./shard.lock ./db/schema.sql ];

      # todotxt (#280), the one `path:` dependency backend/ has. Narrowed
      # like everything else here: `${../todotxt}` would hash that
      # shard's `spec/` too, so editing its corpus would relink both
      # binaries to produce identical bytes -- #168's bug, one directory
      # over.
      #
      # Copied in rather than resolved through `path:`, because
      # `narrowSrc` roots the sandbox source at `./.` and `../todotxt`
      # is outside it. That is the same treatment ui/ gives *its* path
      # deps and is not a workaround: a nix build has no working tree to
      # walk up out of.
      todotxtSrc = lib.fileset.toSource {
        root = ../todotxt;
        fileset = lib.fileset.unions [
          ../todotxt/src
          ../todotxt/shard.yml
        ];
      };
      crystal-db-src = pkgs.fetchFromGitHub {
        owner = "crystal-lang";
        repo = "crystal-db";
        rev = "9fff44dd1f61446f9aaffafbb50c4118fe92a3dc"; # v0.14.0
        hash = "sha256-qGSeIE7LiQOosk0iGFIMCM16TFJUVC29F+/9pYp2x+g=";
      };
      crystal-sqlite3-src = pkgs.fetchFromGitHub {
        owner = "crystal-lang";
        repo = "crystal-sqlite3";
        rev = "271a1314a6c64e6c3d98942a39bf1b3e8326b190"; # v0.23.0
        hash = "sha256-Tg3E99bFKI3dgBfWdz2x6rGgyweB9KE/bGGVnAJvrqk=";
      };
      # Crystal bindings to GitHub's cmark-gfm, for `Burl::HtmlExport`
      # (D8, ticket #6 — markdown note bodies rendered to HTML). Pinned
      # to the same v0.1.3 commit ui/flake-module.nix uses, because it
      # is the same shard: `ui/` depends on it for the on-screen
      # structural view and `backend/` for the export, and
      # src/burl/html_export.cr's header explains why that is a shared
      # *library* rather than a shared burl module.
      #
      # Same two-step as over in ui/: the shard's `postinstall` git-
      # clones and cmake-builds cmark-gfm, which a nix sandbox cannot
      # do, and the binding's `@[Link(ldflags: ".../ext/libcmark-gfm*.a")]`
      # wants exactly those archives to exist — so nixpkgs' prebuilt
      # ones are dropped into the path the binding names.
      cmark-gfm-src = pkgs.fetchFromGitHub {
        owner = "amauryt";
        repo = "cr-cmark-gfm";
        rev = "a1dddcf35252c82b2fe55239ab198ad8239e8a33"; # v0.1.3
        hash = "sha256-wu1xc3awPT7rZy5SxCNBMoqFBDnu/178QJ4khwPgHac=";
      };
      vendorShards = ''
        mkdir -p lib/db lib/sqlite3 lib/cmark lib/todotxt
        cp -r ${crystal-db-src}/. lib/db/
        cp -r ${crystal-sqlite3-src}/. lib/sqlite3/
        cp -r ${cmark-gfm-src}/. lib/cmark/
        cp -r ${todotxtSrc}/. lib/todotxt/
        chmod -R u+w lib/cmark
        mkdir -p lib/cmark/ext
        cp ${pkgs.cmark-gfm}/lib/libcmark-gfm.a lib/cmark/ext/
        cp ${pkgs.cmark-gfm}/lib/libcmark-gfm-extensions.a lib/cmark/ext/
      '';
    in
    {
      # mkShell, not mkShellNoCC: a shell with no compiler falls through to
      # the host's /usr/bin/cc, which silently mismatches glibc versions
      # against anything here that links against a nix-built .so — the same
      # bug found and fixed in ui/flake-module.nix earlier.
      devShells.backend = pkgs.mkShell {
        packages = with pkgs; [ crystal shards sqlite cmark-gfm ];
      };

      # The backend's specs, run hermetically — added when D8 (ticket #6)
      # gave `backend/` its first vendored dependency that a plain
      # `crystal spec` in a checkout cannot resolve on its own.
      #
      # There was no check here before that, and it had not mattered:
      # `crystal spec` in `backend/` worked outside nix (CLAUDE.md says
      # so), so the specs did run, just never automatically. The cmark
      # dependency ends that — the shard's `postinstall` git-clones and
      # cmake-builds cmark-gfm, `cmake` is not on this host, and
      # `crystal spec` in the checkout now fails at `require "cmark"`.
      # Without this derivation the backend's specs would have had no
      # home at all: unrunnable locally without hand-vendoring, and
      # invisible to `nix flake check`, which is exactly how a suite
      # quietly stops being run.
      #
      # Same `vendorShards` the package build uses, so the specs and the
      # binary see identical dependency trees rather than two
      # separately-maintained lists.
      checks.burl-backend-spec = pkgs.stdenv.mkDerivation {
        name = "burl-backend-spec";
        # The one derivation here that genuinely needs `spec/`, including
        # `spec/fixtures/schema_v0.sql` -- migrate_spec.cr bakes that in
        # with `{{ read_file(...) }}` the same way database.cr does with
        # the live schema.
        src = narrowSrc (backendCode ++ [ ./spec ]);
        nativeBuildInputs = [ pkgs.crystal ];
        buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
        buildPhase = ''
          export HOME=$TMPDIR
          ${vendorShards}
          crystal spec --no-color
        '';
        installPhase = "touch $out";
      };

      # The MCP server (ticket #28, ADR-0015). Its own derivation rather
      # than a second binary out of `packages.burl-backend`, because the
      # two have nothing to do with each other operationally: this one is
      # what a person points an MCP client's `.mcp.json` at, and wants a
      # store path that does not move when an unrelated CLI stub changes.
      #
      # Same `vendorShards` as below, so both binaries and the spec suite
      # see one dependency tree rather than three separately-maintained
      # ones. No wrapper and no `makeWrapper`: unlike `packages.burl-ui`
      # this links no GL, opens no window, and reads no font -- the whole
      # of its environment is a `.burl` path in argv and two pipes.
      packages.burl-mcp = pkgs.stdenv.mkDerivation {
        pname = "burl-mcp";
        version = burlVersion;
        src = narrowSrc backendCode;
        nativeBuildInputs = [ pkgs.crystal ];
        buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
        buildPhase = ''
          ${vendorShards}
          # Read by `{{ env("BURL_VERSION") }}` in burl/version.cr, the
          # same compile-time arrangement `ui/flake-module.nix` uses --
          # so `initialize`'s `serverInfo.version` reports the build that
          # produced it rather than the hardcoded "0.1.0" it used to.
          export BURL_VERSION=${burlVersion}
          crystal build src/mcp.cr -o burl-mcp --release
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp burl-mcp $out/bin/
        '';
      };

      # `crystal docs` over the storage library -- the one shard here
      # with genuine outside readers, since `burl-mcp` and `ui/` are both
      # consumers of exactly this API.
      #
      # Same `vendorShards` as the binaries and the spec suite, for the
      # reason stated on `checks.burl-backend-spec`: three separately
      # maintained dependency lists is how one of them quietly stops
      # matching. Docs need it for a duller reason than the binaries do
      # -- `crystal docs` runs real semantic analysis, so an unresolved
      # `require "cmark"` fails the build rather than producing a page
      # with a gap in it.
      #
      # No `buildInputs`: documenting links nothing. The archives
      # `vendorShards` drops into `lib/cmark/ext` are still needed,
      # because the binding's `@[Link]` names them and the compiler
      # resolves that annotation during analysis.
      packages.burl-backend-docs = pkgs.stdenv.mkDerivation {
        pname = "burl-backend-docs";
        version = burlVersion;
        src = narrowSrc backendCode;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          ${vendorShards}
          crystal docs --no-color \
            --project-name=burl-backend \
            --project-version=${burlVersion} \
            --output=generated-docs
        '';
        installPhase = ''
          mkdir -p $out
          cp -r generated-docs/. $out/
        '';
      };

      packages.burl-backend = pkgs.stdenv.mkDerivation {
        pname = "burl-backend";
        version = burlVersion;
        src = narrowSrc backendCode;
        nativeBuildInputs = [ pkgs.crystal pkgs.makeWrapper ];
        buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
        buildPhase = ''
          ${vendorShards}
          crystal build src/backend.cr -o burl-backend --release
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp burl-backend $out/bin/
        '';
      };
    };
}

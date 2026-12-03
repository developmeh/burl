# The vendored dependency tree `backend/` needs inside a nix sandbox,
# in one place because more than one derivation now wants it.
#
# It used to live in `flake-module.nix`'s `let`, which was right while
# the only readers were that file's own four derivations. `checks
# .burl-coverage` (#305) is a fifth, and it lives under `nix/` because
# it spans four shards -- so the choice was to copy these four pins
# next to it or to lift them out. `flake-module.nix` already says why
# copying is wrong, on `checks.burl-backend-spec`: "three separately
# maintained dependency lists is how one of them quietly stops
# matching". A fourth list would be that sentence coming true.
#
# `shards install` needs network access, which a nix build sandbox
# denies, so every dependency is fetched by hash and dropped into the
# `lib/` layout Crystal's require resolver expects. Pinned to the exact
# commits `shards install` itself resolved to outside the sandbox
# (`backend/shard.lock` records the same versions) -- re-verify all of
# them if `shard.yml`'s version constraints ever change.
{ pkgs, lib }:
let
  # todotxt (#280), the one `path:` dependency backend/ has. Narrowed
  # like everything else here: `${../todotxt}` would hash that shard's
  # `spec/` too, so editing its corpus would relink both binaries to
  # produce identical bytes -- #168's bug, one directory over.
  #
  # Copied in rather than resolved through `path:`, because the
  # backend's derivations root their sandbox source at `backend/` and
  # `../todotxt` is outside it. That is the same treatment ui/ gives
  # *its* path deps and is not a workaround: a nix build has no working
  # tree to walk up out of.
  todotxtSrc = lib.fileset.toSource {
    root = ../todotxt;
    fileset = lib.fileset.unions [
      ../todotxt/src
      ../todotxt/shard.yml
    ];
  };

  # burl-otel (#563), the second `path:` dependency, narrowed on
  # exactly `todotxtSrc`'s reasoning: `${../burl-otel}` would hash
  # that shard's `spec/` too, so editing an exporter spec would
  # relink both binaries to produce identical bytes -- #168's bug,
  # one directory over.
  burlOtelSrc = lib.fileset.toSource {
    root = ../burl-otel;
    fileset = lib.fileset.unions [
      ../burl-otel/src
      ../burl-otel/shard.yml
    ];
  };
  # burl-md (plan 308), the third `path:` dependency, narrowed on
  # `todotxtSrc`'s reasoning: `${../burl-md}` would hash its spec/ and
  # flake-module.nix, relinking both binaries for an edit to either.
  burlMdSrc = lib.fileset.toSource {
    root = ../burl-md;
    fileset = lib.fileset.unions [
      ../burl-md/src
      ../burl-md/shard.yml
    ];
  };
  # burl-recipe (ADR-0064), the fourth `path:` dependency, narrowed on
  # `todotxtSrc`'s reasoning.
  burlRecipeSrc = lib.fileset.toSource {
    root = ../burl-recipe;
    fileset = lib.fileset.unions [
      ../burl-recipe/src
      ../burl-recipe/shard.yml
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
  # (D8, ticket #6 -- markdown note bodies rendered to HTML). The
  # same shard `ui/` depends on for the on-screen structural view,
  # and src/burl/html_export.cr's header explains why that is a
  # shared *library* rather than a shared burl module. Its pin, and
  # the step that drops nixpkgs' prebuilt archives where the binding
  # links them, live in nix/cmark-gfm.nix.
  cmark = import ../nix/cmark-gfm.nix { inherit pkgs; };
  cmark-gfm-src = cmark.src;
  # openssl_ext (plan 420): Ed25519 for plan 411, from Paul's fork at the
  # commit `shard.yml` pins. Only `src`, `shard.yml` and the MIT `LICENSE`
  # are vendored. The licence travels with the copy, as it does for every
  # shard copied whole above (THIRD-PARTY-LICENSES.md relies on that). The
  # fork also carries specs, CI and a committed `src/openssl_ext/.DS_Store`,
  # none of which a build reads.
  openssl-ext-fork = pkgs.fetchFromGitHub {
    owner = "ninjapanzer";
    repo = "openssl_ext";
    rev = "b1581ed4cd351acc76dc714e51d12df51302c3d6"; # lane-420, on PR #22
    hash = "sha256-UT6abKMjJCMb9jnWeFbAOME+AeMU9ap0NsNs6CsYFgg=";
  };
  openssl-ext-src = pkgs.runCommand "openssl_ext-src" { } ''
    mkdir -p $out
    cp -r ${openssl-ext-fork}/src ${openssl-ext-fork}/shard.yml ${openssl-ext-fork}/LICENSE $out/
    chmod -R u+w $out
    rm -f $out/src/openssl_ext/.DS_Store
  '';
in
{
  # The fork's vendored source, for ui/flake-module.nix: burl-ui links
  # the backend, and the backend verifies signatures with it (plan 411,
  # ID1-ROOT), so ui/'s flat lib/ needs it too.
  inherit openssl-ext-src;

  # Shell, not a derivation: it runs inside whichever `buildPhase`
  # needs it, with `backend/` as the working directory. The paths are
  # all relative for that reason -- `checks.burl-coverage` runs it
  # after a `cd backend` from a repo-rooted source.
  vendorShards = ''
    mkdir -p lib/db lib/sqlite3 lib/cmark lib/todotxt lib/burl-otel lib/burl-md lib/burl-recipe lib/openssl_ext
    cp -r ${crystal-db-src}/. lib/db/
    cp -r ${crystal-sqlite3-src}/. lib/sqlite3/
    cp -r ${cmark-gfm-src}/. lib/cmark/
    cp -r ${todotxtSrc}/. lib/todotxt/
    cp -r ${burlOtelSrc}/. lib/burl-otel/
    cp -r ${burlMdSrc}/. lib/burl-md/
    cp -r ${burlRecipeSrc}/. lib/burl-recipe/
    cp -r ${openssl-ext-src}/. lib/openssl_ext/
  '' + cmark.archives;
}

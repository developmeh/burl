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
  # (D8, ticket #6 -- markdown note bodies rendered to HTML). Pinned
  # to the same v0.1.3 commit ui/flake-module.nix uses, because it
  # is the same shard: `ui/` depends on it for the on-screen
  # structural view and `backend/` for the export, and
  # src/burl/html_export.cr's header explains why that is a shared
  # *library* rather than a shared burl module.
  #
  # Same two-step as over in ui/: the shard's `postinstall` git-
  # clones and cmake-builds cmark-gfm, which a nix sandbox cannot
  # do, and the binding's `@[Link(ldflags: ".../ext/libcmark-gfm*.a")]`
  # wants exactly those archives to exist -- so nixpkgs' prebuilt
  # ones are dropped into the path the binding names.
  cmark-gfm-src = pkgs.fetchFromGitHub {
    owner = "amauryt";
    repo = "cr-cmark-gfm";
    rev = "a1dddcf35252c82b2fe55239ab198ad8239e8a33"; # v0.1.3
    hash = "sha256-wu1xc3awPT7rZy5SxCNBMoqFBDnu/178QJ4khwPgHac=";
  };
in
{
  # Shell, not a derivation: it runs inside whichever `buildPhase`
  # needs it, with `backend/` as the working directory. The paths are
  # all relative for that reason -- `checks.burl-coverage` runs it
  # after a `cd backend` from a repo-rooted source.
  vendorShards = ''
    mkdir -p lib/db lib/sqlite3 lib/cmark lib/todotxt lib/burl-otel
    cp -r ${crystal-db-src}/. lib/db/
    cp -r ${crystal-sqlite3-src}/. lib/sqlite3/
    cp -r ${cmark-gfm-src}/. lib/cmark/
    cp -r ${todotxtSrc}/. lib/todotxt/
    cp -r ${burlOtelSrc}/. lib/burl-otel/
    chmod -R u+w lib/cmark
    mkdir -p lib/cmark/ext
    cp ${pkgs.cmark-gfm}/lib/libcmark-gfm.a lib/cmark/ext/
    cp ${pkgs.cmark-gfm}/lib/libcmark-gfm-extensions.a lib/cmark/ext/
  '';
}

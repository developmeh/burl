# UI: Crystal + raylib-cr desktop shell (ADR-0003). Per ADR-0012, this
# links `backend/` in-process as a Crystal library (a `path:` shard
# dependency) rather than talking to it as a service — so this shell and
# `packages.burl-ui` need `sqlite` too, for the same reason
# `backend/flake-module.nix` does: `crystal-sqlite3` links against it.
{ ... }:
{
  perSystem = { pkgs, ... }:
    let
      # Same vendoring reason as backend/flake-module.nix: `shards install`
      # needs network access, which a nix build sandbox denies. Pinned to
      # the exact commit `shards install` itself resolved (ui/shard.lock
      # records the same version) — its declared raylib_version (6.0)
      # matches nixpkgs' raylib (also 6.0), verified by actually linking
      # and running a build against it (not assumed — this devShell used
      # to carry a note that this was unverified; it no longer is).
      raylib-cr-src = pkgs.fetchFromGitHub {
        owner = "sol-vin";
        repo = "raylib-cr";
        rev = "efaf862aa45a3b0f76b2a27f7b7968feb2c469e5"; # 6.0
        hash = "sha256-mHw29mVp7xdI7bT6D23sDTp7yoB2i+OpiTVDUN3iiOo=";
      };
      # backend/'s own transitive deps (ADR-0011) — same pins as
      # backend/flake-module.nix; kept in sync there, not re-derived here.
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
      # backend/ itself, as the shard.yml `path: ../backend` dependency
      # expects — a plain directory copy, nothing to fetch. ADR-0012
      # flagged this as the one thing its packaging note didn't resolve
      # ahead of time; this is that resolution.
      #
      # All four land in ui/'s own top-level lib/, flat, not nested under
      # lib/burl-backend/lib/ — verified by running `shards install` for
      # real and inspecting the result: shards always flattens transitive
      # dependencies into the root project's lib/, regardless of which
      # shard actually declared them.
      vendorShards = ''
        mkdir -p lib/raylib-cr lib/burl-backend lib/db lib/sqlite3
        cp -r ${raylib-cr-src}/. lib/raylib-cr/
        cp -r ${../backend}/. lib/burl-backend/
        cp -r ${crystal-db-src}/. lib/db/
        cp -r ${crystal-sqlite3-src}/. lib/sqlite3/
      '';
    in
    {
      devShells.ui = pkgs.mkShell {
        packages = with pkgs; [ crystal shards raylib sqlite pkg-config ];
        LIBRARY_PATH = "${pkgs.raylib}/lib:${pkgs.sqlite.out}/lib";
        C_INCLUDE_PATH = "${pkgs.raylib}/include:${pkgs.sqlite.dev}/include";
      };

      packages.burl-ui = pkgs.stdenv.mkDerivation {
        pname = "burl-ui";
        version = "0.1.0";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.makeWrapper ];
        buildInputs = [ pkgs.raylib pkgs.sqlite ];
        buildPhase = ''
          ${vendorShards}
          crystal build src/ui.cr -o burl-ui --release
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp burl-ui $out/bin/
        '';
      };

      # D2's tree-flattening/expand-collapse/selection logic
      # (src/burl_ui/tree_view.cr), the actual algorithmic risk raygui's
      # missing tree widget creates — kept independent of raylib so it can
      # run in `nix flake check` (no display, no GPU) the same way
      # pglite-embed-spec does. No raylib-cr vendoring needed here: nothing
      # under spec/ requires it.
      checks.burl-ui-spec = pkgs.stdenv.mkDerivation {
        name = "burl-ui-spec";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.sqlite ];
        buildPhase = ''
          export HOME=$TMPDIR
          mkdir -p lib/burl-backend lib/db lib/sqlite3
          cp -r ${../backend}/. lib/burl-backend/
          cp -r ${crystal-db-src}/. lib/db/
          cp -r ${crystal-sqlite3-src}/. lib/sqlite3/
          crystal spec --no-color
        '';
        installPhase = "touch $out";
      };
    };
}

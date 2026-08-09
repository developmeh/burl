{
  description = "burl - personal FOSS successor to myBase";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
  };

  outputs = inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      # x86_64-darwin is deliberately absent: nixpkgs 26.11 (which
      # nixpkgs-unstable now is) dropped support for Intel Macs outright,
      # so listing it here does not fail at build time — it fails at
      # *eval* time, taking `nix flake show`/`nix flake check` down with
      # it. Apple Silicon (aarch64-darwin) is unaffected.
      #
      # To support Intel Macs again, the flake input has to move to the
      # 26.05 darwin branch (security-supported to end of 2026):
      #   inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-26.05-darwin";
      # That pins *all* platforms back, so it is a real trade, not a
      # one-line addition — hence leaving it out rather than deciding it
      # here.
      systems = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ];

      imports = [
        ./db/flake-module.nix
        ./backend/flake-module.nix
        ./raylib-widgets/flake-module.nix
        ./ui/flake-module.nix
        ./pglite-embed/flake-module.nix
      ];

      perSystem = { config, pkgs, lib, ... }:
      let
        glLibPath = import ./ui/gl.nix { inherit lib pkgs; };
      in {
        devShells.default = pkgs.mkShell {
          inputsFrom = [
            config.devShells.db
            config.devShells.backend
            config.devShells.raylib-widgets
            config.devShells.ui
            config.devShells.pglite-embed
          ];
          # inputsFrom merges package lists, not env vars, so the ui
          # shell's raylib linker paths, backend/ui's sqlite linker paths
          # (ADR-0011/0012), and pglite-embed's wasmer linker paths all
          # need restating here too.
          LIBRARY_PATH = "${pkgs.raylib}/lib:${pkgs.sqlite.out}/lib:${pkgs.wasmer}/lib";
          C_INCLUDE_PATH = "${pkgs.raylib}/include:${pkgs.sqlite.dev}/include:${pkgs.wasmer}/include";
          # The GL vendor path (ADR-0013) has the same restating problem:
          # the ui shell's LD_LIBRARY_PATH does not survive inputsFrom
          # either, so without this raylib fails at InitWindow in *this*
          # shell while working fine in `nix develop .#ui`. ui/gl.nix is
          # empty on darwin, leaving this as just the wasmer path there.
          LD_LIBRARY_PATH = lib.concatStringsSep ":" (
            [ "${pkgs.wasmer}/lib" ]
            ++ lib.optional (glLibPath != "") glLibPath
          );
          WASMER_DIR = pkgs.wasmer;
        };
      };
    };
}

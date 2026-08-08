{
  description = "burl - personal FOSS successor to myBase";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
  };

  outputs = inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];

      imports = [
        ./db/flake-module.nix
        ./backend/flake-module.nix
        ./ui/flake-module.nix
        ./pglite-embed/flake-module.nix
      ];

      perSystem = { config, pkgs, ... }: {
        devShells.default = pkgs.mkShell {
          inputsFrom = [
            config.devShells.db
            config.devShells.backend
            config.devShells.ui
            config.devShells.pglite-embed
          ];
          # inputsFrom merges package lists, not env vars, so the ui
          # shell's raylib linker paths, backend/ui's sqlite linker paths
          # (ADR-0011/0012), and pglite-embed's wasmer linker paths all
          # need restating here too.
          LIBRARY_PATH = "${pkgs.raylib}/lib:${pkgs.sqlite.out}/lib:${pkgs.wasmer}/lib";
          C_INCLUDE_PATH = "${pkgs.raylib}/include:${pkgs.sqlite.dev}/include:${pkgs.wasmer}/include";
          LD_LIBRARY_PATH = "${pkgs.wasmer}/lib";
          WASMER_DIR = pkgs.wasmer;
        };
      };
    };
}

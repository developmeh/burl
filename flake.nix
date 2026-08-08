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
      ];

      perSystem = { config, pkgs, ... }: {
        devShells.default = pkgs.mkShell {
          inputsFrom = [
            config.devShells.db
            config.devShells.backend
            config.devShells.ui
          ];
          # inputsFrom merges package lists, not env vars, so the ui
          # shell's raylib linker paths need restating here too.
          LIBRARY_PATH = "${pkgs.raylib}/lib";
          C_INCLUDE_PATH = "${pkgs.raylib}/include";
        };
      };
    };
}

# UI: Crystal + raylib-cr desktop shell.
#
# No `packages.burl-ui` yet: raylib-cr's own install path (rsrc/native/*/install.sh)
# fetches prebuilt raylib static libs outside of nix, which isn't reproducible
# inside a nix build. This devShell instead points the linker at nixpkgs'
# `raylib` directly; whether raylib-cr's bindings are happy linking against it
# (vs. its bundled static libs) is unverified — see docs/adr/0003-ui-crystal-raylib.md.
{ ... }:
{
  perSystem = { pkgs, ... }: {
    devShells.ui = pkgs.mkShell {
      packages = with pkgs; [ crystal shards raylib pkg-config ];
      LIBRARY_PATH = "${pkgs.raylib}/lib";
      C_INCLUDE_PATH = "${pkgs.raylib}/include";
    };
  };
}

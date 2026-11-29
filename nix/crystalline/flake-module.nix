# crystalline: the Crystal language server, upgraded past nixpkgs and
# wrapped so that an *editor* can run it.
#
# Not a burl component, which is why it lives under `nix/` rather than
# beside `backend/`, `ui/` and the rest — nothing in the shipped
# software depends on it. It is here because the two things it fixes are
# both facts about this checkout:
#
#   - **the version.** nixpkgs pins 0.18.0; upstream is at 0.19.0.
#   - **the launcher.** nixpkgs' build cannot find a Crystal compiler
#     unless one is already on PATH, which is true in a terminal and
#     false in Sublime/VS Code. `package.nix` documents the mechanism.
#
# `nix profile install nixpkgs#crystalline` gets neither fix, and worse,
# resolves against the *registry* nixpkgs rather than this flake's — a
# floating pin, so the analyser can change version underneath an editor
# with nothing to observe it. That is what this replaces.
#
# Install it for the editor with:
#
#     nix profile install /home/paulscoder/repos/burl#crystalline
#
# and point the editor's LSP client at the resulting
# `~/.nix-profile/bin/crystalline`.
{ ... }:
{
  perSystem = { pkgs, ... }:
    {
      packages.crystalline = pkgs.callPackage ./package.nix { };

      devShells.crystalline = pkgs.mkShell {
        # A per-worktree CRYSTAL_CACHE_DIR, as `just` exports (plan 281, 121).
        shellHook = builtins.readFile ../crystal-cache-hook.sh;
        packages = [ (pkgs.callPackage ./package.nix { }) ];
      };
    };
}

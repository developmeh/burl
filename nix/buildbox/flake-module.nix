# The buildbox shell: the AWS tools that drive the remote nix builder
# (plan 281, BUILDBOX). Enter it with:
#
#     nix develop .#buildbox
#
# It is a shell of its own, not part of `devShells.default`, because only
# the person running the box needs these tools. Every lane enters the
# default shell, and adding awscli2 and opentofu there would put AWS
# tooling, and the habit of reaching for it, in every session that never
# touches the box.
#
# OpenTofu rather than Terraform: nixpkgs marks terraform unfree, so it
# would need `allowUnfree` here. The two read the same configuration.
#
# Credentials live in ~/.aws, which the AWS CLI and OpenTofu both read.
# Nothing in this repository holds a key, a profile or a session token,
# and nothing here should.
{ ... }:
{
  perSystem = { pkgs, ... }:
    {
      devShells.buildbox = pkgs.mkShell {
        # flock: box.sh serialises `tofu init` with it, and util-linux's is
        # not on every machine (macOS has none).
        packages = [ pkgs.awscli2 pkgs.opentofu pkgs.flock ];
      };

      # The idle auto-down's decision (idle.sh), run here with a fake
      # clock and every probe and the power-off stubbed (idle-spec.sh):
      # a build at 29:59 keeps the box, and so does one caught by the
      # final check. Needs no AWS and no box.
      checks.burl-buildbox-idle = pkgs.runCommand "burl-buildbox-idle" { } ''
        bash ${./idle-spec.sh} ${./idle.sh}
        touch $out
      '';
    };
}

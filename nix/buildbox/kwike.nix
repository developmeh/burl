# kwike, built from the kwik-e-mart source pinned in burl's flake.lock
# (plan 1272, slice 1). One expression for two places: the build box's
# kwike-build service (main.tf puts this text into the box's NixOS
# configuration, and the service builds it after boot with the box's own
# nixpkgs), and checks.burl-buildbox-kwike, which box.sh builds into a GC
# root when it needs kwike here.
#
# The recipe is kwik-e-mart's own packages.default (its flake.nix), cut to
# the one binary: Go modules come from its vendor/ directory, so there is
# no vendorHash to keep in step.
#
# Written without a dollar-brace or two single quotes in a row, like
# idle.sh: main.tf embeds this text through templatefile into a Nix
# indented string in the box's configuration.
{ buildGoModule, src, rev }:
buildGoModule {
  pname = "kwike";
  version = "0.1.0";
  inherit src;
  vendorHash = null;
  subPackages = [ "cmd/kwike" ];
  ldflags = [
    "-s"
    "-w"
    "-X main.version=0.1.0"
    ("-X main.commit=" + rev)
    "-X main.date=1970-01-01T00:00:00Z"
  ];
  doCheck = false;
}

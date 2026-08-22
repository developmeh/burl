# Dependency lock for crystalline 0.19.0, in the form
# `crystal.buildCrystalPackage`'s `shardsFile` wants.
#
# Derived from upstream's `shard.lock` at v0.19.0, not copied from
# nixpkgs' 0.18.0 file: two entries move between those releases and one
# of them is a real change.
#
#   bisect          v1.2.1  unchanged
#   lsp             v0.1.2  unchanged
#   priority-queue  v1.0.1 -> v1.1.2   <- the only actual bump
#   sentry          v0.5.0  same commit nixpkgs already pinned by rev
#
# That last line is worth stating rather than leaving to look like an
# oversight: upstream's lock names sentry by *version* where nixpkgs
# named it by *rev*, and `nix-prefetch-git refs/tags/v0.5.0` resolves to
# exactly `e448ce8...` with exactly the hash already recorded. The entry
# is unchanged because the thing it points at is unchanged, not because
# it was skipped.
{
  "bisect" = {
    url = "https://github.com/spider-gazelle/bisect.git";
    rev = "v1.2.1";
    sha256 = "1ddz7fag1l65m6g0vw6xa96yv00rdwjj2z69k26rvyz37qk9ccqg";
  };
  "lsp" = {
    url = "https://github.com/elbywan/crystal-lsp.git";
    rev = "v0.1.2";
    sha256 = "0knw8xaq3ssyb34w77a390j79m4w6bks5hlwr8m8fci2gq9a0r6z";
  };
  "priority-queue" = {
    url = "https://github.com/spider-gazelle/priority-queue.git";
    rev = "v1.1.2";
    sha256 = "14j0qnffv5k8h3hd6az2ldzy64akjm4l0vj5bq9rh5i7g3772w1c";
  };
  "sentry" = {
    url = "https://github.com/samueleaton/sentry.git";
    rev = "e448ce83486f99ef016c311e10ec0cac805cded3";
    sha256 = "13yp7805xpd605jpfpb3srqb0psy25w7n6x9mpkcyvzhqmpnpfyq";
  };
}

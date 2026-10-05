# cr-cmark-gfm, the Crystal binding to GitHub's cmark-gfm, as every
# shard here that parses markdown vendors it: `ui/` for the on-screen
# structural view, `backend/` for `Burl::HtmlExport` and the task and
# heading scans, and `burl-md/` for its question grammar (plan 308).
#
# One file because there are three readers. The pin used to be written
# out twice, in `ui/flake-module.nix` and `backend/shards.nix`, and
# `backend/shards.nix`'s own header argues that another copy of a pin
# list is how one of them quietly stops matching; burl-md would have
# been the third. Lifted 2026-10-05 with every check's, package's and
# app's drvPath compared before and after, so the lift itself moved no
# derivation.
#
# Pinned to v0.1.3's commit, the tag `ui/shard.lock` resolved to.
#
# **The binding needs a step the other vendored shards do not.** Its
# shard.yml declares a `postinstall: cd ext && make`, and that Makefile
# *git-clones* cmark-gfm and cmake-builds it, which a nix build sandbox
# can no more do than it can run `shards install`. The binding's
# `@[Link(ldflags: "…/ext/libcmark-gfm-extensions.a …/ext/libcmark-gfm.a")]`
# then wants exactly those two archives to exist. So rather than rebuild
# the C library, `archives` drops nixpkgs' already-built ones into the
# path the binding names: the `crystal-sqlite3` precedent (link a real
# library nixpkgs already ships), not `raygui-lib`'s (compile a
# header-only library ourselves). nixpkgs' cmark-gfm is 0.29.0.gfm.13
# against the shard's declared 0.29.0.gfm.8: same 0.29.0 CommonMark base,
# same C API, later GFM patch level. Verified by building and running
# against it, not assumed.
{ pkgs }:
{
  src = pkgs.fetchFromGitHub {
    owner = "amauryt";
    repo = "cr-cmark-gfm";
    rev = "a1dddcf35252c82b2fe55239ab198ad8239e8a33"; # v0.1.3
    hash = "sha256-wu1xc3awPT7rZy5SxCNBMoqFBDnu/178QJ4khwPgHac=";
  };

  # Shell, run after `src` has been copied to `lib/cmark`. The `chmod`
  # is because `cp -r` out of the store brings the store's read-only bits
  # with it, and `ext/` is written into.
  archives = ''
    chmod -R u+w lib/cmark
    mkdir -p lib/cmark/ext
    cp ${pkgs.cmark-gfm}/lib/libcmark-gfm.a lib/cmark/ext/
    cp ${pkgs.cmark-gfm}/lib/libcmark-gfm-extensions.a lib/cmark/ext/
  '';
}

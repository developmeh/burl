{
  lib,
  crystal,
  fetchFromGitHub,
  llvmPackages,
  openssl,
  makeWrapper,
}:

let
  version = "0.19.0";
  src = fetchFromGitHub {
    owner = "elbywan";
    repo = "crystalline";
    tag = "v${version}";
    hash = "sha256-GI0AlTMol4RUaD9TEV4iewnsOYt9nWUCNWGoHXgzW3c=";
  };
in
crystal.buildCrystalPackage {
  pname = "crystalline";
  inherit version src;

  format = "crystal";
  shardsFile = ./shards.nix;

  nativeBuildInputs = [
    llvmPackages.llvm
    openssl
    makeWrapper
  ];
  env.LLVM_CONFIG = lib.getExe' (lib.getDev llvmPackages.llvm) "llvm-config";

  # Upstream computes `VERSION` in a macro that shells out at *compile*
  # time -- `shards version` plus `git rev-parse --short HEAD`. Neither
  # works in the sandbox: there is no git checkout, and nothing to ask.
  #
  # nixpkgs patches the two backticks separately, in `main.cr`. That
  # breaks on 0.19.0 for a reason worth knowing rather than routing
  # around: **the constant moved to its own file**, because 0.19.0 keys a
  # *prelude cache* on it, and the cache has to be able to see the
  # version before the rest of the sources load. So a build that patched
  # this wrong would not merely misreport `--version` -- it would key a
  # compilation cache on whatever it did produce.
  #
  # Rewriting the whole file rather than matching the macro's two lines:
  # a `--replace-fail` against a multi-line macro is exactly the
  # brittleness that just cost this bump a build, and the file has one
  # job.
  preConfigure = ''
    cat > ./src/crystalline/version.cr <<EOF
    module Crystalline
      VERSION = "${version}"
    end
    EOF
  '';

  doCheck = false;
  doInstallCheck = false;

  crystalBinaries.crystalline = {
    src = "src/crystalline.cr";
    options = [
      "--release"
      "--no-debug"
      "--progress"
      "-Dpreview_mt"
    ];
  };

  # **`crystal` on PATH is the whole reason this file exists.**
  #
  # crystalline does not carry the standard library it analyses against.
  # It locates it at *runtime* by shelling out — literally
  # `execve(".../bin/crystal", ["crystal", "env"])`, confirmed under
  # strace — and reading `CRYSTAL_PATH` back out of the answer. So the
  # binary's own closure contains no `crystal-*-lib` at all
  # (`nix-store -q --references` on nixpkgs' build lists glibc, llvm,
  # pcre2, boehm-gc and nothing Crystal-shaped), and it is entirely
  # dependent on finding a compiler beside it.
  #
  # nixpkgs' wrapper prefixes PATH with LLVM only. That is invisible in a
  # terminal, because anyone running crystalline from a Crystal project
  # has `crystal` on PATH already — and it is exactly what breaks under
  # an **editor**, which is launched from a desktop session whose PATH is
  # not a login shell's. The failure is silent on both sides: the server
  # starts, answers `initialize`, reports "LSP server is ready", and
  # serves `documentSymbol` perfectly (that one is parser-only), while
  # hover, go-to-definition and every diagnostic quietly never arrive.
  #
  # Prefixing rather than suffixing, and `crystal` rather than a pinned
  # `CRYSTAL_PATH`: `crystal env` is the interface crystalline actually
  # uses, so handing it a compiler answers the question at its source and
  # keeps a project's own `lib/` ahead of the stdlib the way plain
  # `crystal` already orders them.
  postInstall = ''
    wrapProgram "$out/bin/crystalline" --prefix PATH : '${
      lib.makeBinPath [
        crystal
        (lib.getDev llvmPackages.llvm)
      ]
    }'
  '';

  meta = {
    description = "Language Server Protocol implementation for Crystal";
    mainProgram = "crystalline";
    homepage = "https://github.com/elbywan/crystalline";
    license = lib.licenses.mit;
  };
}

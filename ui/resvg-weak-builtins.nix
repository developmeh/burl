# resvg's static archive with Rust's compiler_builtins made weak, for
# the darwin link only (plan 282, Mac run of 2026-10-15).
#
# Crystal's prelude defines its own 128-bit helpers (`crystal/compiler_rt`):
# fifteen symbols, `___umodti3`, `___divti3`, `___muloti4` and the rest.
# A Rust staticlib carries Rust's `compiler_builtins`, which defines the
# same fifteen. On Linux all fifteen are WEAK in libresvg.a, so GNU ld
# keeps Crystal's and nothing is reported. On aarch64-darwin, measured
# 2026-10-15 off rustc 1.97.1's archive (`llvm-nm -m --no-llvm-bc`),
# fourteen are weak and `___umodti3` alone is strong, and ld64 refuses two
# strong definitions: `duplicate symbol '___umodti3'`, on Paul's Mac.
#
# So this weakens every C-ABI symbol the compiler_builtins members define
# (all but the Rust-mangled `__R` names, which nothing else can define),
# and ld64 then picks Crystal's, as GNU ld already does on Linux. Only
# those members are rewritten; every other member is copied unchanged.
#
# `--no-llvm-bc` matters: these members also embed bitcode, where every
# builtin is weak, and llvm-nm reads that by default -- which hides the
# one strong symbol this exists for.
{ runCommand, llvm }:
resvg:
runCommand "libresvg-weak-builtins-${resvg.version}" { nativeBuildInputs = [ llvm ]; } ''
  set -euo pipefail
  in=${resvg}/lib/libresvg.a
  mkdir -p $out/lib work
  cp $in $out/lib/libresvg.a
  chmod u+w $out/lib/libresvg.a
  cd work

  members=$(llvm-ar t $in | grep '^compiler_builtins-' || true)
  if [ -z "$members" ]; then
    echo "no compiler_builtins members in $in" >&2
    exit 1
  fi
  llvm-ar x $in $members

  strong() {
    for m in "$@"; do llvm-nm -m --no-llvm-bc --defined-only --extern-only "$m"; done \
      | { grep -v ' weak ' || true; } | awk '{print $NF}' | { grep -v '^__R' || true; } | sort -u
  }
  strong $members > strong.txt
  # The symbol this exists for. If it is no longer strong, rustc changed
  # and the premise needs measuring again rather than a silent no-op.
  if ! grep -qx ___umodti3 strong.txt; then
    echo "___umodti3 is not a strong definition in $in: re-measure" >&2
    exit 1
  fi
  echo "weakening $(wc -l < strong.txt) compiler_builtins symbols"

  for m in $members; do llvm-objcopy --weaken-symbols=strong.txt "$m"; done
  llvm-ar r --format=darwin $out/lib/libresvg.a $members

  llvm-ar x $out/lib/libresvg.a $members
  if [ -n "$(strong $members)" ]; then
    echo "compiler_builtins still has strong symbols after weakening:" >&2
    strong $members >&2
    exit 1
  fi
  if [ "$(llvm-ar t $in)" != "$(llvm-ar t $out/lib/libresvg.a)" ]; then
    echo "member list changed" >&2
    exit 1
  fi
''

# kcov per-spec line coverage for a Crystal binary — prototype result

Goal (muta-cr / PIT-style test selection): given a mutation on a source
line, run only the spec files that *execute* that line. This proves kcov
can produce a per-line -> spec-file map from a compiled Crystal spec
binary.

**Verdict: YES.** kcov gives usable per-line coverage for a Crystal
binary, and running each spec file as its own binary attributes each
covered line to a spec file with no cross-talk. See the map at the end.

All commands run standalone via `nix shell nixpkgs#crystal nixpkgs#kcov`.
No burl code, dev shell, or repo touched. crystal 1.x, kcov 43.

## Inputs (tiny)

`sample/src/calc.cr` — three functions on distinct lines:

```
 1  module Calc
 2    def self.add(a, b)
 3      a + b
 4    end
 5
 6    def self.sub(a, b)
 7      a - b
 8    end
 9
10    def self.mul(a, b)
11      a * b
12    end
13  end
```

`sample/spec/add_spec.cr` calls `Calc.add` only.
`sample/spec/sub_spec.cr` calls `Calc.sub` only.
`Calc.mul` is called by neither spec (the discrimination control).

## Commands actually run

Build each spec file to its own binary (DWARF is emitted by default —
no flag needed; `file` reports "with debug_info, not stripped"):

    cd sample
    nix shell nixpkgs#crystal nixpkgs#kcov -c bash -c '
      crystal build spec/add_spec.cr -o bin/add_spec
      crystal build spec/sub_spec.cr -o bin/sub_spec
      file bin/add_spec        # ... with debug_info, not stripped

      SRC="$PWD/src"
      kcov --include-path="$SRC" kcov-add ./bin/add_spec
      kcov --include-path="$SRC" kcov-sub ./bin/sub_spec
    '

Each run printed a passing spec run (`1 examples, 0 failures`) and wrote
`kcov-add/<name>.<hash>/cobertura.xml` (plus coverage.json / codecov.json).

Build the map (coreutils only — sed/grep/nl, no gawk):

    ./build_map.sh

## Real kcov output — the calc.cr <class> block from each run

add_spec run (`kcov-add/*/cobertura.xml`):

    <class ... filename=".../sample/src/calc.cr" line-rate="1.000">
      <lines>
        <line number="2" hits="2"/>
        <line number="3" hits="1"/>
      </lines>
    </class>

sub_spec run (`kcov-sub/*/cobertura.xml`):

    <class ... filename=".../sample/src/calc.cr" line-rate="1.000">
      <lines>
        <line number="6" hits="2"/>
        <line number="7" hits="1"/>
      </lines>
    </class>

## Final line-to-spec map (real output of ./build_map.sh)

    line-to-spec map for src/calc.cr
    -------------------------------------
    L1   covered-by: (none)                   | module Calc
    L2   covered-by: spec/add_spec.cr         | def self.add(a, b)
    L3   covered-by: spec/add_spec.cr         | a + b
    L4   covered-by: (none)                   | end
    L5   covered-by: (none)                   |
    L6   covered-by: spec/sub_spec.cr         | def self.sub(a, b)
    L7   covered-by: spec/sub_spec.cr         | a - b
    L8   covered-by: (none)                   | end
    L9   covered-by: (none)                   |
    L10  covered-by: (none)                   | def self.mul(a, b)
    L11  covered-by: (none)                   | a * b
    L12  covered-by: (none)                   | end
    L13  covered-by: (none)                   | end

## Discrimination proof

- **L3 (`a + b`, add's body) is attributed to `add_spec.cr` and NOT
  `sub_spec.cr`.** L3 has `hits=1` only in the add run; it is absent from
  the sub run entirely.
- **L7 (`a - b`, sub's body) is attributed to `sub_spec.cr` and NOT
  `add_spec.cr`** — the mirror.
- **L11 (`a * b`, mul's body) is attributed to neither.** Correct: no
  spec calls `Calc.mul`.

A mutation on L3 would therefore select only `add_spec.cr`; on L7 only
`sub_spec.cr`; on L11, no spec — muta-cr would flag it as untested.

## Gotchas (verified, not assumed)

1. **DWARF: no flag needed.** Crystal emits DWARF debug info by default
   (`debug_info`, `debug_line` sections present; `file` says "not
   stripped"). kcov works out of the box. `crystal build --no-debug`
   would strip it and break kcov — do NOT pass that.

2. **kcov reports "uncovered" by ABSENCE, not by `hits="0"`.** In these
   runs kcov never emitted a zero-hit line for calc.cr. The reason is
   **Crystal dead-code elimination**: it only codegens methods that are
   actually called, so `Calc.mul` (called by neither spec) produces no
   machine code, hence no DWARF line entries, hence kcov cannot see lines
   10-11 in either binary. So "covered by neither" is derived from the
   line being absent from every run's line set — which `build_map.sh`
   handles by defaulting any un-hit source line to `(none)`. For
   muta-cr this is benign: a line with no emitted code in any spec
   binary cannot be mutated-and-executed by any spec anyway.

3. **kcov writes a hashed run dir plus a same-named symlink alias**
   (`kcov-add/add_spec` -> `kcov-add/add_spec.<hash>`). A naive
   `kcov-add/*/cobertura.xml` glob matches BOTH. `build_map.sh` targets
   the hashed dir explicitly (`*.????????/cobertura.xml`).

4. **`--include-path` is required** to keep the report to your source;
   without it kcov also instruments the Crystal stdlib and the report is
   huge. Filtering to `$PWD/src` yields exactly the calc.cr class.

5. **One binary per spec file is the unit of attribution.** Building each
   spec file separately (`crystal build spec/x_spec.cr -o ...`) and
   running each under its own kcov output dir is what makes per-spec
   attribution clean. (An alternative — one combined binary run per file
   via `crystal spec spec/x_spec.cr` — also works but recompiles the
   whole spec set each time; separate binaries are cheaper to re-run.)

## Files

- `sample/src/calc.cr`, `sample/spec/{add,sub}_spec.cr` — inputs
- `build_map.sh` — parses both cobertura.xml files into the map above

The compiled spec binaries (`sample/bin/`) and the kcov output
(`sample/kcov-add/`, `sample/kcov-sub/`) are not kept: the commands
above regenerate them.

## Auditor's note (Fable seat, 2026-09-14)

Verdict reproduced independently: `build_map.sh` re-run gives the same
map, and the raw cobertura (bypassing that parser) confirms L3 hits=1 in
the add run / absent in sub, L7 the mirror, L11 in neither. The claim is
sound and reproducible.

**One boundary the proto does not reach, and it is the one that matters
for burl.** The sample is plain arithmetic on distinct source lines. burl
is macro-heavy, and DWARF line attribution for macro-*expanded* code is
where kcov's line mapping is least trustworthy — a line generated by a
macro can carry the macro call site's line, a `require`'d file's line, or
no line entry at all. So this proto proves kcov works on macro-free
Crystal; it does **not** establish that the line-to-spec map is faithful
through macro expansion. That is the dynamic-instrument twin of note
142's "burl's macros break the static graph," and it is the next thing to
measure before the selection lever is trusted on the real suite:
schematize/mutate a line inside a macro-generated method and confirm kcov
attributes it to the right source line. Until then the map's fidelity is
established for hand-written lines only.

# muta-cr proto: mutant schemata in Crystal

**Verdict: YES.** Compile-once + runtime env switch works in Crystal. One
binary, instrumented once, activates a different mutant per run via
`ENV["MUTA_ACTIVE"]`. No recompile between mutants. Baseline (env unset)
reproduces the original program exactly. Kills split cleanly into
assertion (`<failure>`) vs exception (`<error>`) via `crystal spec
--junit_output`.

Crystal: 1.18.2 (from `nix shell nixpkgs#crystal`). Standalone; nothing
from burl.

---

## 1. Original source — `sample/calc.cr`

```crystal
def combine(a : Int32, b : Int32) : Int32
  a + b
end

def positive?(x : Int32) : Bool
  x > 0
end

def nth(items : Array(Int32), i : Int32) : Int32
  items[i]
end

if ENV["MUTA_DEMO"]?
  puts combine(3, 4)             # baseline => 7
  puts positive?(0)             # baseline => false
  puts nth([10, 20, 30], 2)    # baseline => 30 (last element)
end
```

Three mutable sites: `a + b`, `x > 0`, `items[i]`. The demo `puts` block
is guarded by `MUTA_DEMO` so the same file can be `require`d by a spec
without printing.

## 2. Schematized source — `sample/calc_schematized.cr` (generated)

Each site becomes a ternary switched on the env var. Env unset/unmatched
=> original branch, so baseline == original.

```crystal
def combine(a : Int32, b : Int32) : Int32
  (ENV["MUTA_ACTIVE"]? == "m1" ? (a - b) : (a + b))
end

def positive?(x : Int32) : Bool
  (ENV["MUTA_ACTIVE"]? == "m2" ? (x >= 0) : (x > 0))
end

def nth(items : Array(Int32), i : Int32) : Int32
  (ENV["MUTA_ACTIVE"]? == "m3" ? (items[i + 1]) : (items[i]))
end
```

The transformer `schematize.cr` matches each site's exact text over the
**non-comment** lines and asserts it occurs exactly once before
substituting. (An early run correctly refused because `a + b` also
appears in a code comment — the once-only guard did its job.)

## 3. Manifest — `sample/manifest.json`

```json
{
  "switch_env": "MUTA_ACTIVE",
  "mutants": [
    {"id": "m1", "original": "a + b",    "mutated": "a - b",        "desc": "arithmetic + -> - (kill: assertion)"},
    {"id": "m2", "original": "x > 0",    "mutated": "x >= 0",       "desc": "relational > -> >= (kill: assertion)"},
    {"id": "m3", "original": "items[i]", "mutated": "items[i + 1]", "desc": "index i -> i+1 (kill: exception IndexError)"}
  ]
}
```

## 4. Exact commands

```sh
# transform (once)
nix shell nixpkgs#crystal -c crystal run schematize.cr

# compile the schematized program ONCE
nix shell nixpkgs#crystal -c crystal build sample/calc_schematized.cr -o ./calc_bin

# run the ONE binary N ways, no recompile
MUTA_DEMO=1               ./calc_bin     # baseline
MUTA_DEMO=1 MUTA_ACTIVE=m1 ./calc_bin
MUTA_DEMO=1 MUTA_ACTIVE=m2 ./calc_bin
MUTA_DEMO=1 MUTA_ACTIVE=m3 ./calc_bin

# assertion-vs-exception split: compile spec binary ONCE, run N ways
nix shell nixpkgs#crystal -c crystal build spec/calc_spec.cr -o ./calc_spec_bin
              ./calc_spec_bin --junit_output junit/baseline
MUTA_ACTIVE=m1 ./calc_spec_bin --junit_output junit/m1
MUTA_ACTIVE=m2 ./calc_spec_bin --junit_output junit/m2
MUTA_ACTIVE=m3 ./calc_spec_bin --junit_output junit/m3
```

## 5. Real output — one compile serves all mutants

Reference: the ORIGINAL file, compiled+run on its own:

```
7
false
30
```

The single `calc_bin` (compiled once), four runs:

```
=== baseline: MUTA_ACTIVE unset ===   =>  7 / false / 30   (matches original)
=== m1: MUTA_ACTIVE=m1 ===            =>  -1 / false / 30   (combine flipped)
=== m2: MUTA_ACTIVE=m2 ===            =>  7 / true / 30     (positive?(0) flipped)
=== m3: MUTA_ACTIVE=m3 ===            =>  7 / false / <IndexError raised>
```

m3 raise, verbatim:

```
Unhandled exception: Index out of bounds (IndexError)
  from ...indexable.cr:89:20 in '[]'
  from sample/calc_schematized.cr:15:35 in 'nth'
```

Baseline == original, each mutant differs, zero recompiles between them.

## 6. Kill-by-cause split (assertion vs exception)

`spec/calc_spec.cr` pins each site. The spec binary is compiled **once**
and run once per mutant. JUnit summary attributes per run:

| mutant   | failures | errors | verdict                         |
|----------|----------|--------|---------------------------------|
| baseline | 0        | 0      | SURVIVED (all green)            |
| m1       | 1        | 0      | KILLED by ASSERTION `<failure>` |
| m2       | 1        | 0      | KILLED by ASSERTION `<failure>` |
| m3       | 0        | 1      | KILLED by EXCEPTION `<error>`   |

The JUnit XML makes the distinction machine-legible:

- m1/m2 emit `<failure message="Expected: 7\n got: -1">` — a failed
  `should`.
- m3 emits `<error message="Index out of bounds" type="IndexError">` —
  the mutant raised **before** any assertion ran.

So an exception-kill is visibly *not* "the line is asserted"; the
`should eq(30)` on `nth` never executed. `crystal spec` also prints the
counts separately in its summary line (`N failures, N errors`), matching
the `failures=`/`errors=` attributes above.

## 7. Crystal-specific gotchas

- **Both branches are compiled and type-checked, always.** The ternary
  is real code, not a preprocessor `#if`. Both the original and the
  mutated expression must be well-typed and in scope at the site. This
  is mostly a *feature* — a nonsensical mutant fails the single compile
  rather than at runtime — but it means you cannot schematize a mutant
  that does not typecheck.

- **A switched branch of a different type WIDENS the site's static type
  to a union, and can break the one compile.** Verified
  (`sample/gotcha/type_union.cr`): a site
  `(ENV[...] == "mX" ? (2.0) : (2))` inside a `: Int32` method fails to
  compile even though the Float64 branch is never taken at runtime:

  ```
  Error: method ::f must return Int32 but it is returning (Float64 | Int32)
  ```

  Crystal infers the ternary's type as the **union of both branches** at
  compile time. Consequence for a real tool: mutations must be
  **type-preserving at the site** (Int32->Int32, Bool->Bool). Operator
  swaps like `+ -> -`, `> -> >=`, and index `i -> i+1` are all safe
  because both branches keep the same type. A literal-type change
  (`2 -> 2.0`, `1 -> nil`) is not, and must be rejected by the
  transformer or it kills the single compile for every mutant at once.

- **`ENV["X"]?` returns `String?`;** compared with `==` against a
  `String` it is nil-safe, so unset reads cleanly as the original
  branch. No `KeyError`. (Using `ENV["X"]` without `?` would raise on an
  unset var and defeat the baseline.)

- **The env read is per-evaluation, not cached.** Each call re-reads
  `ENV`, which is fine here; a hot loop could hoist it, but that is an
  optimization, not a correctness issue for the switch.

- **Macros not needed.** A plain runtime ternary is enough. A production
  version would build sites from `Crystal::Parser`'s AST (this proto
  string-matches over non-comment lines), but the *activation* mechanism
  is just an env-keyed ternary — no macro, no codegen tricks.

## Files

- `sample/calc.cr` — original
- `schematize.cr` — transformer (Crystal)
- `sample/calc_schematized.cr` — generated instrumented source
- `sample/manifest.json` — generated mutant manifest
- `spec/calc_spec.cr` — pins each site; drives the assertion/exception split
- `sample/gotcha/type_union.cr` — the type-union compile-break demo

The JUnit XML and the two binaries the commands in section 4 write are
not kept: they are regenerated by running those commands.

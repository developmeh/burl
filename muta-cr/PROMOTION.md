# muta-cr promotion — three prototypes -> a `src/` module with a `spec/` suite

Reverse coverage / mutation testing for Crystal: prove a test *asserts* a
line, not merely that it *executed* it. The three throwaway demos under
`proto/` (kept as-is, the record) are now a coherent `Muta` module. Every
claim below is backed by a real run pasted verbatim.

**Standalone throughout.** Every command is `nix shell nixpkgs#crystal`
(+ `nixpkgs#kcov` for coverage). No `Burl::` import, no burl dev shell, no
touch of `~/repos/burl`. muta-cr's own specs run its components against
tiny **sample fixture projects** under `spec/fixtures/`, never against
burl. Crystal 1.18.2, kcov 43.

## Layout

    src/muta.cr                    # library core: wires Coverage/Schemata/Oracle + Aspect::Classifier
    src/muta/project.cr            # Muta::Project — a target is just paths/config
    src/muta/coverage.cr           # Muta::Coverage
    src/muta/schemata.cr           # Muta::Schemata
    src/muta/oracle.cr             # Muta::Oracle
    src/muta/aspect/classifier.cr  # pure matcher classification (no spec dep)
    src/muta/aspect.cr             # the INJECTED runtime hook (reopens Spec structs)
    spec/                          # 24 examples, all green
    spec/fixtures/{calc,macro,aspect_demo}/   # sample target projects (adapted from the protos)
    examples/{pipeline_demo,coverage_demo}.cr # end-to-end drivers

## Whole suite is green

    $ nix shell nixpkgs#crystal nixpkgs#kcov -c crystal spec
    ........................
    Finished in 25.0 seconds
    24 examples, 0 failures, 0 errors, 0 pending

---

## 1. `Muta::Coverage` — kcov line→spec map, macro-body is UNKNOWN

Promoted from `proto/coverage`: kcov per-spec cobertura → a per-source-line
→ spec-file map for PIT-style selection. Pure, testable pieces
(`MacroScanner`, `Cobertura`, `LineMap`) plus a `measure` driver that shells
out to `crystal`+`kcov`.

**Requirement honored — a line with no kcov entry is UNKNOWN, never
"uncovered."** Crystal attributes macro-generated execution to the macro
**call site**; a macro-*definition* body line shows no coverage though its
generated copies ran. `MacroScanner` finds macro-body lines; a body line
with no coverage classifies `MacroBodyUnknown` and its selection falls back
to `:run_all` (the full suite). A no-coverage line that is **not** a macro
body is genuinely `Uncovered`. Real run against the macro fixture, kcov live:

    $ nix shell nixpkgs#crystal nixpkgs#kcov -c crystal run examples/coverage_demo.cr
    line-to-spec classification for src/macro_sample.cr
    ------------------------------------------------------------
    L4  uncovered                              |   macro make_adder(name)
    L5  UNKNOWN (macro body -> full suite)     |     def self.{{name}}(a, b)
    L6  UNKNOWN (macro body -> full suite)     |       a + b
    L7  UNKNOWN (macro body -> full suite)     |     end
    L8  UNKNOWN (macro body -> full suite)     |   end
    L10 COVERED  spec/macro_suite.cr           |   make_adder(add)
    L11 uncovered                              |   make_adder(addtwo)
    L15 uncovered                              |     a * b

L6 (`a + b`, the mutable macro-body line) is **UNKNOWN** — a mutation there
must run the full suite; the selection speedup does not apply. L10 (the
`make_adder(add)` call site) is where kcov puts the generated execution.
L11 (`make_adder(addtwo)`, never called) and L15 (`a * b` in an unrun
method) are genuinely uncovered — distinguished from macro-body.

Guarded by `spec/coverage_spec.cr` (pure) and
`spec/integration/coverage_kcov_spec.cr` (real kcov).

## 2. `Muta::Schemata` — one compile, env-switched mutants, stillborn filtered

Promoted from `proto/schemata`: `Transformer` rewrites each site to
`(ENV["MUTA_ACTIVE"]? == "<id>" ? (<mutated>) : (<original>))`, so one
compile serves every mutant and baseline == original. The exact-string,
once-only-over-code-lines guard is kept.

**Requirement honored — filter to mutants that TYPE-CHECK IN ISOLATION
before batching, and report STILLBORN as its own category.** Crystal types
the switched site as the **union** of both branches, so one stillborn mutant
breaks the whole batch's single compile. `filter_stillborn` applies each
mutant *directly* to a transient copy of the source and runs `crystal build
--no-codegen` on the spec that exercises it; a mutant that does not type in
context is quarantined with its real compiler error, never folded into
survived/killed.

The premise is real — a stillborn mutant *does* break the single compile:

    $ # (ENV[...] == "m_still" ? (x + 1.0) : (x + 1)) inside a `: Int32` method
    Error: method ::inc must return Int32 but it is returning (Float64 | Int32)

And the filter catches it before batching (from the end-to-end demo below):

    STILLBORN  m_still  x + 1 -> x + 1.0   (Error: method Calc.inc must return Int32 but it is returning Float64)

Guarded by `spec/schemata_spec.cr` (pure transformer + once-only guard) and
`spec/integration/stillborn_spec.cr` (real isolation build; ~3.9 s).

## 3. `Muta::Oracle` — killed/survived by the failing-example IDENTITY SET

New component. Parses `crystal spec --junit_output`, and decides a verdict
by **which examples newly fail by name** vs a baseline, split by `<failure>`
(assertion kill) and `<error type=...>` (exception kill).

**Requirement honored — never a count, never mere presence of an
exception.** A mutant is killed only when an example fails that did *not*
fail in the baseline. The identity-set beats a count where both baseline and
mutant raise exactly one error on *different* examples — the count is
unchanged, the set differs. `spec/oracle_spec.cr` asserts exactly that case:

    it "catches a kill that a count/presence oracle misses (both raise, different example)"
      base = suite(pass("A"), error_case("B"))   # error count = 1
      mut  = suite(error_case("A"), pass("B"))   # error count = 1  (unchanged!)
      verdict.killed?      # => true  (A newly fails; B was already failing)

## 4. `Muta::Aspect` — enumerate weak matchers, never judge them

Promoted from `proto/aspect`: observe `(value, matcher, expected)` per
assertion, classify each matcher structurally (LOOSE / PARTIAL / TIGHT),
enumerate, and print the disclaimer. It never says a loose matcher is
"wrong" — a subject judgement, not machine-readable.

**Prerequisite fix honored — wrap the matcher STRUCT's `#match` uniformly,
not `Object#should`.** The proto reopened `Spec::ObjectExtensions#should`,
which *cannot* replace the generic `should(be_a(T)) : T forall T` overload
(stdlib's wins), so every `be_a` assertion slipped through with **no
call-site** — an oracle hole, since a mutation outcome can't be attributed
to a site that was never recorded. Every should/should_not path funnels
through `expectation.match`, so each matcher struct now reopens `#match`
(calling `previous_def` for the real logic), and `caller` recovers **both**
the call site and negation (the frame just above `should`/`should_not`).
This is strictly better than the proto, whose `be_a` fallback had neither.

    $ nix shell nixpkgs#crystal -c crystal spec spec/demo_suite.cr   # (in spec/fixtures/aspect_demo)
    ==== MUTA ENUMERATION (5 assertions observed) ====
      TIGHT   EqualExpectation    negated=false actual=42     expected=42       pass=true
      LOOSE   BeNilExpectation    negated=true  actual=Account(...) expected=—  pass=true  <== WEAK MATCHER (loose pass-set)
      LOOSE   BeAExpectation      negated=false actual=Account(...) expected=Account pass=true  <== WEAK MATCHER (loose pass-set)
      LOOSE   BeTruthyExpectation negated=false actual=100    expected=—        pass=true  <== WEAK MATCHER (loose pass-set)
      PARTIAL ContainExpectation  negated=false actual="ada lovelace" expected="ada" pass=true
    ---- 3 of 5 assertions use a LOOSE matcher ----
    NOTE: 'loose' is a structural tag on the matcher's pass-set, NOT a
          claim that the assertion is wrong. That call is a human's.

`be_a` is now observed **with a real call site and negation**:

    MUTA ASSERT demo_suite.cr:21 negated=false matcher=Spec::BeAExpectation(Account) ... passed=true

Guarded by `spec/aspect_classifier_spec.cr` (pure) and
`spec/integration/aspect_hook_spec.cr` (real subprocess run; asserts the
be_a site is present and `(match-hook)` — the proto's site-less fallback —
is gone).

---

## Wired end-to-end vs standalone

**End-to-end (Schemata + Oracle over real `crystal` builds):** the pipeline
runs on the calc fixture in one driver — `examples/pipeline_demo.cr`,
mirrored assertion-for-assertion by `spec/integration/pipeline_spec.cr`:

    $ nix shell nixpkgs#crystal -c crystal run examples/pipeline_demo.cr
    target: 5 candidate mutants over src/calc.cr
      STILLBORN  m_still  x + 1 -> x + 1.0   (Error: method Calc.inc must return Int32 but it is returning Float64)
    one compile of 4 survivors -> spec_bin

    results:
      KilledByAssertion  m_add    a + b -> a - b            (newly-failing: Calc combine adds)
      KilledByAssertion  m_rel    x > 0 -> x >= 0           (newly-failing: Calc positive? is strict about zero)
      KilledByException  m_idx    items[i] -> items[i + 1]  (newly-failing: Calc nth reads the element in bounds)
      SURVIVED           m_scale  x * 2 -> x * 3

All four categories in one run: one stillborn (filtered, own category), two
assertion kills, one exception kill, one survivor — one compile for the four
survivors.

**Standalone (proven, not yet auto-wired into that pipeline):**

- **`Muta::Coverage` is not yet fed into the pipeline's mutant selection.**
  It builds a correct, real-kcov line→spec map and classifies every line,
  but the pipeline currently runs the *whole* fixture suite per mutant
  rather than the `classify(...).selection` subset. Wiring the selection
  lever is a next step; the map it needs is proven.
- **`Muta::Aspect` runs as an injected hook inside a target's spec suite**,
  observed via subprocess. It is deliberately *not* linked into the pipeline
  binary (it reopens Spec's structs) — its enumeration is a separate report,
  and the "decide a mutant from the captured (value,matcher) without a
  rerun" step is explicitly out of scope (see below).

## Deliberately unfinished, with reasons

- **No decide-from-trace / provenance layer.** Out of scope by instruction —
  unproven and can fail flattering. Not built.
- **Mutant generation is manifest-driven, not an operator scanner.** The
  fixture ships `mutants.json`; there is no automatic operator-sweep of a
  source yet. Reason: the once-only guard needs each `original` to occur
  exactly once, and a robust AST-based site finder (Crystal::Parser) is a
  larger piece than this promotion. The transformer/filter/oracle downstream
  of a mutant list are complete.
- **`Coverage.selection` is not yet consulted by the pipeline** (above).
- **`MacroScanner` is a keyword-nesting counter, not a parser.** Strings and
  heredocs carrying block keywords are out of scope and documented at the
  method. Correct on the fixtures and on ordinary code; a hostile string
  could fool it. An AST scan would remove the caveat.
- **Aspect negation for `be_a` under `should_not`** now works (recovered
  from `caller`), but a matcher with a **side-effecting** `#match` would be
  observed via `previous_def` exactly once (no double-eval) — noted, not a
  concern for the pure stdlib matchers.

## Where a stated requirement turned out wrong or needed correcting when built

- **The schemata proto's "mutations must be type-preserving" note is
  superseded — and the task's correction is right.** Standard operator swaps
  (`+`→`-`, `>`→`>=`, `i`→`i+1`) *cannot* change a site's type, so a
  "type-preserving" filter removes an empty set. The real failure is a
  *stillborn* mutant (e.g. an `Int`→`Float` literal change) breaking the one
  compile via the branch union. I confirmed the **isolation typecheck
  subsumes** it: applying `x + 1 -> x + 1.0` directly already fails
  `--no-codegen` (`must return Int32 ... returning Float64`), so the same
  filter that catches non-compiling mutants catches type-union breakers.
  Stillborn is its own category, as required.
- **The aspect proto's `be_a` limitation was deeper than "reporting gap."**
  Confirmed the task's framing: the proto's `should`-layer hook left `be_a`
  with `(match-hook) negated=? line=0`. The uniform match-wrap + `caller`
  fully closes it. **Two bugs surfaced only when built, both now fixed:**
  1. `MatchExpectation#match` returns `Int32?` (from `=~`), **not `Bool`** —
     so `observe(matched : Bool, ...)` failed to compile the moment
     `should match(/.../)` was instantiated anywhere in the same binary. The
     signature now accepts a truthy value and coerces, exactly as `should`'s
     own `unless expectation.match self` treats it.
  2. `call_site` initially keyed on a `_spec.cr` filename suffix — fragile;
     it returned `(unknown):0` for any spec file not so named. Rewrote it to
     take the frame **immediately above** the `should`/`should_not` frame,
     which is filename-agnostic and also yields the negation.
- **`String#lines` chomps by default**, so the transformer's `lines.join`
  silently collapsed the whole target file onto one line — which still
  *parsed* by luck for a one-liner but destroyed any real file, sending
  every mutant to "stillborn" for a bogus reason. Found via the integration
  build (the pure `contain` assertions had masked it). Fixed with
  `lines(chomp: false)`; the pure spec now asserts line structure is kept.
- **`crystal spec` recurses into `spec/fixtures/**/*_spec.cr`** and compiled
  the fixtures' own suites (including the Aspect hook) into muta-cr's binary.
  The fixture suite files are renamed off the `_spec.cr` glob
  (`calc_suite.cr`, `macro_suite.cr`, `demo_suite.cr`); muta drives them by
  explicit path, so no code depends on the suffix and burl's real `_spec.cr`
  files work identically.

## Clean reads (worked first try, worth recording)

- kcov per-spec attribution reproduced from a fresh build: distinct spec
  binaries under `--include-path=src` give clean per-spec line sets, no
  cross-talk (proto's core claim, re-verified live).
- `previous_def` reaches the stdlib's matcher `#match` across the file
  boundary — the clean way to wrap without reimplementing match logic.
- `caller`'s frame format (`file:line:col in 'method'`) is exactly as the
  aspect needs; the `should`/`should_not` frame sits directly below the
  spec-file frame, so both negation and site fall out of one scan.
- The JUnit `--junit_output` shape (`<testcase>` with child `<failure>` /
  `<error type=...>`) parses straight into the identity sets the oracle
  compares.

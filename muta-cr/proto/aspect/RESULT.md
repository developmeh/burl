# muta-cr :: assert-aspect prototype — RESULT

Proves payoff (1) of the "reverse coverage" idea and the observation
mechanism behind it: **wrap Crystal's spec assertion path so that every
assertion reports the actual value it checked, the matcher that judged it,
and the matcher's expected argument — then ENUMERATE the assertions and TAG
which matchers are structurally loose.** No mutation is run. No claim is made
that a loose assertion is "wrong"; that is a human's call.

Everything here is standalone: `nix shell nixpkgs#crystal`, tiny inputs, no
`Burl::` anything.

---

## 1. How Crystal's expectation path is structured

Read from the stdlib at
`.../crystal-1.18.2-lib/crystal/spec/expectations.cr` (Crystal 1.18.2).

The path has three layers:

1. **Matcher factories** — `Spec::Expectations#eq`, `#be_nil`, `#be_truthy`,
   `#be_a`, `#contain`, … Each returns a small matcher **struct**.
2. **Matcher structs** — `Spec::EqualExpectation(T)`, `BeNilExpectation`,
   `BeTruthyExpectation`, `BeAExpectation(T)`, `ContainExpectation(T)`, …
   Each has `match(actual_value) : Bool` plus `failure_message` /
   `negative_failure_message`. The struct is where the *expected argument*
   lives (`@expected_value`), and `match` is where the *actual value* arrives.
3. **Entry points** — `Spec::ObjectExtensions#should` / `#should_not`,
   mixed into `Object`. Body (generic overload):

   ```crystal
   def should(expectation, failure_message = nil, *, file = __FILE__, line = __LINE__)
     unless expectation.match self   # <-- self is the actual value
       fail(failure_message || expectation.failure_message(self), file, line)
     end
   end
   ```

   There are also **type-specialised overloads**: `should_not(be_nil)` returns
   non-nil, `should(be_a(T))`/`should_not(be_a(T))` narrow the static type.

Key structural fact the aspect exploits: **`self` (the actual value) and the
matcher object meet at the `should`/`should_not` call, and every overload —
generic and specialised — calls `expectation.match self` exactly once.**

## 2. Where I hooked it

Two hook sites, because one does not cover everything (see §3):

- **Primary: reimplement `should`/`should_not` in a reopened
  `Spec::ObjectExtensions`.** The bodies are copied verbatim from stdlib with a
  single `Muta.observe(...)` spliced in, computing `match` once and passing the
  result to both the log and the original pass/fail branch. This gives the rich
  record: **actual value, matcher class, expected arg, file:line, negation,
  pass/fail.** Covers `eq`, `be_nil` (specialised overload), `be_truthy`,
  `contain`, and every generic matcher.

- **Fallback: wrap `Spec::BeAExpectation(T)#match`.** `be_a`'s `should`
  overload could not be replaced (§3), but its `match` is still called, so
  wrapping `match` recovers `be_a`. This record lacks negation and call-site
  (match does not receive them).

The enumeration is dumped from `Spec.after_suite { Muta.dump }` — **not**
`at_exit`: Spec runs the examples *inside its own* `at_exit`, and `at_exit`
handlers are LIFO, so an `at_exit` registered after `require "spec"` fires
*before* any example runs and sees zero assertions. `after_suite` is the
correct seam.

## 3. The one thing that resisted wrapping (a clean negative)

**A `should` overload with a free type variable cannot be overridden by
reopening the module.** `be_a`'s overload is
`should(expectation : Spec::BeAExpectation(T), …) : T forall T`. Redefining it
in a reopened `Spec::ObjectExtensions` does **not** replace stdlib's — both
coexist and stdlib's is chosen, so the hook never fires (verified in
isolation: the redefinition compiled, the `it "be_a"` example passed, and the
hook printed nothing).

By contrast the **non-generic** specialised overload `should_not(be_nil)`
*was* overridden cleanly. So the limitation is specific: **generic overloads
with `forall` free vars**. The least-invasive workaround is not to fight it at
the `should` layer but to drop one level to the matcher struct and wrap
`match`, which every path funnels through. (No stdlib fork required.)

## 4. The "loose" heuristic (stated, not judged)

A matcher is classed by the **shape of its pass-set** — the set of actual
values that satisfy it:

- **LOOSE** — pass-set is a coarse partition by a *property* (nil-ness,
  truthiness, type membership). Its size is effectively unbounded and
  independent of any expected argument. `should_not be_nil` admits
  "everything except nil" — maximal.
  Matchers: `BeNilExpectation`, `BeTruthyExpectation`, `BeFalseyExpectation`,
  `BeAExpectation`.
- **PARTIAL** — constrained structurally but not pinned: substring, membership,
  prefix/suffix, emptiness, an order comparison.
  Matchers: `ContainExpectation`, `MatchExpectation`, `StartWithExpectation`,
  `EndWithExpectation`, `BeEmptyExpectation`, `Be` (`<`,`<=`,`>`,`>=`).
- **TIGHT** — pins the actual to one value (`==`), one identity (`same?`), or a
  narrow numeric band, keyed off a concrete expected argument.
  Matchers: `EqualExpectation`, `BeExpectation`, `CloseExpectation`.

**This is a tag on the matcher, not a verdict on the test.** `should_not be_nil`
can be exactly the right assertion; the aspect only makes it *visible and
enumerable* so a human (or a later mutation pass) can decide.

## 5. Exact commands

```
cd /home/paulscoder/repos/burl-muta-proto/muta-cr/proto/aspect/
nix shell nixpkgs#crystal -c crystal spec spec/demo_spec.cr
```

Files: `aspect.cr` (the hook), `spec/spec_helper.cr` (`require "../aspect"`),
`spec/demo_spec.cr` (7 examples: tight, loose ×3, partial, a failing
assertion, and an exception-before-assertion). Exit code is **1 by design** —
two examples deliberately fail/raise to demonstrate attribution.

## 6. The REAL log from a run

Spec's own summary (stdout):

```
.....FE
7 examples, 1 failures, 1 errors, 0 pending
```

The aspect's per-assertion log + enumeration (stderr), verbatim:

```
MUTA ASSERT demo_spec.cr:13 negated=false matcher=Spec::EqualExpectation(Int32) class=TIGHT expected=42 actual=42 passed=true
MUTA ASSERT demo_spec.cr:17 negated=true matcher=Spec::BeNilExpectation class=LOOSE expected=— actual=Account(@id=7, @balance=100, @owner="ada") passed=true
MUTA ASSERT (match-hook) negated=? matcher=Spec::BeAExpectation(Account) class=LOOSE expected=Account actual=Account(@id=7, @balance=100, @owner="ada") matched=true
MUTA ASSERT demo_spec.cr:25 negated=false matcher=Spec::BeTruthyExpectation class=LOOSE expected=— actual=100 passed=true
MUTA ASSERT demo_spec.cr:29 negated=false matcher=Spec::ContainExpectation(String) class=PARTIAL expected="ada" actual="ada lovelace" passed=true
MUTA ASSERT demo_spec.cr:33 negated=false matcher=Spec::EqualExpectation(Int32) class=TIGHT expected=42 actual=41 passed=false

==== MUTA ENUMERATION (6 assertions observed) ====
  TIGHT   EqualExpectation             negated=false actual=42                       expected=42       pass=true
  LOOSE   BeNilExpectation             negated=true  actual=Account(@id=7, @balance=100, @owner="ada") expected=—        pass=true  <== WEAK MATCHER (loose pass-set)
  LOOSE   BeAExpectation               negated=      actual=Account(@id=7, @balance=100, @owner="ada") expected=Account  pass=true  <== WEAK MATCHER (loose pass-set)
  LOOSE   BeTruthyExpectation          negated=false actual=100                      expected=—        pass=true  <== WEAK MATCHER (loose pass-set)
  PARTIAL ContainExpectation           negated=false actual="ada lovelace"           expected="ada"    pass=true
  TIGHT   EqualExpectation             negated=false actual=41                       expected=42       pass=false
---- 3 of 6 assertions use a LOOSE matcher ----
NOTE: 'loose' is a structural tag on the matcher's pass-set, NOT a
      claim that the assertion is wrong. That call is a human's.
```

## 7. What the log proves

- **(value, matcher, expected) is observable per assertion.** Every line
  carries the real actual value (`42`, the full `Account(...)` struct, `100`,
  `"ada lovelace"`), the matcher struct, and its expected arg where one exists.
- **Weak matchers are ENUMERATED and flagged, tight ones are not.** The
  `be_nil`, `be_a`, `be_truthy` lines carry `class=LOOSE` and the
  `<== WEAK MATCHER` flag; both `eq` lines carry `class=TIGHT` and no flag —
  including the `eq` that *failed*. The flag is a property of the matcher, not
  of pass/fail.
- **The loose `Account.should_not be_nil` is surfaced exactly as intended:** a
  rich three-field value checked only for non-nil-ness, tagged LOOSE with
  `expected=—` (no expected argument — the tell of a coarse predicate).

## 8. Assertion outcome vs. exception (correction #2)

The demo's last two examples separate the two ways a spec "goes red":

- **Assertion failure** — `demo_spec.cr:33`, `(40+1).should eq(42)`. The aspect
  emits a record **before** the failure: `matcher=EqualExpectation expected=42
  actual=41 passed=false`. Spec reports it as a **failure (`F`)**. The red is
  *attributed to a specific (value, matcher)*.
- **Exception before any assertion** — `demo_spec.cr:37`, `raise "boom"`. The
  aspect emits **nothing** — no `should` was reached. Spec reports it as an
  **error (`E`)**. There is no (value, matcher) to attribute, and the log's
  silence says exactly that.

So the aspect's record distinguishes "a spec died at a known assertion"
(record present, `passed=false`) from "a spec died before asserting anything"
(no record). That distinction is the precondition for payoff (2): only an
assertion whose (value, matcher) was captured can have a mutation's outcome
decided without a rerun.

## 9. Limitations / honesty

- `be_a`'s record lacks negation and call-site (`(match-hook)`, `negated=?`),
  because the fallback hooks `match`, which is not handed those. A
  `should_not be_a` would show as a match-hook line too; disambiguating it
  would need the entry-point overload, which is the one that resists wrapping.
- `match` is (harmlessly) recomputed for the log on the primary path; fine for
  these pure matchers, but a matcher with side-effecting `match` would be
  observed twice. Noted, not hit.
- Classification is a static table over stdlib matcher structs; a custom
  matcher would fall through to `TIGHT` until listed.

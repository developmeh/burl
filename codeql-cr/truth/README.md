# The ground-truth set

Small Crystal programs that each hold one flaw, a `must`, beside a twin with
the one change that makes it safe, a `must-not`. With them, a run of the
queries answers a question the fixture tests cannot: of the real flaws, how
many do the queries report, and how many safe twins do they wrongly report?

The fixture tests under `ql/test/security` check that a query's answers have
not changed. This set checks that the answers are right.

## What is here

- `flawed/` and `fixed/`, one folder per class: `sql`, `shell`, `path`,
  `url` (the host of an outgoing request), `tls` (certificate validation
  turned off), `hash` (a secret in a weak hash), `remote` (one case for each part of a request; the `kemal_*` cases
  open with a stand-in for Kemal, so they compile with the standard
  library alone, and are counted with the names of `../kemal-names`),
  and `approx` (programs
  that hold a `must` and a `must-not` side by side). A fixed twin has the
  same file name, the same class and the same method shape as its flawed
  program. Only the defense differs.
- `cases.tsv`, the manifest. It has one row for each place that must or must
  not be reported, with these columns:
  - `anchor`: text that the row's line holds, so that a line moved by an edit
    is caught;
  - `class`: sql, shell, path, url, tls or hash. The taint query of a url row
    is `RequestForgery`. A tls or hash row has only a syntax query,
    `TlsValidationOff` or `WeakSecretHash`;
  - `source_kind`: remote, local, none, or pending until a kind is settled;
  - what each family of queries must do there: the syntax query of the
    class, the taint query of the source kind, and the engine's query of the
    class. The values are `must`, `must-not`, `known-miss` (a flaw the family
    is known not to report, counted against it), `known-false` (a safe line
    it is known to report, counted against it) and `-`;
  - `cause`: for each family that is `known-miss` or `known-false` on the
    row, `family:word`, with a word from the lists below.

## Causes

Why a family misses a flaw:

| Word | Meaning |
|---|---|
| `one-call` | The value is built on earlier lines; the syntax query reads one call. |
| `other-object` | The value goes into a method of another object or module. |
| `block` | The value goes through a block: a yield, `String.build`. |
| `source` | The input is one the model does not have as a source. |
| `sink` | The use is one the model does not have as a sink. |
| `test-rule` | A test-named call that guards the use counts as a check whatever it tests: what a pattern admits, and which way the test points, are not read. |
| `later-write` | A local is given the value later in the text than its read, in a block that can run first. |
| `stop-too-wide` | A stop passes over a value that can still do harm. |
| `same-name-constant` | The constant is assigned where the database does not hold it (a macro block, a dependency), and another constant of the same last name is a hash of fixed text: constants are matched by last name. |

Why a family reports a safe line:

| Word | Meaning |
|---|---|
| `bound-value-as-sql` | A value bound to a prepared statement (`stmt.exec(value)`) is read as the statement's SQL text. |
| `no-check-stop` | A raising check or an allow-list before the use is not a stop for this kind. |
| `no-stop-through-local` | A stop that holds for a call pasted directly does not hold for a local assigned from it. |
| `check-on-call` | The check is on a call, such as `record.label`, not on a bare local. |
| `check-on-result` | The check is on what the join gave, after the join. |
| `check-in-callee` | The check is inside a method that gives the value back. |
| `one-sided-basename` | A basename with literal text on one side only. |
| `table-lookup` | A value looked up by the input is taken to carry the input. |
| `false-source` | A value named like a request that is not one. |
| `name-match-build` | `build` or `prepare` on something that is not a database. |
| `by-design-syntax` | The syntax query reads no flow, so it reports what flow would clear. |
| `taint-lacks-syntax-stop` | The syntax query has a stop the taint query lacks. |
| `wrong-kind` | The right line, reported as the wrong kind of input. |
| `same-name-constant` | A hash of fixed text shares its last name with a constant that is not fixed text: constants are matched by last name over the whole database. |
| `call-keeps-argument` | What a call gives back is taken to hold what the call was given, though the method it reaches puts that where it does no harm. |
- `fixture-misses.tsv`: every `missed` and `false_positive` method of the
  fixtures, with the cases that hold its shape here, or why none does.
- `mutants.tsv`: one line of the library per row, each a source, sink,
  receiver or stop, with what to replace it by and which case should then
  fail.

## Running it

    codeql-cr/truth/check-manifest.sh            # no CLI; seconds
    CODEQL_CR_PACK=<pack> codeql-cr/truth/run.sh [WORKDIR]
    TRUTH_KEMAL_NAMES=off CODEQL_CR_PACK=<pack> codeql-cr/truth/run.sh [WORKDIR]
    CODEQL_CR_PACK=<pack> codeql-cr/truth/mutants.sh WORKDIR [ID...]

`run.sh` prints K of N (flaws reported) and F of M (safe lines reported) for
each family, and lists every miss and every wrong report. It fails when a
`must` row is not reported, when a `must-not` row is reported, when a
result lands on a line the manifest does not name, and when a `known-*` row
changes. In the last case the manifest is updated in the same change, so a
fix is recorded and a miss cannot come back unseen.

`run.sh` passes the model pack `codeql-cr/kemal-names` and fails when it is
absent. With `TRUTH_KEMAL_NAMES=off` it runs as the pack for others does,
with the three request-context lists empty: the `remote/kemal_*` rows that
need the names then read otherwise and the run is red on them, which is
the control that the names, and nothing in the library, switch the rule
on.

`mutants.sh` prints T of U: how many of the library's lines, once broken,
turn a test or a case of this set that their row names. A row names a
case by its id, a fixture by its folder under `ql/test/security` or by a
method of its `test.cr` (`named.sh` reads the logs and says which one
turned). A mutant that turns only something else is printed as
"RED, NOT AS NAMED", one whose queries or bench could not run as
"DID NOT RUN"; neither counts in T, and either makes the run fail.

## The rule for a change that makes a query report less

It lands only if every `must` row is still reported, and T does not fall.
It is judged first by what it keeps.

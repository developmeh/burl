# Calls by name, or calls the compiler resolved

A measurement for plan 2459, slice 5, taken on burl's backend on
2026-12-12. It is for whoever decides whether codeql-cr's queries stay on
the syntax tree or move to a tree the compiler has type-checked. It says
what each reading does to the rows the security queries print, and what the
type-checked reading costs.

## The two readings

The security queries read the syntax tree. `SqlInterpolation` takes
`db.exec("... #{name} ...")` for a database call because the method is
called `exec`, and it takes `name` for a value of someone's choosing because
it is not written as a literal. It knows neither what `db` is nor what
`name` holds.

The compiler knows both once it has type-checked the program. The other
reading asks it: which method does this call reach, and what type does this
value have?

`resolved_calls.cr` is that question as a program. It is built on the
compiler's own sources, runs the semantic pass over a program without
generating code, and prints one line per call, per argument and per pasted
value. `both_readings.py` matches those lines to the queries' rows by file,
line and method name.

## What was measured

The rows are the 187 that `demo/security.sh` printed for `backend/src`: 122
for `SqlInterpolation` at 107 places, 65 for `UncheckedPathJoin` at 48
places, none for `ShellInterpolation`. The facts come from three programs,
type-checked with Crystal 1.21.0: `backend.cr`, `mcp.cr`, and one file that
requires all 470 specs.

`ui/src` has 24 more rows. They are not measured: one of ui's shards could
not be fetched where this ran, and a program type-checks only with every
shard it requires.

### Where each call goes

| The row's call reaches | SqlInterpolation | UncheckedPathJoin |
|---|---|---|
| the database library (crystal-db, the sqlite3 shard) | 112 | |
| a method of burl's own that takes SQL text | 10 | |
| the standard library's `File.join` | | 65 |

The 110 rows that `SqlInterpolation` found by the method's name all reach
the database library. No row had a name that fooled it. The 10 rows that
reach burl's own methods were found by their text, which starts like SQL;
a reading that wanted a database call at the end would lose them unless it
also followed the text through those methods.

### What each pasted value is

| The pasted value is | SqlInterpolation | UncheckedPathJoin |
|---|---|---|
| a constant set to a string literal | 36 | |
| a constant set to something computed | 6 | |
| a number, a Bool, nil or an enum | 4 | 13 |
| any other type, a String among them | 76 | 52 |

The first three kinds cannot hold text of someone's choosing, and a reading
with types would drop them: 59 of the 187 rows. With them go 42 of the 107
`SqlInterpolation` places and 2 of the 48 `UncheckedPathJoin` places, the
ones where every pasted value is of those kinds.

### What the type-checked reading sees and the rows do not

- 9 calls reach the database library with a pasted value that no row has.
  In each the value is pasted into a bound parameter, not into the SQL, so
  the query was right to pass them over.
- 14 calls open a database at an address with a value pasted in. None of
  the three queries asks about that argument.
- `backend/src` writes 10 calls that start a program. The compiler resolved
  9, the same 9 the database has. The tenth is inside a macro branch for
  another operating system: the extractor does not read macro bodies, and
  the compiler does not type that branch on Linux.

### What the compiler does not type

It types what a program reaches, on the platform it is compiled for.
`backend.cr` and `mcp.cr` reach the calls of 157 rows. The other 30 rows are
typed only when the specs are compiled as well. The syntax tree has all 187
from the source files alone.

## What the type-checked reading costs

- **A program that type-checks.** Every shard has to be present, at the
  version the program builds with.
- **The compiler's internals.** `resolved_calls.cr` requires the compiler's
  source files one by one and reads fields that carry no promise between
  Crystal versions. The typed tree also hides code that the syntax tree
  shows. A plain walk of it missed about 20 of the 187 rows, in four ways:
  a method that yields is typed on the call that passes it a block, a proc
  literal keeps its code in a method node, a default value sits in a node
  that lists no children, and a class with subclasses keeps typed methods
  on a second type. Each was found because a row from the syntax reading had
  no fact to match. `control/program.cr` now has one of each.
- **LLVM.** The compiler's sources link it. The tool is 37 MB and needs
  `llvm-config` to build.
- **Time.** On a 4-core x86_64 machine: 30 seconds to build the tool, then
  14 seconds to type-check `backend.cr`, 12 for `mcp.cr` and 42 for the
  specs. The extractor reads `backend/src` in 2.

## Running it

`run.sh` builds the tool and checks it against the control:

```
nix develop .#codeql-cr
LLVM_CONFIG=/path/to/llvm-config codeql-cr/resolved/run.sh
```

`control/program.cr` is a small program with one case of everything the
tool has to see, and `control/EXPECTED.tsv` holds the facts it must print
for it. The names of methods in the standard library are part of those
facts, so the file is for Crystal 1.21.0.

To take the measurement again, write the rows, print the facts, and match
them:

```
SECURITY_WORK=/tmp/sec codeql-cr/demo/security.sh
codeql-cr/resolved/run.sh facts backend/src/backend.cr backend/src LIB >backend.tsv
codeql-cr/resolved/run.sh facts backend/src/mcp.cr backend/src LIB >mcp.tsv
sort -u backend.tsv mcp.tsv >programs.tsv
codeql-cr/resolved/both_readings.py /tmp/sec/findings backend programs.tsv specs.tsv
```

`LIB` is a directory with the backend's shards, laid out as
`backend/shards.nix` lays them out for the build. `specs.tsv` is the facts
for a file that requires every `backend/spec/*_spec.cr`. The commands need
what a backend build needs, `pkg-config` and OpenSSL's headers among them.

`both_readings.py --rows OUT.tsv` writes each row with its three readings.
`--verdicts FILE` adds a column from someone's reading of the rows, which
is how the numbers here were set beside the triage of slice 4.

Nothing here runs in a check, and no check or package depends on it.

## Questions this answers

- Did reading calls by name get any row wrong on the backend? No.
- How many rows would types remove? 59 of 187.
- Would resolved calls add rows to the three queries? No.
- What does it take to ask the compiler? A program that type-checks, a tool
  tied to one Crystal version, LLVM, and about a minute per run.

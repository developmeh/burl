# codeql-cr demo: three syntax-only security queries on a toy Crystal app

This directory runs the codeql-cr extractor (`../src/`) over a small
Crystal program with security bugs planted in it on purpose, then runs
three queries and checks what they find. Some queries are wrong on
purpose, and the demo shows where and why.

The app is a toy written for this demo. Its bugs are not findings in any
real project.

## Run it

From the top of the burl checkout:

    just codeql-demo

It takes `codeql` and `crystal` from `devShells.codeql-cr`, whatever is on
your `PATH`, works in a temp directory, and deletes it at the end. To keep
the databases and the full CLI output, set `DEMO_WORK`:

    DEMO_WORK=/tmp/codeql-cr-demo codeql-cr/demo/run.sh

burl's flake reads git's tracked set, so a file git does not know would be
left out of the pack without a word. `run.sh` refuses to start (exit 2)
while any file under `codeql-cr/` is untracked; `git add` it first.

It takes about a minute, most of it compiling the app and the queries.
Its output should match `EXPECTED.txt` line for line, and it exits 1 if
any planted case comes out other than planted.

## What it does, in order

The section numbers match the `==` headings in `EXPECTED.txt`.

1. Builds the extractor pack with `nix build .#codeql-cr-pack`, and
   prints how many lines the extractor (`../src/`) and the dbscheme are.
   Most of the dbscheme is generated: one table per class of the
   compiler's AST.
2. Builds the app with `crystal build` and runs it, including inputs that
   exploit the planted bugs. `ping "a.test; echo INJECTED"` prints
   `INJECTED`, so the shell-out really goes through a shell; `read
   "../secret.txt"` prints a file outside the notes directory; `find` prints
   the injected SQL. The safe variants of each print the input as data or
   refuse it.
3. Makes a CodeQL database of `app/`. All 5 files parse.
4. Runs the queries. For each one it prints the query's source
   (`-- ql/src/<name>.ql`), then its result (`-- result`): file, line,
   the enclosing def, and the value that was pasted or joined. A query
   run again in step 6 prints only its result.
5. Reads every `# DEMO <query> <planted as>` comment in `app/src` and
   checks the query results against it.
6. Makes a database of `broken/`, where one file has a syntax error, and
   shows what is lost.

## The files

| File | What it is |
| --- | --- |
| `run.sh` | The whole demo, steps 1 to 6 above. |
| `EXPECTED.txt` | The real output of `run.sh`. |
| `app/shard.yml` | The app's shard. No dependencies. |
| `app-check.sh` | The behaviors of section 2, asserted without CodeQL: `checks.codeql-cr-demo-app` runs it on every `nix flake check`. |
| `app/src/pingnote.cr` | `main`: reads `DIR COMMAND [ARG]` and calls the code below. Requires the four files under `pingnote/`. |
| `app/src/pingnote/shell.cr` | Four ways to run `echo pong HOST`: interpolated into a shell command (unsafe), an argument array (safe), interpolated with `Process.quote` (safe), and built into a variable first (unsafe). |
| `app/src/pingnote/store.cr` | A generic `Store(T)`, a stub `DB` module that prints the SQL it is given, and three queries: interpolated (unsafe), bound parameter (safe), interpolated `Int32` (safe). |
| `app/src/pingnote/files.cr` | Three ways to read a note: joined with no check (unsafe), resolved and checked against the notes directory (safe), and "checked" on the wrong value (unsafe). |
| `app/src/pingnote/commands.cr` | Two macros that write defs: a top-level `{% for %}` that writes `log_info` and `log_warn`, and `macro shell_command`, which writes an unsafe shell-out. One plain top-level def, `log_error`, for comparison. |
| `broken/notes.cr` | Two valid defs. |
| `broken/pings.cr` | Two defs and an unsafe shell-out, with one missing `)`. |

The queries are in `../ql/src/`: `ShellOutInterpolation.ql`,
`SqlInterpolation.ql` and `UncheckedPath.ql`, next to the two from slice 2,
`TopLevelDefs.ql` and `ParseErrors.ql`.

## What the extractor records

What these queries read (see `../ql/lib/crystal.dbscheme`, under "Crystal:
calls by name"):

- `calls`: method name, the receiver's source text, the number of
  positional arguments, and the enclosing def as `A::B.m` or `A::B#m`.
- `call_args`: each positional argument, its kind (string literal,
  interpolation, anything else) and its source text.
- `interpolations` and `interpolation_parts`: each `"...#{...}..."` and
  its pieces, literal text or an expression's source.

These tables do not record named arguments, so `Process.run(cmd, shell:
true)` and `Process.run(cmd)` look the same to the queries. Nothing records
types or which def a call reaches. The database also holds the full AST,
which the queries of this demo do not read (`../README.md`, "What the
database holds").

## What to expect, case by case

Section 5 of `EXPECTED.txt` is this table. "planted as" is the `DEMO`
comment on that line.

| Line | Query | Planted as | Why |
| --- | --- | --- | --- |
| `shell.cr:7` | shell | found | `Process.run("echo pong #{host}", shell: true, ...)`. |
| `shell.cr:14` | shell | safe | Argument array: the first argument is a plain string. |
| `shell.cr:20` | shell | safe | The only expression pasted in is `Process.quote(host)`, which the query skips by its source text. |
| `shell.cr:27` | shell | missed | `system(command)`: the interpolation is on the line above, in a variable. The query sees one call with one plain argument. Finding it needs data flow. |
| `commands.cr:27` | shell | missed | `system("{{program.id}} #{arg}")` inside `macro shell_command`. A macro body is text until it is expanded, so the extractor never sees this call. The app runs it: `echo "hi; echo INJECTED"` prints `INJECTED` in section 2. |
| `store.cr:39` | sql | found | The title is pasted into the SQL. |
| `store.cr:44` | sql | safe | The title is passed as a bound parameter. |
| `store.cr:50` | sql | false-positive | `limit` is an `Int32` and cannot carry SQL, but the query does not know types. |
| `files.cr:10` | path | found | `File.join(@dir, name)` in a def with no check. |
| `files.cr:15` | path | safe | The def calls `starts_with?` on the resolved path. |
| `files.cr:26` | path | missed | The def calls `starts_with?`, but on `name`, to hide drafts. The query only asks whether the def calls `starts_with?` at all. Section 2 shows `read-visible "../secret.txt"` reading the file. |

Two more things section 4 and section 6 show:

- `TopLevelDefs` lists only `log_error`. `log_info` and `log_warn` are
  written by the `{% for %}` loop, so they are not in the database, though
  every command in section 2 prints an `[info]` line from `log_info`.
- In `broken/`, the parser stops at the first error and has no recovery,
  so `pings.cr` gives no defs and no calls: `TopLevelDefs` lists only the
  two defs in `notes.cr`, and `ShellOutInterpolation` finds nothing,
  though `pings.cr` holds the same unsafe shell-out as `shell.cr:7`. The
  error is reported at line 10, the `end` after the missing `)` on
  line 9.

## Checked without CodeQL

The CodeQL CLI is unfree and may not be redistributed, so nothing here
that needs it is a flake check. What can be checked without it is:

- `checks.codeql-cr-demo-app` builds the app and runs `app-check.sh`:
  every bug in the table above can be exploited, and every safe variant
  takes the same input as data.
- `checks.codeql-cr-spec` compares the extractor's TRAP for every file
  under `app/src` and `broken/` with its copy in `../spec/golden/`, so a
  change to what the queries read shows up there first.

What only `just codeql-demo` shows is the queries' results.

## Versions

The extractor and the app build with burl's own Crystal, 1.21.0 (step 2
of `EXPECTED.txt` prints the version), because `../flake-module.nix`
uses `pkgs.crystal` from burl's flake. The CodeQL CLI is 2.25.6, from
nixpkgs.

Under Crystal 1.19.1 every result table and every planted-case row is the
same (measured 2026-12-10). The extracted data differs in one end column:
1.19.1 gives no end location for the backtick string at `shell.cr:20`,
and 1.21.0 does.

That comparison was of the tables for calls by name. The AST tables are
generated from the compiler's classes, so under 1.19.1 they are that
compiler's, and how they differ from 1.21.0's has not been measured.

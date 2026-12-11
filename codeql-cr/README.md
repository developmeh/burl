# codeql-cr

A CodeQL extractor for Crystal, and queries over what it extracts. It is
for someone who wants to run CodeQL queries on Crystal code, or to change
the extractor. CodeQL has no Crystal support of its own, so this reads
Crystal with the compiler's own parser and writes the TRAP files the CodeQL
CLI loads into a database.

It is built inside burl and moves to its own repository once it is
promoted. It is syntax only: calls are matched by name, and nothing knows
types or follows data.

## Build the pack

The CLI loads an extractor from a pack directory:

    nix build .#codeql-cr-pack

The pack holds `codeql-extractor.yml`, `crystal.dbscheme`, the two scripts
under `tools/`, and the extractor binary under `tools/linux64/`. It is
Linux only. Pass the pack to the CLI by its resolved store path: the CLI
does not look inside a symlinked root such as `result/`.

    codeql database create db --language=crystal \
      --search-path="$(readlink -f result)" --source-root=path/to/crystal
    codeql query run --database=db --additional-packs=codeql-cr/ql \
      codeql-cr/ql/src/TopLevelDefs.ql

`nix develop .#codeql-cr` gives a shell with the CLI and burl's Crystal.

## Run the demo

    just codeql-demo

It builds the pack and a toy app with planted bugs, makes databases, runs
the queries and checks each planted case. [`demo/README.md`](demo/README.md)
says what each step shows, and `demo/EXPECTED.txt` is its output.

## What is here

| Path | What it is |
| --- | --- |
| `src/codeql_cr.cr` | The extractor: parses each file, writes its TRAP, and copies the source into the database's source archive. |
| `src/main.cr` | The `codeql-cr-extractor` command. |
| `pack/` | `codeql-extractor.yml` and the `tools/` scripts the CLI runs. |
| `ql/lib/` | `crystal.dbscheme`, the database's tables, and `Crystal.qll`, the classes queries use. |
| `ql/src/` | The queries: `TopLevelDefs`, `ParseErrors`, `ShellOutInterpolation`, `SqlInterpolation`, `UncheckedPath`. |
| `spec/` | The specs, and `spec/golden/`, the TRAP for every fixture and demo file. |
| `tools/dbscheme_check.cr` | Compares the tables the extractor writes with the dbscheme. |
| `fixtures/` | Small inputs; `fixtures/broken/` does not parse, on purpose. |
| `demo/` | The demo. |
| `flake-module.nix` | The package, the pack, the dev shell and the checks. |

The database holds files and folders, top-level `def`s, every call (name,
receiver text, positional argument count, enclosing def), each positional
argument (string literal, interpolation, or other, with its source text),
every string interpolation with its parts, and one diagnostic per file that
does not parse.

## Checks

Four flake checks, in the `shards` component, none of which needs the CLI:

- `codeql-cr-spec`: the specs, including the TRAP goldens. After a change
  meant to alter the TRAP, rerun the specs with `CODEQL_CR_RECORD=1` and
  review the golden diff.
- `codeql-cr-dbscheme`: every table the extractor writes is in
  `crystal.dbscheme` with the same number of columns, and every table
  there is written.
- `codeql-cr-demo-app`: the demo app builds, and its planted bugs and safe
  variants behave as the demo says.
- `codeql-cr-no-burl`: `src/` names nothing of burl.

`just spec codeql-cr` builds `codeql-cr-spec`. `just codeql-cr-no-codeql`
shows that no check or package needs the CLI to build.

## Limits

- **One syntax error loses the whole file.** The compiler's parser stops at
  the first error. The file gets its `files` row and a diagnostic, and
  nothing from its code, including the valid code before the error.
- **Code written by macros is not seen.** A macro body is text until the
  compiler expands it, and the extractor reads source before expansion.
  A `def` or call inside `macro ... end` or `{% ... %}` is not in the
  database.
- **Calls are matched by name.** Nothing resolves which `def` a call
  reaches, or what type a value has. The demo shows a false positive and
  two false negatives that follow from this.
- **Named arguments are not recorded**, so `Process.run(cmd, shell: true)`
  and `Process.run(cmd)` look the same.
- **End positions can be missing.** The parser gives no end location for
  some nodes; the extractor then writes the start as the end.
- **Columns are untested on non-ASCII lines.** The pack declares UTF-8
  columns, and no input here has non-ASCII text, so whether the parser's
  columns agree with them is unknown.

## The CodeQL CLI's terms

The CLI is not part of this repository. Its `LICENSE.md` (the GitHub CodeQL
Terms and Conditions) allows analysis of a codebase released under an
OSI-approved license, and allows generating databases for automated
analysis, CI or CD only for such a codebase "hosted and maintained on
GitHub.com". It may not be redistributed. So the CLI stays out of every
check and every cache, and comes only from `devShells.codeql-cr`. Whether
the extractor may run in CI depends on that GitHub clause, which is not
decided.

## References

- burl notebook, plan 2459: "PLAN -- CodeQL for Crystal: security queries
  over burl's own code first, a general Crystal pack for others later".
- [ADR-0073](../docs/adr/0073-a-codeql-extractor-for-crystal-on-the-compilers-parser-kept-in-burl-until-promoted.md).

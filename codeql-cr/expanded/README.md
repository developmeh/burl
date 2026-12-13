# What the compiler expands macros to

A tool for plan 2459, slice 9. It is for someone who wants a codeql-cr
database to hold the code that macros write, beside the code as written.
It asks the compiler, because only the compiler knows: a macro's body is
text until a program is type-checked, and what the text becomes depends on
the call, the types and the system the program is built for.

The extractor does not run this and no flake check does. The extractor
reads files with the parser and nothing else. This tool is the compiler
without its code generator, built on the compiler's own sources, so it
links LLVM and needs the program's shards. It runs when someone asks.

## The two steps

`expansions.cr` type-checks one program and prints one line for every
macro expansion the compiler made for code written under a directory:
where it happened, which macro it was, and the exact text the compiler
generated. The head of `expansions.cr` describes each field.

    codeql-cr/expanded/run.sh expansions --lib backend/lib \
      --target x86_64-unknown-linux-gnu backend/src/backend.cr backend/src \
      >linux.jsonl

`codeql-cr-extractor expansions` reads those lines, parses each text with
the parser the extractor reads files with, and writes the trees to the
database. It needs no compiler. Give the lines to the CLI when the
database is made:

    codeql database create db --language=crystal \
      --search-path="$(readlink -f result)" --source-root=backend/src \
      --extractor-option crystal.expansions=linux.jsonl

The option takes one file, or a directory, of which every `*.jsonl` is
loaded. Each file is one run: one program, type-checked for one system
with one set of flags. A database made without the option is the database
it was before this tool existed, and the expansion tables are empty.

Run the tool where the program builds. `ROOT` in the first step has to be
the directory the database is made from in the second, because an
expansion is placed by its file's path under it.

## What is in the database afterwards

Every expansion has a row: its kind (a macro call, `{% %}` or `{{ }}`
outside a macro, a hook such as `inherited`, or `method_missing`), the
macro's name and where it is defined, the generated text, the place in a
written file where it happened, and the runs that made it. An expansion
made inside another expansion's text names that one as its parent.

The generated text is parsed into the same tables as written code, and
each of its nodes is marked as expanded. `Ast.qll` leaves marked nodes
out, so a query that imports `Crystal` and reads `Ast::` classes gives the
rows it gave before. A query asks for expanded code by name:

    import Crystal
    import Macros

    from AllAst::Call c, MacroExpansion e
    where e = expansionOf(c) and c.getName() = "run"
    select e.getSite(), e.getMacroName(), c.getTextStartLine()

`AllAst.qll` has the same classes as `Ast.qll` over written and expanded
nodes together. `Macros.qll` has `MacroExpansion`, `ExpansionRun`,
`expansionOf(node)` and `writtenOriginOf(node)`. An expanded node's
location is the place the expansion happened, because that is the only
place in a file it has; its line and column in the generated text are
`getTextStartLine()` and `getTextStartColumn()`. Code the macro was handed and
pasted back, such as a block, keeps the position it was written at.

The same expansion made by two runs is one row that names both runs.
The compiler numbers the variables it invents (`__temp_12`) with one
counter for the whole program, so two runs are compared with those
renumbered.

## Which marks come from which side

From the parser alone, in every database:

- macro definitions, with their names and parameters;
- macro language nodes: `{% if %}`, `{% for %}`, `{{ }}` and the rest,
  inside a macro or outside one;
- hook macros, by name;
- calls that may be macro calls: a call whose name is a macro defined in
  the database, or a call with no receiver whose name is one of the
  standard library's that `Macros.qll` lists. This is a guess by name. It
  cannot tell a macro from a method of the same name, and it misses a
  macro from a shard.

From this tool, and only when its output was loaded:

- which calls were macro calls, and which macro each reached;
- the code each expansion wrote, and the code those wrote in turn;
- methods that exist only because a macro wrote them;
- code that only one of the loaded runs made, such as a branch for one
  operating system;
- macro code in the database that no loaded run expanded.

Each query under `ql/src/macros/` says in its description which side it
reads. The three that read the parser's side give rows on any database.
The four that read this tool's side give none until a run is loaded, so
no rows from them means nothing was loaded as often as it means nothing
was found. `NeverExpanded` is the one to read first: it has a row for
every `{% %}` or `{{ }}` written outside a macro that no loaded run
expanded.

## What it cannot see

- **Code nothing calls.** The compiler types a method when something
  calls it. A macro call inside a method that the program never calls is
  not expanded, in this tool or in a build.
- **Other programs.** One run is one program. A file that program does not
  require has no expansions. Specs are programs of their own.
- **Other systems and flags, unless run.** `{% if flag?(:darwin) %}` takes
  one branch per run. `--target` type-checks for another system without
  building for it, and each system wanted is one more run.
- **What a macro would have written with other arguments.** The text is
  what this program's calls made, not everything the macro can make.
- **A text the parser cannot read back.** The compiler hands its own
  parser some state with the text. The tool records what it can of it.
  An expansion that still does not parse gets its row and the parser's
  message, and no nodes.
- **Types.** The tool type-checks to get the expansions and records
  nothing else of what the compiler learned. Calls in expanded code are
  matched by name like any other.
- **Another Crystal.** It reads compiler internals that change between
  releases. It is written against Crystal 1.21.0.

## The control

    just codeql-expanded

builds the tool and type-checks `../ql/test/macros/program.cr` for Linux
and for macOS. The program has a case of each kind: the standard
library's `getter`, `property` and `record`; a macro of its own, called
at the top level, in a class, in a method and from another macro; a
block handed to a macro; a `lib`, an enum and a `{% if flag? %}` branch
written by macros; each hook; `method_missing`; and a macro call in a
method nothing calls. What the tool prints must be
`linux.expansions.jsonl` and `darwin.expansions.jsonl` beside the program,
line for line. After a change meant to alter the output, read the
difference it prints and copy the new file over only when each changed
line is one the change calls for.

Those two files are also what the query tests in that directory load, so
the tests read expansions this tool printed, and the control says it
still prints them.

    just codeql-macros

runs the query tests with the CLI, then makes a database of the control
program with and without the two runs and checks that the written side
is the same in both.

## Files

| File | What it is |
| --- | --- |
| `expansions.cr` | The tool. |
| `run.sh` | Builds it, and runs it or the control. Its head says what it needs set. |
| `../src/codeql_cr/expansions.cr` | The extractor's side: reads the lines and writes TRAP. |
| `../pack/tools/expansions.sh` | What the pack runs when `crystal.expansions` is set. |
| `../ql/lib/Macros.qll`, `../ql/lib/AllAst.qll` | The classes for queries. `AllAst.qll` is generated. |
| `../ql/src/macros/` | The seven queries. |
| `../ql/test/macros/` | The control program, the two runs, and each query's expected rows. |
| `../fixtures/expansions/` | A run written by hand, with a text that does not parse. |
| `../demo/macros.sh` | What `just codeql-macros` runs. |

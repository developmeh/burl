# codeql-cr: CodeQL queries for Crystal

An extractor that lets GitHub's CodeQL CLI make a database of a Crystal
project, and twenty queries to run on it, sixteen of them security
queries. It is for someone who has a Crystal project and wants to run
these queries on it or write their own. It runs on x86-64 Linux and is
installed with Nix.

## What you need

- **x86-64 Linux and Nix with flakes.** The extractor is one program that
  Nix builds, and it finds its libraries in the Nix store.
- **The CodeQL CLI on your `PATH`.** It is not in this pack and may not be
  redistributed, so you get it from GitHub. Its `LICENSE.md` says which
  code you may analyze with it; read that before you run it on code that
  is not open source. Every command below was run with CLI 2.25.6.
- **A Crystal project.** It does not have to build, and Crystal does not
  have to be installed: the extractor carries the compiler's parser and
  reads each `.cr` file by itself.

## Install

```sh
nix build github:developmeh/burl#codeql-cr-dist --out-link codeql-cr
pack="$(readlink -f codeql-cr)"
```

`pack` holds the path in the Nix store and not the link, because the CLI
does not look inside a directory it reaches through a link. The commands
below use it.

## Make a database

```sh
codeql database create crystal-db --language=crystal \
  --search-path="$pack/extractor" --source-root=path/to/your/project
```

The CLI hands every `.cr` file under the source root to the extractor.
Name your `src` directory as the root to keep the shards under `lib` out.
The extractor's last line says how many files it read and how many did
not parse. A file with a syntax error gets no rows, and the `ParseErrors`
query lists such files.

`$pack/sample` is a small program with faults planted on purpose. Name it
as the source root to try the commands before you point them at your own
code.

## Run a query

```sh
codeql query run --database=crystal-db --additional-packs="$pack/ql" \
  --output=rows.bqrs "$pack/ql/src/security/SqlInterpolation.ql"
codeql bqrs decode --format=csv --output=rows.csv rows.bqrs
```

On the sample, `rows.csv` is:

```csv rows.csv
"file","line","scope","call","why","pasted"
"src/pingnote/store.cr",39,"find","query","db method, SQL text","title"
"src/pingnote/store.cr",50,"recent","query","db method, SQL text","limit"
```

A row is one value pasted into a statement: the file and line of the
call, the method it is in, the call, why the query took the string for
SQL, and the text of the value. Line 39 pastes a title a person typed,
which is the planted fault. Line 50 pastes a number, which is harmless,
and the query cannot tell: it reads what is written and knows no types.

A row is a place to read. Each query's header comment says what its
columns are.

## The queries

Four security queries, in `$pack/ql/src/security/`:

| Query | A row is |
| --- | --- |
| `ShellInterpolation` | A value pasted into the command or an argument of backticks, `system`, or `Process.run`, `.new` or `.exec`, unless it goes through `Process.quote`. A column says whether the call hands the command to a shell. |
| `SqlInterpolation` | A value pasted into a string given to a database method (`exec`, `query_all`, `scalar` and seven more), or into any argument that starts with an SQL keyword in capitals. |
| `UncheckedPathJoin` | A part after the first of `File.join`, `Path.new` or `Path[...]`, or a value pasted into a path with `/` in it given to `File`, `Dir` or `FileUtils`, unless the method tests that variable. |
| `LocalTaint` | A value from `ARGV`, `ENV`, `STDIN`, an HTTP request or a database row that reaches one of the places above, in the same method or another of the same class: a command, the text of a statement, or a part of a path. The row names where the value came in and the locals it passed through. |

The first three start at a call and report whatever is pasted there.
They follow no value from one statement to the next, so a variable that
only ever holds fixed text is a row. `LocalTaint` starts at a value that
comes from outside the program and reports it only where it arrives. It
follows the value through assignments, pasted strings and calls, and
between the methods of one class or module. It loses a value kept in an
instance variable or handed to a method of another object. On the sample
it has no rows for that reason: the sample hands its arguments from one
module to another.

Twelve more security queries, in the same directory. Each looks for one
pattern by how it is written:

| Query | A row is |
| --- | --- |
| `UnboundedRead` | A read that takes all there is: `gets_to_end`, `IO.copy` with no limit, `JSON.parse` or `from_json` of a whole body or file, or an `HTTP::Client` request with no block. A method that names a limit anywhere is passed over. |
| `WorkBeforeAdmission` | In a method named like a request handler (`handle_*` by default), a body read, a file call or a database call written before the method's first call that admits or turns away the caller (`authenticate`, `authorize` and their `!` and `?` forms by default). A column gives the line of that call. |
| `SecretCompare` | An `==` or `!=` with a side named like a secret (`code`, `token`, `secret`, `signature` and four more) and another side that is not fixed text. `Crypto::Subtle.constant_time_compare` does not stop at the first byte that differs. |
| `SqlBuiltEarlier` | A string that starts with an SQL keyword and has a value pasted in, built in one statement and run by a database call in another: what `SqlInterpolation` cannot see. |
| `WireToSink` | A value parsed from JSON that reaches the text of a statement, a part of a path or a command, unless the method tests it against a constant list. |
| `LooseFileMode` | `File.write`, `File.open` for writing, `Dir.mkdir` or `Dir.mkdir_p` with no mode, on a path named like a temporary, spool or config place. Crystal's defaults are 0o644 for a file and 0o777 for a directory. Its weakness is CWE-732, incorrect permission assignment for a critical resource. |
| `VerdictDropped` | A call to a check (`verify?`, `verified?`, `valid?` or `constant_time_compare` by default), written as a statement of its own, so nothing reads its answer. |
| `RescueAdmits` | In a method that answers a check (its name ends in `?`, or its return type has `Decision` in it by default), a `rescue` arm that answers yes (`true`, or a constant `Allowed` or `Granted` by default), so an error inside the check lets the caller through. A column says what the arm rescues. |
| `SecretPrinted` | A value named like a secret (`code`, `token`, `password`, `private_key` and four more) that reaches `puts` and the like, a `Log` call, a span attribute, or the message of a raised error. |
| `Listeners` | Not a fault: every `TCPServer.new`, `UNIXServer.new`, `bind_tcp`, `bind_unix` and `bind`, with its address as written, so a new listener shows as a new row. |
| `SizeFromWire` | A number read from a request header, query or form parameter, or a parsed JSON field, used as a size (`Bytes.new`, `Array.new`, a slice's length, `IO.copy`'s limit) with no comparison or `clamp` on the way. |
| `UnescapedHtml` | A string that holds the start of an HTML tag and has a value pasted in that is not passed through `HTML.escape` or a method named `escape`. |

Each is syntax only, as the four above are, and its header comment says
what it misses.

Four of them match a call, a method or a type by a name your project may
spell its own way: `WorkBeforeAdmission`, `VerdictDropped`, `RescueAdmits`
and `LooseFileMode`. The names are extensible predicates in
`$pack/ql/lib/SecurityNames.qll`, with defaults in
`$pack/ql/lib/ext/names.model.yml`. To add your own, make a model pack:

```sh
mkdir my-names
cat > my-names/qlpack.yml <<'EOF'
name: me/crystal-names
version: 0.0.1
library: true
extensionTargets:
  burl/crystal-all: "*"
dataExtensions:
  - "*.model.yml"
EOF
cat > my-names/names.model.yml <<'EOF'
extensions:
  - addsTo:
      pack: burl/crystal-all
      extensible: admissionCall
    data:
      - ["require_session"]
EOF
```

Then add `:my-names` to `--additional-packs` and pass
`--model-packs=me/crystal-names` to `codeql query run`. Your names are
matched as well as the defaults. `LooseFileMode` passes over calls on a
type that makes owner-only files once `privateFileType` names it; it has
no default. `UncheckedPathJoin` passes over a part a checking method was
given first, once `pathComponentCheck` names that method, by the type it
is called on and a name ending in `!`. It has no default either, and the
query trusts a listed method to raise on a bad part without reading it.

Four queries that describe a database, in `$pack/ql/src/`:

| Query | A row is |
| --- | --- |
| `ParseErrors` | A file the extractor could not parse, with the parser's message. |
| `TopLevelDefs` | A method written directly in a file's body. |
| `DefNodes` | A method or a proc literal, wherever it is written, in file and line order. |
| `AstNodeCounts` | A class of the syntax tree, with how many of its nodes the database holds. |

## How often a row is a fault

The four security queries in the first table were written against burl,
a desktop notebook of about 246,000 lines of Crystal in 738 files. Every
place they reported there was read by hand on 2026-12-12, and a second
reading ruled on each of those places on 2026-12-13. The table is that
ruling. A place is one file and line; it can have several rows.

| Query | Places | Worth changing | Varies, and is fine as it is | Nothing varies |
| --- | --- | --- | --- | --- |
| `SqlInterpolation` | 113 | 0 | 27 | 86 |
| `UncheckedPathJoin` | 63 | 2 | 29 | 32 |
| `ShellInterpolation` | 0 | | | |
| `LocalTaint` | 3 | 0 | 3 | 0 |

So in burl, by the ruling of 2026-12-13, 174 of the 176 places the first
two queries reported were not faults, and the other 2 were. Two thirds of
the 174, the last column, paste only text the source fixes: a constant,
one of two literals, a run of `?` marks, a number. The rest paste a value
that can change while the program runs and are fine for a reason written
somewhere else, such as a check in another method or callers that all
pass a fixed name. The reader has to go and find that reason.
`ShellInterpolation` had no rows because burl starts every program with
its arguments as a list. `LocalTaint` joined 3 of the 679 places where a
value comes in to the 1,450 where one would do harm. Each of the three is
a real path from one to the other. The first reading judged none of them
a fault; the second read the one that runs SQL and agreed.

One project is a small sample. A project that builds SQL from constants
the way burl does will see the same share of rows where nothing varies. A
project that passes request values straight to a database will see fewer
rows that can be dismissed.

## Write your own query

A query lives in a pack of its own that names the library pack:

```sh
mkdir my-queries
cat > my-queries/qlpack.yml <<'EOF'
name: me/crystal-queries
version: 0.0.1
dependencies:
  burl/crystal-all: "*"
EOF
cat > my-queries/Methods.ql <<'EOF'
/**
 * @name Methods
 * @description Every method with its file and line.
 * @kind table
 * @id me/methods
 */

import Crystal

from Ast::Def d, Location l
where l = d.getLocation() and d.getName() != "->"
select l.getFile().getRelativePath() as file, l.getStartLine() as line, d.getName() as name
order by file, line
EOF
codeql query run --database=crystal-db --additional-packs="$pack/ql" \
  --output=methods.bqrs my-queries/Methods.ql
codeql bqrs decode --format=csv --output=methods.csv methods.bqrs
```

On the sample, `methods.csv` begins:

```csv methods.csv 4
"file","line","name"
"src/pingnote.cr",11,"usage"
"src/pingnote.cr",15,"main"
"src/pingnote/commands.cr",13,"log_error"
```

The database holds every node the compiler's parser builds. `$pack/ql/lib/Ast.qll`
has a class for each of the compiler's node classes, named as the
compiler names it and reached as `Ast::Call`, `Ast::Def`, `Ast::If` and so
on. Each has a member for each field of the node: `getArgs(i)` is
`Crystal::Call#args[i]`. Every node also has `getLocation()`,
`getParent()` and `getAChild()`. A proc literal is a `Def` the compiler
names `->`, which the query above leaves out.

`$pack/ql/lib/SecuritySinks.qll` has the calls that run a command, run
SQL or name a path, and `$pack/ql/lib/LocalFlow.qll` has where a value
goes inside a method. The security queries are short because they import
these, and yours can too.

## Run the queries' own tests

Each security query has a fixture, `test.cr`, and the rows it must give
for it. The comments in `test.cr` say which lines must be a row, which
must not, and which the query is known to miss. A test run writes beside
the fixtures, so it runs on a copy:

```sh
cp -r "$pack/ql" ql-copy
chmod -R u+w ql-copy
codeql test run --search-path="$pack/extractor" --additional-packs=ql-copy ql-copy/test
```

It ends with `All 16 tests passed.`

## What is in the pack

| Path | What it is |
| --- | --- |
| `extractor/` | What the CLI loads with `--search-path`: `codeql-extractor.yml`, the database's schema `crystal.dbscheme`, the scripts the CLI calls, and the extractor program. |
| `ql/lib/` | The library pack `burl/crystal-all`: the schema again, `Ast.qll`, `Crystal.qll`, the four files the security queries share, and `ext/names.model.yml`, the default names `SecurityNames.qll` reads. |
| `ql/src/` | The query pack `burl/crystal-queries`: the twenty queries. |
| `ql/test/` | The test pack `burl/crystal-tests`: a fixture and its expected rows for each security query. |
| `sample/` | A small program with planted faults, to try the commands on. |
| `LICENSE` | The MIT license this pack is under. The extractor program also contains the Crystal compiler's parser, which is under the Apache License 2.0. |

## Limits

- **x86-64 Linux with Nix only.** The extractor program is not built for
  macOS, and it is not a static program that runs without the Nix store.
- **Syntax only.** A call is matched by its name. Nothing knows which
  method a call reaches or what type a value has, so `limit` on line 50 of
  the sample is a row although it is a number.
- **The queries here do not see code written by macros.** A method or
  call inside `macro ... end` or `{% ... %}` is text until the compiler
  expands it, and the extractor reads the source before that. A query of
  your own can read it through `AllAst.qll` and `Macros.qll`, in a
  database made with the `crystal.expansions` option from what the burl
  checkout's `expanded/` tool printed.
- **One syntax error loses the whole file.** The parser stops at the
  first error, and the file gets a `ParseErrors` row and nothing else.
- **The schema is that of Crystal 1.21.0.** Source that uses syntax newer
  than that parser does not parse.
- **The queries give tables.** They are `@kind table`, so they run with
  `codeql query run`. `codeql database analyze` and SARIF output want
  `@kind problem` queries. The burl checkout carries those as well, as
  alerts for GitHub code scanning, but this pack ships the table queries.
- **`LocalTaint` stays inside one class or module of one file.** It also
  takes any call to give back what it was given, and does not know which
  branch runs. Its `test.cr` has the cases it gets wrong.

## Questions this answers

- What do I need before I can run a CodeQL query on Crystal code?
- How do I make a database of my project, and which files are left out?
- Which queries are there, and what does a row of each mean?
- How many of a query's rows were faults when someone read them all?
- How do I write a query of my own over the syntax tree?
- What can these queries not see?

## References

- **burl.** `github.com/developmeh/burl`; the pack is built from its
  `codeql-cr/` directory, whose `README.md` is for someone changing the
  extractor.
- **CodeQL CLI.** `github.com/github/codeql-cli-binaries`; its terms are
  `LICENSE.md` in the download.

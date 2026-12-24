# codeql-cr

A CodeQL extractor for Crystal, and queries over what it extracts. It is
for someone who wants to run CodeQL queries on Crystal code, or to change
the extractor. CodeQL has no Crystal support of its own, so this reads
Crystal with the compiler's own parser and writes the TRAP files the CodeQL
CLI loads into a database.

It is built inside burl and moves to its own repository once it is
promoted. It is syntax only: the database holds every node the parser
builds, calls are matched by name, and nothing knows types. One query
follows a value from statement to statement and between the methods of a
class; nothing follows one from an object to another.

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

## Read the AST back with the CLI

    just codeql-ast-query

It makes a database of burl's `backend/src`, counts each class's nodes
with `ql/src/AstNodeCounts.ql`, and compares the counts with the rows of
the extractor's TRAP. Then it runs `ql/src/DefNodes.ql`, which lists every
`Def` node in file and line order, and checks each row against the source
file. It has no file of expected output, because the counts change with
the backend. It exits 1 if anything differs.

## Run the security queries

    just codeql-security

It runs the queries of `ql/src/security/` twice. First on their own
fixtures, with `codeql test run`: each directory under `ql/test/security/`
has a `test.cr` and an `.expected` file of the rows the query must give
for it, and the comments in `test.cr` say which lines must be a row, which
must not, and which the query is known to miss. Then it runs them over
burl's `backend/src` and `ui/src` and prints how many rows each has. With
`SECURITY_WORK=<dir>` the rows are kept, in `<dir>/findings/`. It exits 1
if a fixture's rows differ from its `.expected` file.

| Query | A row is |
| --- | --- |
| `ShellInterpolation` | A value pasted into the command or an argument of backticks, `system`, or `Process.run`, `.new` or `.exec`, unless it goes through `Process.quote`. A column says whether the call hands the command to a shell. |
| `SqlInterpolation` | A value pasted into a string given to a database method (`exec`, `query_all`, `scalar` and seven more), or into any argument that starts with an SQL keyword in capitals. |
| `UncheckedPathJoin` | A part after the first of `File.join`, `Path.new` or `Path[...]`, or a value pasted into a path with `/` in it given to `File`, `Dir` or `FileUtils`, unless a test of that variable guards the join: an `if` or `unless` on the test that raises, returns, nexts or breaks, as an earlier statement of the same list of statements, or the join inside a branch of the test, with nothing changing the variable in between. |
| `LocalTaint` | A value from `ARGV`, `ENV`, `STDIN`, an HTTP request or a database row that reaches one of the places above, in the same method or another of the same class: a command, the text of a statement, or a part of a path. The row names where the value came in and the locals it passed through. |
| `UnboundedRead` | A read that takes all there is: `gets_to_end`, `IO.copy` with no limit, `JSON.parse` or `from_json` of a body or of `File.read`, or an `HTTP::Client` request with no block. Passed over when the method names a limit anywhere (`max`, `limit` or `cap` as a word in a name, or `IO::Sized`), whether or not that limit bounds this read. |
| `WorkBeforeAdmission` | In a method whose name starts with a `handlerPrefix`, a body read, a call on `File`, `Dir` or `FileUtils`, or a database call, written above the method's first call named by `admissionCall`. A method that makes no such call is not looked at, so admission done by its caller is out of its sight, and the order is the order lines are written in. |
| `SecretCompare` | An `==` or `!=` where one side is named like a secret (`code`, `token`, `cookie`, `secret`, `proof`, `mac`, `hmac` or `signature` as a word of its name) and the other is not a literal or a constant. `Crypto::Subtle.constant_time_compare` is the compare that is not a row. The name is all it reads. |
| `SqlBuiltEarlier` | A string with a value pasted into it that starts like SQL, built in one statement and handed as the statement of a database call in another: through locals, `+=` and `<<`, a call's result, or a method of the same class, as `LocalFlow` follows a value. The case `SqlInterpolation` cannot see. |
| `WireToSink` | A value parsed out of JSON (`JSON.parse`, `from_json`, `JSON::PullParser.new`) that reaches a statement, a path or a command, followed and stopped as `LocalTaint` follows and stops a value, and stopped also where the method tests the same expression against a constant list (`LIST.includes?(x)`, `x.in?(LIST)`). |
| `LooseFileMode` | `File.write`, `File.open` to write or append, `Dir.mkdir` or `Dir.mkdir_p` with no mode, on a path that holds `Dir.tempdir` or a name with `tmp`, `temp`, `spool` or `config` as a word. Crystal's defaults are 0o644 and 0o777 before the umask. A path from a type `privateFileType` names, or a call inside its block, is passed over; `File.tempfile` makes 0o600 files and is left out. Its weakness is CWE-732, incorrect permission assignment for a critical resource. |
| `VerdictDropped` | A call named by `verdictCall` written as a statement with more statements after it, so nothing reads its answer. The last statement of a body is taken as used. |
| `RescueAdmits` | In a method whose name ends in `?`, or whose return type has a `checkReturnType` in it, a `rescue` arm whose value is `true` or a constant named by `yesConstant`, or that holds `return true`: a check that answers yes when it fails. The last column names what the arm rescues. |
| `SecretPrinted` | A value named like a secret (`code`, `secret`, `seed`, `token`, `passphrase`, `password`, `private_key`) that reaches `puts`, `print`, `p` or `pp` (bare, or on `STDOUT` or `STDERR`), a `Log` call or its block, a span attribute, or a raised error's message, followed as `LocalTaint` follows a value and passed over once it becomes a number or a Bool. The name is all it reads. |
| `Listeners` | Not a defect query: every `TCPServer.new`, `UNIXServer.new`, `bind_tcp`, `bind_unix` and `bind` call, with its address as written, so a new listener is a new row in a diff of the rows. `bind` is matched by name, so some rows are other methods of that name. |
| `SizeFromWire` | A number read from a request header, query or form parameter (`to_i` and the like, written directly or as `x.try(&.to_i64?)`), or from a parsed JSON field (`as_i`, `as_i64`), that reaches a size: `Bytes.new`, `Slice.new`, `Array.new`, the length in `x[start, length]`, or `IO.copy`'s limit. Passed over when the method compares a local it passes through with a constant, a number or an instance variable, or when it goes through `min` or `clamp` given one. |
| `UnescapedHtml` | A value pasted into a string whose written text starts an HTML tag (`<` or `</` and an HTML element's name, or `<!`), unless the value is `HTML.escape(...)` or a call with no receiver named `escape`, `escape_html` or `html_escape`. A pasted literal or constant is passed over; a value escaped a line earlier is still a row. |

A row is a place to read, and no more. These queries read the syntax
tree, so they see a named argument and the parts of an interpolated
string, and a value written in the source (a string, a number, an
all-capitals constant) is never a row. The first three follow no value
from one statement to the next, so a variable that only ever holds fixed
text is a row. On 2026-12-12 `SqlInterpolation` had 128 rows at 113
places in the two trees, `UncheckedPathJoin` had 83 rows at 63 places,
and `ShellInterpolation` had none, because every one of the 12 program
starts it saw passes its arguments as a list. The lane read every place and
proposed that none of the SQL places is a fault and that 2 of the path
places are worth changing; plan 2459's notes have the reading of each
place, and the ruling is not the lane's.

`LocalTaint` asks the opposite question. The first three start at the
call and report whatever is pasted there. `LocalTaint` starts at a value
that comes from outside the program and reports it only where it arrives.
It follows the value through assignments, `+=` and `<<`, pasted strings,
branches and block parameters. A call is taken to give back what it was
called on and what it was given, so `name.strip` and `File.join(root,
name)` hold what `name` held. A call with no receiver, or on `self`, is
followed into the method of that name in the same class or module, and
back out through what the method returns. The value stops at a number
(`to_i`, `.as(Int64)`, `size`), at `Process.quote` for a command, and at
a `File.basename` pasted between literal text on both sides, or a
local the method tests, for a path (a bare basename can be `..`). An assignment ends what a
local held only when it always runs: one inside a branch, a loop or a
block does not. `ql/lib/LocalFlow.qll` is the whole of it, and
`ql/test/security/LocalTaint/test.cr` has a planted path through four
assignments, the same path stopped by a quote, and the cases it gets
wrong.

On 2026-12-12 it had 1 row in `backend/src` and 2 in `ui/src`. The two
trees have 679 places where such a value comes in and 1,450 where one
would do harm, and these are the three pairs it could join. One pastes
table names, read from the database's own schema and with their quotes
doubled, into a `PRAGMA`. One is a hook for scenarios that runs a
statement it is given in an environment variable, which its comment says
is what it is for. One joins the names of the files in a directory back
onto that directory, which the environment named. The lane proposes none
of them as a fault. What that is worth depends on what the query cannot
see: a value kept in an instance variable, or handed to a method of
another object, is lost, and many of burl's values travel that way.

The same reading of a method answers a question the first three leave
open: which of their rows paste only text the source fixes. Counting a
constant by its name and a local by its assignments, every pasted value
is fixed at 43 of the 107 SQL places in `backend/src`, at none of the 6 in
`ui/src`, and in 2 of the 83 path rows, both in `ui/src` (2026-12-12). The lane had read all
43 and proposed none as a fault. The queries still report them; passing
them over is a question in plan 2459's notes.

After a change to a query or its `test.cr`, run the recipe with
`SECURITY_WORK=<dir>`. Where the rows differ it prints the difference and
leaves `<Query>.actual` in `<dir>/ql/test/security/<Query>/`. Copy that
file over the `.expected` file only when each row is one the comments in
`test.cr` call for.

## The pack for others

    nix build .#codeql-cr-dist

builds what someone with no burl checkout installs: the extractor pack,
the QL packs, the demo's app as a sample, and
[`dist/README.md`](dist/README.md). That README is written for them and
is the only document they have. The pack leaves out the demo's three
queries, which the security queries replaced.

    just codeql-dist-try

follows that README as a person would. It builds the pack, goes to an
empty directory outside the repository, runs every command the README
gives, and compares each file the README shows with the file the
commands wrote. It exits 1 if a command fails or a file differs. With
`TRY_WORK=<dir>` the log and the files are kept. After a change to a
query whose rows the README shows, run it and copy the rows it wrote
into the README's block when they are the rows the change meant.

## For GitHub code scanning

    just codeql-sarif

builds the pack, then runs `dist/analyze.sh` on `backend` and `ui`. For
each tree it builds a database whose source root is the top of the
repository and which holds only that tree's `src/`, runs the
`code-scanning.qls` suite with burl's own names from `burl-names/`, and
writes `<tree>.sarif`. `analyze.sh` takes a model pack only when
`SARIF_MODEL_PACK_DIR` and `SARIF_MODEL_PACK` both name one, and refuses
one that is not there; the recipe and the workflow set both. So every
location in the SARIF reads `backend/src/...` or `ui/src/...`, the path GitHub
shows the file at. The extractor option `crystal.paths` does the
narrowing; `pack/codeql-extractor.yml` declares it. Each SARIF names its
category, `codeql-cr/<tree>`, so one tree's upload does not close the
other's alerts. There are eight security queries as `@kind problem`
alerts (local taint is split by source kind: `RemoteTaint` for an HTTP
request, `LocalTaint` for the command line, environment, standard input
and database rows), each with a CWE tag and a security severity, which is what SARIF
and GitHub's code scanning need; the `ql/src/security/` queries
themselves stay `@kind table`, for reading rows. Each alert query has its
own expected rows beside its table query's, on the same fixture
(`ql/test/security/<query>/<query>Alert.expected`). `RequestForgery`,
`TlsValidationOff` and `WeakSecretHash` are alerts only. Two report less than
their table query: the SQL alert passes over pasted text the source fixes
and gives one alert per call, and the path-join alert needs a `File`,
`Dir` or `FileUtils` call that then uses the path. Each alert query has a
help page, `<query>.md` beside it, which the SARIF carries.
`measured.qls` runs all eight, and the ground-truth bench (`truth/run.sh`)
runs it. `code-scanning.qls`, the suite CI runs, lists a query only when it
is clean on both: no false alert on burl's own code, and no row of
`truth/cases.tsv` known-false in its family. Today none is, so CI runs an
empty suite and its SARIF holds no results; the queries are measured on
the bench and on burl until one earns its place.
`SARIF_OUT=<dir>` chooses where the files land.

[`.github/workflows/codeql-cr.yml`](../.github/workflows/codeql-cr.yml)
does the same in CI. It fetches the CodeQL CLI release zip of the version
the dev shell has and checks its sha256, builds `.#codeql-cr-pack` with
Nix, runs `analyze.sh` with that pack, and hands each SARIF to GitHub's
code scanning with `upload-sarif`. The CLI comes from GitHub's release
rather than from the dev shell because nixpkgs' `codeql` is unfree: no
public cache holds it, so the dev shell would build it from GitHub's zip
on every run anyway. Nix reads from the Cachix cache
`ninjapanzer-builds`, and a push to `master`, the schedule or a manual
run writes to it; a pull request never does. The workflow runs on a push
to `master`, on a pull request that touches the queries or either tree,
on a weekly schedule, and by hand. A pull request runs the analysis and
uploads nothing. The findings show on the repository's Security tab.

## Macros

    just codeql-expanded
    just codeql-macros

The extractor reads source before the compiler expands anything, so by
itself a database holds macros as written: the definitions, the
`{% %}` and `{{ }}` nodes, and calls that may be macro calls by their
name. `ql/lib/Macros.qll` has classes for those, and three queries under
`ql/src/macros/` list them: `MacroDefinitions`, `InlineMacros` and
`PossibleMacroCalls`.

The branches of a `{% if %}` block are read as code, every branch of it,
whichever the compiler would take: the extractor parses each branch's text
by itself, at the lines it is written on, and stores it under its block
(`src/codeql_cr/branches.cr`). Nothing is evaluated. A report inside a
branch ends with the condition the branch is compiled on, as written, and
a value one branch gives never reaches a read in the other branch of the
same block. The code under an `elsif` is reported with its own condition
alone, without the conditions before it. A `{% begin %}` block is such a
block with one branch that is always compiled, and a report in it says
nothing more. A branch is left as text when it holds `{{ }}`, a `{% for %}`
or a `{% verbatim %}`, or does not parse by itself, and then its whole
block counts as not read. Branch code is in the AST tables only, which the
security queries read: the two first tables, of calls and of string
interpolations, still hold nothing written inside a block.

The code inside a `{% for %}` or `{% verbatim %}` block, inside such an
unread `{% if %}` block, and inside a `macro` definition, is text to the
extractor: the file parses, and no call or assignment written there is in
the tables the other queries read. So that such a file does not pass for one that was read
whole, the extractor's last line counts them,

    codeql-cr-extractor: 5 file(s), 0 did not parse, 1 macro block(s) of 5 line(s) in 1 file(s) not read, 1 macro definition(s) of 5 line(s) not read, 0 macro block(s) of 0 line(s) read branch by branch

and each unread one is a row of `UnreadMacroCode` (`ql/lib/Crystal.qll`), which
`ql/src/macros/UnreadMacroCode.ql` lists with its lines. A block inside a
block is counted once, as the outer one. A clean answer from a query
covers what is outside these lines only.

What a macro expands to is known only to the compiler, once it has
type-checked a program. `expanded/` is a separate tool that asks it and
prints each expansion's text, and the extractor can load that into a
database, apart from the written code: `Ast::` classes never see it, and
a query that wants it reads `AllAst::` classes and `MacroExpansion`. Four
more queries read it: `MacroExpansions`, `ExpandedDefs`, `OneSystemOnly`
and `NeverExpanded`. They have no rows on a database made without the
tool's output. [`expanded/README.md`](expanded/README.md) says how to run
the tool and load what it prints, which marks come from the parser and
which from the compiler, and what neither sees.

The first recipe builds the tool and compares what it prints for a
control program with two recorded runs. The second runs the seven
queries' tests with the CLI. Neither is a check: the first links the
compiler and LLVM, and the second needs the CLI.

## What is here

| Path | What it is |
| --- | --- |
| `src/codeql_cr.cr` | The extractor: parses each file, writes its TRAP, and copies the source into the database's source archive. |
| `src/codeql_cr/ast.cr` | The compiler's node classes and their fields, read at compile time, and the walk generated from them. |
| `src/codeql_cr/ast_walker.cr` | Writes one node's rows: its location, its parent, and each field. |
| `src/codeql_cr/dbscheme.cr` | Prints `crystal.dbscheme` from those classes. |
| `src/codeql_cr/qll.cr` | Prints `Ast.qll` from those classes. |
| `src/main.cr` | The `codeql-cr-extractor` command: `extract`, `dbscheme` and `qll`. |
| `pack/` | `codeql-extractor.yml` and the `tools/` scripts the CLI runs. `tools/qltest.sh` is the one `codeql test run` calls to extract a fixture. |
| `ql/lib/` | `crystal.dbscheme`, the database's tables. `Crystal.qll`, the classes for calls by name. `Ast.qll`, a class for each node class of the syntax tree. `SecuritySyntax.qll`, what the security queries share. `SecuritySinks.qll`, the calls that run a command, run SQL or name a path. `LocalFlow.qll`, where a value goes inside a method and between the methods of a class. `NarrowSteps.qll`, the same without the steps through a call. `UrlGuards.qll`, what fixes the host of a URL. `SecurityNames.qll`, the names four queries match by, as extensible predicates, with defaults in `ext/names.model.yml`. |
| `ql/src/` | The demo's queries, which read the calls by name: `TopLevelDefs`, `ParseErrors`, `ShellOutInterpolation`, `SqlInterpolation`, `UncheckedPath`. Over the AST: `DefNodes` and `AstNodeCounts`, and `NumberCallsNotFixedText`, a proof kept as a query: it has no rows while every call that gives a number or a Bool by its name is fixed text to the security queries, which is why they have no stop of their own for such calls. |
| `ql/src/security/` | The security queries, over the AST: `ShellInterpolation`, `SqlInterpolation`, `UncheckedPathJoin`, `LocalTaint`, `UnboundedRead`, `WorkBeforeAdmission`, `SecretCompare`, `SqlBuiltEarlier`, `WireToSink`, `LooseFileMode`, `VerdictDropped`, `RescueAdmits`, `SecretPrinted`, `Listeners`, `SizeFromWire`, `UnescapedHtml`. `code-scanning/` holds the first four as `@kind problem` alerts, local taint split in two, and three that have no table form: `RequestForgery`, `TlsValidationOff` and `WeakSecretHash`; `measured.qls` runs all eight, for the bench, and `code-scanning.qls` runs those CI uploads as SARIF. |
| `ql/test/` | A fixture and its expected rows for each security query. `ext/names.model.yml` names a type the LooseFileMode fixture uses, beyond the defaults. |
| `burl-names/` | A model pack, `burl/crystal-burl-names`, with burl's own names for `SecurityNames.qll`. Pass `--additional-packs=ql:burl-names --model-packs=burl/crystal-burl-names` to run the queries that use them on this repository; `just codeql-sarif` and the workflow pass it to `dist/analyze.sh` as `SARIF_MODEL_PACK_DIR` and `SARIF_MODEL_PACK`. The pack for others does not hold it. |
| `kemal-names/` | A model pack, `burl/crystal-kemal-names`, with Kemal's names for the three request-context lists of `SecurityNames.qll` (`requestParamsPart`, `requestBlockCall`, `requestContextParameter`): with them, `env.params.query` and its like in a route are HTTP request sources. The rule that reads the lists is in `ql/lib/LocalFlow.qll` and ships switched off: the lists are empty in `ql/lib/ext/names.model.yml`, and these rows switch it on. `truth/run.sh` passes this pack, so the rule is measured; `dist/analyze.sh`, `just codeql-sarif` and the pack for others do not, and `dist/names-check.sh` refuses a row in those lists in the pack for others. Its own `README.md` lists what it misses. |
| `spec/` | The specs, and `spec/golden/`, the TRAP for every fixture and demo file. |
| `tools/dbscheme_check.cr` | Compares the tables the extractor writes with the dbscheme. |
| `tools/ast_control.cr`, `tools/control_walker.cr` | The control for the AST tables: a second walk of each file, compared with the extractor's TRAP. |
| `tools/trap_reader.cr` | Reads TRAP back, for the two tools and the specs. |
| `fixtures/` | Small inputs. `fixtures/ast/every_node.cr` has a node of every class and fills every table; `fixtures/broken/` does not parse, on purpose. |
| `demo/` | The demo; `ast-query.sh`, which reads the AST tables back with the CLI; and `security.sh`, which runs the security queries. |
| `resolved/` | A measurement: the security queries' rows on the backend beside what the compiler resolved for the same calls. Its `README.md` has the numbers. Nothing else here uses it. |
| `dist/` | `README.md`, for someone with no checkout. `try.sh`, which follows it with the CLI. `readme-check.sh`, which the check `codeql-cr-dist` runs. `analyze.sh`, which builds a tree's database and writes its SARIF for code scanning. `sarif-check.sh` and its planted faults, `sarif-plants.sh`, and `analyze-check.sh`, which runs `analyze.sh` with a stand-in for the CLI; the check `codeql-cr-sarif` runs all three with no CLI. |
| `flake-module.nix` | The package, the pack, the pack for others, the dev shell and the checks. |

## What the database holds

Two sets of tables, both written for every file that parses, and one
diagnostic for each file that does not.

**Calls by name**, which the demo's five queries and `Crystal.qll` read: files
and folders, top-level `def`s, every call (name, receiver text, positional
argument count, enclosing def), each positional argument (string literal,
interpolation, or other, with its source text), and every string
interpolation with its parts.

**The full AST**: one table per `Crystal::ASTNode` subclass, 95 of them on
Crystal 1.21.0, named `crystal_<class>_def`, and one table for each field
that may be absent or holds a list, named `crystal_<class>_<field>`. Every
node has one row in `crystal_ast_node_location`, and every node but a
file's root has one row in `crystal_ast_node_parent`. A comment at the
head of that part of `crystal.dbscheme` says how flags, enums and records
are written.

`Ast.qll` has a QL class for each of those tables, named as the compiler
names the node class, with a member for each field: `getArgs(i)` for
`Crystal::Call#args[i]`, and `isAbstract()` for a flag. A query that
imports `Crystal` reaches them as `Ast::Call`, `Ast::Def` and so on. The
prefix keeps them apart from `Call` and `Arg` in `Crystal.qll`, which are
the calls by name. Every node also has `getLocation()`, `getParent()`,
`getAChild()` and `getNodeClass()`. For example, every method with its
place:

    import Crystal

    from Ast::Def d, Location l
    where l = d.getLocation()
    select l.getFile().getRelativePath(), l.getStartLine(), d.getName()

## crystal.dbscheme and Ast.qll are generated

The AST tables are not written by hand. The extractor reads each node
class's instance variables when it is compiled. The walk that writes TRAP,
the text of `crystal.dbscheme` and the text of `Ast.qll` all come from
that one reading. A Crystal release that adds a node class or a field
changes all three. After such a change:

    just codeql-cr-generate

rewrites `ql/lib/crystal.dbscheme`, `ql/lib/Ast.qll` and
`ql/lib/AllAst.qll`, which is `Ast.qll` over written and expanded nodes
together, and the build
stops with a message if a field has a type the generator has no rule for,
or if two fields of a class would get the same member name. The tables for calls by
name, and the tables the CLI expects of every language, are fixed text in
`src/codeql_cr/dbscheme.cr`.

Four instance variables are left out, each named with its reason in
`NOT_STORED` (`src/codeql_cr/ast.cr`): a node's two locations, which are
the location row; a block's pointer back to its call; and a cached length.

## Checks

Seven flake checks, in the `shards` component, none of which needs the CLI:

- `codeql-cr-spec`: the specs, including the TRAP goldens. After a change
  meant to alter the TRAP, rerun the specs with `CODEQL_CR_RECORD=1` and
  review the golden diff.
- `codeql-cr-dbscheme`: `crystal.dbscheme`, `Ast.qll` and `AllAst.qll`
  are what the extractor generates. Every table the extractor writes is in
  the dbscheme with the same number of columns, each holding the kind of
  value it declares, and every table there is written. The macro
  expansion tables are filled from the two recorded runs in
  `ql/test/macros/` and one written by hand, so the check runs no
  compiler; without them it fails, which is one of its planted faults.
  The check compares the two `.qll` files byte for byte and does not
  compile them, because compiling QL takes the CLI. `just codeql-ast-query`
  compiles `Ast.qll` and runs it, and `just codeql-macros` does the same
  for `AllAst.qll`.
- `codeql-cr-ast-control`: every node of every file under burl's
  `backend/src`, and of Crystal's standard library, is extracted with one
  location, and per class the nodes are as many, and at the same places,
  as a second walker counts. The second walker is the compiler's own
  `Crystal::Visitor`, which is written by hand, class by class, and shares
  nothing with the generated walk but the parser.
- `codeql-cr-demo-app`: the demo app builds, and its planted bugs and safe
  variants behave as the demo says.
- `codeql-cr-no-burl`: `src/` names nothing of burl.
- `codeql-cr-sarif`: the `code-scanning/` queries are each `@kind problem`
  with an id, a severity, a numeric security severity and the tag
  `security`; their ids are unique and are exactly the ids
  `measured.qls` lists, and `code-scanning.qls` lists only ids of them
  with no known-false row in their family in `truth/cases.tsv`, or none; `analyze.sh` names the category; and the
  GitHub workflow uploads the very file `analyze.sh` writes, sets no
  category of its own, uploads nothing on a pull request, pins every
  action by commit sha, holds `security-events: write` on the job alone,
  checks the CLI zip's sha256 at nixpkgs' version, and never lets a pull
  request write to Cachix. Twenty planted faults must each be refused by
  name (`dist/sarif-plants.sh`). Then `dist/analyze-check.sh` runs
  `analyze.sh` with a stand-in for the CLI, on a SARIF of 0 results and
  one of 2, and both runs must finish and print their count. It runs no
  CLI.
- `codeql-cr-dist`: `dist/README.md` has a row for every query in the
  pack for others and for no other, and every path it names is in that
  pack. It runs none of the README's commands, which need the CLI;
  `just codeql-dist-try` does. Linux only, as the pack is.

`just spec codeql-cr` builds `codeql-cr-spec`. `just codeql-cr-no-codeql`
shows that no check or package needs the CLI to build.

On 2026-12-12, with Crystal 1.21.0, `codeql-cr-ast-control` compared
227,340 nodes of 76 classes in the 318 files of `backend/src`, and 694,323
nodes of 90 classes in the 1,625 files of the standard library. The same
day `just codeql-ast-query`, with CodeQL CLI 2.25.6, counted the same
227,340 nodes of 76 classes in a database of `backend/src`, and listed its
4,151 `Def` nodes in file and line order.

## Limits

- **One syntax error loses the whole file.** The compiler's parser stops at
  the first error. The file gets its `files` row and a diagnostic, and
  nothing from its code, including the valid code before the error.
- **Code written by macros is not seen unless it is loaded.** A macro
  body is text until the compiler expands it, and the extractor reads
  source before expansion. A `def` or call inside `macro ... end` or
  `{% ... %}` is in the database only when `expanded/` was run for the
  program and its output loaded, and then only for the calls, the system
  and the flags of that run. The security queries do not read it either
  way. `expanded/README.md` has the rest of what it cannot see.
- **Calls are matched by name.** Nothing resolves which `def` a call
  reaches, or what type a value has. The demo shows a false positive and
  two false negatives that follow from this. `resolved/README.md` measures
  it on the backend: no row of the security queries had a name that fooled
  it, and types would remove 59 of the 187 rows (2026-12-12).
- **The demo's queries do not see named arguments.** The tables they read
  do not record them, so `Process.run(cmd, shell: true)` and
  `Process.run(cmd)` look the same. The queries of `ql/src/security/` read
  the AST tables, which do (`crystal_call_named_args`).
- **Three security queries follow no value.** `ShellInterpolation`,
  `SqlInterpolation` and `UncheckedPathJoin` each look at one call and
  what is written inside it. Whether a variable pasted there came from a
  request, a file or a constant two lines up is not known to them, and a
  check counts only when it is in the same method and names the same
  variable. Each query's `test.cr` has the cases this gets wrong, under
  `false_positive` and `missed`.
- **`LocalTaint` follows a value inside one class or module of one file
  and no further.** A value kept in an instance variable is lost, and so
  is one handed to a method of another object, because which method that
  call reaches is not known. Inside the class a call is matched to a
  method by name alone. Where a value comes in is matched by name too:
  `request.body` is one because the receiver is written `request`, and a
  row read with a method the query does not list is not. Any call is
  taken to give back what it was given, so `checksum(name)` counts as
  holding `name`. It does not know which branch runs, so a local replaced
  in both arms of an `if` still counts as holding the earlier value.
- **Outside a method a block holds its own locals; inside one it does
  not.** In a script, a local first written in a block is that block's,
  so two handlers or routes that each write `name` have two locals, and a
  check in one says nothing of the other. A local the script wrote before
  the block is shared with it, and a write that always runs in a block
  replaces the value for the rest of that block only. Inside a method the
  method is still one scope: two blocks of one method that reuse a name
  share it, a check in one counts for the other, and a write in a block
  never replaces. A class body's locals stay with the file, and a proc
  literal's with the code around it.
- **A check guards a use only when it runs first, on the same value.**
  The check has to be an earlier statement of the list the use is in, or
  of a list around it, or the use has to be inside a branch of the test.
  A check inside a branch that may not run guards nothing after it.
  Between the two, nothing may change the value: a write, a setter or a
  call ending in `!` on it (`not_nil!` aside), `concat` or `<<`, in a
  branch or not; and a block parameter of the same name is another
  value. Outside methods, a write to a shared local anywhere outside the
  block that uses it counts, since the block can run after it; inside a
  method that order is not read, and neither is a loop's. `starts_with?`
  and `ends_with?` against fixed text are no check of a path part. What
  a pattern admits is still not read, nor which way a test points:
  `name.matches?(/[a-z]/)` counts as a check, and so does a use in the
  branch its own test should have kept it out of.
- **A queue of open requests is followed to its reader and no further.**
  A project can name the call that gives what the operating system handed
  it to open (`osHandoffCall` in `SecurityNames.qll`, no default), and
  `LocalTaint` reads that call as a source. Where the reader hands each
  entry to a method of another object the flow stops, as above:
  `missed_open_queue` in `LocalTaint/test.cr` is that case. Handlers that
  fill such a queue inside a macro block are not read at all.
- **The condition in a report is the branch's own.** A report in a branch
  of a `{% if %}` block ends with the condition that branch is compiled
  on, as written. Under an `elsif` that is the `elsif`'s condition alone:
  the conditions before it, which must not hold, are not shown, and neither
  are those of blocks around the block. Read it as one thing that must be
  true for the code to be compiled, not as all of them.
- **A method both branches define is every one of them to a call.** Calls
  are matched by name, so a call to a method that each branch of a block
  defines is read against both defs, whichever the compiler would keep:
  what only one of them gives back is seen at the call, and the call is
  fixed text only when both give fixed text
  (`found_through_the_second_def` and `passed_over_fixed_in_both_defs` in
  `ql/test/security/MacroBranches/test.cr`).
- **A program start inside `{% if %}` is not in the first tables.** This is
  the macro limit above, met in practice: `backend/src` starts a program in
  10 places and the table of calls holds 9, because the tenth is inside
  `{% if flag?(:darwin) %}` (2026-12-12). The AST tables hold the code of a
  block that is read branch by branch: of the 19 macro blocks in `backend/src` 17 are read
  branch by branch and 2, of 12 lines, are not; in `ui/src` 7 of 15 are
  read and 8, of 137 lines, are not (2026-12-23).
- **A `Def` is not always a method.** The compiler also makes a `Def`,
  named `->`, for each proc literal: 80 of the 4,151 in `backend/src`
  (2026-12-12).
- **An abstract class's member covers only the fields all its classes
  share.** `Ast::ControlExpression.getExp()` and
  `Ast::UnaryExpression.getExp()` are there. A field that only some of the
  classes have is a member of those classes.
- **The dbscheme is that of one Crystal.** `crystal.dbscheme` is generated
  with burl's Crystal, 1.21.0. An extractor built with another Crystal
  writes that compiler's classes and fields, which can differ.
- **End positions can be missing.** The parser gives no end location for
  some nodes; the extractor then writes the start as the end. In the AST
  tables such a node has `origin` 1 in `crystal_ast_node_location`: about 6
  in 100 nodes of `backend/src` (2026-12-12).
- **Some nodes have no position of their own.** The parser gives no
  location at all to about 5 in 100 nodes of `backend/src` (2026-12-12),
  such as the literal pieces of an interpolated string. Each gets its
  nearest located ancestor's row, with `origin` 2.
- **A node's children are not in source order.** `parent_index` in
  `crystal_ast_node_parent` follows the order the compiler's class declares
  its fields. A call's receiver comes before its arguments, and a hash
  literal's keys all come before its values.
- **Columns count characters.** The parser's columns count characters, and
  the pack declares `column_kind: "utf32"` to match
  (`fixtures/ast/other.cr` pins the parser's side). What the CLI does with
  that setting on a line with non-ASCII text has not been run.
- **A tree more than 2,000 nodes deep is not extracted.** The file gets a
  diagnostic instead, as a file that does not parse does. The deepest tree
  in `backend/src` is 32 nodes and in the standard library 33 (2026-12-12).
- **A string that is not valid UTF-8 is not stored as written.** TRAP is
  UTF-8, so each invalid byte becomes U+FFFD.

## The CodeQL CLI's terms

The CLI is not part of this repository. Its `LICENSE.md` (the GitHub CodeQL
Terms and Conditions) allows analysis of a codebase released under an
OSI-approved license, and allows generating databases for automated
analysis, CI or CD only for such a codebase "hosted and maintained on
GitHub.com". It may not be redistributed. So the CLI stays out of every
check and every cache. By hand it comes from `devShells.codeql-cr`; in
GitHub's CI the workflow fetches GitHub's own release zip of the same
version. burl is released under the MIT license and mirrored at
`github.com/developmeh/burl`. Asked whether to run CodeQL there under
these terms, Paul answered "Yes, run it on GitHub" (2026-12-13), so
`.github/workflows/codeql-cr.yml` builds the databases on the mirror and
runs the code-scanning suite. The queries' fixtures still run with
`just codeql-security` and `just codeql-dist-try`, and the CLI-free flake
checks run wherever the shards component does.

## References

- burl notebook, plan 2459: "PLAN -- CodeQL for Crystal: security queries
  over burl's own code first, a general Crystal pack for others later".
- [ADR-0073](../docs/adr/0073-a-codeql-extractor-for-crystal-on-the-compilers-parser-kept-in-burl-until-promoted.md).

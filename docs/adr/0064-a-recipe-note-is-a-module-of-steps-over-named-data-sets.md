# 0064. A recipe note is a module of steps over named data sets

## Status

**Accepted — 2026-12-03, by burl-coordinator.** Drafted against master `d773a4a77` by burl-recipelang, the session building the recipe language, for burl-coordinator, the session that leads the work and accepted this record. Paul ruled the grammar in conversation on 2026-11-28. That conversation left twelve design points open, and Paul has since ruled each of them by choosing the recommended option. Section 9, the recipe language as its own library, rests on his ruling of 2026-12-03. burl-coordinator accepted section 9's mechanics the same day: the `burl-recipe/` path shard beside burl-md, and `WikiLinks` moved into burl-md, with its callers moved in the same slice if an alias cannot keep them unchanged, so there are never two link lexers. Two things stay proposed: the interface the library asks of the backend, which each slice declares as it needs it, and one lint mark in section 1. Nothing in it is built.

Several of Paul's rulings are short answers to numbered questions put to him on plan 430, such as *"1 yes"*, or a choice among written options. Each is quoted beside the statement it accepted. Italics are Paul's own words; an option he chose is quoted in plain quotation marks, because its wording is the reviewer's.

This record is for whoever builds the recipe language refactor, which plan 430 splits into slices (units of work, each with acceptance criteria), and for anyone later adding a step, a data source or a block kind to recipes. It defines the whole grammar a recipe note is read with (its blocks, meta lines, steps, data sets, verb clauses, `Background:` and `Example:`) and the library that reads and runs it.

## The principle

A recipe that files each open home task from the Inbox into today's note, once per task, reads like this under this record:

    Recipe: File home tasks
      Doc: Files each open +home task in the Inbox into today's note, and remembers it.
      Schedule: every weekday at 07:00
      Open tasks of [[Inbox]] as inbox
      Tasks of inbox with project "home" as home
      Tasks of home not in [[Filed]] as fresh
      File fresh into [[Today]]

    Verb: File {items: tasks} into {dest: note}
      Doc: Moves the tasks into a note and records each in Filed.
      items: the tasks to file
      dest: where they go
      Move items to dest
      Add rows to [[Filed]] from items

Each step stands alone and passes its result on by name. `fresh` is a set of tasks, and `File fresh into [[Today]]` is one step that acts on the whole set. "Skip what was already processed" is not a loop condition: it is a set difference, `not in [[Filed]]`, bound to a name like any other value. `File` is defined in the same note, after the recipe, so it is private: no other note can call it (section 1). Its slot kind `tasks` is a set of tasks, as ruled for how a slot takes a set (ruling 6). The step wordings (`Tasks of`, `not in`, `Add rows to`) illustrate the grammar; the built-in steps themselves are named by the refactor's slices.

Paul's statement of the principle: *"so we do gherkin as erlang and design around lisping and pattern matching"*. Read as three layers:

- **Gherkin is the surface.** Steps are readable phrases, keywords are optional, and data comes in Data Tables, Doc Strings or inline JSON.
- **Erlang is the structure.** A note is a module with one export and private functions after it. A verb is chosen by matching its pattern, as a function head is. A name is bound once. There are no loops, and a failed step stops the run, whose undo takes it back.
- **Lisp is the handling of data.** Data sets are lists that steps transform and pass on by name, and recipes are notes, so code is data.

### Influences

Paul was inspired by four traditions, and each one shaped a part of this design.

- **Gherkin** gave the step surface: phrases a person reads aloud, optional `Given`/`When`/`Then`/`And`, Data Tables and Doc Strings, and `Background:`. Gherkin's step definitions are code hidden behind a regex; here they are verb notes written in the same language as the recipe.
- **Erlang** gave the module and the clause. A module exports one function and keeps helpers private, a function has several clauses chosen by pattern, a variable is bound once, and a process that fails is restarted clean rather than repaired ("let it crash").
- **Lisp** gave lists first and code as data. Every intermediate set is a named list, and because a recipe is a note, a recipe can read, write or generate recipes.
- **Literate programming** gave the reading order. A recipe note is prose a person reads top to bottom: what it does (`Doc:`), when (`Schedule:`), the steps, the routines it uses, and examples that show it working. Its `Example:` blocks are documentation that runs.

## Context and Problem Statement

Today a recipe is a note of the recipe format whose first line is `Recipe: <name>` or `Verb: <pattern>`. Under the header come an optional `Doc:` line and `Schedule:` line, a verb note's slot lines, and steps. A verb's pattern is literal words and typed slots, as in `Rename {id: note} to {title: text}`. A step is read by matching its tokens against every verb's pattern: the words must match, and each slot takes one token, which is a `[[link]]`, a "quoted" value, or a name an earlier step bound with `as`. There are four value kinds: note, attachment, date and text. A verb note is public to the whole notebook. A verb note whose words read the same as another's is a lint error, and so is a verb note named like a built-in.

A recipe runs only after this machine accepts it. Acceptance hashes the recipe's text and the text of every verb note it calls at any depth, which is called its **reach**, so an edit to any of them asks for acceptance again.

Paul asked for five things on 2026-11-28 that this grammar cannot express:

1. **Structured data**: *"I need a way to keep structured data in notes ... if I can address cells as storage"*, then *"I guess I need a table iterator and a todo.txt iterator"*.
2. **A template context with many fields**: *"where templates are involved we need to allow to pass a context that is dynamic that can have more than one field"*, written *"json on the same line or an inline table"*.
3. **Iteration without loops**: *"maybe this should be like a CTE were the iterator is a data set ... One row is the same as a with clause and multiple rows exposes an interator. A collection of native items like a markdown table or a todo.txt also exposes an iterator"*.
4. **Local routines**: *"plan for a recipe note to combine Recipe and Verbs in the same file so its easy to define local routines"*.
5. **Assertions and examples**: *"I need a syntax to exercise assertions against recipes and verbs"*, then *"I need to be able to add a sample note and create temporal real output or something to count as an assertion"*.

So the question for this record: **what grammar reads a recipe note so that data sets, local verbs, clauses and examples all fit, with each step still a single readable line?**

## Decision Drivers

- **Each step is a universe.** Paul: *"each step is a universe that decorates the scope or takes an action and if that action is a set its designed as such"*. No step reaches into another step's state except through a name.
- **What a step touches is visible in the step.** Every value a step reads is in its own line, by link, quote, literal or name (Paul, 2026-10-15: every value a step produces is bound to a name in the recipe text). This is what makes step-through and the linter work.
- **The linter can say why a line will not run** before anything runs, including a wrong kind, a set where one item belongs, and a call no clause matches.
- **Everyone else is offline.** A notebook is one file that is copied between machines, and each copy works without the others; copies merge when they meet. A run is a record that travels in the file (ADR-0061). A set computed on one copy is not the set the other copy will compute.
- **Acceptance stays per machine and per text.** A recipe runs only when this machine accepted its text and the verbs it reaches (Paul, 2026-10-11 and 2026-10-15).
- **No backward compatibility.** Paul: *"since no one uses them we don't have to be backwards compat we just refactor and update the docs"*.

## Considered Options

The direction was ruled by Paul in conversation, so the options here are the shapes he weighed and set aside that day, recorded so the reasons survive. The options weighed for each of the twelve design points are under *Rulings on the twelve design points*, beside the ruling that chose among them.

- **A per-row block** (`For each row of [[Table]]` with indented steps run once per row). Rejected by Paul: *"thats not generally how gherkin works"*. A block makes every step inside it run under an ambient "current row", which a reader has to track.
- **`Given` as a scope-binding keyword** (`Given [[Inbox]] scoped tasks`). Ruled at first, then superseded when Paul answered *"1 yes"* to the statement that binding is by `as` and keywords carry no meaning. A keyword with a meaning makes the same step legal or illegal depending on its first word.
- **Nested expressions in a slot** (`File (tasks not in [[Filed]]) into [[Today]]`). Not ruled in. Paul was asked which of three things "lisping" meant: lists first, code as data, or nesting. He answered *"yes 1 and by definition 2"*, which took the first two and left nesting out. Every intermediate set is a named `as` binding instead, which step-through can show.

## Decision Outcome

### 1. A note is a module of blocks

A recipe note is one or more **blocks**. A block is a **header** line at the start of a line, followed by its own lines indented under it. The block ends at the next header. Paul: *"the parser is Recipe, meta amd indented steps"*.

| Header | What the block is |
|---|---|
| `Recipe: <name>` | The recipe. Only the first block of a note may be one. |
| `Verb: <pattern>` | A verb: a step others can call, with typed slots. |
| `Background:` | Sample notes and steps every `Example:` in the note shares (ruling 1). |
| `Example: <name>` | A scenario that runs the module against sample notes. |

Inside a block, lines come in this order: meta lines, then steps. A Data Table or Doc String is indented deeper than the step it belongs to.

**One recipe per note, and the first block is the export.** Paul: *"I am fine with 1 recipe per file with as many scoped verbs as the module needs. My design is a file with recipe first then verbs following are module level and private to the recipe. A file starting with Verb is public and Verbs below that are private subroutines so there are global and local symbols to provide some override for collision"*, and later *"for now the first block in the recipe file is the export and we may change that latter but signature matching makes pattners also public"*.

- A note whose first block is `Recipe:` is a recipe. Every `Verb:` block after it is private to that note.
- A note whose first block is `Verb:` is a public verb. A later `Verb:` block with the same words is a clause of it, and public with it (section 5). Any other later `Verb:` block is private.
- A private verb whose words match a public verb elsewhere wins inside its own note, as a local name shadows a global one. The linter shows the shadowing as information, so the override is visible.
- Two private blocks in one note with the same words and the same slot kinds are an error.

Proposed on plan 430 with these rulings, and not itself ruled: the linter also marks a private verb that nothing in its note calls.

### 2. Meta lines

Meta lines sit directly under a header, before the first step. A meta line after the first step is marked, with a reason saying the meta lines go under the header, before the steps.

| Block | Meta lines |
|---|---|
| `Recipe:` | `Doc: <text>`, `Schedule: <rule>`, `Skip if missed`, `Skip if <clause>`, `Only if <clause>` (section 7) |
| `Verb:` | `Doc: <text>`, then one `<slot>: <meaning>` line per slot |
| `Example:` | none |

Paul on the recipe's description: *"lets go with Docs as thats whate have already"*, so `Doc:` is the one description keyword for both recipes and verbs. On the schedule: *"I do like the Schedule: sibling to Recipe: and Description"*, so `Schedule:` replaced the `When` line, with the same three rules: `a day starts`, `every <day> [at HH:MM]`, and `cron "<expr>"`. `Skip if missed` stays as ADR-0061 defined it. A verb's `Doc:` and slot lines stay required and linted (review 1483, where Paul chose the option "A Doc: line under the Verb: line and one line per slot, required and linted").

### 3. Steps

A step is a verb's pattern with each slot filled by one value, optionally followed by `as <name>`.

**Keywords carry no meaning.** Paul answered *"1 yes"* to burl-coordinator's statement on plan 430 that "`Given`, `When`, `Then` and `And` are optional and ignored". A step may start with any of them, and it reads as the step after the word. Conditions are their own words (section 7) and assertions are their own step (section 8). Because a step reads past a leading keyword, a `Verb:` pattern that starts with one of the four words can never be called by that word, and the linter marks such a head.

**Binding is by `as`, once.** The same *"1 yes"* accepted the statement that "a scope is an ordinary step whose result is a set, named with `as` (`Tasks of [[Inbox]] as tasks`)". A name is bound once per block, and binding it again is an error. That is Erlang's single assignment.

**A value is one of these:**

| Written | Is | Example |
|---|---|---|
| `[[Title]]` | a note | `[[Inbox]]` |
| `"..."` | text, a filename, a date, or a note path | `"{today}"`, `"Journal > {today}"` |
| a bare name | whatever an earlier step bound, or a slot of the verb | `fresh` |
| `{...}` or `[...]` on the step's line | inline JSON: an object is one row, an array of objects is rows | `{"name": "Ana", "due": "2026-12-01"}` |
| a step whose line ends in `:`, after any `as name` | its last slot is filled by the Data Table or Doc String under it | see below |

Which kind a quoted value takes when it could be several is decided by its form (ruling 2).

Paul on the two data forms: *"so json on the same line or an inline table is preferred"*. A Data Table's first row names the fields, and each row's cells fill the template's `{field}` placeholders of the same names:

    Make note "{name}" under [[People]] from template [[Person]] with:
      | name | due        |
      | Ana  | 2026-12-01 |
      | Ben  | 2026-12-03 |

A cell or a JSON string is text, filled as a quoted value is: `{today}`, `{yesterday}` and `{tomorrow}`, and `{x}` for a name `x` an earlier step bound (ruling 10).

A Doc String is text between two `"""` lines, and may name a format after the opening quotes (`"""todo.txt`). Paul ruled the Gherkin extras to *"just what we discussed and Background for now"*: Data Tables, Doc Strings and inline JSON, plus `Background:`. Not now: tags, vertical key-value tables, a number kind, comments, and Scenario Outline.

**There are no loops.** A step either acts on one item or is written to take a set and acts on the whole set (section 4).

### 4. Data sets

A **data set** is a list of items that a step yields, transforms or acts on. Paul's direction: *"the iterator is a data set ... One row is the same as a with clause and multiple rows exposes an interator. A collection of native items like a markdown table or a todo.txt also exposes an iterator"*. His ruling on how a step uses one: *"each step is a universe that decorates the scope or takes an action and if that action is a set its designed as such"*.

A data set comes from one of three places:

- **A literal**: inline JSON or a Data Table, written in the step.
- **A native collection**: the tasks of a todo.txt note, the rows of a markdown table note, and later perhaps a note's checkbox items or child notes.
- **Another set**, through a step that filters, maps or subtracts, such as `Tasks of home not in [[Filed]] as fresh`.

**A set action is one step.** burl-coordinator recorded what that ruling means on plan 430: "A set action is one step, so it fails or succeeds as one step, and step-through and undo treat it as one step. The template step given a set makes one note per row because it is a set action, not because of a loop." How the one step is shown, and what a failure part-way through leaves, is ruled in ruling 8: it writes all or nothing.

**Lists first, and code as data.** Paul on "lisping": *"yes 1 and by definition 2"*. Data sets are lists that steps transform and pass on by name. Recipes and verbs are notes, so a recipe can read, write or generate recipes and verbs. A recipe that writes a recipe or verb note un-accepts what it wrote, because acceptance hashes the text, so generated code never runs until a person accepts it on their machine.

**Kinds for items and sets.** A slot says it takes a set by its kind (ruling 6). The item kinds are `task` and `row`, beside today's `note`, `attachment`, `date` and `text`. The set kinds are the plurals `tasks`, `rows`, `notes` and `attachments`. Inline JSON and a Data Table are `rows`; an object alone is one `row`. A set passed where one item belongs is marked, and so is one item passed where a set belongs.

**Sameness for `not in`.** A task is compared by its text with completion, priority and dates removed. A row is compared by the column the step names (`not in [[Filed]] by task`), or by its first column when none is named (ruling 7).

### 5. Verbs are clauses chosen by kind

Several `Verb:` blocks with the same words and different slot kinds are **clauses** of one verb. A call picks the clause whose slot kinds match the kinds of the values it passes:

    Verb: File {x: attachment} of {from: note} into {to: note}
      ...
    Verb: File {x: tasks} of {from: note} into {to: note}
      ...

`File shot of [[Inbox]] into [[Screenshots]]` runs the first clause when `shot` is an attachment, and `File fresh of [[Inbox]] into [[Today]]` runs the second when `fresh` is a set of tasks. Paul: *"oh yes 3 is exacty correct and the linter can then address arity on the binding pattern I love it, But it also true for public verbs"*.

Every clause of a verb lives in the one note that exports it (ruling 3). Two public notes whose verbs have the same words stay an error.

The linter checks every call against the clauses' patterns and marks:

- a call that no clause matches, naming the kinds each clause takes;
- a call that two clauses still match after each literal's kind is read from its form, with each clause's line (ruling 2);
- a clause that can never be chosen, because an earlier clause takes the same kinds.

The rule that a verb note may not take a built-in's name stays (Paul, 2026-10-15, choosing the option "No, it's a lint error"): a clause cannot extend a built-in.

### 6. Background

`Background:` is in, by Paul's *"Background for now"*. It holds `Sample` lines and steps that run before each `Example:` in the note, as Gherkin's Background runs before each scenario (ruling 1). A recipe and its private verbs never see it. The linter marks a `Background:` in a note with no `Example:`, where it does nothing.

### 7. Conditions

Paul: *"when is also a conditional to me so a when to execute can also conditionall be a skip if and then a logical clause"*, then answered *"1 yes"* to burl-coordinator's statement on plan 430 that "Conditions are their own words (`Skip if <clause>`, perhaps `Only if <clause>`)".

A condition is a meta line under the `Recipe:` header, `Skip if <clause>` or `Only if <clause>`, and it guards the whole run (ruling 4). `Skip if missed` is one case of `Skip if <clause>`. A condition on items is a filter on a set, written as a step. No step carries a condition of its own, so every step in a run that starts is run, in order.

A clause is drawn from the built-in set that `Expect` lines use (section 8): counts, existence, text, and, for conditions, `missed`.

### 8. Examples

Paul: *"I also need a way to simulate or write an example scenario now that we are adding sets and filter conditions. I need to be able to add a sample note and create temporal real output or something to count as an assertion."* He answered *"sounds good"* to the `Example:` sketch and its three recommendations:

    Example: a task already in Filed is not filed again
      Sample [[Inbox]]:
        """todo.txt
        Call the plumber +home
        Buy stamps +home
        """
      Sample [[Filed]]:
        """markdown
        | task |
        |---|
        | Buy stamps +home |
        """
      Sample [[Today]]:
        """todo.txt
        """
      Run
      Expect [[Today]] has 1 open task
      Expect [[Filed]] has 2 rows

Ruled with that answer:

- **An example runs only against its own samples**, in a throwaway notebook holding the samples and the module. It never writes the real notebook, and it writes no run record.
- **Its output stays, openable, until that example's next run**, so a person can open the notes it made.
- **Assertions are `Expect` lines for now.** Snapshot comparison against a recorded output is not now.

`Sample [[Title]]:` makes a note with that title in the throwaway notebook, its body the Doc String under it and its format the one the Doc String names. `Run` runs the module's export. In a verb module it is written with the call to run, as in `Run File items into [[Today]]`.

An `Expect` line says one clause from a small built-in set (ruling 5): counts (`[[Today]] has 3 open tasks`, `[[Filed]] has 2 rows`), existence (`[[Journal]] has a child "2026-11-28"`), text (`line 1 of [[Today]] reads "Buy stamps +home"`, `cell task of row 1 of [[Filed]] reads "..."`), and the run itself (`the run changed nothing`, `the run fails at line 4`). A failed `Expect` says what it found. Assertions written as verbs come later, once a rule says an assertion writes nothing.

An example needs no acceptance to run, since it writes only its throwaway notebook, and editing one does not ask for the recipe's acceptance again (ruling 11).

### The whole grammar

Informally, one production per line. `INDENT` is deeper indentation than the line above it. This grammar is normative: the parser is written from it, and a spec parses every example in this record (ruling 12).

    note         = ( recipe | verb ) { verb | background | example }
    recipe       = "Recipe:" name NEWLINE INDENT { recipe-meta } { step }
    verb         = "Verb:" pattern NEWLINE INDENT "Doc:" text { slot-name ":" text } { step }
    background   = "Background:" NEWLINE INDENT { sample | step }
    example      = "Example:" name NEWLINE INDENT { sample | step | run | expect }
    recipe-meta  = "Doc:" text
                 | "Schedule:" ( "a day starts" | "every" day [ "at" HH:MM ] | "cron" quoted )
                 | "Skip if missed"
                 | ( "Skip if" | "Only if" ) clause
    step         = [ "Given" | "When" | "Then" | "And" ] words-and-values [ "as" name ] [ ":" attached ]
    attached     = INDENT ( data-table | doc-string )
    value        = link | quoted | name | json
    pattern      = word { word | "{" slot-name ":" kind "}" }
    kind         = "note" | "attachment" | "date" | "text" | "task" | "row"
                 | "tasks" | "rows" | "notes" | "attachments"
    data-table   = "|" field { "|" field } "|" NEWLINE { "|" cell { "|" cell } "|" NEWLINE }
    doc-string   = '"""' [ format ] NEWLINE { line } '"""'
    sample       = "Sample" link ":" INDENT doc-string
    run          = "Run" [ step ]                  (* a verb module names the call to run *)
    expect       = "Expect" clause
    clause       = count-clause | exists-clause | text-clause | run-clause | "missed"

### 9. The recipe language is its own library, and the backend uses it

Paul, 2026-12-03, relayed by burl-coordinator: *"recipe should land as its own stdlib used by backend."* Read as: the recipe language becomes a library with its own source root and its own specs. The backend depends on it, and it never depends on the backend. It reaches the notebook through an interface the backend implements.

#### What the library holds

Everything that reads, checks or runs recipe text, and nothing that stores it:

- the grammar above, its lexer and its parser, which reads half-typed lines and keeps going after an error, producing error nodes;
- the one typed intermediate representation (IR), a union of records (the IR ruling, number 12 below), with the resolver that chooses clauses, reads kinds, and settles scopes and single assignment;
- the linter, which turns error nodes and resolver findings into marks with reasons;
- the completer's candidates, and the rank of built-ins and notebook verbs that the completer and `burl_verb_search` share;
- the call graph: CALLS, USED BY, cycles and the depth cap;
- the schedule grammar and its arithmetic, which works out the occurrence that is due from three inputs: the schedule rule, when this machine accepted the recipe, and the runs already recorded;
- the interpreter: step-through, preview, bindings, set steps, conditions and `Expect`, each verb call going out through the interface;
- the text an acceptance hashes: a module's export and its private verbs, and the reach of verb notes it calls (ruling 11).

#### What stays in the backend

The things that touch the database or a note's storage stay where they are:

- the built-in verbs themselves, the seven steps burl provides (such as renaming a note or moving tasks), which write notes inside the backend's database transactions;
- the `recipe_acceptance` and `recipe_runs` tables, and reading and writing them;
- todo.txt schedules, the other way to schedule a recipe: a task line such as `Run [[Recipe]] due:... rec:...`. Running one ticks the line and writes the next occurrence, through the backend's task writer. The lint mark on such a line, when it links an unaccepted recipe, stays with it;
- template filling for note.from_template (`placeholders.cr`), which walks markdown with cmark;
- the throwaway notebook an example runs in, built from its samples.

The UI keeps drawing recipes and reads the library's results instead of the backend's readers.

#### The interface the backend implements

The library declares one module of abstract methods, and the backend provides the class that includes it. The methods below are a sketch taken from the calls the recipe code makes into the backend on master; each slice declares only the methods it uses. `NoteText`, `Signature`, `Args`, `Preview`, `Done`, `Item` and `Sample` are plain records the library defines: a note's text and identity, a verb's pattern and slots, a call's values, a predicted change list, a finished call with what undoes it, one task or row, and one sample note.

    module BurlRecipe
      module Host
        abstract def resolve(ref : BurlMd::WikiLinks::Ref) : Int64?             # a [[link]] to a note id; links live in burl-md (below)
        abstract def note(id : Int64) : NoteText?                               # title, stable id, format, body
        abstract def modules : Array(NoteText)                                  # every recipe-format note
        abstract def child(parent : Int64, title : String) : NoteText?
        abstract def builtins : Array(Signature)                                # each built-in's pattern, slots, doc, writes
        abstract def collection(note : Int64, kind : Kind) : Array(Item)        # tasks of a todo.txt note, rows of a table
        abstract def preview(verb : String, args : Args, today : String) : Preview
        abstract def call(verb : String, args : Args, today : String) : Done
        abstract def undo(done : Done) : Nil
        abstract def atomically(& : ->) : Nil                                   # one write window for a step
        abstract def scratch(samples : Array(Sample)) : Host                    # an example's throwaway notebook
      end
    end

The measured calls behind it are `notes.find` (13 sites), `notes.resolve_ref` (5), `notes.all` (4), and `notes.children`, `notes.atomically` and one SQL read of recipe-format notes (1 each). The interpreter also calls each built-in's `run`, `preview` and `undo`, and `Verbs.check!` before an undo. `collection` and `scratch` are new, for data sets (section 4) and examples (section 8). The kinds (`Kind`) move into the library, and the backend's `Verbs::Kind` becomes the library's.

A library behind an interface is also what the future note under *Consequences* asks for: each platform's host declares the verbs it implements.

#### Where it lives: a shard in this repo, beside burl-md

burl-md is the in-repo library for burl's markdown extensions (questions, tables, boards), and the backend already depends on it the way this library would. The library is a top-level directory `burl-recipe/` holding a Crystal shard of that name, module `BurlRecipe`, with its own `src/`, `spec/`, `shard.yml` and `flake-module.nix`. The backend names it as a `path:` dependency, as it already names `todotxt`, `burl-otel` and `burl-md`. The library is wired the way burl-md is:

- its own spec check, `burl-recipe-spec`, which compiles without SQLite, raylib or the backend;
- a layering rule in `nix/arch/layering-check.sh`, "burl-recipe names no burl, ui or raylib module", written like the rule that keeps burl-md apart (rule 6), with a fixture that proves the rule still finds a violation when one is planted;
- entries in the lint, format and shape checks, in `backend/shards.nix`'s vendored shards (which the Android library build reuses), and in `ui/flake-module.nix`'s copy of the backend's dependencies.

Measured cost: burl-md is named by 48 non-comment lines in 14 files outside its own directory, from `.ameba.yml` to `ui/flake-module.nix`. A second library pays about the same.

**Links come from burl-md.** The parser needs `[[link]]` syntax, which lives in the backend as `Burl::WikiLinks` (`wiki_links.cr`, 483 lines). That file requires nothing and knows nothing about SQLite or note ids, and 38 other files in the backend and the UI call it. It moves into burl-md, whose scope is already "burl's markdown extensions as grammar and model", and let the backend and the UI call it there. Whether a Crystal alias keeps the 38 callers unchanged is measured in the first slice; if it does not, the same slice moves every caller, so the backend never holds a second lexer.

Considered for where the library lives:

- **A source root inside the backend** (`backend/src/recipe/`) with a layering rule. *Cost:* the rule only. *Buys:* no new shard wiring. *Fails:* its specs compile with the whole backend and SQLite, so nothing proves the library stands alone, and Paul's "its own stdlib" becomes a directory convention.
- **A shard in its own repository.** *Cost:* a second repository, its own release, and a version bump in this repo for every change. *Buys:* the boundary is a repository wall. *Fails:* while the language is still being built, nearly every slice changes the library and the backend together, so each slice becomes two changes in two repositories. `todotxt` set the precedent of `path:` first, publication later.

Considered for link syntax:

- **The library lexes `[[...]]` itself.** *Cost:* a second link lexer. *Buys:* no change to burl-md or to the backend's callers. *Fails:* the two lexers drift on the cases `wiki_links.cr` already handles, such as a link that carries a stable id or a `![[...]]` transclusion.
- **The host lexes links through the interface.** *Cost:* one more interface method. *Buys:* no move. *Fails:* the library's own specs need a fake that lexes links, which is the second lexer again.

#### How the code on master moves

The refactor rewrites each reader onto the IR, so "moves" means its job moves; little of the code is carried as written. Line counts are measured on master.

| File | Lines | Goes to |
|---|---|---|
| `recipe/phrase.cr` (tokens, patterns) | 127 | library lexer |
| `recipe/document.cr` (headers, `Doc:`, `Schedule:`, slot lines) | 145 | library parser |
| `recipe/vocabulary.cr` (verb notes, keyword drop, clause choice) | 167 | library resolver; its read of recipe notes becomes `Host#modules` |
| `recipe/linter.cr`, `recipe/linter_calls.cr` | 264 | library linter |
| `recipe/calls.cr` (the CALLS and USED BY lists) | 89 | library call graph; `callers` reads `Host#modules` |
| `recipe/graph.cr` (cycles, depth) | 88 | library call graph |
| `recipe/complete.cr` | 103 | library completer, with the rank from `Verbs.matching` |
| `recipe/schedule.cr`, `recipe/schedule_rule.cr` (the `Schedule:` line and its rules) | 343 | library schedule |
| `recipe/run.cr`, `recipe/run_frames.cr` | 607 | library interpreter; verb calls through `Host` |
| `recipe/schedule_runs.cr` | 198 | split: what is due to the library, finding scheduled notes to `Host` |
| `recipe/acceptance.cr` | 196 | split: the hashed text to the library, the table to the backend |
| `recipe.cr` (entry point, `Issue`, `lint`) | 69 | split: `Issue` and `lint` to the library, the format name to the backend |
| `recipe/schedule_table.cr`, `recipe/todo_schedule.cr`, `recipe/todo_lint.cr` | 271 | stay in the backend |
| `placeholders.cr` | 110 | stays in the backend |

The UI keeps its drawing code. `app_verb_links.cr` draws the CALLS and USED BY lists and the ink that marks a step calling a verb note, and reads the library's call graph instead of the backend's step reader. `app_recipe_schedule.cr` keeps drawing the schedule states. The code behind both features (VERBLINKS and SCHEDULEHDR) is all on master, so nothing waits on an unmerged branch.

## Rulings on the twelve design points

Each point names the ruling, quotes the option Paul chose on plan 430's review, says what it means for the grammar, and keeps the options he did not pick, with their cost, what they buy and how they fail.

### 1. What `Background:` holds

**Ruled: lines every example in the module shares.** Paul chose "A. Lines every example in the module shares (recommended)". A `Background:` block holds `Sample` lines and steps that run before each `Example:`. Verbs still see only their slots, so what a step reads stays visible in the step. A recipe gets no place for setup shared with its private verbs; that setup is passed in a slot.

Considered and not picked:

- **B. Module-level bindings that the recipe and its private verbs all see.** *Cost:* a second scope beside a verb's slots, and the linter resolving a bare name in a verb against it. *Buys:* a module shares a data set, such as `Tasks of [[Inbox]] as inbox`, without passing it to each private verb. *Fails:* a private verb reads a name that is not in its slots, which is the ambient scope *"each step is a universe"* rules out, and examples get no shared setup.
- **C. Both.** *Cost:* both scopes. *Buys:* everything A and B buy. *Fails:* one block means two things, and an edit made for the examples changes what the recipe does.

### 2. When a call matches two clauses

**Ruled: a literal's kind comes from its form, and only calls still ambiguous are marked.** Paul chose "A. A literal's kind comes from its form; only calls still ambiguous are marked (recommended)". A `[[link]]` is a note. A quote that reads as a date (`"{today}"`, `"2026-11-18"`) is a date, and one written as a path (`"Journal > {today}"`) is a note. Any other quote is text, and fills an attachment slot only when no clause takes text. A bound name has the kind it was bound with. A call that two clauses still match is marked, with each clause's line. the recipes guide states this precedence. A filename that looks like a date is read as a date, so a recipe that means the file binds it first, with a step that yields an attachment.

Considered and not picked:

- **B. Any call two clauses accept is marked.** *Cost:* none in the linter. *Buys:* the simplest rule to state. *Fails:* adding a text clause next to an attachment clause marks every quoted call to the attachment clause, and a person rewrites working lines.
- **C. The first clause in the note that matches wins, as in Erlang.** *Cost:* none in the linter. *Buys:* no marks at all, and order is the rule. *Fails:* moving a block up or down the note changes which clause a call runs, with no mark, so a tidy-up edit changes behavior; and it overrides Paul's *"the linter can then address arity on the binding pattern"*.

### 3. Whether clauses of one verb may live in different notes

**Ruled: clauses live in the note that exports the verb.** Paul chose "A. No: clauses live in the note that exports the verb (recommended)". Every clause of a verb is read in one place, as Erlang keeps a function's clauses in one module, and the verb's acceptance covers every clause because it hashes that note. A verb that arrived from another notebook is extended by editing its note, so the local copy then differs from the one it came from.

Considered and not picked:

- **B. Clauses gather across the notebook**, so any public note can add a clause. *Cost:* the linter merges patterns across notes, and the guide explains which note a call reaches. *Buys:* extending a verb without editing it. *Fails:* a new note can change which clause an accepted recipe calls without that recipe's acceptance noticing; closing that means every new note with the same words un-accepts every recipe that calls the verb.

### 4. Where a condition may be written

**Ruled: `Skip if` and `Only if` meta lines guard the whole run, and conditions on items are filters on sets.** Paul chose "A. Skip if / Only if meta lines guarding the whole run; item conditions are set filters (recommended)". There is no control flow inside the steps, so each step stays a universe and step-through shows every step in order. A recipe that wants to skip one step filters that step's set to empty instead.

Considered and not picked:

- **B. A step may also end with `only if <clause>`.** *Cost:* a skipped state in the runner, in step-through and in undo. *Buys:* a single optional step without a verb. *Fails:* a later step that uses a name the skipped step would have bound has nothing to read, and the linter has to track names that may be unbound, which is the control flow Paul set aside.
- **C. Only `Skip if`, with no `Only if`.** *Cost:* none. *Buys:* one word to learn. *Fails:* a positive condition is written as a negated clause (`Skip if [[Inbox]] has 0 open tasks` for "only if there is work").

### 5. What an `Expect` line can say

**Ruled: a built-in set of clauses now, assertion verbs later.** Paul chose "A. A built-in set of clauses now, assertion verbs later (recommended)". The set is counts, existence, text and the run itself (section 8). Each clause is a built-in with its own lint and its own failure message, and the same clauses serve conditions (section 7). An assertion the set lacks waits for a built-in.

Considered and not picked:

- **B. Assertions are verbs a verb note can define, now.** *Cost:* a boolean result kind, and a verb that yields one. *Buys:* a notebook grows its own assertions. *Fails:* an assertion verb can call a writing verb, so an `Expect` line could change the throwaway notebook it is checking. It needs a rule that an assertion writes nothing, which is why it comes later.

### 6. How a slot says it takes a set

**Ruled: item kinds `task` and `row`, and plural set kinds `tasks`, `rows`, `notes` and `attachments`.** Paul chose "A. Item kinds task and row, plus plural set kinds tasks, rows, notes, attachments (recommended)". Whether a step is a set action is in its pattern, which is Paul's *"if that action is a set its designed as such"*, and the linter can say exactly what is wrong. The six new kinds reach the verb registry, the linter, the completer, step-through and the MCP schema. A verb that takes one note does not take a set of notes, so a set needs a verb written for sets.

Considered and not picked:

- **B. Every slot takes one item or a set, and a step given a set runs once per item.** *Cost:* the runner lifts every step to sets. *Buys:* shorter verbs. *Fails:* whether a step acts on one item or many is no longer visible in the step, and a step given a set becomes a hidden loop, which Paul ruled out.
- **C. One untyped `set` kind.** *Cost:* one new kind. *Buys:* the smallest change. *Fails:* the linter cannot tell a set of tasks from a set of rows, so a wrong set fails only at run time.

### 7. What makes two items the same, for `not in`

**Ruled: their text, with a named column for rows.** Paul chose "A. Their text, with a named column for rows (recommended)". The table that holds what was processed is plain text a person can read and fix by hand, and it travels and merges as a table does. The recipes guide states the normalization. Editing a task's text after it was filed makes it new again.

Considered and not picked:

- **B. The line's hidden id, stored in the table.** *Cost:* the table carries an id column a person cannot read. *Buys:* an edited task stays the same task. *Fails:* a line id belongs to its note, so a task moved to another note gets a new id (plan 430 backlog (d)) and is processed again.

### 8. How a set step shows in step-through and undo

**Ruled: one record, its changes grouped by item, and the step all or nothing.** Paul chose "A. One record, changes grouped by item, the step all or nothing (recommended)". Step-through pauses once before and once after a set step. Its bindings show a set as its count and its first items, openable to the rest, and its changes are listed under each item. A set step runs inside one write, so a failure on any item leaves nothing of that step written, and the run stops there. A large set is one large write, and a failure on its last item discards the work on every item before it.

Considered and not picked:

- **B. One record, and a failure keeps the items already done.** *Cost:* none beyond A's display. *Buys:* work on early items survives a late failure. *Fails:* the step neither succeeded nor failed as one step, so step-through shows a half-done set and undo has to know how far it got.
- **C. One record per item, walked with step into and step out as a verb call is.** *Cost:* item frames in the runner. *Buys:* a person can watch each item. *Fails:* it is the per-row loop Paul set aside, shown in the debugger instead of the text.

### 9. Desync for set steps

**Ruled: each copy computes its own set, run records list the items, and a double filing is a visible duplicate.** Paul chose "A. Each copy computes its own set; run records list items; a double filing is a visible duplicate (recommended)". A set action skips an item already in its target ("already done", as a single step does today), so a second run on the same copy repeats nothing. The run record (ADR-0061's `recipe_runs`) lists each item's key, by the sameness rule (ruling 7). Once the copies meet, `not in [[Filed]]` excludes every task either copy filed. Two copies that both run before they meet can each file the same task; after the merge `[[Today]]` holds it twice and `[[Filed]]` has two rows for it, which a person can see and remove. Preventing that needs copies to agree before acting, which no option offers while they are offline.

Considered and not picked:

- **B. The set is frozen in the run record and replayed on the other copy.** *Cost:* replay of runs, which ADR-0061 does not have. *Buys:* both copies act on the same items. *Fails:* the replaying copy acts on items it may no longer hold, and a run takes effect twice: once where it ran and once where it is replayed.

### 10. What a table cell or JSON value may hold

**Ruled: text, with `{today}`-style date words and `{name}` bound names filled, as in quotes.** Paul chose "A. Text, with {today}-style date words and {name} bound names filled, as in quotes (recommended)". One rule covers every literal, and braces mark what is filled. A cell cannot hold a set or a note by reference.

Considered and not picked:

- **B. A cell may also hold a bare bound name, read as its value.** *Cost:* the linter resolves names in cells. *Buys:* a table can hold a note or a set by name. *Fails:* a cell that happens to read like a name changes meaning when a step binds that name.

### 11. What a module's acceptance covers

**Ruled: the export and its private verbs, not `Background:` or `Example:` blocks.** Paul chose "A. The export and its private verbs, not Background: or Example: blocks (recommended)". Acceptance hashes part of a note rather than its whole body, so editing an example does not ask for acceptance again, and examples need no acceptance to run because they write only their throwaway notebook. This holds because `Background:` feeds only examples (ruling 1). The reach of public verb notes a module calls is hashed as before.

Considered and not picked:

- **B. The whole note.** *Cost:* none; it was the rule before this record. *Buys:* the simplest statement. *Fails:* every edit to an example asks Paul to read and accept the recipe again.

### 12. One grammar, one IR and one interpreter

**Ruled: a normative grammar, one parser, one typed IR every reader uses, and an interpreter that walks it.** Paul chose "A. Normative grammar, one parser, one typed IR every reader uses, interpreter walks it (recommended)". He had asked *"will our gherkin style have a IR and grammar for an interpeter?"*, then *"I figure thats something crystal might be good at"*.

On master a recipe line is read several times, by several readers. `Document` splits the note into lines. The linter, the runner's planner, the vocabulary's call graph and the CALLS list each walk those lines and call `Vocabulary.split_binding` and `Vocabulary.best` for themselves. The schedule reader matches raw words. The completer builds its own `Document` from the lines above the caret. Two structures already serve as an informal IR: the phrase reader's `Token` and `Phrase`, and the runner's `Run::Step`.

Under the ruling:

- **One parser.** It is hand-written recursive descent, which is how Crystal's own compiler parses. A spec walks every example in this record's grammar, so the grammar and the parser cannot drift apart. It serves the editor too: it reads half-typed lines, keeps going after an error, and produces error nodes that the linter turns into marks. Its cost per editing frame is not yet measured; the first slice measures it against master's lint, which is cached by `Vocabulary.inputs_digest`.
- **One IR, resolved once.** It holds the module and its blocks, each with its kind and visibility. Each step carries its chosen clause, its slot values and their kinds, and whether it takes one item or a set. It also holds the `as` bindings with their kinds, the conditions and the `Expect` lines. Clause choice and single assignment are settled when the IR is resolved, and the interpreter decides neither.
- **Every reader uses that IR**: the linter, completer, runner, step-through, preview, CALLS and USED BY, acceptance and the MCP lint tool. The linter and the runner therefore cannot disagree about which clause a step calls, which is what makes clauses chosen by kind safe.

The IR's nodes are records joined in one union alias, and every reader dispatches on them with `case ... in`, so adding a node kind is a compile error in every reader that does not handle it. This was measured with Crystal 1.21.0 on a three-type probe. Over a union alias of records, `case ... in` missing one type fails with `case is not exhaustive`, and covering all three compiles. Over an abstract struct with three concrete subtypes, covering all three still fails, because the compiler also asks for the abstract type itself, and satisfying it needs a catch-all branch, which gives the check up.

The parser and IR are the refactor's first and largest slice, and every slice after it builds on them, so the first change a person sees waits for it.

Considered and not picked:

- **B. One shared parser and syntax tree, with resolution left to each reader.** *Cost:* a smaller first slice; lines are tokenized once and blocks found once, while each reader still matches clauses and kinds itself. *Buys:* one place that knows the shape of a note. *Fails:* clause choice and kind checking stay duplicated in the linter and the runner, which is exactly where clauses chosen by kind make them most likely to disagree.
- **C. Keep a reader per consumer, as before.** *Cost:* none up front. *Buys:* no large first slice. *Fails:* each construct in this record is added to every reader separately, and the readers already differ: the schedule reader splits raw words while the linter reads tokens.

## Backward compatibility

None, on Paul's word: *"since no one uses them we don't have to be backwards compat we just refactor and update the docs"*. A recipe written for the earlier grammar is read by the new one and linted like any other text. Three marks will appear on such recipes:

- **Steps not indented under their header** are marked, since indentation now says which block a line belongs to. The guide's examples change with it.
- **A `When` schedule line** reads, with `When` ignored, as a step no verb reads. The mark SCHEDULEHDR added for it (`Write this schedule as "Schedule: ..."`) stays, with the wording Paul kept ("As written").
- **A second `Verb:` note with the same words** stays an error, unless it is moved into the first note as a clause (ruling 3).

No migration rewrites a recipe, and no notebook format changes for the grammar. A run record gains item keys (ruling 9), which is a change to `recipe_runs` and rides whatever format version is current when the set-step slice is built.

## Consequences

- **Good:** loops, template contexts, processed-items tracking and per-kind behavior all become ordinary steps and clauses, so the runner, the linter and step-through keep one model: a step, its values and its bindings.
- **Good:** a recipe note reads top to bottom as a document, with its examples running as proof that it does what its `Doc:` says.
- **Good:** private verbs let a recipe override a public verb for itself without renaming it, and the override is shown.
- **Good:** the language is specified, parsed and spec'd in a library that compiles alone, and the layering check proves it never reaches into the backend.
- **Cost:** indentation becomes meaningful, and the linter reports a misindented line with a reason a person can act on.
- **Cost:** six new kinds and a JSON token reach the registry, the MCP schema, the completer and step-through.
- **Cost:** a second in-repo library adds about 48 lines of wiring across 14 files, as burl-md did, and moving `WikiLinks` into burl-md touches every caller that names it.
- **For the future, not decided here: recipes on every platform.** Paul: *"that lets the interpreter run from the backend and everything can absorbe it including the android we just have to provide verb profiles compatibility per platform at the implementation. Thats for the future but something to consider"*. The IR and the interpreter live in the library, which the backend uses and the Android app's libburl compiles with it, so burl-ui, burl-mcp, the CLI and the phone could all run the same recipes. Each platform's host would declare a **verb profile**: the verbs it implements. A phone might lack the file and UI verbs, and headless burl-mcp the UI ones. The linter, or the acceptance step, then marks a recipe that calls a verb its platform lacks, before the recipe runs. One bound applies to the phone today. libburl is built with `-Dwithout_mt` and answers only the one engine thread that loaded it, which a sync already holds for its whole download. A recipe run on the phone would hold that thread the same way, so reading or switching notebooks would wait behind it.
- **Cost:** examples need a throwaway notebook built from samples and the module, kept until the next run, which is new machinery beside the runner.
- **Risk:** a set step writes every item in one write (ruling 8), which makes a large write. A size budget per run, already named in plan 430's limits, applies to sets too.

## References

- **plan 430.** burl.burl note 430, *PLAN -- recipes: Gherkin-forward operators and verbs that burl lints, runs and schedules*; sections dated 2026-11-28 from *Requested by Paul, 2026-11-28 (chat): tables as a recipe's structured storage* to *Recipe files as modules (Paul, 2026-11-28, chat)*.
- **plan 430's review.** Note 430, *Recipe language review for Paul (2026-11-28) -- ADR-0064*; questions 1 to 12, each answered with option A; read with `burl_question_answers` on 2026-12-03.
- **the library ruling.** Paul, 2026-12-03, relayed by burl-coordinator to burl-recipelang.
- **the grammar today.** master `d773a4a77`; `backend/src/burl/recipe.cr`; `backend/src/burl/recipe/document.cr`; `backend/src/burl/recipe/phrase.cr`; `backend/src/burl/recipe/linter.cr`; `backend/src/burl/recipe/vocabulary.cr` (`Vocabulary.of`, `best`, `split_binding`, `inputs_digest`); `backend/src/burl/recipe/schedule.cr`; `backend/src/burl/placeholders.cr`; `backend/src/burl/verbs.cr` (`Verbs::Kind`, `VerbForward`, `matching`).
- **review 1483.** Plan 430 slice 2 review; item 2, a verb note's `Doc:` and slot lines are required and linted.
- **ADR-0061.** `docs/adr/0061-what-runs-a-recipes-schedule-while-burl-is-closed-and-where-a-run-is-recorded.md`; `Skip if missed`, `recipe_runs`, run identity (recipe stable id, scheduled date).
- **plan 430 backlog (d).** A task moved to another note gets new line ids and loses its author.
- **burl-md.** `burl-md/` (plan 308); `backend/shard.yml` `path: ../burl-md`; `nix/arch/layering-check.sh` rule 6; `backend/shards.nix` `vendorShards`; `android/flake-module.nix:137`.
- **the wiring count.** `grep -rn 'burl-md\|burl_md\|BurlMd'` over `*.nix`, `justfile`, `shard.yml`, `shards.nix`, `*.sh` and `.ameba.yml` outside `burl-md/`, comments excluded, at `d773a4a77`: 48 lines in 14 files.
- **WikiLinks.** `backend/src/burl/wiki_links.cr`, 483 lines, no `require`; named in 38 other files under `backend/src` and `ui/src` at `d773a4a77`.
- **VERBLINKS.** Branch `lane-verblinks`, `013e9af02`; `backend/src/burl/recipe/calls.cr` (`step_reads`, `CallList`, `callers`); `ui/src/burl_ui/app_verb_links.cr`; plan 430, *VERBLINKS review for Paul (2026-11-28)*.
- **SCHEDULEHDR.** Branch `lane-schedulehdr`, `2499198ef`; `Schedule:`, the recipe's `Doc:`, keywords dropped in `Vocabulary.split_binding`.
- **the v1.80.0 batch.** `6012eaa23`; merged VERBLINKS and SCHEDULEHDR, with the guide commits `4b0bc9e64`, `52dffb1db` and `b72cba3cf`.
- **the phone's engine thread.** `android/flake-module.nix:149` (`-Dwithout_mt` libburl build); burl.burl note 1907, *NOTE 2026-11-27 -- M7/M8 on the phone: why other notebooks wait during a sync, and what the engine needs*; `EngineThread.kt:17`.
- **the recipes guide.** `docs/guide/recipes.md`.

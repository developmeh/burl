# Recipes and templates

[Guide](README.md)

How to write a short list of steps that burl runs for you, such as filing yesterday's tasks or making today's journal note from a template. For people who repeat the same tidying in a notebook.

## Write a recipe

A recipe is a note whose lines are steps. Set a note's format to **recipe** (right-click it in the tree > Format), start it with `Recipe: <name>`, and write one step per line, each indented under that header:

    Recipe: Start the day
      Doc: Makes today's journal note and moves the home tasks into it.
      Make note "{today}" under [[Journal]] from template [[Day template]] as today_note
      Move open tasks of "home" from [[Inbox]] to today_note

A `Doc:` line under `Recipe:` says what the recipe does. It is not a step: burl does not mark it or run it. It goes before the first step, with the recipe's schedule lines if it has any (see [Run a recipe on a schedule](#run-a-recipe-on-a-schedule)).

Indentation says which header a line belongs to. Every line under `Recipe:` sits indented by the same amount, with the `Doc:` and schedule lines first and the steps after them. burl marks a line that is not indented under its header, one indented deeper or less deep than the lines around it, and a `Doc:` or `Schedule:` line that comes after a step; each mark says how to fix the line. A recipe with any mark does not run until the line is fixed.

When a mark has only one right fix, burl can make it for you: its reason ends in a **fix** button, and the run bar's **fix** button fixes every such line at once. A fix indents a line to match the others, moves a `Doc:` or `Schedule:` line up above the first step, removes the space before a header, or indents a table or `"""` block under the step whose `:` it follows. These fixes move and indent lines and never change a word. One fix adds lines: when a verb goes on with the rest of a list but has no clause for an empty list, the fix writes that clause after the clause for the list. Ctrl+Z takes any fix back. A mark that could be fixed more than one way, such as a step ending in `:` with nothing under it, has no fix button. A name after `as` that no later step uses gets a gray note, such as `rest is never used`. The recipe still runs. The note's **fix** button puts `_` in place of the name when the step gives several, as in `as next and _`, and takes the `as` off when no name of the step is used. The run bar's button leaves these alone. Like any edit, a fix to a recipe that runs on a schedule means you read and accept it again before its schedule runs.

A value is one of three things. A `[[link]]` names a note. A `"quoted"` value is text, a file name, a date such as `"{today}"`, or a note's path such as `"Journal > {today}"`. A bare name, such as `today_note`, is a name an earlier step gave its result, by ending with `as today_note`. Inside a quoted value, `{today}` and `{yesterday}` are typed as written, braces included, and burl fills in the date.

A step may start with `Given`, `When`, `Then` or `And`; burl reads the step after the word, so `Then Archive [[Old]]` does what `Archive [[Old]]` does. The word is optional and changes nothing.

While you type, burl marks every line that would not run, with its reason: a name no earlier step set, a value of the wrong kind, or a line that matches no step. It also offers the steps that fit what you have typed.

A ```` ```recipe ```` fence in a markdown note holds steps too. burl marks its lines the same way and draws its text and links in the same colors, but only a recipe note has the run bar. Names, the words of your own verbs and the card with a name's value work there as in a recipe note, whether you read or edit the note. Lines that would not run are marked only while you edit it.

To see what a step already written does, rest the pointer on its line for a second. A card opens under it with the step's pattern, where it comes from, and the same description the list of steps shows. For a step that calls one of your verb notes, the card has a link that opens the note. On a line no step reads, the card shows the step burl's mark suggests, and on a line two verbs read, it shows both. To swap a written step for another, put the caret on its line and press Ctrl+Space, on macOS too: the list of steps opens with the line's own step first, and Enter puts the one you choose in its place. Ctrl+Z brings the old line back.

Names are drawn in a color of their own, in quotes too, and so are `{today}` and the other date words. A word that should be a name but keeps the plain color is one no earlier step sets, often a typing mistake. While you edit, putting the caret on a name lights every place that uses it.

To see what a name holds before you run anything, rest the pointer on it for a second, or put the caret on it while editing and press Ctrl/Cmd+I. A list shows how many items it has and the first three. One item, such as a task or a note, shows each of its fields. burl reads these values shortly after you stop typing and writes nothing, and the card says when they were read. A name set by a step that writes, such as the note `Make note` makes, may have no value yet: its card says which line has to run first. While you step through a recipe, and after it has run, the card shows that run's values. A recipe with a mark shows values only for the names set above the first marked line. Names inside `Example:` and `Background:` blocks have no color or card.

[Every step burl has](#every-step-burl-has) lists the built-in steps. A notebook can add steps of its own (see [Write your own step](#write-your-own-step-a-verb-note)).

## Find things in a note

`Find` looks in a note for headings, tables, code blocks, lines or tasks, and changes nothing:

    Recipe: Look through the plan
      Find heading like "Week *" in [[Plan]] as weeks
      Find line like "Draft: *" in [[Plan]] as drafts
      Find task matching "+home due:today" in [[Inbox]] as calls

Each step says a type, how to tell it apart, and the note to look in. The name after `as` holds what was found. It is always a list, even when one thing was found or none. While nothing matches, a gray note under the step says `This finds nothing now.` When the step gives several names, as in `as next and rest`, it says `This finds nothing now, so a run would stop here.` The note is not a problem and the recipe still runs, since your notes may have changed by then. It is not shown in a recipe fence, or below a step that has to run before burl knows what is there.

| Type | Told apart by |
|---|---|
| `heading`, or `h1` to `h6` for one level | `named` or `like` its words |
| `table`, `code` | `named` or `like` the heading above it |
| `line` | `like` its text |
| `task` | `like` its text, or `matching` a task search |
| `note`, `attachment` | `named` or `like` its title or file name, directly under or on the note |

`named` matches the whole name. In `like`, `*` stands for any run of characters and `?` for one. Capitals do not matter in either. A type alone finds all of them: `Find heading in [[Plan]] as all`.

A query in quotes says where to look inside a markdown note:

    Recipe: Look under the costs
      Find "h2[Costs] table" in [[Plan]] as costs
      Find "h2[Costs] > h3" in [[Plan]] as parts

The brackets hold a name or a pattern. A space means anywhere under that heading, and ` > ` means directly under it. In a todo.txt note a query is a task search, as in `Find "+home due:today" in [[Inbox]]`. In any other note it is a pattern for each line.

`Find` also takes a list of notes, and gives one list of what is in all of them:

    Recipe: Open calls in every project
      Notes of [[Projects]] as pages
      Find task like "Call *" in pages as calls

A note that cannot hold what you ask for, such as a plain note when you ask for tasks, is passed over. The preview counts those: `gives 1 task from 2 notes: Call; 1 cannot hold tasks`.

### Find the notes that link to a note

`Find note linking to` looks across the notebook and takes no `in`:

    Recipe: What points at the roadmap
      Find note linking to [[Roadmap]] as pages
      Rows from pages taking .link and .updated as found
      Replace rows of table named "Linked from" in [[Roadmap]] with found

It gives every note that links to the Roadmap, by title, and writes nothing itself. Notes in Archive are left out unless you write `including archived` at the end. Notes in Deleted are never found, and neither is the note the recipe is written in. A note the recipe writes into is found like any other.

To look only at the notes directly under one note, say so: `Find note linking to [[Roadmap]] in [[Projects]] as pages`. That reads archived notes too, as `Find note named` does.

The list is the same each time the notebook is the same, on each of your computers. It is read before the first step runs, so it does not show what an earlier step of the same run wrote.

A recipe that runs on a schedule, on a trigger or from a todo.txt line, and finds across the notebook, changes at most 100 notes in one run. A run that would change more writes nothing and says so. To allow more, write the number under the `Recipe:` line, as `Limit: 500 found notes`. A run that would keep the notebook busy for more than 4 seconds also writes nothing, whatever the number. A recipe an assistant sends stays at 100, and the notes under one it moves, archives or deletes count too.

Such a recipe cannot yet delete, move or archive notes when it runs by itself: the step says so, and you press run.

To read a table other than a note's first, name it by the heading above it: `Find table named "Filed calls" in [[Calls log]] as filed`, in any mix of capitals. The heading needs no mark. The table is the first one between that heading and the next heading of its level or higher. When the recipe is saved, burl ties the step to that heading, so the step keeps finding the table after you change the heading's words, and burl writes the new words into the step. A table cut and pasted elsewhere in the same note is found again, and so is one you delete and make again under the same name. If another table with that name was already in the note, the step does not switch to it. A step is marked when its name finds no heading, when two headings with that name each have a table, or when the heading has no table, and the recipe does not run until that is fixed.

A step that names a heading, a table or a code block in full remembers what it found in the same way: `Find heading named "Log" in [[Plan]]`, `Find "h2[Costs] table" in [[Plan]]`, and the places in steps such as `Add text to` and `Delete`. The recipe has to link the note, and `like`, `*` and words in braces remember nothing. Neither does a name the recipe makes itself: where one of its steps, or a verb it calls, adds a table or writes a heading of that name in that note, the step looks for the words each time, so a recipe that deletes a section and makes it again keeps running.

- **You rename the heading:** burl writes the new name into the step. If the new name would also find something else, burl adds the heading above it, as in `"h1[2027] > h2[Costs] table"`.
- **The step can no longer find it:** the step is marked, for example `The table under Costs has moved to Archive, and this step no longer finds it.`, and the recipe does not run. Neither does a recipe that calls a verb with such a step. The button **use what it finds now** keeps your words and remembers what they find today.
- **Two headings have the same name:** a step that reads finds both and remembers neither, so when you rename one of them, the step goes on with the other. A step that writes stops, and a gray note says so while you write it.

## Take one thing from a list

A step such as `Delete` or `Set` takes one thing or a whole list. To act on one thing, take it out of its list:

    Recipe: Do the next call today
      Find task matching "+home" in [[Inbox]] as next and _
      Set due of next to "{today}"

Two names after `as` split the list: the first name holds the first item and the last name holds the rest, which may be empty. `_` in place of a name throws that part away. When nothing was found there is no first item, and the run stops there: `Find has 0 tasks; this needs at least 1`.

`First of` and `Last of` shorten a list instead, and what they give is still a list. An empty list stays empty and stops nothing:

    Recipe: Move three calls
      Tasks of [[Inbox]] with status "open" as open
      First 3 of open as some
      Move some to [[Today]]

For the last item on its own, write `Last of open as latest and _`.

One item has fields, written with a dot. A quote takes them in braces:

    Recipe: Log the next call
      Tasks of [[Inbox]] with status "open" as next and _
      Add text "{next.words}, due {next.due}" to [[Log]]

| One | Its fields |
|---|---|
| task | `text`, `words` (the text without its tags), `project`, `projects`, `context`, `contexts`, `due`, `priority`, `status`, `created`, `completed`, `note` |
| note | `title`, `link`, `path`, `format`, `status`, `created`, `updated`, `parent`, `icon`, `extension` |
| heading | `words`, `text` (what is under it), `level`, `note` |
| code block | `language`, `text`, `note` |
| line | `text`, `note` |
| attachment | `name`, `note`, `type`, `added` |
| table row | its columns, as `call.Who` or `call[Due date]` |

## Make rows from a list

`Rows from` makes table rows out of a list, taking the parts you name from each item. This recipe keeps a table of every second-level heading in your projects:

    Recipe: Contents of the projects
      Trigger: the notes under [[Projects]] change
      Notes of [[Projects]] as pages
      Rows from pages taking .link and "h2" as found
      Add table "Contents" to [[Overview]] with columns "Note" and "Heading"
      Replace rows of table named "Contents" in [[Overview]] with found

Its `Trigger:` line runs it again when a note under Projects changes, once it is accepted on this computer (see [Run when notes change](#run-a-recipe-when-notes-change)).

After `taking`, a field starts with a dot, and `.link` is a link to the note. A query in quotes gives a row for each thing it finds, so a note with three such headings gives three rows, and a note with none gives no row. To keep that note, write `or blank` after the query: `Rows from pages taking .link and "h2" or blank as found` gives it one row with an empty cell. `count` before a query gives how many there are, 0 too, and one row for each note: `Rows from pages taking .link and count "h2" as counts`.

The rows have no column names, so they fill a table from the left, in the order you wrote after `taking`. A table or a code block does not fit in a cell, so use `count` for those. Only notes can be searched with a query. From a list of tasks, headings or files, take fields: `Rows from calls taking .words and .due as rows`.

## Work on a list of tasks

A recipe can take the tasks of a todo.txt note as a list, keep the ones it wants, leave out the ones it has already handled, and act on the rest in one step:

    Recipe: Move home tasks to Today
      Doc: Moves each open +home task from the Inbox to today's note, once.
      Tasks of [[Inbox]] with status "open" as inbox
      Tasks of inbox with project "home" and not in [[Moved]] as new
      Move and log new to [[Today]]

    Verb: Move and log {items: tasks} to {dest: note}
      Doc: Moves the tasks into a note and logs each in Moved.
      items: the tasks to move
      dest: where they go
      Move items to dest
      Add rows to [[Moved]] from items

`Move and log` is a step of your own, written as a second block in the same note (see [Keep a verb inside one recipe](#keep-a-verb-inside-one-recipe)).

`inbox` and `new` each hold a list of tasks. The first two steps only read. `Tasks of [[Inbox]]` takes the tasks at the top level of Inbox, open and done, each with the lines indented under it, and `with status "open"` keeps the open ones. `Tasks of inbox` filters that list the way a note is filtered: `with project "home"` keeps the ones tagged `+home`, and `and not in [[Moved]]` leaves out every task Moved already lists, so each task moves once, however often the recipe runs. Filters joined by `and` must all hold, in any order, so the two steps could be one: `Tasks of [[Inbox]] with status "open" and project "home" and not in [[Moved]] as new`. Moved is a note with a table whose first column is Task.

Two tasks are the same when their text is. burl ignores the `x` and date of a done task, a priority such as `(A)`, the date a task was added, and extra spaces, so `x 2026-12-04 (A) Buy stamps +home` counts as `Buy stamps +home`.

A step given tasks acts on each one. `Move` moves each task to the end of Today, and `Add rows to` adds a row for each to Moved, with the task in the first column and the run's day in its Date column. A task that is already there is left where it is.

`Set` changes one field of each task, as `Set due of items to "{today}"`, and `Clear due of items` empties it. A due date is written as a date, such as `"{today}"` or `"2026-12-31"`; a priority is one letter; a status is `"done"` or `"open"`. `Set status of items to "done"` adds the dates a tick adds, and makes no next task for one that repeats. These steps work on todo.txt lines and on the checkboxes of a markdown note. When a list of tasks is in priority order, a `Set priority` that would break the order stops the run.

The step does all of it or none of it. If one task cannot be moved, for example because its line changed while the recipe ran, nothing changes and the run stops there. **step through** shows each list's count with its first tasks, and after the step, CHANGES lists each task with what happened to it. One undo takes every task back. `Move` and `Add rows to` are burl's own verbs, each with a clause for one task and a clause for a list, as in [Go through a list one item at a time](#go-through-a-list-one-item-at-a-time). **step into** on one shows burl's clauses and each task, read-only, and labeled burl's own.

burl marks a step given one task where it takes several, or several where it takes one: `Pin takes one task, but new is several (line 3)`.

To move tasks into a note the recipe makes, make it empty in the format it needs, and name it with `as`:

    Recipe: Move home tasks to a new list
      Make todo.txt note "Errands" under [[Lists]] as list
      Move open tasks of "home" from [[Inbox]] to list

The new Errands note takes Inbox's open `+home` tasks, and Inbox keeps the rest. A note made from a template already holds the template's tasks, so moving the same tasks into it leaves them where they are.

`matching` reads a query the way search does: `Tasks of [[Inbox]] with status "open" and matching "+home due:today" as today` keeps the open `+home` tasks due on the run's day. After `due:`, `due_before:` and `due_after:`, the words `today`, `tomorrow` and `yesterday` are the run's day and the days either side of it, and the preview shows the query with the dates in place. Any other value there that is not a date, as in `due:soon`, is marked, or stops the step when the run fills it in. `{today}` in the query works too: it is filled in before the query is read, as in any quoted value.

To move tasks without reading them first, one line does both:

    Recipe: Clear the inbox
      Move tasks from [[Inbox]] to [[Today]]
      Move tasks from [[Someday]] matching "due_before:tomorrow" to [[Today]]

`Move tasks from` moves every task, open and done, each with the lines under it; with `matching` it moves only the tasks the query matches. It is `Tasks of` and then `Move`, nothing hidden.

## Move tasks to a heading

This recipe files a list's finished tasks under Done:

    Recipe: Tidy the board
      Tasks of [[Board]] with status "done" as finished
      Move finished to heading named "Done" in [[Board]]
      Find task like "Pay rent" in [[Board]] as rent
      Move rent before task like "Call the bank" in [[Board]]

`Move` to a heading puts the tasks at the end of its section, subheadings included, in the list's order. A task that is anywhere in that section already stays where it stands, so a second run moves nothing more. `Move ... before` a task puts them right above it.

Each task goes with the lines indented under it. It takes the depth of its new place: a subtask moved to a heading becomes a task of its own, and one moved before a subtask becomes a subtask beside it.

The tasks can come from several notes, and the step moves all of them or none. A todo.txt task goes only to a todo.txt note, and a checkbox only to a markdown note.

## Move a note under another

    Recipe: File the finished projects
      Notes of [[Projects]] with title like "Done: *" as finished
      Move finished under [[Past projects]]

Each note goes to the end of the notes under Past projects, with every note under it. One that is there already stays where it is. To archive or delete a note, write `Archive` or `Delete`: this step does not move a note into the Archive or Deleted, or out of them.

## Add a remark

    Recipe: Ask about the plan
      Add remark "Is this still true on {today}?" to heading named "Costs" in [[Plan]]

The remark goes on the line the place names, and the note's text stays as it is. It is signed `recipe` and the recipe's title, also when you start the run yourself. The step adds a remark each time it runs.

## Add text to a note

`Add text` puts a line, or a block of lines, into a note:

    Recipe: Log the day
      Add text "{today}: started" to [[Log]]
      Add text to heading named "Notes" in [[Plan]]:
        """
        ### {today}
        - what I did
        """
      Add text to [[Install]]:
        ```sh
        echo "{not filled}"
        ```

- **Where it goes.** `to` a note adds at its end, and `to` a heading at the end of that heading's section, subheadings included. `to` a code block adds inside it. `before` and `after` a heading, a line, a task or a code block add beside it; `after` a heading is directly under it, and `after` a task is below the lines indented under it. When the place is not there, or two things fit it, the step stops and says so.
- **What is filled in.** Names, fields and date words in braces are filled in a quote and in a `"""` block. Braces that hold no name, such as `{"a": 1}`, `{}` or `{a b}`, stay as written. Where a step fills from rows, `{a b}` is the column `a b`. A code fence is copied exactly, fence lines included, and nothing in it is filled in. In a code note, or inside a code block, only the lines between the fences are added. To keep the braces in a quote or a block, end the step with `with literal`: `Add text "{today}" to [[Log]] with literal`, or `Add text to [[Log]] with literal:` over a block.
- **Every time.** The step adds its text each time the recipe runs, so a second run adds it again.
- **Which notes.** Text goes into markdown, todo.txt, plain and code notes. In a todo.txt note each line is a task. The step stops at a note of another format, and at one that is archived or in Deleted.

In a markdown note, burl puts a blank line around a block where it would otherwise run into the text beside it. A quote is one more line. One undo takes the run's text back out.

## Add rows to a table

`Add a row to` adds one row, and `Add rows to` adds one for each item of a list.

To add one row of values you type, make the row with `Declare`, then add it:

    Recipe: Note a call
      Declare "Call the bank" and "Ana" as call
      Add a row to [[Calls log]] from call

The same in a table that the recipe makes first, named by its heading:

    Recipe: Log the calls
      Add table "Filed calls" to [[Calls log]] with columns "Task" and "Who" and "Date"
      Declare "Call the bank" and "Ana" as call
      Add a row to table named "Filed calls" in [[Calls log]] from call

The values `Declare` makes have no names, so they fill the columns from the left. Here the last column is left over, and because it is named Date it gets the day the recipe runs. A row read from another table, with `Rows of` or `Find table named`, goes in by its columns' names, in any order. When the table has no column of that name, or has fewer columns than the row has values, the run stops at that step.

A task goes into the first column as its text, and a note goes there as a link to it.

A row that is in the table already is skipped, so the recipe can run every day. A task counts as there when the first column holds its text, and a note when the first column links to it, whatever its title is now. Any other row counts as there when every value it gives matches; a date the table filled in itself is not compared.

## Replace text

A recipe that runs every day can keep one part of a note up to date:

    Recipe: Status of the plan
      Tasks of [[Inbox]] with status "open" as open
      Count open as n
      Replace text of heading named "Status" in [[Plan]] with:
        """
        {n} tasks are open on {today}.
        """

`Replace text of` keeps the heading and replaces everything under it, down to the next heading of its level or higher. For a table, use `Replace rows`. For a code block it keeps the fence and its language, for a note it keeps the title, and for a task it keeps the box, the priority and the dates.

`Replace` without `text of` replaces the thing itself: `Replace line like "Status: *" in [[Plan]] with "Status: done"` puts one line where another was, and a heading goes with its whole section. The step stops when the place is not in the note, or is there twice. If the new text does not match `like "Status: *"`, the next run does not find the line, and stops.

The text is a quote, a text block or a code fence, as in [Add text to a note](#add-text-to-a-note), and `with literal` keeps its braces. A line that reads the same before and after stays the same line, so links to it and remarks on it stay.

## Replace what may not be there yet

A step stops when the thing it names is not in the note. Often you can write the recipe so that it does not matter:

    Recipe: Write the status
      Delete text of [[Status page]]
      Find heading named "Status" in [[Plan]] as old
      Delete old
      Add table "Hits" to [[Plan]] with columns "Note" and "Heading"
      Replace text of [[Summary]] with "Updated {today}."

- `Delete text of` a note that is already empty does nothing, and `Replace text of` a note writes into an empty one.
- `Find` then `Delete` deletes what was found, and nothing when nothing was.
- `Add table` leaves a table that is there alone, so put it before `Replace rows`.

Otherwise end the step with `or skip`:

    Recipe: Refresh the status
      Replace text of heading named "Status" in [[Plan]] with "Updated {today}." or skip
      Delete line like "Draft: *" in [[Plan]] or skip

When the thing is not there, the step writes nothing and the run goes on. The preview and the run panel say `skipped: Plan has no heading named Status`. Everything else still stops the run: two things that fit, an archived note, a question or guidance in the way.

`or skip` goes on `Delete`, `Replace`, `Add text`, `Move tasks` to or before a place, `Add remark`, and on the steps that name a table. It does not go on `Delete` of a list you found: an empty list already deletes nothing. Type `or` after the step and burl offers it.

## Replace a table's rows

This recipe keeps a table of the open tasks:

    Recipe: Open tasks
      Rows of [[Inbox table]] as open
      Replace rows of table named "Open" in [[Plan]] with open

After it runs, the table holds those rows and no others, in the same order. The heading and the columns stay. A row that has not changed is not written.

A column that your rows do not give stays yours. Say the table has a column Notes and the rows only have Task and Due. A new row whose first cell is `Call Ana` keeps what you wrote in Notes for `Call Ana`. When no new row starts with `Call Ana`, that row goes, with its note. **preview** lists each cell that goes this way.

The step does not make the table: `Add table` does. It stops when a row has a column the table does not have. An empty list leaves the table with its columns and no rows.

## Delete things

    Recipe: Clear out the plan
      Find line like "Draft: *" in [[Plan]] as drafts
      Delete drafts
      Delete text of heading named "Log" in [[Plan]]
      Delete [[Old plan]]

The first `Delete` takes every line of the list away. A list can also hold tasks, headings, code blocks or notes, and burl deletes all of it or none of it. A heading goes with its section, down to the next heading of its level or higher, and a task goes with the lines indented under it.

`Delete text of` keeps the thing and takes away what is in it: the lines under a heading, the lines of a code block, the rows of a table, or all of a note's text. A line or a task is nothing but its text, so for those write `Delete` alone.

`Delete [[Old plan]]` moves the note to Deleted, with every note under it, and it stays there until you empty Deleted.

When another recipe reads a table that a step takes away, the preview names that recipe: `would leave Weekly without the table Notes of Pay`. The same goes for `Replace`. Once the step has run, that recipe is marked, and it does not run until its table is back.

The undo in the run bar brings back what a run deleted. A run started by a schedule has no undo, so try a recipe that deletes by hand before you give it one.

## Make a note for each row of a table

Add `with:` to a template step and put a table under it. The step makes one note for each row, and each row's fields fill the template's `{field}` placeholders:

    Recipe: Add the team
      Doc: A note under People for each new person.
      Make note "{name}" under [[People]] from template [[Person]] with:
        | name | due        |
        | Ana  | 2026-12-01 |
        | Ben  | {today}    |

The table's first row names the fields. If the Person note's text says `Due: {due}`, this makes Ana and Ben under People, and Ben's note shows the run's date. A cell is filled in the same way as a quoted value, so `{today}` there is the day the run started. In the step's own quoted values, `{name}` is the row's field. When an earlier step also gave the name `name` to something, burl marks the step, since `{name}` could be either: `{name} is a column of this row and also a name bound on line 2. Rename the one on line 2.`

The rows can be JSON instead, on the step's line:

    Recipe: Add Ana
      Make note "{name}" under [[People]] from template [[Person]] with {"name": "Ana", "due": "2026-12-01"}

or in a `"""json` text block under it:

    Recipe: Add two
      Make note "{name}" under [[People]] from template [[Person]] with:
        """json
        [{"name": "Ana"}, {"name": "Ben"}]
        """

A single object makes one note, and a list of objects makes a note for each. A number, `true`, `false` or `null` in a field is used as written.

The step makes all its notes or none. If one row fails, for example because a row has no name for the title, the step makes no notes and the run stops there. The run panel says which row failed. One undo removes every note the step made. **step through** shows the rows the step is given, with **show all** to see them filled in, and lists each row's change under it. The step is burl's own verb, with a clause for one row and a clause for a list of rows, as in [Go through a list one item at a time](#go-through-a-list-one-item-at-a-time). **step into** on it shows burl's clauses and each row, read-only, and labeled burl's own.

burl marks a row with the wrong number of cells, and JSON that does not parse or is not rows, saying what to fix.

## Run a recipe

A note whose format is recipe has a run bar under it.

- **preview** goes through the steps and says what each would do. It writes nothing.
- **read and accept** is on the bar of a recipe that runs on a schedule, while the bar reads `schedule not accepted`, and of one with a `Trigger:` line, while it reads `not accepted`. Either runs by itself only after you accept it on this computer, and editing it asks again. Accepting covers what runs: the recipe, the verbs written in its note, and the verb notes they call. An `Example:` block runs only on its own sample notes, so editing one does not ask again.
- **step through** is a real run that pauses after each step and shows every name it has set.
- **run** runs every step.

The first time you press **run** or **step through** on a recipe that is not accepted on this computer, burl asks first. The bar reads `first run here`, the recipe is shown to read with every verb note it calls, and the button reads **accept and run** or **accept and step through**. Nothing has run until you press it, and **close** runs nothing. While another program is writing the notebook the footer answers `Change not made: another program is writing this notebook` and nothing is accepted: press the button again when it is done. burl asks this once for each recipe on this computer. A recipe you typed here yourself is accepted as you type, so burl does not ask about it, and what you type or paste into it later does not ask again. After a change by somebody else, or by an assistant, the bar reads `changed since you accepted it` and burl asks again. This question is the window's, for a run you start there.

In the preview, a step that reads says what it gives, as `gives 2 notes: Inbox, Raw`. A step that writes says what would change:

- `would rewrite the body of Plan (+2 -1 lines)` counts the lines that would come and go.
- `would add 2 lines to New, which line 2 makes:` is for a note that an earlier step makes, and the lines are listed under it.
- `would leave Weekly without the table Notes of Pay` names another recipe that would stop working.

A run that fails stops at the failing line and keeps what it wrote. **undo this run** takes the whole run back in one step. It refuses if a note the run wrote has changed since, or if you have done something else after the run. A run that a schedule started has no undo.

A list can be of any length. When going through one needs more memory than the computer has free, the preview or the run stops at that step and says `this step needs more memory than the computer has free, so burl stopped it. It wrote nothing.` What the steps before it wrote stays.

### While a long list runs

A step that goes through a list and only changes lines, such as `Move` or `Add rows to`, does not hold the window. You can go on reading, typing and opening other notes. The run bar shows **stop**, the step's row counts, as `line 6  File, 212 of 500`, and the footer says `Running File the new tasks, 212 of 500`. Click that footer line to come back to the recipe. When the run has ended the footer says `Ran File the new tasks` once, and that line is a link too.

The list is written all at once, at its end. **stop** ends it, and nothing of that step is written. Closing burl or opening another notebook does the same. Steps that ran before the list stay, and one undo takes them back.

Changes you make meanwhile wait, and the right of the footer counts them, as `1 edit waits for the recipe`. They are saved just before the recipe writes its list, and they are kept if burl closes. A task you changed moves with your change. If it no longer matches what the recipe picks, it stays where it is.

Some things cannot wait. Adding a file says `You can add a file when File the new tasks has ended.` Removing one says `You can make that change when File the new tasks has ended.`

Nothing of the list is written, and the footer says why, if the recipe or a verb note it calls changes while it runs, if you delete the recipe, or if you delete or archive a note the list writes to.

A step over a list that does more than change lines, such as one that makes a note for each row, holds the window until it ends. The panel and the footer say it is running before it starts.

## Try a recipe on sample notes

An `Example:` block runs the recipe on notes you write out in the block, and says whether it did what you expected. It never touches your own notes:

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

Each `Sample [[Title]]:` makes a note with that title, its text the lines between the `"""` marks. The word after the first `"""` is the note's format: `todo.txt`, `markdown` (the default), `plain`, `recipe` or `code`. `Run` runs the recipe. Steps written in the example run in order, before or after it.

A `Background:` block holds samples and steps that every example in the note starts with. An example's own sample replaces a background sample with the same title.

An `Expect` line says one of these:

- `[[note]] has N open tasks` (or `done tasks`, `tasks`, `rows`, `children`), where N is a number, `no`, `at least N` or `at most N`
- `[[note]] exists`, or `[[note]] has a child "title"`
- `line N of [[note]] reads "text"`, or `cell <column> of row N of [[note]] reads "text"`
- `the run changed nothing`, or `the run fails at line N`

burl marks an `Expect` line it cannot check, and lists these forms in the mark.

**examples (N)** on the run bar runs every example in the note. **run example** on an `Example:` line runs that one. The EXAMPLES panel lists each example as passed or failed. Select one to see each `Expect` line, and under a failed one what burl found: `Filed has 2 rows, not 3`. The `Example:` line and each `Expect` line get a green or red mark in the margin.

An example runs in a notebook of its own, holding its samples, the recipe and the verb notes the recipe calls. Your notebook is not changed and nothing is recorded. The panel lists the notes the example left; click one to read it. They stay until that example runs again. Examples run only when you press the button, so after you edit the recipe the panel says its results are from before your last edit.

## Run a recipe on a schedule

A recipe that runs every weekday at 07:00 has this line under its `Recipe:` line, before its steps:

    Recipe: Start the day
      Schedule: every weekday at 07:00
      Make note "{today}" under [[Journal]] from template [[Day template]]

The line takes `Schedule: a day starts`, `Schedule: every <day>` with an optional `at HH:MM` (the day is `day`, `weekday` or a day's name, as in `Schedule: every monday at 07:00`), and `Schedule: cron "0 7 * * 1-5"` for anything else. Add `Skip if missed` on a line of its own when a run that comes late is worse than none. [Skip a run when there is nothing to do](#skip-a-run-when-there-is-nothing-to-do) has the other conditions.

A schedule written as a `When` line, such as `When every day at 07:30`, schedules nothing. burl marks it with the line to write instead: `Write this schedule as "Schedule: every day at 07:30".`

burl runs the recipe by itself, with one condition: you have accepted it on this computer. A recipe you type here yourself is accepted as you type, and needs no **read and accept**. So is what you type into a verb note that an accepted recipe uses: the recipe stays accepted. After a change to the recipe or to such a verb note by somebody else, or by an assistant, the recipe waits for your accept again. When burl writes a renamed heading into a step, here or in a verb the recipe calls, the recipe stays accepted. A recipe in Archive or Deleted never runs on its schedule. burl reads the recipe, and the verb notes it calls, when its turn comes: one that was changed or put away by then is skipped, and the schedule panel says why. burl-ui looks when it opens and once a minute, and runs each occurrence that is due and not yet recorded. An occurrence that was missed runs once, late, unless the recipe says `Skip if missed`. burl-ui never starts a recipe while you are in a note: once you are back at the tree it runs what you left, so finish a recipe before you leave it. Nor does it run one in a notebook it cannot write. To run them while burl is closed too, see [Run recipes while burl is closed](#run-recipes-while-burl-is-closed). From a terminal, `burl-backend recipes due PATH` lists what is due and writes nothing, and `burl-backend recipes run-due PATH` runs it, whatever is open in burl. The bell's **To accept** tab lists the recipes with a schedule or a trigger that you have not accepted on this computer; see [the bell in the footer](remarks-and-questions.md#the-bell-in-the-footer).

The run bar's right-hand side says where the schedule stands: `next Wed 07:00 - not run yet`, `due 07:00 - not run yet`, `ran 07:00 - next Thu 07:00`, `ran 09:12, due 07:00 - next Thu 07:00` for a run more than five minutes late, `missed 07:00, skipped - next Thu 07:00`, or `failed 07:00 - see history`. Click it to open the schedule panel, which shows the `Schedule:` line and every run, newest first. Each run is a record in the notebook, so when two computers ran the same occurrence the panel lists both.

A todo.txt line can be a schedule too. An unticked line with a `due:` date that links a recipe you have accepted runs that recipe when the date comes, then ticks the line. If the line also has `rec:`, burl adds the next line.

This is for the lines you wrote yourself, in burl-ui on this computer. A line that came another way waits when it is due: one written by an assistant or a script, or one that came in with a merge or from another computer. So does a line of yours whose recipe, `due:` or `rec:` was changed that way. The line then says "This computer has no record that you wrote this line, so it waits for you.", with a *run* button. Press it to run the recipe and tick the line; from then on the line, and the next ones burl writes from it, are yours. When the next one is already due, it waits for its own press. To run nothing, tick the line or delete it. `recipes due` leaves out the lines that wait. The due lines that were already in a notebook when this version of burl first opened it count as yours, if you had accepted a recipe there.

A line that links a recipe you have not accepted gets a mark saying the recipe "is not accepted on this machine, so this line will not run", and a line that links a recipe in Archive or Deleted gets one that says so.

Hold the pointer on a line a scheduled run wrote and burl says who wrote it: `recipe` and the recipe's title. A run you start yourself writes in your name.

## Run recipes while burl is closed

burl-ui runs a schedule only while it is open. To run a notebook's schedules while burl is closed, put the notebook on this computer's timer list. A timer then looks every five minutes and runs what is due, as burl-ui does, and only the recipes you have accepted on this computer. When you next open the notebook, the footer says what ran while burl was closed. The timer says nothing about a recipe you have not accepted on this computer; `burl-backend recipes due PATH` names each recipe with a schedule or a trigger that waits for your accept.

- **In burl.** In Settings, the row under the guidance row says *Run recipes when closed*. Press *Turn on* to add the open notebook to the list, and *Turn off* to take it off.
- **From a terminal.** `burl-backend recipes timer on PATH` and `burl-backend recipes timer off PATH` do the same. `burl-backend recipes timer status` lists the notebooks, when the timer last looked at each, and the timer itself.
- **In your system's configuration.** If you use home-manager, set `services.burl-recipes.enable` to true and `services.burl-recipes.notebooks` to the notebooks' paths, each starting with `/` or `~/`. home-manager then writes the list and the timer for you. Linux only. The list belongs to that configuration: Settings and `recipes timer on` and `off` leave it as it is, and you add or remove a notebook there. Settings' row then says what the timer does for the open notebook, and its *Show how* button points here.

On Linux the timer is a systemd user timer, and on macOS a launchd agent.

## Run a recipe when notes change

A recipe can run by itself when the notes under one note change:

    Recipe: File the inbox
      Trigger: the notes under [[Lists]] change
      Move open tasks of "home" from [[Inbox]] to [[Home]]

Here `Inbox` is a note directly under `Lists`, so a task typed into it is filed by itself. The `Trigger:` line goes under the `Recipe:` line, before the steps. It names one note. As with a schedule, the recipe runs by itself only on a computer where you have accepted it, and what is under the note when you accept does not start it.

**What counts as a change.** A note directly under the named one is added, removed or deleted, moved in or out, renamed, moved up or down, archived, or given other text or another format. A change deeper down, to a note under one of those notes, does not count. It does not matter who made the change: you, an assistant, another computer you sync with, or another recipe. What a triggered run writes itself starts no triggered recipe on that computer.

**A note that is put away.** While the named note is in Archive or Deleted the recipe does not run, and the RUN bar says so. Bring it back and changes not yet run for run then.

**Who can set it off.** Anyone who can write under the named note, a paired phone and an assistant included.

**When it runs.** In burl, 200 ms after the last change, or as long as the recipe's `Wait:` line says, so a burst of edits starts one run; changes that keep coming do not put it off longer than 5 minutes, or the wait itself if that is longer. One run starts at a time. burl waits while you type in a note. While burl is closed, the timer under [Run recipes while burl is closed](#run-recipes-while-burl-is-closed) starts it when it next looks, so a `Wait:` or a limit shorter than the time between two looks means nothing there. Neither the `recipes run-due` command nor an assistant starts one.

**Its limits.** One recipe runs at most once every 10 seconds; changes made in between are kept for the next run. A recipe that has written or failed 500 times in one day is held: the RUN bar says `held: ran 500 times today`, and it stays held, the next day too, until you press **go on**. The waiting changes then run and the count starts again. Conditions such as `Skip if` apply to these runs too. A run with nothing to change is not counted. A recipe that fails 100 times in a row is held too, whatever its limits say: the bar reads `held: failed 100 times in a row` until you press **go on**.

A recipe can say its own numbers, under its `Trigger:` line, and as high as you like:

    Recipe: File the inbox
      Trigger: the notes under [[Lists]] change
      Wait: 15 seconds
      Limit: once every 1 second
      Limit: any number of runs a day
      Move open tasks of "home" from [[Inbox]] to [[Home]]

`Wait:` takes a number of `ms`, seconds, minutes or hours, up to 1 hour. A `Limit:` line says `once every` and a time, or a number of `runs a day`. The numbers are part of what you accept: **read and accept** says them, and changing a line asks you to accept again.

**What you see.** The RUN bar says `runs when notes under Lists change`. A run that wrote something says `Ran File the inbox` in the footer. A run with nothing to change writes nothing, says nothing and leaves no record. Click the RUN bar's words for the history: under each run, the notes that started it and whose write each was, where burl knows. It keeps no writer for a rename, a move or a removal. It says `written here` only when this computer made the write, nothing has synced in since the run before, and the notebook file was not replaced, as a whole pull replaces it. Otherwise it says which computer the write came from, and `on a computer named studio-mac` when it cannot tell whether that one is this one.

**Two computers.** Each computer you have accepted the recipe on runs it for itself. Two recipes that write under each other's notes, on two computers, set each other off through sync, at the pace of sync, until they are held, or without end if their own lines allow any number of runs.

## Skip a run when there is nothing to do

A recipe that files the inbox has nothing to do when the inbox is empty. A condition under its `Recipe:` line, before its steps, says so:

    Recipe: File the inbox
      Only if [[Inbox]] has at least 1 open task
      Move open tasks of "home" from [[Inbox]] to [[Home]]

`Only if <clause>` runs the recipe only when the clause is true. `Skip if <clause>` skips it when the clause is true. A recipe can have several of either. burl checks them in order before the first step, and the first one that stops the run skips all of it. A condition always covers the whole run, never one step.

A clause is one of these:

- `[[note]] has N open tasks` (or `done tasks`, `tasks`, `rows`, `children`), where N is a number, `no`, `at least N` or `at most N`. A plain number means exactly that many.
- `[[note]] exists`, or `[[note]] has a child "title"`
- `line N of [[note]] reads "text"`, or `cell <column> of row N of [[note]] reads "text"`
- `missed`, which is true when a scheduled run comes late

burl marks a condition it cannot read, and lists these forms in the mark.

A skipped run writes nothing, and there is no button to run it anyway. To run it, change the note the condition reads, or the condition. The preview says `Run now, it would be skipped and nothing would change.`, and the run panel names the condition and what burl found: `Skipped: Inbox has 0 open tasks, not 1.`

When a condition skips a scheduled run, that day's run is done. burl records it as skipped and does not try it again that day, even if the note changes. The schedule panel says why: `skipped at 07:00 because Inbox had 0 open tasks, not 1. Not run again that day.`

## What a recipe does not do

A recipe stops at a step that would do one of these things. The line says why, and a preview shows the same reason before you run.

- **Answer a question.** A question is a heading marked `{single}` or `{multi}` with checkboxes under it, and a tick there is a person's answer (see [Answer a question](remarks-and-questions.md#answer-a-question)). A step does not tick an option, change the question's text, or put anything among its options or under one. It can add a new question to a note, or make a note with one from a template, when nothing in the question is ticked. To write one in a step, add `with literal`, as in [Add text to a note](#add-text-to-a-note), or burl takes `{single}` for a name to fill in.
- **Change guidance.** [Guidance](ai-assistants.md#write-guidance-for-an-assistant) is what an assistant is told to follow in a part of the notebook. A recipe does not move or delete a note that has guidance, or one with such a note under it, and adds no remark to a note that has guidance.

Two more steps stop only on a schedule, when nobody is there to read a preview:

- `Delete` on a note with an open question, or with one in a note under it. When you run the recipe yourself, the preview says `Plan has 1 open question`.
- `Move ... under` on a note that would leave the guidance of the notes above it. When you run the recipe yourself, the preview names that guidance.

`Archive` has no such limits: it archives a note with open questions or guidance, on a schedule too.

## Use a note as a template

Any note is a template. Making a note from one copies it, its children and its attachments, and fills in `{today}`, `{yesterday}` and `{title}` everywhere except inside code. Links among the template's children point at the copies. In a recipe run, `{today}` is the day the run started, even if it finishes after midnight.

The `Make note ... from template ...` step is how a recipe uses a template. An [assistant](ai-assistants.md) can make a note from a template too, and has tools for every other step except Clear all, which only you or a recipe can run, so an assistant cannot clear what is new to you.

## Write your own step (a verb note)

A step that tidies a folder note, written once and used by any recipe in the notebook, is a recipe note that starts with `Verb:` instead of `Recipe:`:

    Verb: Tidy {folder: note} for {project: text}
      Doc: Files the folder's open tasks of a project into the Inbox, then archives the folder.
      folder: the note to tidy
      project: the project whose tasks move
      Move open tasks of project from folder to [[Inbox]]
      Archive folder

A recipe then uses it like a built-in step: `Tidy [[Old projects]] for "home"`.

- **The pattern.** The `Verb:` line has at least one word, and each slot is written `{name: kind}`. The kind is `note`, `attachment`, `date`, `text`, `task` or `tasks`, or `row` or `rows` for a table's rows. A slot name may not start with `_`.
- **The Doc line.** A line under `Verb:` that starts with `Doc:` says what the step does. It and one line for each slot, `<slot>: what it means`, come before the first step, in any order. The list of steps that opens while you type shows the Doc line.
- **Slots are names.** Inside the verb note, each slot is a name the steps can use bare, as `folder` and `project` are used above.
- **Calling another verb.** A step in a verb note can be a built-in or another verb note, so verbs build on each other, up to 16 deep. A call to a verb note gives nothing to name with `as`.
- **Preview.** A verb note never runs on its own. It runs when a recipe calls it. Its bar reads VERB, says which recipes call it, and has only **preview**: VALUES asks for a value for each slot, and below them burl lists what the steps would do with those values, writing nothing. A verb with [several clauses](#one-verb-several-clauses) lists them first under CLAUSES, each labeled by the kind it takes, such as `one note` or `text`. Click one, and VALUES asks for that clause's slots and burl previews only its steps.
- **Accepting.** Read and accept, on a recipe with a schedule, shows the recipe and every verb note it reaches, and accepting it accepts them for that recipe. Editing a verb note un-accepts every scheduled recipe that reaches it: each one's bar reads `schedule not accepted` until you read and accept it again.

burl marks the `Verb:` line of a verb note that breaks a rule:

| The verb note | The mark |
|---|---|
| has no Doc line | `A verb note needs a "Doc:" line under its Verb: line, saying what it does.` |
| has a slot with no line saying what it means | `{folder} needs a line under the Doc: line saying what it means: "folder: ...".` |
| takes a built-in's pattern, or `Tasks of` or `Notes of` with its filters | `A verb may not take a built-in's name: Archive {id: note} is burl's own (note.archive). Rename this verb.` |
| reads the same as another verb note | `The verb note "Sweep" reads the same (Sweep {folder: note}), so a step could not tell them apart.` |

It marks a note path in quotes when a part written out in it names no note, such as `"Diary > {today}"` in a notebook with no Diary: `No note is titled "Diary".` The part in braces is known only when the recipe runs, so it is not checked. A path is also left to the run in a verb, and after a step that may make or move that note.

A step that takes a note's first table gets a gray note once the note has more than one, since a table added above the first would change which one it takes: `Log has 2 tables, and this step takes the first. To keep to that one, write Find table named "This week" in [[Log]].` The recipe still runs.

It also marks a step that calls a verb note when the call cannot run:

| The call | The mark |
|---|---|
| closes a loop of verbs | `Cycle: Tidy calls Sweep (here), and Sweep calls Tidy (Sweep, line 2). A verb may not reach itself.` |
| calls a verb that reaches a loop | `Tidy reaches a cycle (Tidy -> Sweep -> Tidy), so this step cannot run.` |
| nests more than 16 verbs deep | `Verbs nest 17 deep from here (...); the limit is 16.` |
| calls a verb note that has marks of its own | `Tidy has 1 problem, so this step cannot run.` |

In a recipe note, and in a recipe fence in another note, a step that calls a verb note draws the verb's own words, such as `Tidy` and `for` in `Tidy [[Inbox]] for "home"`, in their own color with a dotted underline. Built-in steps keep the usual color. To open the verb note, click those words in the reading view, or put the caret on them while editing and press Ctrl/Cmd+Enter. Alt+Left comes back.

The context pane lists the calls under TASKS. **CALLS** lists the verb notes a note calls, then the built-in steps it uses, dimmed and marked `(built-in)`. **USED BY** lists the recipes and verb notes that call the open note. Click a row to open that note. In a markdown note, **CALLS - this fence** lists the steps and links of the recipe fence the caret is in while you edit. A step that would not run is in no list; its mark says why.

## Keep a verb inside one recipe

A verb that only one recipe needs can be written in that recipe's own note, after the recipe, as another `Verb:` block. It is private: steps in that note can call it, and no other note can.

    Recipe: Tidy the inbox
      Retire [[Old ideas]]

    Verb: Retire {x: note}
      Doc: Renames a note Done and archives it.
      x: the note to retire
      Rename x to "Done"
      Archive x

A private verb needs a Doc line and a line per slot, as a verb note does. Inside its note it wins over a verb note elsewhere with the same words, and its `Verb:` line says so in gray: `This note's own Archive both is used here, in place of Archive both under Verbs`. The gray mark is not a problem, and the recipe still runs. It may not take a built-in's pattern, nor `Tasks of` or `Notes of` followed by their filters. Two private verbs in one note with the same words and the same kinds are marked: `This verb reads the same as line 4's, with the same kinds. Give one of them other words or other kinds.` A private verb whose steps lead back to itself is marked too: `Cycle: this step calls this note's Spin (line 4), which leads back here. Remove one of the calls in the loop.`

A step that calls a private verb draws its words in the verb color, as a call to a verb note does. **CALLS** lists the call as `=> Retire (this note)`. Clicking the row, or the step's verb words, puts the caret on the verb's `Verb:` line in the same note. In step-through, the call reads `this note's verb, line 4` under its line.

While you type a step, the list of steps offers the note's own verbs first, labeled `this note  line 4`, then the notebook's verb notes, then the built-ins. A verb note that one of the note's own verbs shadows stays in the list, dimmed and labeled `not used in this note`, and cannot be picked.

## One verb, several clauses

Two `Verb:` blocks in one note with the same words and different kinds are clauses of one verb. A step runs the clause its values fit:

    Verb: File {x: note} into {to: note}
      Doc: Files a note by renaming it.
      x: the note
      to: where it goes
      Rename x to "Filed"

    Verb: File {x: text} into {to: note}
      Doc: Gives the target a new title.
      x: the new title
      to: the note to rename
      Rename to to x

`File [[Inbox]] into [[Box]]` runs the first clause, and `File "Hello" into [[Box]]` runs the second. A value's kind comes from how it is written: a `[[link]]` is a note; a quoted date such as `"{today}"` or `"2026-12-03"` is a date; a quoted path such as `"Journal > {today}"` is a note; any other quote is text, and fills an attachment slot only when no clause takes text; a name has the kind it was bound with. A step that two clauses still fit equally well is marked `This step reads as "..." and "...". Say it so only one fits.`

## Go through a list one item at a time

A verb you write can act on each item of a list in turn. This recipe files each new task in the Inbox:

    Recipe: File the new tasks
      Doc: Moves each open task from the Inbox to Today, once, and logs it in Filed.
      Tasks of [[Inbox]] with status "open" and not in [[Filed]] as new
      File new into [[Today]]

The verb note File has three clauses, one for a single task, one for a list of tasks and one for an empty list:

    Verb: File {task: task} into {dest: note}
      Doc: Moves one task into a note and logs it in Filed.
      task: the task to move
      dest: where it goes
      Move task to dest
      Add a row to [[Filed]] from task

    Verb: File {items: tasks} into {dest: note}
      Doc: Files the first task, then goes on with the rest.
      items: the tasks to file
      dest: where they go
      Decompose items as task and others
      File task into dest
      File others into dest

    Verb: File {items: no tasks} into {dest: note}
      Doc: Nothing is left to file.
      items: the empty list
      dest: where they would have gone

`File new into [[Today]]` runs the clause for a list, because `new` holds tasks. That clause splits the list: `task` is the first task and `others` is the rest. `File task into dest` runs the clause for one task, and `File others into dest` goes on with the rest. When no task is left, the clause for an empty list runs and the call ends. The kinds `no tasks`, `no rows`, `no attachments` and `no notes` mark a clause for an empty list.

A verb may call itself only to go on with the rest of its own list. burl marks every other call of a verb to itself, and marks a verb that goes on with the rest but has no clause for an empty list; that mark's **fix** writes the missing clause. A list with fewer items than the names before the rest fails the step: `items has 2 tasks; this needs at least 3`. Steps written after the call on the rest run once for each item after the rest is done, from the last item back to the first. The list may be of any length.

The call writes all of its items or none. If one item fails, nothing of the call is written, and the run panel names the item. One undo takes the whole call back. **preview** shows the call as one group, `File, 3 times`, which opens to list each task with what it would change, then the clause for an empty list. Steps after the call on the rest are listed under `then, from the last task back:`. In **step through**, **step** runs the whole call and pauses after it. **step into** first shows each item's steps, read-only, and writes nothing until you step or continue.

The same three clauses go through a table's rows or a note's files. `Rows of [[Team]]` gives rows, and `Attachments of [[Inbox]]` gives the files attached to Inbox:

    Recipe: Clear the inbox files
      Attachments of [[Inbox]] as files
      Move each of files to [[Screenshots]]

    Verb: Move each of {file: attachment} to {dest: note}
      Doc: Moves one file to a note.
      file: the file, with the note it is on
      dest: where it goes
      Move attachment file of [[Inbox]] to dest

    Verb: Move each of {files: attachments} to {dest: note}
      Doc: Moves the first file, then goes on with the rest.
      files: the files left
      dest: where they go
      Decompose files as file and others
      Move each of file to dest
      Move each of others to dest

    Verb: Move each of {files: no attachments} to {dest: note}
      Doc: No file is left.
      files: the empty list
      dest: unused

Each file carries the note it is on, and `Move attachment` still names that note, so the clause for one file writes `[[Inbox]]`. A file that is on another note fails the step, which says where the file is.

`Notes of [[Projects]]` gives the notes directly under Projects, so the same three clauses go through them:

    Recipe: Archive each project
      Notes of [[Projects]] as projects
      Archive each of projects

    Verb: Archive each of {project: note}
      Doc: Archives one project.
      project: the project
      Archive project

    Verb: Archive each of {projects: notes}
      Doc: Archives the first project, then goes on with the rest.
      projects: the projects left
      Decompose projects as project and others
      Archive each of project
      Archive each of others

    Verb: Archive each of {projects: no notes}
      Doc: No project is left.
      projects: the empty list

Each note goes to a note slot, so any step that takes a note can act on it. To go deeper than one level, call `Notes of` on each note in the clause for one note.

A note's title can be matched by a pattern, where `?` is any one character and `*` any run of characters, or by a regular expression with `matching`. Either way the whole title has to match. `without` leaves out the notes a filter names, so this reads every note under the project except Finish Day and the ones titled like a date:

    Recipe: Notes to file
      Notes of [[tutabridge]] without title "Finish Day" and without title like "????-??-??"

A quoted value fills `{today}` and other `{word}`s before the step reads it. A count in a regular expression is no word, so `"Week [0-9]{2}"` is read as written.

### Lists and tuples

A recipe can hold several values in two ways, and each is taken apart by its own step.

A **list** is any number of things of one kind, such as tasks, notes, files or the rows of a table. It can be empty. `Decompose` takes the first ones off it and leaves the rest.

A **tuple** is a few values that belong together, in a fixed order, each with its own meaning, such as a name and a day. In burl a tuple is a row. `Declare` makes one, and `Destructure` names its values, as text, in the order of the columns.

So the rows of a table are a list of tuples. This recipe takes one row off the list, names its two cells, and makes a new row with them in the other order. [[Team]] has a table of names and days, and [[Calls]] a table of days and names:

    Recipe: Plan the calls
      Rows of [[Team]] as team
      Plan calls for team in [[Calls]]

    Verb: Plan calls for {people: rows} in {dest: note}
      Doc: Adds a call for the first person, then goes on with the rest.
      people: the people left
      dest: the note with the table of calls
      Decompose people as person and others
      Destructure person as name and day
      Declare day and name as call
      Add a row to dest from call
      Plan calls for others in dest

    Verb: Plan calls for {people: no rows} in {dest: note}
      Doc: Nobody is left.
      people: the empty list
      dest: unused

A list can be empty, so a verb that goes through one needs a clause for that. A tuple is never empty, though one of its values may be blank.

## Every step burl has

In each pattern, a braced slot such as `{id: note}` is a value you fill in, and the word after the colon is the kind of value it takes. The last column is what a name after `as` holds when the step ends with one.

| Step | What it does | `as` holds |
|---|---|---|
| `Rename {id: note} to {title: text}` | Gives a note a new title. An empty one stops the step: `there is no title to give Log`. | the note |
| `Archive {id: note}` | Archives a note and every note under it. | the note |
| `Move open tasks of {project: text} from {from: note} to {to: note}` | Moves the open tasks tagged with a project, each with the lines indented under it, from one todo.txt note to the end of another. It runs `Tasks of ... with status "open" and project ...` and then `Move`, and **step into** shows those two steps. | nothing |
| `Move tasks from {from: note} to {to: note}` and `Move tasks from {from: note} matching {q: text} to {to: note}` | Moves every task, open and done, each with the lines indented under it, from one todo.txt note to the end of another; with `matching`, only the tasks a search query matches. It runs `Tasks of` and then `Move`. | nothing |
| `Rename attachment {file: attachment} of {note: note} to {name: text}` | Renames a file attached to a note. | the attachment |
| `Move attachment {file: attachment} of {note: note} to {to: note}` | Moves a file attached to one note onto another. | the attachment |
| `Make note {title: text} under {parent: note} from template {template: note}` | Makes a note from a template (see [Use a note as a template](#use-a-note-as-a-template)). The step stops if a question in the template is already answered. The new note and every note under it keep the template's formats. A note with that title already under the parent counts as made, unless its format is not the template's: then the step fails and nothing is made. Add `with:` and a table to make one for each row (see [Make a note for each row of a table](#make-a-note-for-each-row-of-a-table)). | the new note, or nothing when it makes one for each row |
| `Make todo.txt note {title: text} under {parent: note}`, and the same with `markdown`, `plain`, `rich text` or `code` in place of `todo.txt` | Makes an empty note of that format, the words the New note menu uses. A note with that title already under the parent counts as made, unless it has another format: then the step fails and nothing is made. | the new note |
| `Clear all {list: text}` | Marks everything a list shows as new as seen, on this computer only: `"changes"` for notes changed since you looked, `"remarks"` for remarks new to you, or `"both"`. No note's text changes. | nothing |
| `Tasks of {x: note}`, `Tasks of {x: notes}` or `Tasks of {x: tasks}`, then its filters | Gives the tasks at the top level of a todo.txt note or a markdown note's checkboxes, open and done, each with the lines indented under it. For a list of notes it gives the tasks of all of them, and for a list of tasks, those tasks. Filters keep some of them: `with status "open"` or `with status "done"`, `with project "home"`, `not in [[Filed]]` for the tasks a note does not have yet (a todo.txt note's tasks, or the first column of a note's table), `without status "done"` or `without project "home"` to leave those out, and `not in [[Filed]] by "Column"` to look in that column instead, and `matching "+home due:{today}"` for the tasks a search query matches, written as in search: `+project`, `@context`, `(A)`, `key:value`, `due_before:` or `due_after:` with a day (`today`, `tomorrow` and `yesterday` are the run's days there), `-` before one to leave it out, and other words as text. Join several with `and`, as in `with status "open" and project "home"`: every one must hold. Writes nothing (see [Work on a list of tasks](#work-on-a-list-of-tasks)). | the tasks |
| `Rows of {n: note}` | Reads the rows of a note's first table. | the rows |
| `Find table named {tb: text} in {n: note}` | Reads the rows of the table under the heading of that name (see [Find things in a note](#find-things-in-a-note)). | the rows |
| `Find {what: text}`, as in `Find heading named "Log" in [[Plan]]` or `Find "h2[Costs] table" in [[Plan]]` | Finds headings, tables, code blocks, lines, tasks, notes or attachments in a note, or in every note of a list (see [Find things in a note](#find-things-in-a-note)). Writes nothing. | a list of what it found, or a table's rows |
| `First of {x: tasks}` and `Last of {x: tasks}`, or `First {n: text} of {x: tasks}` and `Last {n: text} of {x: tasks}`, for a list of any kind | Gives the first or last item of a list, or as many as you write, in the same order (see [Take one thing from a list](#take-one-thing-from-a-list)). Writes nothing. | the shorter list |
| `Rows from {x: notes} taking {k: text}`, or from a list of any kind | Makes rows from the parts it takes of each item, as `Rows from pages taking .link and "h2"` (see [Make rows from a list](#make-rows-from-a-list)). Writes nothing. | the rows |
| `Attachments of {n: note}` | Gives a note's attached files as a list, in the order the note lists them. Writes nothing. | the files |
| `Notes of {x: note}`, `Notes of {x: notes}` or `Notes of {x: tasks}`, then its filters | Gives the notes directly under a note, in tree order, or the notes of a list. For a list of tasks it gives the note each task is in, each note once. Archived notes are included: under an archived note, or under the Archive section, every note is archived. Filters keep some of them: `with status "archived"` or `with status "live"`, `with title "Alpha"`, `with title like "2026-??-??"` and `with title matching "Week [0-9]+"`, each matching the whole title and ignoring case. Write `without` in place of `with` to leave those notes out. Join several with `and`. Writes nothing (see [Go through a list one item at a time](#go-through-a-list-one-item-at-a-time)). | the notes |
| `Decompose {x: tasks}`, `Decompose {x: rows}`, `Decompose {x: attachments}` or `Decompose {x: notes}` | Splits a list into names: `Decompose items as task and others` names the first task `task` and the rest `others`. Rows, files and notes split the same way. Write `_` in place of a name to throw that part away, as in `as task and _`. Writes nothing. | the names after `as` |
| `Count {x: tasks}`, or any other list | Gives how many items the list has, as text: `Count late as n`, then `Add text "{n} late" to [[Log]]`. An empty list gives `0`. | the number |
| `Declare {v: text} and {v: text} ...` | Makes one row of the values you write, as `Declare "Ana" and "{today}" as person`. Its cells have no names; `Destructure` names them in order. | the row |
| `Destructure {r: row}` or `Destructure {t: task}` | Names a row's cells in column order: `Destructure person as name and due`. Fewer names take the first columns. A task's parts are named by name instead, in any order: `Destructure task as words and due`. Its parts are `text`, `words` (the text without `+project`, `@context` and `key:value`), `project` and `context` (the first one), `projects` and `contexts` (all of them, joined by commas), `due`, `priority`, `status` (`"open"` or `"done"`), `created` and `completed`. `due`, `created` and `completed` are dates. A part the task does not have is empty. Writes nothing. | the names after `as` |
| `Move {t: tasks} to {n: note}` | Moves each task, with the lines indented under it, to the end of a todo.txt note. | nothing |
| `Add rows to {n: note} from {t: tasks}`, or from rows or notes; `Add rows to table named {tb: text} in {n: note} from ...` | Adds a row for each item of the list to a note's first table, or to the named one. Each goes in as `Add a row to` puts one in. | nothing |
| `Move {t: task} to {n: note}` | Moves one task, with the lines indented under it, to the end of a todo.txt note. A task already there is left where it is. | nothing |
| `Move {t: tasks} to {p: text}` or `Move {t: tasks} before {p: text}`, for one task or a list | Moves each task, with the lines indented under it, to the end of a heading's section, or before another task (see [Move tasks to a heading](#move-tasks-to-a-heading)). | nothing |
| `Move {x: note} under {parent: note}`, for one note or a list | Moves each note, with every note under it, to the end of the notes under another (see [Move a note under another](#move-a-note-under-another)). | nothing |
| `Add a row to {n: note} from {t: task}`, or from a row or a note; `Add a row to table named {tb: text} in {n: note} from ...` | Adds one row to a note's first table, or to the named one (see [Add rows to a table](#add-rows-to-a-table)). | nothing |
| `Add text {t: text} to {n: note}`, or `to`, `before` or `after` a place in a note | Adds text to the end of a note, or to a place in it, every time it runs (see [Add text to a note](#add-text-to-a-note)). | nothing |
| `Add remark {t: text} to {p: text}`, where the second is a place in a note | Adds a remark to that line, every time it runs (see [Add a remark](#add-a-remark)). | nothing |
| `Add table {name: text} to {n: note} with columns {c: text} and {c: text} ...` | Adds a heading and an empty table under it to the end of a markdown note, as `Add table "Filed calls" to [[Calls log]] with columns "Task" and "Date"`. When the note has a table of that name, whatever its columns, it is left as it is, so the step can stand at the top of a recipe that runs every day. | nothing |
| `Replace {p: text} with {t: text}`, where the first is a place in a note | Puts the text where a line, a heading with its section, a table or a code block is (see [Replace text](#replace-text)). | nothing |
| `Replace text of {n: note} with {t: text}`, or of a place in a note | Keeps the note, heading or code block, and puts the text in place of what is in it. | nothing |
| `Replace rows of table named {tb: text} in {n: note} with {t: rows}` | Puts these rows in the table in place of the ones it has (see [Replace a table's rows](#replace-a-tables-rows)). | nothing |
| `Set due of {t: task} to {v: date}`, `Set priority of {t: task} to {v: text}` or `Set status of {t: task} to {v: text}` | Sets one field of a task, or of each task of a list (see [Work on a list of tasks](#work-on-a-list-of-tasks)). | nothing |
| `Clear due of {t: task}` or `Clear priority of {t: task}` | Empties that field of a task, or of each task of a list. | nothing |
| `Set {c: text} of {r: row} to {v: text}` and `Clear {c: text} of {r: row}`, for a row or a list of rows | Writes or empties one cell of the row, in the table it was read from: `Set "Status" of call to "done"`. | nothing |
| `Delete {n: note}`, or a place in a note, or a list | Moves a note to Deleted, or takes a heading, table, code block, line or task out of its note (see [Delete things](#delete-things)). | nothing |
| `Delete text of {n: note}`, or of a place in a note | Empties the note, heading, table or code block, and leaves it there. | nothing |

## See what burl reads in a recipe

`burl-backend recipes ir PATH NOTE` prints what burl reads in a recipe, as JSON for a program: each line and word, with its columns. `NOTE` is the note's id. Add `--plan` to see which step each line calls, what each name holds and what would be written, without writing anything, and `--text` to read either as plain lines.

```sh
burl-backend recipes ir notes.burl 42 --plan --text
```

The plan carries text from the notes the recipe reads, so look it over before you paste it somewhere. The shape of the JSON may still change between releases; its `ir` number says which shape it is.

## Questions this page answers

- How do I automate a routine in my notebook?
- Can a recipe run by itself when notes change, and what stops it running too often?
- What steps can a recipe run?
- How do I write a step of my own?
- Can I see what a recipe will do before it runs?
- How do I undo a recipe run?
- How do I make a note from a template?
- How do I make an empty todo.txt note and move tasks into it?
- How do I add text to a note, or under a heading?
- How do I find a heading, a line or a task in a note?
- How do I act on only the first thing in a list?
- How do I make a table of contents, or count headings?
- How do I make a table and add rows to it?
- How do I keep the tasks a search query matches?
- How do I make a note for each row of a table?
- How do I move each task only once?
- How do I set a due date, or tick a task, from a recipe?
- How do I move tasks under a heading, or put one task before another?
- How do I move notes under another note from a recipe?
- How do I add a remark from a recipe?
- How do I replace a section, or keep one up to date?
- How do I replace something that may not be there yet?
- How do I keep a table up to date without losing my own column?
- How do I delete lines, a section or a note from a recipe?
- How do I make a verb go through a list one item at a time?
- How do I move every file attached to a note?
- How do I act on each note under a note?
- How do I leave out notes by their title?
- How do I read a task's due date or project in a recipe?
- How do I run recipes while burl is closed?
- Why did a recipe stop at a question, or at a note with guidance?
- How do I skip a run when there is nothing to do?
- Can burl fix a marked recipe line for me?
- How do I check a recipe on sample notes before I run it?

# Tasks

[Guide](README.md)

How burl treats tasks: todo.txt notes, checkbox lists in markdown, kanban boards, and the views that gather them. For people who keep to-do lists in a notebook.

## Write tasks

Set a note's format to **todotxt** (right-click it in the tree > Format; the menu spells todo.txt that way). Each line is a task in the standard [todo.txt](https://github.com/todotxt/todo.txt) format, for example `(A) Pay rent +home @phone due:2026-10-20`: `(A)` is the priority, `+home` a project, `@phone` a context, and `due:` a date. A tag runs to the next space, so `@desk,` keeps its comma. A leading `x` marks a task done. Click a task's checkbox to complete it.

A `due:` value that is not a date, such as `due:2026-02-30` or `due:tomorrow`, has a red wave under it. So has a `t:` value that looks like a date and is not one and, while you edit, a creation date at the start of a line. Rest the pointer on it to read what is wrong. Lines marked done have no wave.

A todo.txt line that has a `due:` date and links a [recipe](recipes.md) you have accepted runs that recipe when the date comes, and is ticked; with `rec:` as well it gets its next line. A line you did not write in burl-ui on this computer waits for you to press *run*. [Recipes](recipes.md#run-a-recipe-on-a-schedule) says more.

In any markdown note, a `- [ ]` checkbox line is a task too, and it appears in every task list. Clicking its checkbox ticks it.

## Edit a todo.txt line

While you edit a line, the TODO section of the [context column](notebooks-and-tree.md#the-parts-of-the-window) offers a priority picker, a due-date picker (a month grid, with **Today** and **(none)** buttons), project and context chips, and key:value pairs. Pressing Enter in the key:value panel commits it.

## See one note as a matrix or calendar

Right-click a todo.txt note > **View** and choose list, matrix or calendar. The context column's **Matrix** / **List** button switches too.

- The **matrix** is an Eisenhower grid of four quadrants. A task lands in one by its `ike:` tag: `ike:do`, `ike:schedule`, `ike:delegate` or `ike:drop`. Drag a task between quadrants to retag it.
- The **calendar** places tasks by their `due:` date.

## Keep a board

A checklist in a markdown note can be drawn as a kanban board. Mark a heading with `{board}` and it becomes one, in either of two forms:

- **Columns as headings.** Under the `{board}` heading, mark each sub-heading with `{swimlane}`. Each is a column, named by its words, and the checkboxes under it are its cards.
- **Columns as a list.** Write `{board: Todo, Doing, Done}` on the heading. The checkboxes under it are the cards, and writing `col:Doing` on a card's line puts it in Doing.

A bare `{board}` with no `{swimlane}` heading under it has no columns yet. burl says so under the heading, and its checkboxes stay an ordinary checklist.

In the reading view, each column shows its name and how many cards it holds, and each card shows its checkbox and a count of its subtasks. Drag a card to move it within its column or into another. Drag a column by its name to reorder the columns. While a card is being dragged, a **+** target waits after the last column: drop the card there to name a new column with the card in it. Double-click a card to edit its line. A board wider than the pane scrolls sideways, with Shift and the wheel or its scroll bar.

Every drop writes the note's text and is one undo step. Escape, or releasing off the board, changes nothing. An [assistant](ai-assistants.md) can read a board and move its cards too.

## See every task in the notebook

To find tasks across the notebook, search with **tasks** switched on: see [Search](search.md). The matrix and calendar views work on the results too.

## From the command line

`burl-backend tasks FILE.burl` prints tasks as JSON lines, leaving out those in archived and Deleted notes. See [settings and command line](settings-and-command-line.md) and `man burl-backend` for the filters.

## Questions this page answers

- Which format do I use for a to-do list?
- Do markdown checkboxes count as tasks?
- How do I set a due date or priority?
- How do I get a matrix or calendar of my tasks?
- How do I make a kanban board?
- How do I see all tasks across the notebook?

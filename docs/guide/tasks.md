# Tasks

[Guide](README.md)

How burl treats tasks: todo.txt notes, checkbox lists in markdown, and the views that gather them. For people who keep to-do lists in a notebook.

## Write tasks

Set a note's format to **todotxt** (right-click it in the tree > Format; the menu spells todo.txt that way). Each line is a task in the standard [todo.txt](https://github.com/todotxt/todo.txt) format, for example `(A) Pay rent +home @phone due:2026-10-20`: `(A)` is the priority, `+home` a project, `@phone` a context, and `due:` a date. A leading `x` marks a task done. Click a task's checkbox to complete it.

In any markdown note, a `- [ ]` checkbox line is a task too, and it appears in every task list. Clicking its checkbox ticks it.

## Edit a todo.txt line

While you edit a line, the TODO section of the [context column](notebooks-and-tree.md#the-parts-of-the-window) offers a priority picker, a due-date picker (a month grid, with **Today** and **(none)** buttons), project and context chips, and key:value pairs. Pressing Enter in the key:value panel commits it.

## See one note as a matrix or calendar

Right-click a todo.txt note > **View** and choose list, matrix or calendar. The context column's **Matrix** / **List** button switches too.

- The **matrix** is an Eisenhower grid of four quadrants. A task lands in one by its `ike:` tag: `ike:do`, `ike:schedule`, `ike:delegate` or `ike:drop`. Drag a task between quadrants to retag it.
- The **calendar** places tasks by their `due:` date.

## See every task in the notebook

Press Ctrl/Cmd+T (or menu F10 > Tasks). The main pane lists every task from every note. Tab and Shift+Tab step through filters for a single `+project` or `@context`. Enter opens the selected task in its note. The matrix and calendar views work here too.

You can also search tasks: see [Search](search.md).

## From the command line

`burl-backend tasks FILE.burl` prints tasks as JSON lines. See [settings and command line](settings-and-command-line.md) and `man burl-backend` for the filters.

## Questions this page answers

- Which format do I use for a to-do list?
- Do markdown checkboxes count as tasks?
- How do I set a due date or priority?
- How do I get a matrix or calendar of my tasks?
- How do I see all tasks across the notebook?

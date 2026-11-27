# Writing in a note

[Guide](README.md)

How to edit a note's body: the formats, the reading view and editor, and the helpers that work on text. The terms body, reading view, footer chip and context column are explained in [the parts of the window](notebooks-and-tree.md#the-parts-of-the-window). For anyone writing in the desktop app.

## Formats

Each note has one format, chosen from right-click > **Format:** (see [notebooks and the tree](notebooks-and-tree.md)).

| Format | Use |
|---|---|
| markdown | The default: headings, lists, tables, fenced code, checkboxes, images, quotes |
| plain | Text shown as typed |
| todotxt | The menu's name for todo.txt: a task list, one task per line; see [tasks](tasks.md) |
| richtext | Bold, italic, red and blue text, set with toolbar buttons while editing |
| code | Syntax highlighted by file extension |
| recipe | A list of steps, one per line, that burl checks and can run; see [recipes](recipes.md) |

Fenced code blocks in markdown are highlighted too (Crystal, Python, SQL, Nix, shell, C and C++, CSS, Go, Rust, JavaScript and TypeScript, Java, HTML, XML and SVG).

## Reading view and editor

A note opens in the reading view. Click in the text to place a caret there and start editing, or press Ctrl/Cmd+E. In the reading view a click gives a gray caret: arrows and Shift+arrows select, and Ctrl/Cmd+C copies the source text. Escape returns to the tree. The footer chip shows `nav` when the keys go to the tree and `src` when they go to the text.

Escape from the editor keeps your place. The caret stays where you left it, drawn dimmed in the reading view, and Ctrl/Cmd+E goes back to editing from there. A click places a new caret instead, and opening another note clears the kept one. When an assistant or another copy writes the note you are in, the caret stays on your line and that line stays where it was on screen. It also holds its height when the note is laid out again, as when you resize the window, change the font size, or sort a table.

The editor supports several carets: Ctrl/Cmd+D selects the current word, and each further press adds the next occurrence; Ctrl/Cmd+click adds a caret. Escape collapses to one caret. Tab and Shift+Tab indent and outdent selected lines.

## Tables

A markdown table in a note is live while you read it. Above each table, a muted line shows its row count, a filter field, **[ + row ]** and **[ + column ]**. In a pane too narrow for them, the line keeps the count and drops the rest.

- **Edit a cell.** Click it. Tab and Shift+Tab walk the cells, Enter commits, Escape abandons.
- **Sort.** Each column name has a `^` and a `v` at its right edge. Click one to sort by that column. The one in use is highlighted; click it again to put the rows back in the note's order.
- **Filter.** Type in the filter field to keep the rows with that text in any cell. A line under the table says how many rows are hidden.
- **Add a row.** **[ + row ]** adds a line after the table's last row and puts the caret in its first cell.
- **Move a row.** Point at a row and a handle (`::`) appears in the gutter to its left. Drag it, and a blue line shows where the row will land. Escape, or releasing away from the table, changes nothing. A sorted table has to be unsorted first; the line under the table says so.
- **Add a column.** **[ + column ]** adds a column at the table's right end, named "Column 5" for a table of four, and puts the caret in its name with the name selected. Type a name, or press Escape to keep it.
- **Remove a column.** While a column's name is being edited, **[ remove column ]** appears on the line under the table. Pressing it removes the column and its cells at once.
- **Move a column.** Press a column's name and move the pointer to drag it. The column follows the pointer, a dashed outline marks where it was, and a bar shows where it will land. Release to drop, or press Escape to cancel. A press that does not move is an ordinary click. A table whose columns share a name, or whose rows have a different number of cells than the header, does not drag, and the line under the table says why. Unlike a row, a column drags in a sorted or filtered table.
- **Total a column.** Under each column is a strip with a muted `Σ`. Click it to cycle that column's total: a count of its filled cells, then the sum of its numbers (skipped for a column with no numbers), then off. While the table is filtered, a total covers only the rows shown.

Sorting and filtering change only what is drawn, never the note's text, and both reset when you select another note. Choosing a total writes one HTML comment under the table that lists which totals are on; the totals themselves are never written. Adding, removing or moving a row or a column changes the note, each as one undo step, and Ctrl/Cmd+Z in the reading view takes back a column add, remove or move. These controls appear on a table at the top level of a markdown note.

## Find in note, and Find

Ctrl/Cmd+F (Find in note) opens a bar over the note showing "k of n" matches. Enter and Shift+Enter step through them, **Aa** (Alt+C) toggles case, and **all notes...** hands the query to [search](search.md).

Ctrl/Cmd+G opens **Find** (the F10 menu's name for it): type a title to jump to that note, `#12` for note number 12, or `:40` for line 40 of the open note.

## Reflow

While editing a markdown note, the REFLOW section of the context column wraps the selected text, or the paragraph under the caret, to a column (72 by default) or unwraps it. Other formats have no REFLOW section.

## Tab width and wrapping

Tab width (1 to 8) and wrapping (the window width, or 60, 80 or 100 columns) are settings; see [settings and command line](settings-and-command-line.md).

## Spellcheck

With a dictionary available, right-click a word for suggestions or **Add to dictionary**. A word you add also passes with -s and -'s on the end, so adding `burl` covers `burls` and `burl's`; an irregular plural still has to be added on its own. The **Dictionary (N)** entry in the F10 menu lists the words you added so you can forget them. Without a dictionary, burl runs with no spellcheck.

## Drop a file into a note

Drag a file onto the window. burl attaches it and writes `![name](name)` into the note; see [attachments](attachments.md).

## Questions this page answers

- Which note formats exist, and how do I change one?
- How do I start editing, and how do I stop?
- How do I edit several places at once?
- How do I search inside one note?
- How do I jump to a note by title or number?
- How do I turn on or use spellcheck?
- How do I make text bold in a note?
- How do I sort, filter or reorder the rows of a table?

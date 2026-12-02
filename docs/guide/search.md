# Search

[Guide](README.md)

How to find a note, a line or a task in a burl notebook: jumping to a note by name, searching text across the notebook, narrowing by tag, and keeping a search for later. For people using the desktop app.

## Jump to a note

Press Ctrl/Cmd+G (menu F10 > **Find**) and type a word from the note's title. Enter opens the highlighted result. Type `#12` to open note 12, or `:40` to jump to line 40 of the open note. Tab cycles the scope chip between `all` (full text), `.re` (regular expression) and `tree` (part of a title).

### Search syntax in Find

The `all` scope reads what you type as search syntax. Words match whole and in any case, and a note must hold every word: `pelicans cormorants` finds the notes that hold both.

To search for text with a hyphen, colon, quote or bracket in it, put it in double quotes. `"zero-length"` finds that phrase; typed without the quotes, `zero-length` shows **bad pattern**.

| Type | Finds notes holding |
|---|---|
| `pelicans OR kestrel` | either word |
| `pelicans NOT coast` | pelicans, and not coast |
| `pelicans AND coast` | both words, as with no operator |
| `(pelicans OR kestrel) AND field` | field, and either of the grouped words |
| `pelic*` | a word starting with pelic |
| `NEAR(pelicans coast, 4)` | both words, with at most 4 words between them |
| `^pelicans` | pelicans as the first word of the title or the body |
| `title:pelicans`, `body:pelicans` | the word in the title only, or the body only |

`OR`, `NOT`, `AND` and `NEAR` are operators only in capitals; in lower case they are ordinary words. A partial word without the `*` finds nothing. An unclosed quote or bracket shows **bad pattern** until you close it.

The `.re` scope takes a regular expression instead, and `tree` matches any part of a title.

## Find in note

Press Ctrl/Cmd+F. A bar over the note shows "k of n"; Enter and Shift+Enter step through matches, and `Aa` (Alt+C) toggles case. The bar's "all notes..." button hands the query to the search drawer.

## Search the whole notebook

Press Ctrl/Cmd+Shift+F (or menu F10 > Search) to open the search drawer along the bottom. Type in **Find** and press Enter. Results appear in the main pane, grouped by note, with a line number beside each hit and a few lines of context.

The drawer's controls:

- **titles, body, tasks, tags** switch which parts of a note are searched. **questions** searches the headings of [questions](remarks-and-questions.md#answer-a-question) and is off until you switch it on; with nothing typed, it lists every question in the notebook, grouped by note.
- **Aa** matches case; **(.\*)** reads the query as a regular expression; **archived** includes [archived notes](notebooks-and-tree.md), which are otherwise left out.
- **in:** limits the search to named notes and their children. Right-click a chip to exclude that note instead.
- **+ filter** adds a tag filter: a `+project`, an `@context`, a priority such as `(A)`, or a `key:value` pair such as `due:2026-10-20`. `due:` alone matches any value. `due_before:2026-10-20` keeps tasks due before that day and `due_after:2026-10-20` tasks due after it; both leave out the day itself, and a pair of them gives the days between. Right-click a filter chip to exclude it.
- **+ filter** also takes a question's state. `?open` keeps the questions nobody has answered. `?done` keeps the answered ones, and a question marked invalid counts as answered. `?stale` keeps the ones [closed as stale](remarks-and-questions.md#close-a-question-nobody-will-answer). Every question is in exactly one of the three, so excluding `?done` (right-click its chip) keeps the open and stale ones. Any of them leaves nothing but questions in the results, and turns **questions** on if it was off; switching **questions** off removes the chip.
- **+ group** starts another set of filters. Within a group, **any** or **all** (click to flip) says how its filters combine; groups are always combined with "and".

To search one branch, right-click a note in the tree and choose **Search in <note>**.

Click a result to open its note at that line, ready to edit. A question opens in the reading view instead, with its heading tinted until you press a key or click.

## Keep a search

Click **Save as view...** in the drawer. The search becomes a saved view in a band above the tree; it is stored in the notebook and goes with it. Click a view to run it, or expand it to see its filters. Searches you have not saved are listed under SEARCHES in the [context column](notebooks-and-tree.md#the-parts-of-the-window) until you remove them.

## Walk through write conflicts

When another writer has changed a line you have open, the blue "N conflicts" chip beside the footer's bell counts the marked lines in the notebook. Click it to jump to the next one. Inside a note, the notice at its top steps between them. See [Remarks and questions](remarks-and-questions.md#when-another-writer-changes-a-line-you-have-open).

See also [keyboard shortcuts](keyboard.md) and [Tasks](tasks.md).

## Questions this page answers

- How do I open a note by its title or number?
- How do I search for a phrase, or a word with a hyphen in it?
- What do OR, NOT, NEAR and `*` do in Find?
- How do I search inside the note I am reading?
- How do I search every note, or only one branch?
- How do I filter by project, context, priority or due date?
- How do I list the questions still waiting for an answer?
- How do I save a search?

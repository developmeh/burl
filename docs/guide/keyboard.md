# Keyboard

Every shortcut in burl, grouped by where it works. Ctrl/Cmd means Cmd on macOS and Ctrl elsewhere (Ctrl also works on macOS). Which keys work depends on where the keyboard focus is: the tree pane, a note's body, the reading view or a dialog; [the parts of the window](notebooks-and-tree.md#the-parts-of-the-window) defines these terms. F10, then Help, shows the same list inside burl. The keys below are the defaults: Settings > **Key bindings...** lists every key and changes it.

## Everywhere

| Keys | What it does |
|------|--------------|
| Ctrl/Cmd+Q | Quits from any screen. |
| F10 | Opens the menu. Works when the tree or the reading view has the keyboard. |
| Ctrl/Cmd+S | Saves now. Works in the tree and in the body editor. |
| Ctrl/Cmd+F | Opens Find in note, or Search when no note is open. Works in the tree and in the body editor. |
| Escape | Steps back one layer: closes the dialog, panel or bar in front, or leaves the editor. |

## The tree

| Keys | What it does |
|------|--------------|
| Up, Down | Move the selection to the previous or next row. Holding repeats. |
| Left | Collapses the selected note. On a note that is already collapsed, or has no children, moves to its parent. |
| Right | Expands the selected note. On a note that is already expanded, moves to its first child. |
| Alt+Up, Alt+Down | Move the selected note up or down among its siblings. |
| Alt+Left | Goes back to the note you followed a link from. There is no forward. |
| Enter | Adds a new note after the selected one and starts naming it. |
| Shift+Enter | Adds a new note inside the selected one. |
| Delete, Backspace | Deletes the selected note. |
| Tab | Indents the selected note, making it a child of the sibling above. |
| Shift+Tab | Outdents the selected note, moving it up beside its parent. |
| F2 | Renames the selected note. Enter keeps the new title; Escape cancels. |
| Escape | Abandons a half-finished drag, or an attachment removal or archive waiting for confirmation. Otherwise closes the search drawer, the Updates view or an open recipe panel. |
| Ctrl/Cmd+E | Edits the body of the selected note. |
| Ctrl/Cmd+Z | Undoes the last change to the tree. |
| Ctrl/Cmd+Shift+Z, Ctrl/Cmd+Y | Redoes it. |
| Ctrl/Cmd+I | Opens the icon picker for the selected note. |
| Ctrl/Cmd+G | Opens Find: a quick jump to a note by title or number. |
| Ctrl/Cmd+Shift+F | Opens the search drawer. |
| Ctrl/Cmd+J | Shows or hides each note's id at the right end of its row. The menu's Show > Show note ids does the same. |
| Ctrl/Cmd+Shift+M | Collapses every note except the selected note's ancestors, so the note stays in view. The menu's Show > Collapse all does the same. |
| Ctrl/Cmd+, | Opens Settings. |
| Ctrl/Cmd+O | Opens a notebook. |
| Ctrl/Cmd+N | Starts a new notebook. |

## Editing a note's body

Ctrl/Cmd+E, a click on the body text, or Enter in the reading view starts editing. Escape leaves.

Navigation keys:

| Keys | What it does |
|------|--------------|
| Left, Right | Move the caret one character. |
| Ctrl/Cmd+Left, Ctrl/Cmd+Right | Move the caret one word. |
| Up, Down | Move the caret one wrapped line. |
| Home, End | Move to the start or end of the wrapped line. |
| Alt+Left | Goes back to the note you followed a link from. |
| Ctrl/Cmd+], Ctrl/Cmd+[ | Moves the caret to the next or previous open question or task in the note, as in the reading view (the two keys right of P). |

Selection keys:

| Keys | What it does |
|------|--------------|
| Shift+arrows, Shift+Home, Shift+End | Extend the selection from the caret. |
| Ctrl/Cmd+Shift+Left, Ctrl/Cmd+Shift+Right | Extend the selection one word. |
| Ctrl/Cmd+A | Selects the whole body. |

Multiple carets:

| Keys | What it does |
|------|--------------|
| Ctrl/Cmd+D | Selects the word under the caret; each further press adds a caret at the next occurrence of the selected text. |
| Ctrl/Cmd+click | Adds a caret where you click. |
| Escape | With several carets, drops back to one. A second Escape leaves the editor. |

Editing keys:

| Keys | What it does |
|------|--------------|
| Enter | Inserts a newline. |
| Tab, Shift+Tab | Indent or outdent the selected lines. |
| Backspace, Delete | Delete a character. On a link, the first press selects the whole link. |
| Ctrl/Cmd+Z | Undoes. |
| Ctrl/Cmd+Shift+Z, Ctrl/Cmd+Y | Redoes. |
| Ctrl/Cmd+C, Ctrl/Cmd+X, Ctrl/Cmd+V | Copy, cut and paste. |
| Ctrl/Cmd+Enter | In a remark box, adds the remark. |
| Ctrl/Cmd+S | Saves now. In the guidance box, saves the guidance and stays in it. |

Links:

| Keys | What it does |
|------|--------------|
| Ctrl/Cmd+Enter | Follows the link under the caret, or opens the verb note whose words the caret is on in a recipe step. |
| [[ | Typing two opening brackets opens a list of notes to link to. |
| Down, Up | Move through that list. |
| Enter | Inserts the highlighted link. |
| Escape | Closes the list and keeps what you typed. |

## Reading view

A click in a note's reading view (the `nav` chip in the footer) puts a gray caret under the pointer. The text now has the keyboard and the tree's highlight dims, until Escape or a click on the tree. A link, a recipe step's verb words, an image or a checkbox still acts on a single click. In a todo.txt matrix a click selects a task's whole line, and a drag still moves it.

| Keys | What it does |
|------|--------------|
| Left, Right, Up, Down | Move the caret. |
| Home, End | Move to the start or end of the line. |
| Shift+arrows, Shift+Home, Shift+End | Select. A drag selects too. |
| Ctrl/Cmd+Left, Ctrl/Cmd+Right | Step by word; add Shift to select by word. |
| Ctrl/Cmd+C | Copies the selection as its source, markup included. |
| Ctrl/Cmd+Shift+C | Copies the line under the caret as an embed reference. |
| Enter, double-click | Edits the note with the caret, or the selection, where it was. |
| Escape | Drops the caret and gives the keyboard back to the tree. |
| Ctrl/Cmd+], Ctrl/Cmd+[ | Moves the caret to the next or previous open question or task in this note: an unanswered question, an unticked box or an open todo.txt line. From the tree, with no caret, it starts from the top line on screen. Past the last item it wraps to the first, and the footer says so. A view with no caret, such as a calendar or a matrix, names the item in the footer instead (the two keys right of P). |

## Find in note, Find, Search

Find in note:

| Keys | What it does |
|------|--------------|
| Ctrl/Cmd+F | Opens a find bar over the open note. Pressed again in the bar, it selects what you typed, so typing replaces it. |
| Enter, Shift+Enter | Jump to the next or previous match. |
| Alt+C | Switches case sensitivity on or off. |
| Ctrl/Cmd+Shift+F | In the bar, widens the search to every note. |
| Escape | Closes the bar. |

Find (Ctrl/Cmd+G):

| Keys | What it does |
|------|--------------|
| Ctrl/Cmd+G | Opens Find: type a title to search, #28 for note 28, or :28 for line 28 of the open note. |
| Up, Down | Move through the results. |
| Enter | Opens the highlighted result. |
| Tab | Cycles the scope chips. |
| Escape, Ctrl/Cmd+F, Ctrl/Cmd+G | Close it. |

Search:

| Keys | What it does |
|------|--------------|
| Ctrl/Cmd+Shift+F | Opens the search drawer; pressed again, closes it. |
| Enter | Runs the search. |
| Tab | Moves between the field and the filter chips. |
| Backspace | On an empty field, removes the last chip. |
| Up, Down, Enter, Escape | In an open filter list: move, accept, cancel. |
| Escape | Closes the drawer. |

## todo.txt notes

| Keys | What it does |
|------|--------------|
| Up, Down | In search results or a saved view, move through the tasks. |
| Enter | Opens the highlighted task. |
| Enter, Escape | In the key:value panel or the view query field: commit or cancel. |
| Escape | Closes the results. |

The matrix and calendar views have no keys; use the mouse.

## Tables

| Keys | What it does |
|------|--------------|
| Enter | Keeps the edit to the cell. |
| Escape | Cancels it. |
| Tab, Shift+Tab | Move to the next or previous cell. |
| Left, Right, Home, End | Move within the cell; Shift selects. |
| Ctrl/Cmd+Left, Ctrl/Cmd+Right | Move by word. |
| Ctrl/Cmd+V | Pastes as a single line. |
| Enter, Escape | In a table's filter field, either one leaves the field. The filter stays as typed. |
| Drag a column's name | Moves the column. Escape cancels; a press that does not move is a click. |
| Click a column's total (the muted `Σ` under it) | Cycles its total: count, sum, off. |
| Ctrl/Cmd+Z | In the reading view, takes back the newest column add, remove or move while it is still the newest edit. |
| Enter, Escape | In a question's short-answer field (`___`): Enter saves the answer and Escape cancels. Left, Right, Up, Down, Home and End move the caret and Shift selects; Ctrl/Cmd+Left and Ctrl/Cmd+Right move by word. Ctrl/Cmd+Z and Ctrl/Cmd+Y do nothing there, so the note's own undo does not run under the field. |

## Boards

A board is a kanban board drawn in a markdown note's reading view; [Tasks](tasks.md) says how to make one. It is worked with the mouse.

| Keys or gesture | What it does |
|------|--------------|
| Drag a card | Moves it within its column or into another. Held at the edge of the pane, it scrolls a wide board. Escape, or a release off the board, cancels. |
| Drag a column's name | Reorders the columns. Escape cancels. |
| Drop a card on **+** | Opens a name field for a new column. The **+** shows after the last column while a card is dragged. |
| Enter, Escape | In the new column's name field: Enter makes the column with the card in it, and Escape cancels. |
| Double-click a card | Edits the note with the caret at the start of the card's line. |
| Shift+Wheel | Scrolls a board wider than the pane sideways. Its scroll bar does too. |

## Stickers

A sticker is pinned to a spot on a note's page; [Settings and command line](settings-and-command-line.md#put-a-sticker-on-a-note) says more. It is worked with the mouse, and its panel takes a few keys.

| Keys or gesture | What it does |
|------|--------------|
| Click **+ stamp** | Opens the sticker panel. The button shows at the right end of the path row while the pointer is over that row. |
| Drag a tile onto the page | Pins the sticker where you let go, and closes the panel. Letting go on the panel or off the page pins nothing. |
| Left, Right, Up, Down | In the sticker panel, choose a tile. |
| Enter | In the sticker panel, pins the chosen sticker in the middle of the visible page, as **Place** does. Keypad Enter does the same. |
| Escape | Closes the sticker panel without placing. |
| Click **+ picture** | Opens **Add a picture**, a file browser. Double-click an image or a GIF, or choose it and press Enter or **Add**, to make it a sticker; Escape cancels. |
| Drag a pinned sticker | Moves it. Letting go off the page leaves it where it was. |
| Click a sticker's x | Removes the sticker. The x shows at its corner while the pointer is over it. Undo does not bring it back. |

## Dialogs and pickers

| Keys | What it does |
|------|--------------|
| Escape | Closes the dialog, menu or panel in front. In Settings, it closes an open dropdown first; in the tree's right-click menu, an open submenu first. |
| Down, Up, Enter | In the menu, the right-click menus and the task view menu, highlight a row and choose it. The first Down highlights the top row; the first Up, the bottom one. |
| Right, Left | In the tree's right-click menu, open the highlighted row's submenu, and close it again. |
| Up, Down, Enter | Move and choose in the file browser, icon picker and Import from a copy lists. Enter also accepts the Copy offer for an SVG attachment. |
| Ctrl/Cmd+Enter | In a save or export file browser, confirms the destination. |
| Tab, Left, Right | In the export file browser, Tab moves between the name and the links choice, and Left and Right pick relative or absolute links. |
| =, - | In Settings, make the font bigger or smaller. |
| Up, Down | In Settings, scroll the form. |
| M, T, E | In the conflicts panel: keep mine, take theirs, edit by hand. |
| Left, Up, Right, Down | In the conflicts panel, move to the previous or next conflict. |
| Up, Down | In the Proposals pane, move to the previous or next proposal in the list. Mine, Theirs and Edit... there are buttons only. Escape closes the pane. |
| Enter | In the Proposals pane, after **Name...**, save the sender's name. Escape leaves the name box, or the sender's settings after **Trust...**, before it closes the pane. |
| 0, 1, 2... | On an unfolded conflict card, keep mine (0) or take that numbered version. Escape folds the card. |
| Up, Down, Delete | In the spelling dictionary, Up and Down move the highlight and Delete forgets the highlighted word. |
| Tab | In the Serve and Tracing panels, moves to the next field. |
| PageUp, PageDown | Page a recipe's read and accept panel while it is open. |
| Up, Down, PageUp, PageDown | In Key bindings, move the selected row. |
| Tab, Shift+Tab | In Key bindings, step through the All, Reading, Editing and Dialogs chips. |
| Enter, Delete | In Key bindings, Enter changes the selected key, and Delete puts the row's defaults back while the filter is empty. |
| Alt+Left, Alt+Right | In Key bindings, pick a key within the row. |
| Ctrl/Cmd+Left, Ctrl/Cmd+Right | In the theme editor, move to the previous or next color slot. |
| Ctrl/Cmd+Up, Ctrl/Cmd+Down | In the theme editor, move to the other row of slots. |
| Up, Down, Enter, Escape | In the Convert to task picker, which opens from the right-click menu on an open question in the Updates view: typing narrows the list of todo.txt notes, Up and Down move the highlight, Enter writes the dated line into the highlighted note, and Escape closes the picker. |
| Enter, Escape, Tab, Up, Down | In a verb note's VALUES field: Enter takes the highlighted note under a `[[` or the value as typed, Escape puts the slot back, Tab moves to the next slot, and Up and Down move the highlight. |
| Escape | In Held forks (the menu's **Held forks...**): closes the Forget question first, then the panel. |
| Left, Right, Home, End, Backspace, Delete | In a dialog's single-line field, move the caret and delete; Shift selects. Ctrl/Cmd+Left and Ctrl/Cmd+Right move by word, except in the theme editor's hex field. |
| Down, Up, Enter | In the first step of the identity walkthrough, **which key signs for this machine**, Down and Up move the choice, wrapping at the ends. In any step, Enter presses the button at the right: **Next**, **Turn off**, **Add** or **Turn on**, as the step labels it. |
| Escape | Over a box in the Identity dialog (Revoke, Add a person, Stop trusting), closes that box and does nothing else. |
| Up, Down, Enter, Tab, Escape | In the list that opens under a step you type in a recipe note or a recipe fence: Up and Down choose a verb, Enter or Tab writes it up to its first slot, and Escape closes the list. While a slot is being filled, Up and Down choose a value, Enter inserts it, and Tab moves to the next slot. |
| Ctrl/Cmd+Space | On a step already written in a recipe note or a recipe fence, opens that list for the line, filtered by the words before the caret, with the step the line reads first, marked "this line". Enter or Tab puts the chosen step in place of the line's, its slots empty to fill, and Ctrl/Cmd+Z brings the line back. On macOS press Ctrl+Space, since Cmd+Space opens Spotlight. |
| Ctrl/Cmd+I | With the caret on a name in a recipe note or a recipe fence, shows what the name holds. Any key or click closes the card. |
| Left, Right, Up, Down, Home, End | In the merge editor (**Edit...** in the conflicts panel), move the caret in the right-hand pane, the one you edit; Shift selects. Ctrl/Cmd+Left and Ctrl/Cmd+Right move by word. |
| Enter, Backspace, Delete | In that pane, Enter always inserts a line break, Ctrl/Cmd held or not. Backspace and Delete remove text. |
| Ctrl/Cmd+Z, Ctrl/Cmd+Shift+Z, Ctrl/Cmd+Y | In that pane, undo and redo. Ctrl/Cmd+A, Ctrl/Cmd+C, Ctrl/Cmd+X and Ctrl/Cmd+V select all, copy, cut and paste. |
| Escape | In the merge editor, does what **Cancel** does: back to the conflict list with nothing written. |
| Keypad Enter | Does what Enter does in the menus, the pickers, the file browser, Import from a copy, the Copy offer for an SVG attachment, the rename field, Find, Find in note (with Shift, the previous match), Search, search results and a view query field, the recipe completer, a verb note's VALUES field, the sticker panel, and the reading view. Where Enter has another job, the keypad key has no binding: adding a note in the tree, a line break in the body editor, following a link, a remark box, a todo.txt pairs field, a table cell, a question field, Key bindings and the identity walkthrough. |
| Ctrl/Cmd+A, Ctrl/Cmd+C, Ctrl/Cmd+X, Ctrl/Cmd+V | In any single-line field: select all, copy, cut and paste. |

## Mouse

| Gesture | What it does |
|------|--------------|
| Click a row | Selects it. The disclosure triangle expands or collapses it. |
| Double-click a row | Renames the note. |
| Click an ancestor in the path above the open note | Selects that note. The note's own title, last in the path, is not a link. The path is not shown while the Find in note bar is open, in the Updates view or on a reference. |
| Press, hold and drag a row | Moves the note to a new parent or position. Escape cancels. |
| Right-click a row | Opens the row's menu. |
| Right-click a misspelled word | Opens spelling suggestions. |
| Click the body text | Puts a caret there. Double-click a word to select it, and drag to select a range. |
| Shift+click | Extends the selection to the pointer. |
| Ctrl/Cmd+click | Adds a caret in the body editor. |
| Click a table cell | Starts editing the cell. |
| Wheel | Scrolls the pane, list or panel under the pointer. |
| Right-click an attachment in the context column | Arms the row: it reads `remove <file name>?`. Right-click it again to remove it. Right-clicking anything else in the column puts the row back, and so does Escape. |
| Right-click a chip in the Search strip | Flips an **in:** chip or a **+ filter** chip between include and exclude. |
| Drag the divider between the tree and the body, or between the body and the context column | Resizes the pane. The tree is 200 to 700 pixels wide and the context column 170 to 700, and neither passes what the window has room for. |
| Double-click a file | Opens it in the file browser or the Import from a copy list. |
| Drop a file on the window | Attaches it to the open note. Of several files dropped at once, only the first is attached. |


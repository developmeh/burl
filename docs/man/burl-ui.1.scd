burl-ui(1)

# NAME

burl-ui - a tree/outline personal knowledge base

# SYNOPSIS

*burl-ui* [_FILE.burl_]++
*burl-ui* (*-v*|*--version*)++
*burl-ui* (*-h*|*--help*)

# DESCRIPTION

*burl-ui* is the raylib desktop application: a tree of notes where every
note is both a folder and a document, edited directly rather than
through a database GUI.

With _FILE_, burl works against it directly, creating and seeding it
with a small demo tree if it does not exist yet. With no _FILE_, burl
opens an unsaved notebook that is never written anywhere on its own.
*Save and export > Save as...* in the menu (F10, or the footer's menu
button) gives it a file, so an unsaved session can become a real one at any
point. A _FILE_ that a running burl already has open is handed to that
burl, and this one
exits. A *file://* URL is taken as the path it names.

The argument may also be a *burl://* link, which is how a browser or a
file manager hands one over. *burl://open/*_PATH_ opens that file, and
raises the burl that already has it open rather than starting a second.
It never creates one: a _PATH_ that is missing, or is not a notebook, is
refused.
*burl://import/*_HOST_[:_PORT_]/_TOKEN_ is what a serve page's *Import
into my burl* link produces: it goes to the most recently opened running
burl, which checks the host, fetches the notebook once, and shows the
*Import from a copy* preview -- nothing is merged until *Apply*. A link
naming this machine, a link already used, and a link this version cannot
read are each refused with their own sentence. With no burl running, the
link starts one with no notebook open and asks *Import into which
notebook?* -- recent notebooks first, *Browse...* under them -- and a
link naming this machine opens an empty window that says so.
*burl://note/*_ID_ goes to the running burl whose notebook holds that
note, and moves to it there. With none, burl opens the recent notebook
that holds it in a new window, at the note -- a window already open on
another notebook is never switched -- and with no recent notebook
holding it, an empty window says so. A numeric _ID_ names no notebook
and goes to the most recently opened running burl.

*-v*, *--version*
	Print the version and exit. Answers with no display and no GPU
	touched, since it is the first question a packaged build gets
	asked.

*-h*, *--help*
	Print usage and exit.

# KEYS

The accelerator key is Cmd on macOS and Ctrl elsewhere, written below as
Ctrl/Cmd (Ctrl also works on macOS). Which keys work depends on where the
keyboard focus is: the tree, a note's body, the reading view, or a dialog.
F10 opens the menu from the tree; the footer's menu button opens it from
anywhere with a mouse.

The keys below are the defaults. Settings > Key bindings... lists every
key and changes it.

## Everywhere

*Ctrl/Cmd+Q*
	Quits from any screen.
*F10*
	Opens the menu. Works when the tree or the reading view has the
	keyboard.
*Ctrl/Cmd+S*
	Saves now. Works in the tree and in the body editor.
*Ctrl/Cmd+F*
	Opens Find in note (see below), or Search when no note is open.
	Works in the tree and in the body editor.
*Escape*
	Steps back one layer: closes the dialog, panel or bar in front, or
	leaves the editor.

## The tree

*Up*, *Down*
	Move the selection to the previous or next row. Holding repeats.
*Left*
	Collapses the selected note. On a note that is already collapsed, or
	has no children, moves to its parent.
*Right*
	Expands the selected note. On a note that is already expanded, moves
	to its first child.
*Alt+Up*, *Alt+Down*
	Move the selected note up or down among its siblings.
*Alt+Left*
	Goes back to the note you followed a link from. There is no forward.
*Enter*
	Adds a new note after the selected one and starts naming it.
*Shift+Enter*
	Adds a new note inside the selected one.
*Delete*, *Backspace*
	Deletes the selected note.
*Tab*
	Indents the selected note, making it a child of the sibling above.
*Shift+Tab*
	Outdents the selected note, moving it up beside its parent.
*F2*
	Renames the selected note. Enter keeps the new title; Escape cancels.
*Escape*
	Abandons a half-finished drag, or an attachment removal or archive
	waiting for confirmation. Otherwise closes the search drawer, the
	Updates view or an open recipe panel.
*Ctrl/Cmd+E*
	Edits the body of the selected note.
*Ctrl/Cmd+Z*
	Undoes the last change to the tree.
*Ctrl/Cmd+Shift+Z*, *Ctrl/Cmd+Y*
	Redoes it.
*Ctrl/Cmd+I*
	Opens the icon picker for the selected note.
*Ctrl/Cmd+G*
	Opens Find: a quick jump to a note by title or number.
*Ctrl/Cmd+Shift+F*
	Opens the search drawer.
*Ctrl/Cmd+J*
	Shows or hides each note's id at the right end of its row.
	Show note ids in Settings does the same.
*Ctrl/Cmd+Shift+M*
	Collapses every note except the selected note's ancestors, so the note
	stays in view. The menu's Collapse all does the same.
*Ctrl/Cmd+,*
	Opens Settings.
*Ctrl/Cmd+O*
	Opens a notebook.
*Ctrl/Cmd+N*
	Starts a new notebook.

## Editing a note's body

Ctrl/Cmd+E, a click on the body text, or Enter in the reading view starts
editing. Escape leaves.

Navigation keys:

*Left*, *Right*
	Move the caret one character.
*Ctrl/Cmd+Left*, *Ctrl/Cmd+Right*
	Move the caret one word.
*Up*, *Down*
	Move the caret one wrapped line.
*Home*, *End*
	Move to the start or end of the wrapped line.
*Alt+Left*
	Goes back to the note you followed a link from.
*Ctrl/Cmd+]*, *Ctrl/Cmd+[*
	Moves the caret to the next or previous open question or task in the
	note, as in the reading view (the two keys right of P).

Selection keys:

*Shift+arrows*, *Shift+Home*, *Shift+End*
	Extend the selection from the caret.
*Ctrl/Cmd+Shift+Left*, *Ctrl/Cmd+Shift+Right*
	Extend the selection one word.
*Ctrl/Cmd+A*
	Selects the whole body.

Multiple carets:

*Ctrl/Cmd+D*
	Selects the word under the caret; each further press adds a caret at
	the next occurrence of the selected text.
*Ctrl/Cmd+click*
	Adds a caret where you click.
*Escape*
	With several carets, drops back to one. A second Escape leaves the
	editor.

Editing keys:

*Enter*
	Inserts a newline.
*Tab*, *Shift+Tab*
	Indent or outdent the selected lines.
*Backspace*, *Delete*
	Delete a character. On a link, the first press selects the whole link.
*Ctrl/Cmd+Z*
	Undoes.
*Ctrl/Cmd+Shift+Z*, *Ctrl/Cmd+Y*
	Redoes.
*Ctrl/Cmd+C*, *Ctrl/Cmd+X*, *Ctrl/Cmd+V*
	Copy, cut and paste.
*Ctrl/Cmd+Enter*
	In a remark box, adds the remark.
*Ctrl/Cmd+S*
	Saves now. In the guidance box, saves the guidance and stays in it.
*Ctrl/Cmd+Space*
	In a recipe note or a recipe fence, opens the step list for the step
	on the caret's line, with that step first. On macOS press Ctrl+Space,
	since Cmd+Space opens Spotlight.
*Ctrl/Cmd+I*
	In a recipe note or a recipe fence, shows what the name at the caret
	holds. Any key or click closes the card.

Links:

*Ctrl/Cmd+Enter*
	Follows the link under the caret, or opens the verb note whose words
	the caret is on in a recipe step.
*[[*
	Typing two opening brackets opens a list of notes to link to.
*Down*, *Up*
	Move through that list.
*Enter*
	Inserts the highlighted link.
*Escape*
	Closes the list and keeps what you typed.

## Reading view

A click in a note's reading view (*nav* in the footer) puts a gray caret
under the pointer. The text now has the keyboard and the tree's highlight
dims, until *Escape* or a click on the tree. A link, a recipe step's verb
words, an image or a checkbox still acts on a single click. In a todo.txt
matrix a click selects a task's whole line, and a drag still moves it.

*Left*, *Right*, *Up*, *Down*
	Move the caret.
*Home*, *End*
	Move to the start or end of the line.
*Shift+arrows*, *Shift+Home*, *Shift+End*
	Select. A drag selects too.
*Ctrl/Cmd+Left*, *Ctrl/Cmd+Right*
	Step by word; add Shift to select by word.
*Ctrl/Cmd+C*
	Copies the selection as its source, markup included.
*Ctrl/Cmd+Shift+C*
	Copies the line under the caret as an embed reference.
*Enter*, double-click
	Edits the note with the caret, or the selection, where it was.
*Escape*
	Drops the caret and gives the keyboard back to the tree.
*Ctrl/Cmd+]*, *Ctrl/Cmd+[*
	Moves the caret to the next or previous open question or task in this
	note: an unanswered question, an unticked box or an open todo.txt line.
	From the tree, with no caret, it starts from the top line on screen.
	Past the last item it wraps to the first, and the footer says so. A view
	with no caret, such as a calendar or a matrix, names the item in the
	footer instead (the two keys right of P).

## Find in note, Find, Search

Find in note:

*Ctrl/Cmd+F*
	Opens a find bar over the open note. Pressed again in the bar, it
	selects what you typed, so typing replaces it.
*Enter*, *Shift+Enter*
	Jump to the next or previous match.
*Alt+C*
	Switches case sensitivity on or off.
*Ctrl/Cmd+Shift+F*
	In the bar, widens the search to every note.
*Escape*
	Closes the bar.

Find (Ctrl/Cmd+G):

*Ctrl/Cmd+G*
	Opens Find: type a title to search, #28 for note 28, or :28 for
	line 28 of the open note. The all scope takes search syntax: a
	note must hold every word, OR, NOT, AND and NEAR in capitals are
	operators, and a trailing star matches a prefix. Quote text with
	a hyphen, colon or bracket in it, as in "zero-length".
*Up*, *Down*
	Move through the results.
*Enter*
	Opens the highlighted result.
*Tab*
	Cycles the scope chips.
*Escape*, *Ctrl/Cmd+F*, *Ctrl/Cmd+G*
	Close it.

Search:

*Ctrl/Cmd+Shift+F*
	Opens the search drawer; pressed again, closes it.
*Enter*
	Runs the search.
*Tab*
	Moves between the field and the filter chips.
*Backspace*
	On an empty field, removes the last chip.
*Up*, *Down*, *Enter*, *Escape*
	In an open filter list: move, accept, cancel.
*Escape*
	Closes the drawer.

## todo.txt notes

*Up*, *Down*
	In search results or a saved view, move through the tasks.
*Enter*
	Opens the highlighted task.
*Enter*, *Escape*
	In the key:value panel or the view query field: commit or cancel.
*Escape*
	Closes the results.

The matrix and calendar views have no keys; use the mouse.

## Tables

*Enter*
	Keeps the edit to the cell.
*Escape*
	Cancels it.
*Tab*, *Shift+Tab*
	Move to the next or previous cell.
*Left*, *Right*, *Home*, *End*
	Move within the cell; Shift selects.
*Ctrl/Cmd+Left*, *Ctrl/Cmd+Right*
	Move by word.
*Ctrl/Cmd+V*
	Pastes as a single line.
*Enter*, *Escape*
	In a table's filter field, either one leaves the field. The filter
	stays as typed.
*Drag* a column's name
	Moves the column. Escape cancels; a press that does not move is a
	click.
*Click* a column's total (the muted sigma under it)
	Cycles its total: count, sum, off.
*Ctrl/Cmd+Z*
	In the reading view, takes back the newest column add, remove or
	move while it is still the newest edit.
*Enter*, *Escape*
	In a question's short-answer field (\_\_\_): Enter saves the answer and
	Escape cancels. Left, Right, Up, Down, Home and End move the caret and
	Shift selects; Ctrl/Cmd+Left and Ctrl/Cmd+Right move by word.
	Ctrl/Cmd+Z and Ctrl/Cmd+Y do nothing there, so the note's own undo
	does not run under the field.

## Boards

A board is a kanban board drawn in a markdown note's reading view. It is
worked with the mouse.

*Drag* a card
	Moves it within its column or into another. Held at the edge of the
	pane, it scrolls a wide board. Escape, or a release off the board,
	cancels.
*Drag* a column's name
	Reorders the columns. Escape cancels.
*Drop* a card on *+*
	Opens a name field for a new column. The + shows after the last
	column while a card is dragged.
*Enter*, *Escape*
	In the new column's name field: Enter makes the column with the card
	in it, and Escape cancels.
*Double-click* a card
	Edits the note with the caret at the start of the card's line.
*Shift+Wheel*
	Scrolls a board wider than the pane sideways. Its scroll bar does
	too.

## Stickers

A sticker is pinned to a spot on a note's page. It is worked with the
mouse, and its panel takes a few keys.

*Click* + stamp
	Opens the sticker panel. The button shows at the right end of the
	path row while the pointer is over that row.
*Drag* a tile onto the page
	Pins the sticker where you let go, and closes the panel. Letting go
	on the panel or off the page pins nothing.
*Left*, *Right*, *Up*, *Down*
	In the sticker panel, choose a tile.
*Enter*
	In the sticker panel, pins the chosen sticker in the middle of the
	visible page, as Place does. Keypad Enter does the same.
*Escape*
	Closes the sticker panel without placing.
*Click* + picture
	Opens Add a picture, a file browser. Double-click an image or a
	GIF, or choose it and press Enter or Add, to make it a sticker;
	Escape cancels.
*Drag* a pinned sticker
	Moves it. Letting go off the page leaves it where it was.
*Click* a sticker's x
	Removes the sticker. The x shows at its corner while the pointer is
	over it. Undo does not bring it back.

## Dialogs and pickers

*Escape*
	Closes the dialog, menu or panel in front. In Settings, it closes an
	open dropdown first; in the tree's right-click menu, an open submenu
	first.
*Down*, *Up*, *Enter*
	In the menu, the right-click menus and the task view menu,
	highlight a row and choose it. The first Down highlights the top row;
	the first Up, the bottom one.
*Right*, *Left*
	In the tree's right-click menu, open the highlighted row's submenu,
	and close it again.
*Up*, *Down*, *Enter*
	Move and choose in the file browser, icon picker and Import from a
	copy lists. Enter also accepts the Copy offer for an SVG attachment.
*Ctrl/Cmd+Enter*
	In a save or export file browser, confirms the destination.
*Tab*, *Left*, *Right*
	In the export file browser, Tab moves between the name and the links
	choice, and Left and Right pick relative or absolute links.
*=*, *-*
	In Settings, make the font bigger or smaller.
*Up*, *Down*
	In Settings, scroll the form.
*M*, *T*, *E*
	In the conflicts panel: keep mine, take theirs, edit by hand.
*Left*, *Up*, *Right*, *Down*
	In the conflicts panel, move to the previous or next conflict.
*Up*, *Down*
	In the Proposals pane, move to the previous or next proposal in the
	list. Mine, Theirs and Edit... there are buttons only. Escape closes
	the pane.
*Enter*
	In the Proposals pane, after *Name...*, save the sender's name. Escape
	leaves the name box, or the sender's settings after *Trust...*,
	before it closes the pane.
*0*, *1*, *2*...
	On an unfolded conflict card, keep mine (0) or take that numbered
	version. Escape folds the card.
*Up*, *Down*, *Delete*
	In the spelling dictionary, Up and Down move the highlight and Delete
	forgets the highlighted word.
*Tab*
	In the Serve and Tracing panels, moves to the next field.
*PageUp*, *PageDown*
	Page a recipe's read and accept panel while it is open.
*Up*, *Down*, *PageUp*, *PageDown*
	In Key bindings, move the selected row.
*Tab*, *Shift+Tab*
	In Key bindings, step through the All, Reading, Editing and Dialogs
	chips.
*Enter*, *Delete*
	In Key bindings, Enter changes the selected key, and Delete puts the
	row's defaults back while the filter is empty.
*Alt+Left*, *Alt+Right*
	In Key bindings, pick a key within the row.

*Ctrl/Cmd+Left*, *Ctrl/Cmd+Right*
	In the theme editor, move to the previous or next color slot.
*Ctrl/Cmd+Up*, *Ctrl/Cmd+Down*
	In the theme editor, move to the other row of slots.
*Up*, *Down*, *Enter*, *Escape*
	In the Convert to task picker, which opens from the right-click menu on
	an open question in the Updates view: typing narrows the list of
	todo.txt notes, Up and Down move the highlight, Enter writes the dated
	line into the highlighted note, and Escape closes the picker.
*Enter*, *Escape*, *Tab*, *Up*, *Down*
	In a verb note's VALUES field: Enter takes the highlighted note under a
	typed [[ link, or the value as typed. Escape puts the slot back, Tab
	moves to the next slot, and Up and Down move the highlight.
*Escape*
	In Held forks (Held forks... in Settings): closes the Forget question
	first, then the panel.
*Left*, *Right*, *Home*, *End*, *Backspace*, *Delete*
	In a dialog's single-line field, move the caret and delete; Shift
	selects. Ctrl/Cmd+Left and Ctrl/Cmd+Right move by word, except in the
	theme editor's hex field.
*Down*, *Up*, *Enter*
	In the first step of the identity walkthrough, which key signs for
	this machine, Down and Up move the choice, wrapping at the ends. In
	any step, Enter presses the button at the right: Next, Turn off, Add
	or Turn on, as the step labels it.
*Escape*
	Over a box in the Identity dialog (Revoke, Add a person, Stop trusting),
	closes that box and does nothing else.
*Up*, *Down*, *Enter*, *Tab*, *Escape*
	In the list that opens under a step you type in a recipe note or a
	recipe fence: Up and Down choose a verb, Enter or Tab writes it up to
	its first slot, and Escape closes the list. While a slot is being
	filled, Up and Down choose a value, Enter inserts it, and Tab moves
	to the next slot.
*Left*, *Right*, *Up*, *Down*, *Home*, *End*
	In the merge editor (Edit... in the conflicts panel), move the caret
	in the right-hand pane, the one you edit; Shift selects. Ctrl/Cmd+Left
	and Ctrl/Cmd+Right move by word.
*Enter*, *Backspace*, *Delete*
	In that pane, Enter always inserts a line break, Ctrl/Cmd held or not.
	Backspace and Delete remove text.
*Ctrl/Cmd+Z*, *Ctrl/Cmd+Shift+Z*, *Ctrl/Cmd+Y*
	In that pane, undo and redo. Ctrl/Cmd+A, Ctrl/Cmd+C, Ctrl/Cmd+X and
	Ctrl/Cmd+V select all, copy, cut and paste.
*Escape*
	In the merge editor, does what Cancel does: back to the conflict list
	with nothing written.
*Keypad Enter*
	Does what Enter does in the menus, the pickers, the file browser,
	Import from a copy, the Copy offer for an SVG attachment, the rename
	field, Find, Find in note (with Shift, the previous match), Search,
	search results and a view query field, the recipe completer, a verb
	note's VALUES field, the sticker panel, and the reading view. Where
	Enter has another job, the keypad key has no binding: adding a note in
	the tree, a line break in the body editor, following a link, a remark
	box, a todo.txt pairs field, a table cell, a question field, Key
	bindings and the identity walkthrough.
*Ctrl/Cmd+A*, *Ctrl/Cmd+C*, *Ctrl/Cmd+X*, *Ctrl/Cmd+V*
	In any single-line field: select all, copy, cut and paste.

## Mouse

*Click* a row
	Selects it. The disclosure triangle expands or collapses it.
*Double-click* a row
	Renames the note.
*Click* an ancestor in the path above the open note
	Selects that note. The note's own title, last in the path, is not a
	link. The path is not shown while the Find in note bar is open, in
	the Updates view or on a reference.
*Press, hold and drag* a row
	Moves the note to a new parent or position. Escape cancels.
*Right-click* a row
	Opens the row's menu.
*Right-click* a misspelled word
	Opens spelling suggestions.
*Click* the body text
	Puts a caret there. Double-click a word to select it, and drag to
	select a range.
*Shift+click*
	Extends the selection to the pointer.
*Ctrl/Cmd+click*
	Adds a caret in the body editor.
*Click* a table cell
	Starts editing the cell.
*Wheel*
	Scrolls the pane, list or panel under the pointer.
*Right-click* an attachment in the context column
	Arms the row: it reads "remove <file name>?". Right-click it again to
	remove it. Right-clicking anything else in the column puts the row
	back, and so does Escape.
*Right-click* a chip in the Search strip
	Flips an in: chip or a + filter chip between include and exclude.
*Drag* the divider between the tree and the body, or between the body and the context column
	Resizes the pane. The tree is 200 to 700 pixels wide and the context
	column 170 to 700, and neither passes what the window has room for.
*Double-click* a file
	Opens it in the file browser or the Import from a copy list.
*Drop* a file on the window
	Attaches it to the open note. Of several files dropped at once,
	only the first is attached.

# PREFERENCES

Everything a person configures -- font size, theme, autosave interval,
and the rest -- lives in *settings.json* (see FILES), deliberately
outside every *.burl*: it describes the person at the keyboard, not the
notebook. Every key, its default and its range are documented in full in
*docs/how-to/configure-burl.md* in the burl source tree; this page does
not repeat that table. Several of the variables under ENVIRONMENT override
a key in it, and that page says exactly how each one does.

# FILES

These live in *~/.config/burl/* on Linux and *~/Library/Application
Support/burl/* on macOS. *XDG_CONFIG_HOME*, when set, wins on both.

*settings.json*
	Preferences, written on every change.
*device_id*
	This machine's stable identity.
*identity.json*
	The key that signs this machine's saves, when signing is on: the
	choice and the public half. The private half stays with ssh-agent.
*stopped.json*
	The linked machines this one no longer admits by signature.
*serve_host_key*, *serve_host_key_ed25519*, *serve_host_statement_*...
	The Serve panel's keys; see *burl-backend*(1).
*known_hosts*, *known_host_keys*, *recent_hosts*, *synced.json*
	The hosts the Serve panel has reached; see *burl-backend*(1).
*shader_trust.json*
	Which *.burl* files embedded shaders are trusted from. Written
	when you choose *Enable shaders* on a file's strip.

# ENVIRONMENT

These are for a person to set. A macOS *.app* started from Finder, the
Dock or Spotlight inherits launchd's environment rather than a shell's,
so none of them reach it; *settings.json* does.

*XDG_CONFIG_HOME*
	Where *burl/* holds *settings.json*, *device_id*,
	*shader_trust.json* and the other files under FILES. Default
	*~/.config* (*~/Library/Application Support* on macOS). The one
	variable that isolates all of them.
*XDG_CACHE_HOME*
	Where *burl/locks/* holds each open notebook's lock and the socket
	a second launch uses to hand a file or a *burl://* link to the burl
	already running. Default *~/.cache* (*~/Library/Caches* on macOS).
	Two burls with different values still cannot write one file at once:
	a second lock is kept under the account's home directory, which no
	variable moves.
*XDG_STATE_HOME*
	Where *burl/crashes/* keeps crash reports, *burl/* the shader
	compile log, and *burl/recovered/* text burl could not write because
	its notebook was replaced on disk, or because a save failed. After a
	failed save, the next open of that notebook offers the text: *Open it*
	makes a note holding it beside the note it came from and then removes
	the file; *Not now* asks again at the next open. Default *~/.local/state*. On
	macOS the default is *~/Library/Logs*, and *~/Library/Application
	Support* for the recovered text.
*BURL_UI_SETTINGS*
	A path. Overrides where *settings.json* alone is read from and
	written to. Does not touch the other files above; use
	*XDG_CONFIG_HOME* for full isolation.
*BURL_UI_COMPOSITE*
	*1* forces idle-frame compositing on, *0* (or any other value)
	forces it off, unset reads *composite_frames*. *0* is the way to
	rule compositing out when a frame looks stale.
*BURL_UI_IDLE_FPS*
	A number. Wins over *idle_fps*, clamped to at least 1. A value that
	is not a number is ignored.
*BURL_UI_WINDOW*
	_WIDTH_*x*_HEIGHT_ opens the window at that size. Set at all, even
	to the empty string, it also stops burl reading or writing the
	window size it remembers between runs. A value that is not
	_WIDTH_*x*_HEIGHT_ is reported and ignored.
*BURL_UI_FONT_PATH*, *BURL_UI_FONT_BOLD_PATH*, *BURL_UI_FONT_OBLIQUE_PATH*, *BURL_UI_FONT_BOLD_OBLIQUE_PATH*, *BURL_UI_FONT_MONO_PATH*
	A TTF for the regular, bold, italic and bold italic faces, and the
	fixed-pitch face the shader editor draws in. Unset or empty, burl
	uses the face shipped beside its executable, then the face its build
	was given under the same name, and with none of them, the regular
	face (raylib's built-in font, for
	the regular face itself).
*BURL_UI_DICT_PATH*
	A hunspell dictionary, as the path without its *.aff*/*.dic*
	suffix. Same fallback order as the fonts; with no dictionary at
	all, burl runs without spellcheck.
*BURL_TRACE*
	Turns tracing on or off, overriding *tracing_enabled*: *0*, *false*
	or empty is off, anything else is on. Tracing still needs an
	endpoint, and takes effect at startup.
*BURL_TRACE_ENDPOINT*
	The collector's address, such as _https://host:4318_; */v1/traces*
	is appended. Wins over every *OTEL_* endpoint and over
	*tracing_endpoint*.
*BURL_TRACE_CA_FILE*
	A CA certificate for the collector. Wins over
	*OTEL_EXPORTER_OTLP_CERTIFICATE* and *tracing_ca_file*. A *~* in it
	is not expanded.
*BURL_TRACE_PATHS*
	Exactly *1* lets spans carry filesystem paths, which they otherwise
	never do.
*OTEL_EXPORTER_OTLP_TRACES_ENDPOINT*, *OTEL_EXPORTER_OTLP_ENDPOINT*, *OTEL_EXPORTER_OTLP_CERTIFICATE*, *OTEL_EXPORTER_OTLP_TIMEOUT*, *OTEL_SERVICE_NAME*, *OTEL_RESOURCE_ATTRIBUTES*
	As the OpenTelemetry specification defines them: the traces
	endpoint is used as given, the generic one has */v1/traces*
	appended, and the timeout is in milliseconds (default 10000),
	rounded down to whole seconds.
*OTEL_EXPORTER_OTLP_PROTOCOL*
	burl speaks *http/json* only. Any other value turns tracing off,
	with a sentence saying why, rather than sending a format the
	receiver is not expecting.
*OTEL_SDK_DISABLED*
	*true*, in any case, turns tracing off whatever else is set.
*LD_LIBRARY_PATH*
	Set by the packaged *burl-ui* wrapper to find a GL driver, and
	quoted in the message a Nix build prints when no GL context can be
	made. Any other build quotes *DISPLAY* there.
*BURL_HOSTNAME*
	This machine's name in what it records, instead of the system's host
	name.
*SSH_AUTH_SOCK*
	The ssh-agent that signs saves, when signing is on.

## Testing and debugging

These are for burl's own render harness, its specs and its checks, and
for driving burl by hand while debugging one. Nothing in normal use
needs them, several write to or seed the notebook they are given, and
none is validated the way a preference is: a malformed value is mostly
ignored.

*BURL_UI_SCREENSHOT*
	A PNG path. Draw a few frames, write the last one there and exit.
*BURL_UI_SCREENSHOT_FRAMES*
	How many frames to draw first. Default 4.
*BURL_UI_MANIFEST*
	A path. On exit, write a JSON account of the last frame: regions,
	panel, overlay, rows. What a scenario's *.rules* file is checked
	against.
*BURL_UI_SCRIPT*
	A comma-separated list of named actions, run before the first
	frame. A step *frame:*_N_ holds the steps after it until frame _N_;
	a malformed one stops burl with exit status 2.
*BURL_UI_NO_HANDOFF*
	Never hand the file to a burl that already has it open. A run
	with *BURL_UI_SCREENSHOT* or *BURL_UI_SCRIPT* set never hands off
	either, and exits with a sentence if another burl holds the file.
*BURL_UI_NO_LAUNCH*
	Print what would have been launched (a browser, an attachment's
	opener) instead of launching it.
*BURL_UI_CLOCK*
	Text printed in place of the time in the footer's _saved HH:MM_.
*BURL_UI_TODAY*
	A date, _YYYY-MM-DD_, used as today by todo.txt notes and the
	due-date picker.
*BURL_UI_FRAME_TIME*
	Seconds per frame, used instead of the real frame time. Refuses to
	start if it is not a number.
*BURL_UI_COMPOSITE_FLOOR*, *BURL_UI_COMPOSITE_GRACE*
	Seconds a composited frame may be reused before a redraw (default
	0.5), and seconds the window keeps redrawing after input (default
	0.25).
*BURL_UI_ACTION_LOG*
	A path. Append the name of every action dispatched, one per line,
	however it was reached.
*BURL_UI_CRASH_DIR*
	Where crash reports go instead of *burl/crashes/* under
	*XDG_STATE_HOME*.
*BURL_UI_CRASH_TEST*
	*startup* or *frame:*_N_ raises a deliberate fault at that point, to
	exercise the crash report.
*BURL_UI_SEED_SQL*
	SQL statements, one per line, run on the open notebook before the
	first frame.
*BURL_UI_EXTERNAL_WRITE*
	*frame:*_N_*:*_SQL_ runs that SQL once, at frame _N_, through a
	second connection, as another process writing the file would.
	*replace* or *away* in place of the SQL replaces the file on disk or
	moves it away.
*BURL_UI_HOLD_LOCK*
	*frame:*_N_ or *never*: take the notebook's write lock before it is
	opened, and release it at frame _N_ or not at all. Any other value
	refuses to start.
*BURL_UI_FRAME_LOG*, *BURL_UI_CARET_TRACE*
	Paths. Write one line per frame: its timing and thread, or where
	the caret was drawn.
*BURL_UI_RECOVERED_DIR*
	Where recovered text goes instead of *burl/recovered/*.
*BURL_UI_SHADER_TRUST*, *BURL_UI_SHADER_LOG*
	Paths used instead of *shader_trust.json* and the shader compile
	log.
*BURL_UI_SHADER_STATUS*
	_NAME_*=*_STATUS_ pairs, comma-separated, where _STATUS_ is
	*compile*, *link* or *ok*: the status the icon picker shows for
	that shader.
*BURL_UI_SHADER_SOURCES*
	A directory of GLSL files used instead of the notebook's shaders.
*BURL_DEVICE_ID*
	This machine's identity for the run, instead of *device_id*.
*BURL_STABLE_ID_SEED*
	Makes each new note's stable id a function of this seed and a
	counter, so ids repeat from run to run.
*BURL_WRITE_AUDIT*
	Exactly *1* arms the spec suite's check that every database write
	happens inside a write transaction. It installs a hook in burl-ui
	too, but only a spec ever reads what it records.

# EXIT STATUS

*0*
	burl ran and was closed, handed its argument to a burl already
	running, or printed its version or usage.
*1*
	The argument names nothing burl can open, or no window could be
	made. A sentence on stderr says which.
*75*
	The notebook is busy: another burl is still finishing with it.
	Nothing was changed; open it again in a moment.

# SEE ALSO

*burl-backend*(1), *burl-mcp*(1)

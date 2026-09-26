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
opens an in-memory database that is never written anywhere on its own --
*File > Save as...* gives it a file and carries on editing there, so an
in-memory session can become a real one at any point.

The argument may also be a *burl://* link, which is how a browser or a
file manager hands one over. *burl://open/*_PATH_ opens that file, and
raises the burl that already has it open rather than starting a second.
*burl://import/*_HOST_:_PORT_/_TOKEN_ is what a serve page's *Import into
my burl* link produces: it goes to the most recently opened running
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
	Print usage and the key bindings, and exit.

# KEYS

F10, or the footer's menu button, opens the menu. The accelerator key
(Cmd on macOS, Ctrl elsewhere) combined with *F* finds, *,* opens
settings, and *S* saves.

In a note's reading view (*nav* in the footer), a click puts a grey
caret under the pointer and gives the text the keyboard -- the tree's
highlight dims -- until *Escape* or a click on the tree. The arrows move
the caret, with Shift they select, and with the accelerator key they
step by word; a drag selects too. The accelerator key with *C* copies the
selection as its source, markup included. *Enter* or a double-click
edits the note with the caret, or the selection, where it was. A link,
an image or a checkbox still acts on a single click. In a todo.txt
matrix a click selects a task's whole line, and a drag still moves it.

# PREFERENCES

Everything a person configures -- font size, theme, autosave interval,
and the rest -- lives in *~/.config/burl/settings.json*, deliberately
outside every *.burl*: it describes the person at the keyboard, not the
notebook. Every key, its default, its range, and the four environment
overrides prefixed *BURL_UI_* below are documented in full in
*docs/how-to/configure-burl.md* in the burl source tree; this page does
not repeat that table.

# FILES

*~/.config/burl/settings.json*
	Preferences, written on every change.
*~/.config/burl/device_id*
	This machine's stable identity.
*~/.config/burl/shader_trust.json*
	Which *.burl* files embedded shaders are trusted from. Written,
	but dormant -- icon shaders (ADR-0023) are not yet reachable from
	a running burl.

# ENVIRONMENT

*BURL_UI_SETTINGS*
	Overrides where *settings.json* alone is read from and written
	to. Does not touch the other files above; use *XDG_CONFIG_HOME*
	for full isolation.
*BURL_UI_COMPOSITE*, *BURL_UI_IDLE_FPS*, *BURL_UI_WINDOW*
	Test and scripting overrides for idle-frame compositing, its
	frame rate, and the remembered window size. See
	*docs/how-to/configure-burl.md* for exactly what each one does --
	they do not all behave alike.

# SEE ALSO

*burl-backend*(1), *burl-mcp*(1)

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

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
notebook. Every key, its default and its range are documented in full in
*docs/how-to/configure-burl.md* in the burl source tree; this page does
not repeat that table. Four of the variables under ENVIRONMENT override
a key in it, and that page says exactly how each one does.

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

These are for a person to set. A macOS *.app* started from Finder, the
Dock or Spotlight inherits launchd's environment rather than a shell's,
so none of them reach it; *settings.json* does.

*XDG_CONFIG_HOME*
	Where *burl/* holds *settings.json*, *device_id*,
	*shader_trust.json* and the serve host keys. Default *~/.config* (*~/Library/Application
	Support* on macOS). The one variable that isolates all of them.
*XDG_CACHE_HOME*
	Where *burl/locks/* holds each open notebook's lock and the socket
	a second launch uses to hand a file or a *burl://* link to the burl
	already running. Default *~/.cache*. Two burls with different values
	take different locks on the same file.
*XDG_STATE_HOME*
	Where *burl/crashes/* keeps crash reports and *burl/* the shader
	compile log. Default *~/.local/state*.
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
*BURL_UI_FONT_PATH*, *BURL_UI_FONT_BOLD_PATH*, *BURL_UI_FONT_OBLIQUE_PATH*, *BURL_UI_FONT_BOLD_OBLIQUE_PATH*
	A TTF for the regular, bold, italic and bold italic faces. Unset or
	empty, burl uses the face its build was given under the same name,
	and with neither, the regular face (raylib's built-in font, for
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
	appended, and the timeout is in milliseconds (default 10000).
*OTEL_EXPORTER_OTLP_PROTOCOL*
	burl speaks *http/json* only. Any other value turns tracing off,
	with a sentence saying why, rather than sending a format the
	receiver is not expecting.
*OTEL_SDK_DISABLED*
	*true*, in any case, turns tracing off whatever else is set.
*LD_LIBRARY_PATH*
	Set by the packaged *burl-ui* wrapper to find a GL driver, and
	quoted in the message burl prints when no GL context can be made.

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
	frame.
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
*BURL_UI_SHADER_TRUST*, *BURL_UI_SHADER_LOG*
	Paths used instead of *shader_trust.json* and the shader compile
	log.
*BURL_UI_SHADER_STATUS*
	_NAME_*=*_STATUS_ pairs, comma-separated, where _STATUS_ is
	*compile*, *link* or *ok*: the status the icon picker shows for
	that shader.
*BURL_DEVICE_ID*
	This machine's identity for the run, instead of *device_id*.
*BURL_STABLE_ID_SEED*
	Makes each new note's stable id a function of this seed and a
	counter, so ids repeat from run to run.
*BURL_WRITE_AUDIT*
	Exactly *1* arms the spec suite's check that every database write
	happens inside a write transaction. It installs a hook in burl-ui
	too, but only a spec ever reads what it records.

# SEE ALSO

*burl-backend*(1), *burl-mcp*(1)

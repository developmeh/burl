burl-backend(1)

# NAME

burl-backend - headless CLI against a .burl notes database

# SYNOPSIS

*burl-backend* (*create*|*open*) _PATH_++
*burl-backend* (*report*|*merge*) _PATH_ _COPY_++
*burl-backend* *conflicts* _PATH_++
*burl-backend* *proposals* _PATH_++
*burl-backend* *resolve* _PATH_ _ID_ (*mine*|*theirs*)++
*burl-backend* *undo* _PATH_ _ID_++
*burl-backend* *undo-arrival* _PATH_ _PROPOSAL_++
*burl-backend* *senders* _PATH_++
*burl-backend* *senders* _PATH_ *name* _SENDER_ _NAME_++
*burl-backend* *senders* _PATH_ (*trust*|*untrust*|*primary*) _SENDER_++
*burl-backend* *senders* _PATH_ *policy* _SENDER_ (*guarded*|*sender-wins*|*home-wins*|*primary*)++
*burl-backend* *guidance* _PATH_ _NOTE_ (*show*|*accept*|*unaccept*|*stop*|*unstop*|*enable*|*disable*)++
*burl-backend* *guidance* _PATH_ *sign-again* [--list]++
*burl-backend* *trust* _PATH_ (*list*|*add* _KEYFILE_|*-* [--verified] [--name=_NAME_]|*remove* _NAME_)++
*burl-backend* *copies* _PATH_++
*burl-backend* *forks* _PATH_++
*burl-backend* *forget* _PATH_ _COPY_ID_++
*burl-backend* *audit-drains* _PATH_++
*burl-backend* *repair-guidance* _PATH_ [--keep=_HASH_]++
*burl-backend* *stats* _PATH_++
*burl-backend* *recipe-counts* _PATH_ [--json|--delete]++
*burl-backend* *upgrade* _PATH_ [--yes] [--no-backup]++
*burl-backend* *recipes* (due|run-due) _PATH_ [--now=_YYYY-MM-DDTHH:MM_]++
*burl-backend* *recipes* timer (on|off) _PATH_++
*burl-backend* *recipes* timer status [_PATH_]++
*burl-backend* *recipes* timer run [--now=_YYYY-MM-DDTHH:MM_]++
*burl-backend* *recipes* timer remove [--only-for=_PATH_]++
*burl-backend* *recipes* ir _PATH_ _NOTE_ [--plan] [--text]++
*burl-backend* *tasks* _PATH_ [--note=_ID_] [--project=_NAME_] [--context=_NAME_] [--done=true|false] [--due-before=_YYYY-MM-DD_] [--source=todotxt|markdown]++
*burl-backend* *export* _PATH_ _NOTE_ [--depth=_N_|--depth=all]++
*burl-backend* *publish-html* _PATH_ _DIRECTORY_ [--root=_NOTE_] [--depth=_N_|--depth=all] [--links=relative|absolute] [--base-url=_URL_] [--css=_FILE_]++
*burl-backend* *snapshot* _PATH_ _DESTINATION_ [--without-attachments=true|false]++
*burl-backend* *fork* _PATH_ _NOTE_ _DESTINATION_ [--children=true|false] [--depth=_N_|--depth=all] [--links-out=true|false] [--backlinks=true|false] [--guidance=true|false] [--last-accepted=true|false] [--stamp=true|false] [--answer=_FORMAT_]++
*burl-backend* *serve* _PATH_ [--bind=_ADDRESS_] [--port=_N_] [--receive=true|false] [--forks=true|false] [--no-migrate=true|false] [--print-code[=true|false]]++
*burl-backend* *sign-key* _PATH_++
*burl-backend* *router* [--bind=_ADDRESS_] [--port=_N_] [--print-code[=true|false]]++
*burl-backend* *router* (attach _PATH_[=_NAME_]|detach _NAME_|pause _NAME_|resume _NAME_|receive _NAME_ (on|off)|compact [_NAME_]|list)++
*burl-backend* *router* upgrade (_NAME_|all)++
*burl-backend* *router* (pairs|accept _ID_|refuse _ID_|links _NAME_|sign-out _NAME_ _ID_|stop|stop _NAME_ _KEY_|start _NAME_ _KEY_|revoke-key _NAME_ _KEY_|sign-key [_NAME_])++
*burl-backend* *router* lan (on|off|status)++
*burl-backend* *router* menu++
*burl-backend* *code* [_NOTEBOOK_ [--hide]]++
*burl-backend* *roots* _URL_ --code=_NNNNNN_ [--fingerprint=_v2:..._]++
*burl-backend* *fetch* _URL_ _DESTINATION_ --code=_NNNNNN_ [--fingerprint=_v2:..._] [--resume=true|false]++
*burl-backend* *related* _PATH_ _URL_ --code=_NNNNNN_ [--fingerprint=_v2:..._]++
*burl-backend* *pull* _PATH_ _URL_ _DESTINATION_ --code=_NNNNNN_ [--fingerprint=_v2:..._] [--resume=true|false]++
*burl-backend* *send* _PATH_ _URL_ --code=_NNNNNN_ [--fingerprint=_v2:..._] [--anyway=_true_]++
*burl-backend* *absent* _PATH_++
*burl-backend* *rehydrate* _PATH_ _URL_ --code=_NNNNNN_ [--fingerprint=_v2:..._] [--resume=true|false]++
*burl-backend* (*--version*|*-v*)

# DESCRIPTION

*burl-backend* is the second of two convenience binaries over burl's
data library (ADR-0012) -- headless access to a *.burl* notes database
for scripting, tests, and anything that does not want the raylib UI.
It never listens on a socket except for *serve* and *router*, which each only
binds 127.0.0.1 unless told otherwise; there is no other daemon and no
other lifecycle.

_NOTE_ arguments accept either a note's integer id or its 32-character
stable id. *stats*, *tasks*, *export*, *snapshot*, *fork* and *absent* write one
JSON object per line to stdout rather than a table, so their output
composes with *jq*(1) or a script.

*open*, *conflicts*, *copies*, *guidance* _PATH_ _NOTE_ *show*, *stats*,
*tasks*, *export*, *publish-html*, *related* and *absent* only read
_PATH_. They open it read-only, so reading a notebook never changes it
and never prunes its checkpoints. A notebook saved by an older burl is
refused in one line, because opening it would migrate it; open it in
burl once, then try again. A file that is not a notebook at all is
refused in one line by every verb that opens a file.

Every option is written *--name=*_value_ and may sit anywhere after the
verb. There are no bare switches: a boolean option takes *true* or
*false*. An option the verb does not know, one with no value, or one
given twice is refused. *--version*, or *-v*, prints the version and
exits 0.

An assistant with a shell can run every verb here, *merge* and
*resolve* included. That is how a copy is reintegrated from an
assistant: *burl-mcp*(1) offers no tool that merges or resolves.

# COMMANDS

*create* _PATH_, *open* _PATH_
	Create a new, empty database at _PATH_, or open an existing one.
	Both fail if the file is not the shape expected.

*report* _PATH_ _COPY_ [*--rebuild-record*]
	Ask what merging _COPY_ into _PATH_ would do, without writing
	anything. Prints the counts of changed notes and blocks, and
	whether the merge would be clean.

*merge* _PATH_ _COPY_ [*--rebuild-record*]
	Apply the merge *report* described. A block both sides changed in
	a way that cannot compose is queued rather than blocking the
	merge; see *conflicts* and *resolve*. Exits *CONFLICTS* (2) when
	anything was queued, even though the merge itself succeeded. It also
	prints *accepted* _N_*, waiting* _M_ *(proposal* _ID_*)*: the notes the
	copy changed on arrival, the conflicts that wait, and the proposal
	they wait in (see *proposals*).

	A copy whose lines do not match its own record of them is stopped:
	nothing is merged. With *--rebuild-record*, *merge* says so, then
	waits for the word *rebuild* typed at the terminal; with no
	terminal, or any other answer, nothing is merged. It then rebuilds
	the record from the lines, in its own working copy and never in
	_COPY_, and merges the result as an unsigned copy: no sender is
	recorded for it. *report* with the flag shows what that merge would
	do and asks nothing. The flag does nothing for a copy that matches
	its record, and a fork cannot be merged this way.

*conflicts* _PATH_
	List the reintegration conflicts a past *merge* left queued: base,
	mine and theirs for each, as three full texts.

*proposals* _PATH_
	List the open proposals: each *merge* or received copy whose changes
	still wait for an answer, oldest first. One line each: its id, the
	copy it came from (*-* for a copy home did not publish), how many of
	its conflicts wait, and the other open proposals waiting on one of the
	same lines. *conflicts* lists the conflicts themselves.

*resolve* _PATH_ _ID_ (*mine*|*theirs*)
	Answer one queued conflict. *mine* keeps the block as it is and discards the
	incoming side; *theirs* writes the incoming text over the block.
	There is no way to keep both.

*undo* _PATH_ _ID_
	Take back the answer to conflict _ID_. What the answer changed goes
	back to how it was just before it, the conflict waits again, and
	nothing else in the notebook moves. It is not allowed when what the
	answer changed has changed since, or when the answer is older than
	history keeps (90 days).

*undo-arrival* _PATH_ _PROPOSAL_
	Turned off for now: it refuses and changes nothing, because a sync
	afterward could delete text on your other computer.

*senders* _PATH_
	List the copies that have been merged into _PATH_, one line each:
	the start of the copy's id, its name or *-*, whether it is trusted,
	its policy, and *primary* for the primary machine. A sender named by
	a computer's key is listed by *SHA256:* and eight characters of the
	key, with the name that key carries, marked *(name not checked)* until
	you name it, and the key's five words on the next line. A copy is listed
	from its first *merge* on, not trusted and with the *guarded* policy,
	so every conflict it brings waits for you. Merging a copy never
	changes this list's names, trust or policies, and never brings in
	the copy's own list. A sender is not proof of who sent a copy:
	anyone with the file can send as it.

*senders* _PATH_ *name* _SENDER_ _NAME_
	Name the sender whose id starts with _SENDER_, such as "my laptop".
	The name replaces "copy" and the id on the author card of each line
	the copy wrote. An empty _NAME_ clears it. It is not allowed when _SENDER_ starts no
	sender's id, or more than one.

*senders* _PATH_ *trust* _SENDER_
	Trust the sender, so a policy can settle the conflicts its copies
	bring. Only you trust a sender, one at a time: linking one of your
	machines does not trust the copies it sends.

*senders* _PATH_ *untrust* _SENDER_
	Take trust back. Its policy goes back to *guarded*, and it stops
	being the primary machine.

*senders* _PATH_ *policy* _SENDER_ (*guarded*|*sender-wins*|*home-wins*|*primary*)
	Choose what happens to the conflicts the sender's copies bring,
	from its next merge on. *guarded* leaves each one for you.
	*sender-wins* takes the copy's side. *home-wins* keeps yours.
	*primary* takes the copy's side when the sender is the primary
	machine, and otherwise leaves each one for you. Every choice but
	*guarded* needs the sender trusted first. Conflicts already waiting
	stay waiting, and *undo* takes back any answer a policy gave.

*senders* _PATH_ *primary* _SENDER_
	Make the sender the primary machine, which only one sender can be.
	It needs the sender trusted first.

*copies* _PATH_
	List the copies made from _PATH_, each with its id, when it was
	made, and when it was merged back or that it never was. A fork's
	line also names
	the note it was forked from, so a fork whose file never came back
	can be found and forgotten.

*forks* _PATH_
	List the forks *serve* made for a phone (see *--forks*), each with
	the note it carries, whether it has been merged back, and how much
	of _PATH_ it alone keeps from being freed. A phone that lost its
	copy, or a pull that never arrived, leaves its fork here; release
	one with *forget*. Reads _PATH_ without writing it.

*forget* _PATH_ _COPY_ID_
	Drop a copy from _PATH_'s history of past merges. Does not touch
	the copy itself, and does not undo anything a past merge wrote.

*audit-drains* _PATH_
	For every merge _PATH_ has recorded, name the notes it deleted that
	_PATH_ and the copy both still had. No correct merge deletes such a
	note. Each is listed with whether its text is still kept and whether
	it is in _PATH_ now. A merge whose trees have since been compacted
	away is reported as one that cannot be checked, which is not the
	same as clean. A merge whose trees are kept but hold a note this
	build cannot read is reported as one that cannot be checked too,
	naming that note, and counts as one that may have lost notes.
	Opens _PATH_ read-only and changes nothing in it,
	though SQLite may leave an empty _PATH_-wal and a _PATH_-shm beside it.
	Exits *LOST* (3) when it finds a note that was, or may have been, lost.

*recipes due* _PATH_ [--now=_YYYY-MM-DDTHH:MM_]
	List the scheduled recipes with an occurrence due now: accepted on
	this machine, not in Archive or Deleted, with a *Schedule:* line, whose latest occurrence has no run
	record. Only the latest occurrence is ever due, so a notebook left
	closed for a week lists one. After them it names each recipe with a
	*Schedule:* or *Trigger:* line that is not accepted on this machine
	and so never starts by itself, twenty at most and then how many more.
	It writes nothing and refuses a notebook
	older than this burl's format in one line, without upgrading it.
	*--now* pins the clock, written without a zone; the default is this
	machine's local time.

*recipes run-due* _PATH_ [--now=_YYYY-MM-DDTHH:MM_]
	Run what *recipes due* lists and record each in the notebook: *ran*,
	*skipped* (a late occurrence of a recipe with a *Skip if missed*
	line) or *failed* (the recipe no longer plans, or a step failed; what
	it wrote is kept, and it is not tried again). A run's *{today}* is the
	occurrence's own date. If another program starts writing the notebook
	part way through a run, the run waits for it, up to about a minute,
	and goes on from the step it stopped at. This is the entry point for a
	timer you write
	yourself; burl-ui does the same when it is open.

*recipes timer on* _PATH_
	Run _PATH_'s scheduled recipes while burl is closed too. It puts
	_PATH_ on this computer's list of notebooks and installs the timer if
	it is not installed: a systemd user timer on Linux, a launchd agent on
	macOS, every 5 minutes. Settings' *Run recipes when closed* row does
	the same. Not allowed when the list is set outside burl, as
	home-manager's *services.burl-recipes* sets it.

*recipes timer off* _PATH_
	Take _PATH_ off the list. With no notebook left on it, the timer is
	removed. Not allowed when the list is set outside burl.

*recipes timer status* [_PATH_]
	List the notebooks on this computer's list, each with when the timer
	last looked at it and what it found, then the timer itself. With
	_PATH_, only that notebook.

*recipes timer run* [--now=_YYYY-MM-DDTHH:MM_]
	What the timer runs: *recipes run-due* for each notebook on the list,
	keeping each one's last check. A notebook that is busy is tried again
	at the next check.

*recipes timer remove* [--only-for=_PATH_]
	Remove the timer and its list of notebooks. An uninstall runs it.
	With *--only-for*, it does nothing unless the timer runs the
	burl-backend at _PATH_, so removing one install of burl leaves
	another install's timer. A list set outside burl is left as it is.

*recipes ir* _PATH_ _NOTE_ [--plan] [--text]
	Print the IR of the recipe in _NOTE_, a note id or a stable id: what
	burl reads it as. Without options it is the parsed form, as JSON:
	every block, line and word, each word with its columns, counted in
	characters, and the problems the parser found. A note with *```recipe*
	fences has a parsed form too.

	*--plan* gives the resolved form of a recipe note instead: the plan a
	preview in burl-ui makes: each step against the notebook as the lines
	changed by the steps before it would leave it, with the verb
	or step each line calls, what each name holds, and the lines that
	would be added and removed. A step that reads what an earlier step
	writes says which line it waits on. It carries text from the notes
	the recipe reads. To compare two resolved forms, name a step by *step*,
	or by *verb* and *clause* for a call to a verb note: *pattern* holds the
	step's words as the recipe writes them, so it follows their case. A
	recipe with a problem has no plan, and planning
	stops after 5 seconds. A list is written whole, however long.

	*--text* gives either form as lines a person reads.

	Every JSON output holds *"ir": 1*. The shape may change until the
	recipe language is final, and each change raises the number. Nothing
	runs from the IR. It opens _PATH_ read-only, though SQLite may leave a
	_PATH_-wal and a _PATH_-shm beside it, and it refuses a notebook of
	another format without changing it.

*repair-guidance* _PATH_ [--keep=_HASH_]
	Find a note whose guidance a merge doubled: two versions of it, every
	line of both, interleaved. A burl older than 1.70.1 could do this when
	both copies had saved the guidance. Without *--keep* it changes
	nothing. It prints each doubled note with its two versions: a hash
	for each, its line count, where it came from, whether it is accepted
	on this machine, and the first line only that version has. It opens
	_PATH_ read-only and never upgrades its format, so an older burl can
	still open the file afterwards, though SQLite may leave an empty
	_PATH_-wal and a _PATH_-shm beside it. Exits 3 when it finds a
	doubled guidance.

	A guidance counts as doubled only when a past merge joined exactly
	those two versions and both had replaced, whole, guidance the note
	carried before that merge. Lines two machines each added are a
	correct merge, and are not reported.

	*--keep=*_HASH_, 12 or more lowercase characters of a hash the dry run
	printed, keeps that version and removes the other version's lines.
	The guidance is left exactly as that version was, or nothing is
	written. The notebook as it was before the repair is kept under the
	name it prints, so the removed lines can be recovered. When another
	program has _PATH_ open, the repair is still written and waits in
	_PATH_-wal until a burl saves the file; it says so. *--keep* refuses a
	file in an older format than this burl writes: upgrade burl, then run
	it again. Close the note's guidance editor in burl first: a save from
	an editor opened before the repair puts the removed lines back.

	Some notes are named and never repaired: one whose two versions match
	but whose merge record no longer holds the guidance from before the
	merge, so a doubling cannot be told from two additions; one edited
	since it was doubled; and one whose repeated lines no merge record
	explains.

*stats* _PATH_
	Print the schema version, the file's size, and counts of notes,
	blocks and stored objects, as one JSON object. Its *unreadable_notes* array lists
	every note whose stored form this build cannot read, each with its
	*id*, *title*, a one-line *message*, the *reason*, and a *form* of
	*damaged*, *older* or *newer*. The array is empty when every note
	can be read, and *stats* exits 0 either way.

*recipe-counts* _PATH_ [*--json*|*--delete*]
	Print what *burl-mcp --count-recipes* counted for this notebook: for
	each run of 2 to 5 steps, and for each whole recipe of up to 20, the
	runs, the sessions, the runs that failed or were taken back, the
	recipes marked by the lint, the previews, and the first and last day,
	most runs first. Recipes you run yourself in burl are not counted, only
	those an assistant sends. *--json* writes one JSON object per line,
	the notebook first. *--delete* removes the counts, and exits 1, with the
	reason, when they cannot be deleted. A copy, a snapshot or a fork of a
	notebook has its id and shares its counts, so *--delete* through one
	removes them for all. Of the notebook it reads the id only.

*upgrade* _PATH_ [*--yes*] [*--no-backup*]
	Bring a notebook in an older format up to this build's format, on
	purpose. Opening a notebook migrates it, one way, so every other verb
	that would do so refuses and names this command instead. It prints the
	file and both formats, as *v38 -> v43*, and asks before it writes;
	*--yes* answers for you, which is what a script or *ssh* _HOST_
	_COMMAND_ with no terminal needs, since with no terminal to ask on it
	changes nothing. It never touches a notebook in a newer format, and
	skips one another program has open, even one open and idle, naming it.
	Unless *--no-backup* is given, it first copies the file as it was to
	_PATH_*.v38-backup*, in its old format, beside it; to go back, rename
	that to _PATH_. The copy is the size of the notebook, and a folder a
	sync client watches syncs it too. It exits 0 when the notebook was
	upgraded or there was nothing to do, and 1 when it was skipped or
	refused.

*tasks* _PATH_ [_FILTER_...]
	List tasks (every non-blank todotxt line, every markdown checkbox
	item) across the database. Filters: *--note=*_ID_,
	*--project=*_NAME_, *--context=*_NAME_,
	*--done=*(*true*|*false*), *--due-before=*_YYYY-MM-DD_,
	*--source=*(*todotxt*|*markdown*). *--note* takes the integer id
	only.

	Tasks in archived and Deleted notes are not listed. *--note* lists the
	note it names wherever it is.

*export* _PATH_ _NOTE_ [*--depth=*_N_|*--depth=all*]
	Write _NOTE_ and, if *--depth* is given, its descendants that many
	levels deep (or all of them), one JSON object per note, to
	stdout.

*publish-html* _PATH_ _DIRECTORY_ [*--root=*_NOTE_] [*--depth=*_N_|*--depth=all*] [*--links=*(*relative*|*absolute*)] [*--base-url=*_URL_] [*--css=*_FILE_]
	Write the notes as a static HTML site -- *index.html* and one page
	per note under *notes/* -- into _DIRECTORY_, which must not already
	exist. Without *--root*, every note; with it, _NOTE_ and its
	descendants, *--depth* levels deep (default all). A *[[link]]* is a
	link to its page, inside code too. Links between pages are relative
	by default, so the site works from any directory; *--links=absolute*
	writes every one under *--base-url*, or, without it, under
	_DIRECTORY_'s own absolute path. *--css* copies _FILE_, a stylesheet of
	the site's own, into _DIRECTORY_, and every page links it after
	burl's, so its rules win. Notes titled *Header* and *Footer* directly
	under the top note are written as every page's header and footer,
	and get no page of their own. *export-html* is the same command under
	its old name.

*snapshot* _PATH_ _DESTINATION_ [*--without-attachments=*(*true*|*false*)]
	Write a whole *.burl* to _DESTINATION_, which must not already
	exist. Never modifies _PATH_, so a snapshot of an older-schema file
	keeps that schema; the next burl to open the copy brings it up to
	date. *--without-attachments=true* leaves
	every embedded attachment's bytes behind, keeping a handle for
	each -- name, size and content hash -- and compacts what that
	frees (ADR-0037). Use *absent* and *rehydrate* on the result.

*fork* _PATH_ _NOTE_ _DESTINATION_ [*--children=*(*true*|*false*)] [*--depth=*_N_|*--depth=all*] [*--links-out=*(*true*|*false*)] [*--backlinks=*(*true*|*false*)] [*--guidance=*(*true*|*false*)] [*--last-accepted=*(*true*|*false*)] [*--stamp=*(*true*|*false*)] [*--answer=*_FORMAT_]
	Write a new *.burl* to _DESTINATION_, which must not already
	exist, holding _NOTE_ and only the notes chosen with it. It is the
	same as *Fork...* on a note's right-click menu, and each flag is one
	of that dialog's boxes, starting the way the box does. By default
	the fork carries _NOTE_'s children at every level (*--depth* limits
	them), the notes it links to, and _NOTE_'s guidance from _PATH_.
	*--backlinks=true* adds the notes that link to _NOTE_.

	The notes keep their stable ids and their embedded attachments; a
	shortcut to a file elsewhere is not carried. A note carried only
	because it is linked sits inside a folder note, *Linked from home*, which only the
	fork has. No other note of _PATH_ is in the file, in its notes or
	its history. The guidance sits on the fork's top note as one text,
	every level that governs _NOTE_ in _PATH_, and cannot be edited in
	the fork. _PATH_'s notes are not changed; _PATH_ records the fork,
	so the file can be imported back with *merge*.

	While a change to the guidance waits to be accepted in _PATH_, the
	fork is not made. *--last-accepted=true* makes it, with the text that
	was last accepted, or with one line that says the guidance is missing
	when there is none. Serve makes a phone's copy this way, so a change
	that waits does not stop a sync. The printed line's *guidance* says
	which it was: *current*, *last accepted*, *withheld*, or *off* when
	guidance is turned off for _PATH_.

	*--stamp=false* builds the file and records nothing in _PATH_, which is
	opened read-only; the fork is not importable until the host that
	will adopt it records it. burl-ui's Serve uses this in a child process so that
	building a fork does not hold up the window that is serving. The
	printed line carries the fork's *root*.

	*--answer=*_FORMAT_, with *--stamp=false* and *-* for _DESTINATION_,
	writes no file. It works out what a phone at notebook format _FORMAT_
	is sent by a sync and writes that to standard output, not for people
	to read. Serve uses this in a child process.

*serve* _PATH_ [*--bind=*_ADDRESS_] [*--port=*_N_] [*--receive=*(*true*|*false*)] [*--forks=*(*true*|*false*)] [*--no-migrate=*(*true*|*false*)] [*--print-code*[*=*(*true*|*false*)]]
	Listen until interrupted, and show the six-digit code a client
	needs to reach this database when asked (ADR-0034). Listens on port 7373
	unless *--port* names another, and binds 127.0.0.1 unless *--bind*
	names something else -- reaching the LAN is a second,
	explicit decision. Serves read-only unless *--receive=true*, which
	also lets other devices post a *.burl* back (one holding the code,
	or one paired with this host), to be merged into _PATH_. The host's
	keys live in *serve_host_key* and *serve_host_key_ed25519* (see
	FILES) and outlive the session. *serve* prints the key pair's
	fingerprint, *v2:...*, and a client pins that key on first use. A
	client holding the code also learns this machine's name, which it
	shows and never trusts.

	No code works when *serve* starts. Press Enter at its terminal, or run
	*burl-backend code* _PATH_, and one works for 5 minutes. Doing either
	again starts the 5 minutes over. A request that carries a code, or
	asks to pair, while none shows starts none.

	A browser signed in with a code is signed out when the code stops
	showing. Starting the 5 minutes over before then keeps it signed in.

	The code changes every 30 seconds, and *serve* prints each new one
	while it shows, only when its output is a terminal. Anywhere else, such
	as a systemd journal, it prints one line instead, "codes are not
	printed here; run burl-backend code <notebook> to show one", because
	anyone who can read that output could use the code. *--print-code*
	prints the codes anyway, and they are then in that pipe, file or
	journal.

	With *--forks=true*, a device holding the code may also ask for a
	fork of one note and the notes under it, and receives it as a
	*.burl* to work in and send back. Each fork is recorded in _PATH_,
	as *fork* records one. When the device asks for its next fork, it
	names its previous one, and *serve* forgets that fork once it has
	been merged back. It never forgets a fork made with *fork*. Off
	unless asked for, like *--receive*.

	What another burl asks is answered on an encrypted connection only,
	on the same port. A burl too old for that is told "Your burl is too
	old for <computer>. Update it, then try again." A browser gets its
	page unencrypted. A web server in front of *serve* must run on this
	machine and call it at 127.0.0.1; see NETWORKING.

	With *--no-migrate=true*, *serve* refuses a notebook in any format
	other than its own, older or newer, before opening it, and leaves
	the file unchanged. Opening a notebook brings it to the opener's
	format, one way, and a notebook moved past the *burl-ui*(1) on the
	same machine is one it can no longer write.

	*serve* compacts _PATH_ when it stops (Ctrl-C, or SIGTERM from a
	service manager), if it has garbage worth giving back, and when it
	receives SIGUSR1, so a timer can say when:
	*systemctl --user kill -s USR1* _UNIT_. It never compacts on a timer
	of its own. It prints how long each compaction took. *A compaction
	freezes the whole process*: a request that arrives meanwhile is
	answered afterwards, not dropped, and fails only if the asker's own
	timeout is shorter. A service manager's stop timeout should leave
	room for it (VACUUM alone took 4.9 s on a 654 MB notebook).

	When the bound address is not loopback, *serve* also announces
	itself with mDNS on UDP port 5353, so that the Serve panel of
	*burl-ui*(1) on other machines lists it. Anyone on the same local
	network can see what it announces:

	- the notebook's file name and this machine's host name, as
	  "notes on nixos";
	- the address and port;
	- the fingerprints of *serve_host_key_ed25519* and *serve_host_key*.

	It never carries the notes or the code. Routers do not forward it,
	and *serve* answers a question for it only from a link-local or
	loopback address, or from inside the subnet of an interface that is
	up, not point-to-point and no wider than /8. A VPN peer over a
	tunnel gets no answer. A TAP-style overlay such as ZeroTier counts
	as the local link, and an mDNS reflector on the router passes on
	questions from every segment it relays.

	*serve* writes "burl-serve: advertising" and the address to stderr
	when the announcement starts, or "burl-serve: not advertising:" and
	the reason when it cannot. With *--bind=0.0.0.0* and no multicast
	route when it starts, it announces nothing and prints neither line
	until a route appears. In every case
	it keeps serving, and clients can still type the address.

	With *--bind=0.0.0.0*, *serve* checks every 5 seconds which address
	it would announce. When that address changes, as on another Wi-Fi
	network or a dock, it writes "burl-serve: address changed from" the
	old address, or "none", "to" the new one, and announces the new
	address. When the multicast route goes, it stops announcing and
	writes "burl-serve: not advertising: no route to the mDNS group".

	Ctrl-C (SIGINT) or SIGTERM sends an mDNS goodbye before exiting, so
	an open Serve panel elsewhere drops the host about a second later, or
	keeps it as a recent host if that machine has pulled from it before.
	After SIGKILL no goodbye is sent, and the panel marks the host "not
	answering" within about 40 seconds.

	To serve without announcing, leave out *--bind*: a loopback address
	such as 127.0.0.1 announces nothing. No flag serves on the network
	without announcing.

*guidance* _PATH_ _NOTE_ (*show*|*accept*|*unaccept*|*stop*|*unstop*|*enable*|*disable*)
	Decide whether the guidance in _PATH_ may instruct an assistant.
	_NOTE_ is a note id or the 32-character stable id that *export*
	reports.
	*show* prints the guidance that applies to _NOTE_, outermost note
	first, or says which level is not yet accepted and prints no text.
	It asks nothing and writes nothing.
	*accept* records your acceptance of the guidance on _NOTE_. It
	prints who last changed the text and every line of it, then
	accepts only after you type *accept* at the terminal. An
	acceptance is recorded for this machine and for the guidance text
	as it is now: each machine keeps its own, and a change to the
	text has to be accepted again. When the guidance on _NOTE_ was
	removed and the removal waits for you, *accept* prints the lines
	that were removed and who removed them, and accepts the removal.
	*unaccept* withdraws this machine's acceptance.
	*stop* makes the guidance stop at _NOTE_, so its descendants
	inherit nothing above it.
	*unstop* undoes a *stop*.
	*enable* and *disable* turn the whole file's guidance on or off;
	_NOTE_ is required but ignored for these two.
	Each of the six verbs that write says what it will do and then
	waits for its own name typed at the terminal itself, never read
	from standard input: with no terminal, or any other answer, it
	writes nothing and exits 1. It then asks this machine's key for
	the file to sign; with the key locked in ssh-agent it writes
	nothing. All six need identity on for _PATH_ (Settings >
	Identity). Without it, accept in burl and change the setting in
	burl's Settings; *unaccept*, *stop* and *unstop* have no control
	in burl, so a notebook with identity off turns identity on
	first. These verbs are not MCP
	tools, on purpose: an assistant that could accept or stop
	guidance could lift its own constraints. The typed word stops a
	program with no terminal; it does not stop one that makes its
	own.

*guidance* _PATH_ *sign-again* [*--list*]
	Sign, with this machine's key, the guidance each note holds now,
	for the notes whose only signature is this key's own from before
	burl counted signed guidance. Until a note has a counted signature,
	any text one of its old signatures names is in force; after it,
	only the text signed last is. No guidance text changes.
	It prints every note that holds guidance and what it would do with
	it, then signs only after you type *yes* at the terminal. With no
	terminal it signs nothing. *--list* prints the list and stops: it
	asks nothing and signs nothing.
	A note whose guidance another machine or person signed, or that
	was only accepted on this machine, is listed and not signed: run
	the command on the machine that signed it. The last line counts
	both. The key is asked once for each note. If it is locked or a
	signature is declined, the notes before that one stay signed and
	a second run signs the rest. Signing puts the text in force on
	every machine that counts this key, so read the list first. This
	verb is not an MCP tool.

*trust* _PATH_ (*list*|*add* _KEYFILE_|*-* [*--verified*] [*--name=*_NAME_]|*remove* _NAME_)
	Trust another person's key in _PATH_, so their signed writes show as
	theirs. *list* prints each person this machine trusts in _PATH_, at
	which level, and which of your machines added them. *add* reads one
	public key line (*ssh-ed25519 AAAA... name*) from _KEYFILE_, or from
	standard input when given *-*, shows the key's five words, and adds
	the person only after you type *yes* at the terminal: have them read
	their words to you first. With no terminal it adds no one. *add*
	trusts the person; *--verified* adds them at the lower level, which
	only ever shows their writes as theirs. *--name* names them;
	otherwise the key's comment does. *remove* stops trusting _NAME_.
	Each change is signed with this machine's key and kept in _PATH_, so
	it reaches your linked machines with the notebook and needs identity
	on for _PATH_. A key that has been ended cannot be added, and
	whatever a machine whose key is ended added stops counting.

*router* [*--bind=*_ADDRESS_] [*--port=*_N_] [*--print-code*[*=*(*true*|*false*)]]
	Serve every notebook attached to the router, each under
	*/n/*_NAME_*/* on one port (default 7374), until interrupted. Each
	notebook has its own rotating code, printed beside its name, so the
	code for one opens no other. As with *serve*, the codes are printed
	only to a terminal unless *--print-code* is given. A client is given a notebook's whole
	address: *burl-backend fetch http://host:7374/n/recipes/* _DESTINATION_
	*--code=*_NNNNNN_. Like *serve*, the router binds 127.0.0.1 unless
	*--bind* names something else, and it does not receive changes. A
	phone pairs with one notebook at a time; see *router pairs*. A second router on the same control socket is
	refused.

	The port must be open in the firewall of the computer that runs the
	router, or other devices get no answer. Plain *serve* uses port
	7373, so a rule for *serve* does not cover it. On NixOS:
	*networking.firewall.allowedTCPPorts = [ 7374 ];*

	To run it all the time, import the flake's *homeManagerModules.burl-router*
	and set *services.burl-router.enable*: a systemd user unit that runs
	this command as you, with the same configuration directory, so a restart
	serves the same notebooks under the same key. A new pairing waits for
	*burl-backend router accept*, run as you. The unit's journal holds no
	codes. A notebook's code works only while it shows, and
	*burl-backend code* _NAME_ shows it for 5 minutes.

	*burl-router* is a window over the same service: it lists the
	attached notebooks and attaches, detaches and copies an address,
	starts the service when none answers, sets and applies the
	LAN choice below, ticks per notebook whether a phone may send changes
	back into it, and lists and forgets the forks it holds for phones. It comes in the Linux tarball and the Nix package, beside
	*burl-ui*. On Linux, *install.sh* and *burl-register-desktop* put it in the
	applications menu as *burl router*, and *nix run .#install-router* does so
	for the window alone. The entry does not start the service at login.
	On macOS, *burl router.app* in the release zip holds it with a
	menu bar item that starts and stops the service and has a Start at login choice.
	The Export, copies and sync page of the guide describes both.

*router* (*attach* _PATH_[*=*_NAME_]|*detach* _NAME_|*pause* _NAME_|*resume* _NAME_|*receive* _NAME_ (*on*|*off*)|*list*)
	Change the notebooks a router serves, and list them. A router is one
	machine serving several notebooks, each answered under
	*/n/*_NAME_*/*. *attach* saves _PATH_ in *router.json* beside
	*identity.json* under _NAME_, which defaults to the file name in
	lowercase letters, digits and hyphens: *My Recipes.burl* becomes
	*my-recipes*. It refuses a file that is not a notebook in this
	build's format, as *serve --no-migrate=true* does, a name or a file
	that is already attached, and a name that is not 1 to 63 lowercase
	letters, digits and hyphens. *detach* forgets the notebook and leaves
	its file, and the keys paired with it, as they were. *pause* keeps it
	attached and stops answering for it; *resume* undoes that. *receive*
	_NAME_ *on* sets whether a phone may send changes back into that
	notebook, and *off* stops it; a new notebook starts at *off*. A running
	router serves the notebook again with the choice. A name that is not
	attached is refused. *list*
	prints the router's format, then each notebook's name, state, format,
	address and file. The states are
	*serving*, *paused*, *missing* (the file is gone), *failed* and, with
	no router service running, *not serving*.

	Each verb goes to a running router service over its control socket,
	which only your user can open: *$XDG_RUNTIME_DIR/burl-router.sock*,
	or *burl-router.sock* in the burl config directory; set
	*BURL_ROUTER_SOCKET* to use another path. With no service running,
	the verbs change the saved list instead.

*router* (*pairs*|*accept* _ID_|*refuse* _ID_)
	Pair a phone with one notebook of a running router, with no window. A
	phone that typed a notebook's code asks to be linked, and its request waits
	in the router for two minutes. *pairs* lists each waiting request: the
	notebook, its _ID_, the phone's five words, its fingerprint and name, and
	time left. Check that the words match what the phone shows, then *accept*
	_ID_ (the start of it will do while it names one request), which signs the
	router's half with your own ssh-agent key and hands it to the router; the
	router holds no key. The link belongs to that notebook alone: the same
	phone against another notebook of the router is refused until it is
	paired there too. *refuse* answers the phone with a refusal. A router
	runs as you, with the same configuration directory, so *accept* can find
	the key for that notebook's file; as anyone else it says so and signs
	nothing. A phone you already paired in burl-ui syncs with the same
	notebook on the router, with no new pairing, when the router runs as you.

	A browser has no key, so it cannot pair: a code typed in a browser makes
	a sign-in that waits for Allow, and the browser reads nothing until then.
	*pairs* lists it too, on its own line: the notebook, its _ID_, the two
	words the browser's page shows, *browser* for a name, its address, and
	time left. Check the words against the browser's page, then *accept* _ID_
	allows it, and signs nothing; *refuse* _ID_ rejects it. When the start of
	an _ID_ names both a phone's request and a browser's, it says so; type
	more of it.

*router* *links* _NAME_
	List the keys linked in notebook _NAME_ (name, the start of the
	fingerprint, linked or stopped, and when the router last saw it), then the
	browsers signed in to it (the sign-in's _ID_, address, when it was allowed
	and when it last read). It reads the running router, which holds the
	sign-ins; a restart of the router ends every one.

*router* *sign-out* _NAME_ _ID_
	End the sign-in of the browser whose _ID_ starts so, in notebook _NAME_,
	at once: its next page asks for a code, and a new sign-in waits for Allow
	again. The start of the _ID_ will do while it names one browser.

*router* *revoke-key* _NAME_ _KEY_
	End the key with root fingerprint _KEY_ in notebook _NAME_, for good. It
	signs a revocation with your own ssh-agent key, as *accept* signs a
	half, and the router records it in that notebook. The two link rows stay
	in the file. Every machine that reads the notebook then stops counting
	that key's writes as yours, old and new, and refuses its signed
	requests with no code. *A copy of the notebook sent back cannot bring the
	key back*, because the record travels with every copy, and the key cannot
	be linked again: that machine needs a new key. A copy that has not yet
	met the record still reads the key as linked until a file carrying it
	reaches it, and a burl older than notebook format 38 never learns of it.
	Its Stop, its writes and every other notebook are untouched. It needs the
	running router, which holds the notebook open, and refuses a _KEY_ that
	is not linked there. A key that is not in your ssh-agent is refused with
	"Run ssh-add, then retry."

*router* *sign-key* [_NAME_]
	Sign this computer's key for the notebooks the router serves, so phones
	and desks paired with them keep the key when it changes. It signs a
	statement with your own ssh-agent key, as *accept* signs a half, and the
	router keeps it and serves it from every notebook whose file has the same
	owner key: one signature covers all of them, and it lasts across
	restarts. With _NAME_ it signs for that notebook's owner key; with no
	_NAME_, for every owner key among the notebooks being served that is
	yours, and it skips the others with a line each. A notebook already
	signed asks nothing of your agent. *router list* says "key not signed"
	under each serving notebook that still needs it. *accept* signs it too,
	after the half, when the notebook has none; if that second signature
	does not happen the pairing still stands, and *accept* says to run
	*sign-key*. It needs the running router. Run it as the user the router
	runs as.

*router* *lan* (*on*|*off*|*status*)
	Whether the router listens on every interface (the LAN) when it starts
	with no *--bind*. Off by default: it listens on 127.0.0.1 only. The
	choice is saved in *router.json* and read when the service starts, never
	applied to a running one, so *lan on* says it takes effect when the
	router service restarts. An explicit *--bind* wins over it. *status*
	prints the saved choice and where the running service is bound.

*router* *menu*
	Print one line of JSON saying what the macOS menu bar item for the router
	shows: *title* (for example "burl router - serving 2 notebooks"),
	*running*, *serving* (notebooks being served, not notebooks attached),
	*waiting* (phones waiting to pair), *attention* (true when *waiting* is
	above 0) and *socket* (the control socket the helper sends *stop* to).
	With no router service running it prints *running* false and exits 0. It
	changes nothing; the menu bar helper in *burl router.app* calls it, and
	you can call it to see what the helper will draw.

*router* *stop*
	Stop the running router service. It answers, closes its listeners and
	each notebook (compacting those that need it) and exits with status 0, as
	a SIGTERM does, so a supervisor that restarts a service only after a
	crash, launchd for one, does not start it again. Nothing is detached:
	the attached notebooks are served again at the next start. It needs the
	running router and says so when there is none. With a _NAME_ and a _KEY_
	it is one key's Stop instead (below); any other number of arguments is
	refused and stops nothing.

*router* (*stop*|*start*) _NAME_ _KEY_
	*stop* refuses the phone with root fingerprint _KEY_ in notebook _NAME_ and
	in no other; its link and its writes stay. *start* admits it again there.
	_KEY_ is the SHA256 fingerprint *pairs* printed. A phone stopped before
	Stop was per notebook stays stopped in every notebook until it is
	started in each one it should read. It goes into *stopped.json* beside
	*identity.json*, which the router reads as it changes, so a Stop takes
	effect on the next request.

*router* *upgrade* (_NAME_|*all*) [*--yes*] [*--no-backup*]
	Bring one attached notebook, or every one, in a format older than the
	router up to its format, as *upgrade* does for a file, and serve it.
	With a router service running it goes through the service, which holds
	the list and serves each notebook as it is upgraded, so it works over
	*ssh* on a machine with no display. With none running it upgrades the
	files itself, and the service serves them when it starts. *list* shows
	each notebook's format and the router's own, and says which to run
	this for. A newer notebook is never touched; update burl to serve it.

	A running router looks again at a notebook it left for its format,
	every few seconds and when asked to list, and serves it once something
	else has upgraded it.

*router* *compact* [*--force*] [_NAME_]
	Tell the running router to compact _NAME_'s notebook, or every notebook
	it serves, now, and print how long each took. Each is compacted only
	when it has garbage worth giving back (the gate burl-ui uses when it
	closes a file); *--force* compacts it anyway. The router compacts the
	same way when it stops, and never on a timer of its own, so a systemd
	timer that runs this command decides when.

	*A compaction freezes everything the router serves for its duration.*
	The router is one thread, so every notebook waits, not only the one
	compacted. A request that arrives meanwhile is answered afterwards,
	not dropped, and fails only if the asker's own timeout is shorter.
	VACUUM alone took 4.9 s on a 654 MB notebook, with the prune and the
	tail on top, so run it when no phone syncs, nightly say. It exits 1
	when no router is running.

*sign-key* _PATH_
	Sign this computer's key for a *serve* of _PATH_, with the owner key
	_PATH_ uses, and print "This computer's key is signed." The Serve panel's
	*Sign this computer's key* does the same in burl's window, and *router*
	*sign-key* does it for the notebooks a router serves. Run it once, as the
	user that runs *serve*. A running *serve* need not stop: it hands the
	signature on from the next sync. It does not open _PATH_. Until the key is
	signed, *serve* says so as it starts, and paired phones and computers
	cannot sync.

	Your ssh-agent signs, and asks you first if you set it to. With no agent,
	or one that does not hold the key, the key's own file signs when it has no
	passphrase. burl never asks for a passphrase: it says to start an agent or
	to run ssh-add, and exits 1. A key that is already signed asks nothing.

*code* [_NOTEBOOK_ [*--hide*]]
	Say whether each router notebook and each *serve* running as you
	shows a code, and print the codes that show. A code works only while
	it shows, and with no _NOTEBOOK_ nothing starts showing. Each router
	notebook gets one line, such as "recipes    no code showing", or
	"code 551204  (18s)  recipes  shows 5 min more" while its code shows,
	then a line saying how to show one. After those comes each *serve* in
	port order, such as "code 482913  (18s)  /home/me/notes.burl
	shows 5 min more", or "/home/me/notes.burl    no code showing". A
	paused notebook has no code. This is how to pair with a *serve* or router
	whose output is not a terminal, since those print no codes.

	With the file of a *serve*, such as *burl-backend code notes.burl*,
	that serve shows its code for 5 minutes, or starts the 5 minutes over,
	and the line is printed. *--hide* is refused for a file: a serve's code
	ends by itself. When no serve of the file runs as you, the command says
	so and exits 1. A file in the current folder is taken as the file even
	if a router notebook has its name.

	With the _NAME_ of a router notebook, the router shows that notebook's
	code for 5 minutes, or starts the 5 minutes over, and prints its line
	with this router's words under it, such as
	"words  expose . machine . warrior . list . water". *--hide* ends
	the code at once and prints "recipes    no code showing". A _NAME_
	the router does not serve is refused, and the command exits 1.

	It asks each one over a socket in _$XDG_RUNTIME_DIR_ (the
	configuration directory on macOS): the router's control socket, and
	*burl-serve-*_PORT_*.sock* for each *serve*. Each socket answers only
	the user running it, so a code never goes to another user. When
	nothing is running as you it prints "no burl serve or router is
	running as you" and exits 1. A socket that belongs to another user
	gives "refused: this serve runs as another user", or "refused: this
	router runs as another user".

*roots* _URL_ *--code=*_NNNNNN_ [*--fingerprint=*_v2:..._]
	Ask a running *serve* what it is related to, without downloading
	anything.

*fetch* _URL_ _DESTINATION_ *--code=*_NNNNNN_ [*--fingerprint=*_v2:..._] [*--resume=*(*true*|*false*)]
	Download a full copy from a running *serve* to _DESTINATION_.
	An interrupted transfer is kept beside _DESTINATION_, as a hidden
	file named *.*_DESTINATION_*.part*, and resumed from there unless
	*--resume=false*, which discards it and starts over.
	A copy from a newer burl that holds a table or column this one does not
	know is not kept: upgrade burl on this computer.
	With *wire_gzip* true in *settings.json* (see
	_docs/how-to/configure-burl.md_), *fetch* and *pull* ask the host
	to gzip the body with an *X-Burl-Encoding: gzip* request header.
	It is off by default, and a gzipped transfer that is interrupted
	cannot be resumed from its first attempt.

*related* _PATH_ _URL_ *--code=*_NNNNNN_ [*--fingerprint=*_v2:..._]
	Ask whether the host at _URL_ is reintegrable with _PATH_.
	Downloads nothing.

*pull* _PATH_ _URL_ _DESTINATION_ *--code=*_NNNNNN_ [*--fingerprint=*_v2:..._] [*--resume=*(*true*|*false*)]
	Fetch from _URL_ to _DESTINATION_ and report what a merge would
	do. Never applies one; that is *merge* _PATH_ _DESTINATION_, a
	verb that takes a local file and knows nothing about a network.

*send* _PATH_ _URL_ *--code=*_NNNNNN_ [*--fingerprint=*_v2:..._] [*--anyway=*(*true*|*false*)]
	Send _PATH_ to the host at _URL_, which merges it into its own
	notebook. The host must be serving with *--receive=true*, or with
	"Let other devices send changes back" ticked in *burl-ui*(1).
	Asks the same question as *related* first and sends nothing to a
	host that shares no history. Conflicts wait on the host for its
	owner. _PATH_ is not changed. Sends nothing while changes pulled
	from that host wait in _PATH_: answer them (*conflicts*, *resolve*),
	then send again. When _PATH_ has files by name alone and the host
	runs an older burl, nothing is sent; update the host, or add
	*--anyway=true* to send this once.

*absent* _PATH_
	List the attachments a stripped export (*snapshot*
	*--without-attachments=true*) left handles for. Contacts nothing.

*rehydrate* _PATH_ _URL_ *--code=*_NNNNNN_ [*--fingerprint=*_v2:..._] [*--resume=*(*true*|*false*)]
	Ask the host at _URL_ for each hash *absent* would list, and write
	back only bytes that hash to the handle already in _PATH_
	(ADR-0038). Needs no shared root, deletes nothing, and leaves any
	handle the host does not have exactly as absent as it was. An
	interrupted download is kept in a hidden directory beside _PATH_ and
	resumed unless *--resume=false*, which discards it first.

# NETWORKING

Every network verb (*roots*, *fetch*, *related*, *pull*, *send*, *rehydrate*)
pins the serving host's fingerprint the first time it is used, in
*known_hosts* (see FILES), and refuses if it later changes.
*--fingerprint* compares the value given against the one on the host's
own screen -- the only check that covers a first use, before a
fingerprint has been pinned.

The connection is encrypted, and the host's key is compared before the
code is sent. A host on an older burl cannot answer on it: a network verb
stops with "Update burl on <address>, then pull again." (*send*: "then
send again."), exits 1 and writes nothing, also at a host pinned before.
The key is kept in *known_host_keys* as well. *--fingerprint* takes the
*v2:...* spelling; a *SHA256:...* one, from an older burl, no longer
matches any host.

At an _https://_ address a web server ends the encrypted connection, so
each verb first prints that it can read and change what passes. Nothing
is pinned there, and a key already pinned for that name must still match.
The host answers such a request only when it comes from its own loopback
address and carries the *X-Burl-Via-Https* header, which the asking burl
sends. The header protects nothing: a port forwarder on the host makes
other machines' requests arrive from loopback too.

# EXIT STATUS

*0*
	Nothing was waiting; the command did what it was asked.
*1*
	Refused: a precondition failed and nothing was written. Also a
	command line that cannot be read, such as an unknown verb or the
	wrong number of arguments, which prints the usage to stderr.
*2*
	Succeeded, and reintegration conflicts are waiting for a person.
	*report* returns it when the merge would not be clean, *merge*
	when it queued conflicts, and *conflicts*, *resolve* and *undo*
	while any remain queued. *pull* returns it as *report* does.
*3*
	*audit-drains* found a note a past merge deleted that both sides
	had, or one that may have been. *repair-guidance*, without
	*--keep*, found a doubled guidance.

# ENVIRONMENT

*BURL_HOSTNAME*
	This machine's name in what it records, instead of the system's host
	name.
*SSH_AUTH_SOCK*
	The ssh-agent that signs this machine's writes, when signing is on.
*XDG_CONFIG_HOME*, *XDG_CACHE_HOME*
	Where the files under FILES and the lock taken while a notebook is
	saved are kept.

Tracing is read at startup as it is for *burl-ui*: from *BURL_TRACE*,
the OpenTelemetry variables, and the tracing keys of the same
*settings.json*. See ENVIRONMENT in *burl-ui*(1).

# FILES

These files live in *~/.config/burl/* on Linux and
*~/Library/Application Support/burl/* on macOS. *XDG_CONFIG_HOME*, when
set, wins on both: the directory is then *$XDG_CONFIG_HOME/burl/*.

*serve_host_key*
	This host's older key, written on first *serve*. Only its
	fingerprint is still used, in the announcement.
*serve_host_key_ed25519*
	This host's Ed25519 key pair, written beside *serve_host_key* on
	first *serve*, mode 0600.
*serve_host_statement_*...
	One owner key's signed statement that this host's key pair is its
	own, written by *sign-key*, *router sign-key*, *router accept* or the Serve
	panel's Sign button.
*known_hosts*
	Fingerprints pinned the first time a network verb reaches a host,
	one per host.
*known_host_keys*
	The key pair each pinned host offered, one line per host beside its
	*known_hosts* line, with the owner key whose statement vouches for
	it.
*recent_hosts*
	The hosts this machine has pulled from or sent to, one line each
	with its port, the time and its name, rewritten after each finished
	*fetch*, *pull* or *send*. The Serve panel of *burl-ui*(1) tries each by
	address. Delete it to forget them.
*router.json*
	The notebooks attached to the router and its saved LAN choice, written
	by *router attach*, *detach* and *lan* and by the router window. It
	holds paths, not notebooks: a notebook is never changed by being
	attached or detached.

# SEE ALSO

*burl-ui*(1), *burl-mcp*(1)

Fuller worked examples for reintegration live in
*docs/how-to/reintegrate-a-copy.md*, and for *snapshot*/*serve*/*fetch*/
*rehydrate* in *docs/guide/export-and-sync.md*, both in the burl source
tree.

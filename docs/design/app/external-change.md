# app.cr: ADR-0015's second writer -- the reasoning

Moved out of `ui/src/burl_ui/app.cr` on 2026-09-26 by the comment pass
of plan note 251 (*PLAN -- shrink app.cr*), its last region: the
ADR-0015 block, from `EXTERNAL_CHANGE_FRAMES` through
`#reload_body_preserving_caret!`. The rule is the one accepted there
and stated in `rename-paste-clipboard.md`: history and rationale move
here, contract stays at the code. Each section is the moved text
**verbatim**, under the anchor its `# Why:` line points at.

Where the moved text was already stale, a note *above* it says what the
code says instead, measured at `5ddc80d4`. The sentence at the site is
the current one.

<a id="torn-read-seconds"></a>
## `TORN_READ_SECONDS_BEFORE_NOTICE`: why seconds, and why two (#311, #351)

**Seconds, not frames, and this is `Composite::FLOOR_SECONDS`'s
argument arriving one file late (#351).** It was
`TORN_READ_FRAMES_BEFORE_NOTICE = 120`, commented "two seconds at
60fps", and 60fps is exactly what the window is not while this
counter runs. A torn read against a clean buffer *is* the idle
case: nothing in `#repaint_hint?` is true of it -- `@saving` is
down, both autosavers are clean, and `@external_change_frame` is
only advanced by a reload that *succeeded* -- so no input for
`Pacer::IDLE_AFTER_SECONDS` and the window is already at
`Settings::DEFAULT_IDLE_FPS`, 15. 120 frames at 15fps is **eight
seconds**, so the one frame constant in this file the pacer could
stretch is the one it stretched; the other three sit behind
`#repaint_hint?` and are held at 60fps by it. `#elapsed` does not
care what the frame rate is, and unlike `Raylib.get_time` it is
the clock the render harness can hold still.

The number is chosen against what the failure it is reporting
actually looks like. A save's window is milliseconds -- ADR-0011's
checkpoint, truncate and append, measured at 1.7 ms for a
steady-state save in ADR-0017 -- so a real one costs a frame or
two and must stay invisible: a status line that flickered on every
`burl-mcp` write would be narrating burl working exactly as
designed. Two seconds of *continuous* failure is not that. It is a
file being rewritten over and over underneath the app, or one that
has stopped being a database, and either way the person is looking
at contents that are no longer what is on disk and deserves to be
told rather than left to find out.

<a id="no-write-footer"></a>
## Why a refused write has no footer state of its own (#313)

**Stale at `5ddc80d4`:** the writes a person asked for are not only
`#save_now!` and `App#resolve_current!`. `#refuse_write!` has eight call
sites: save, archive, remove attachment, resolve (twice: `app_conflicts.cr`
and `app_write_conflicts.cr`), forget word and learn word.

The pair above look symmetrical and are not, and the asymmetry is
the whole answer to "should a writer that cannot save say so".

#311's `Footer::UNREADABLE` earned its own string because a
failed *read* is otherwise silent: the app knows the file moved,
cannot say what it now holds, and goes on drawing the contents it
last managed to read. Nothing on screen contradicts that, so
without a message the person is looking at a lie and has no way
to know.

A failed *write* has no such silence to break. The save indicator
is already lit and already saying the true thing -- `unsaved -
autosave in 0s`, because the edits really are not on disk and a
save really is overdue -- and it says it in the vocabulary
`Footer.save_state` has had since the mockup. A second string
beside it would have to distinguish "not saved yet" from "cannot
save", and the person's answer to both is the same: keep working,
or press Ctrl+S. There is nothing burl could offer that `unsaved`
does not already cover.

It would also be *worse* than nothing at this rate. #311's
threshold exists because "a status line that flickered on every
`burl-mcp` write would be narrating burl working exactly as
designed", and a refused write is far commoner than a torn read:
three writers on one `.burl` refuse each other constantly, and
every one of those refusals ends in a save a moment later.

What does get a word is the write a *person* asked for and did
not get -- `#save_now!` and `App#resolve_current!`, both of which
would otherwise be a keystroke that silently did nothing. See
`Footer.write_refused`.

<a id="outside-observer"></a>
## `#detect_external_change!` is an outside observer of ADR-0011's window (#311)

`Database#save`'s comment lists who is exposed to ADR-0011's
checkpoint-truncate-append window -- "an outside observer --
`rsync`, a Drive client, `cp` -- holds neither the `flock` nor any
SQLite lock". **This method is an outside observer too**, and that
list did not say so until #311; the comment was written thinking
about backup tools, and the one observer the project actually
ships is a second burl process.

SQLite's own locking cannot cover it. `flock_exclusive` is taken
in exactly one place in this codebase -- `Database#save`'s
`#with_exclusive_file` -- so writers serialise against writers,
and readers take nothing and normally need nothing, because WAL
hands a reader a consistent snapshot. What breaks that here is
that the truncate and the append happen *behind SQLite's back*:
plain file operations on a file SQLite has open, which it never
sees and therefore cannot serialise against. Hence
`database disk image is malformed` rather than
`database is locked`.

Measured, live, before this rescue existed: seven `burl-mcp` saves
landing while burl-ui had the same `.burl` open killed the window
twice. That is the ~19% ADR-0017 measured for a racing `cp`,
arriving at a different victim, and it is high rather than rare
because this poll is not sampling occasionally -- at 60fps it is
~120 header reads a second, and every note switch widens that to
`#reload_from_disk!`'s full every-row read.

<a id="version-consumed-after"></a>
## The version used to be consumed before the reload

It used to be the line above the reload, and the obvious rescue on
top of that would have been worse than the crash. Swallowing the
error having already recorded the version as seen makes the app
never retry it: it sits showing stale content until some later,
unrelated write happens to bump the counter again. "Fails to
reload" becomes permanent instead of momentary, and silent instead
of loud.

<a id="pinned-snapshot"></a>
## The failure no rescue here could catch (#319)

Everything above is about a read that *raises*, and #319 is a
read that does not. A refused write leaves a statement active on
the pooled connection, an active statement holds that
connection's implicit read transaction open, and from the next
read onward the connection answers every query -- this poll
included -- out of one frozen snapshot. `#data_version` returns
the same integer for the rest of the session, `#reload_from_disk!`
is never called because nothing looks changed, `@torn_read_since`
stays nil so `Footer::UNREADABLE` never lights, and the app
goes on drawing content it believes is current. Live: 2h15m of
it, two writes out of date, `body unsaved: no`.

**No rescue here was ever going to see that, and no footer string
could have been decided on.** A pinned connection is internally
consistent -- every read agrees with every other -- so the app
holds no observation that distinguishes "nothing has changed"
from "I stopped being able to notice". That is why the remedy is
in `Database#data_version` and `WriteTransaction.open` rather
than here: the condition has to be made impossible, because it
cannot be made visible.

<a id="wrong-gate"></a>
## `seed_smart_views!`: the comment that was true about the wrong gate (#543)

**Stale at `5ddc80d4`:** "120 lines earlier" is a distance at the time
of #543.

...and the saved-view band (#507), hoisted here for the reason
the two lines above were, and #543 is what it cost to have it
inside instead.

**The comment this replaces was true about the wrong gate.** It
said the call was unconditional "where the line above is
gated", meaning `refresh_references! unless @references.empty?`
-- and it really did beat that one. The gate that stopped it is
the early return 120 lines earlier, which nothing in that
paragraph was looking at.

<a id="torn-read-guard"></a>
## `#note_torn_read!`'s `||=`: the frame guard it retired (#351)

**`||=` is the whole of what used to be a frame guard**, and
#351's move to a clock is what retired it. Both rescues call
this, and they can both fire in one frame -- this method swallows
its own exception rather than re-raising, so a failure here does
not stop `#refresh_from_database!` going on to try the five reads
below it and failing again. While this incremented a counter that
had to be caught: two increments in one frame put the footer's
notice up in half the time on exactly the frames where the most
had gone wrong. A run's *start* cannot be reached twice -- the
second call finds it already set and leaves it -- so the guarantee
is the same one with nothing left to keep in sync.

<a id="reload-callers"></a>
## `#reload_from_disk!`: how a second caller arrived (#240)

**Stale at `5ddc80d4`:** there are three callers, not two: the version
bump in `#adopt_external_change_work!`, `app_conflicts.cr` and
`app_write_conflicts.cr`. The flush is no longer "line 3 of this
method": the work is in `#adopt_database_rows!`.

Written for ADR-0015's second writer and no longer only about
one. `App#resolve_current!` (app_conflicts.cr) is the second
caller since #240, because "same file, same place, new contents"
turns out to describe answering a merge conflict word for word --
the writer is us, and every consequence below is identical. That
method's own comment argues why reusing this beat keeping the
two-line refresh it had; what matters here is that a caller
arriving from a write *it* just made must flush before making it,
not leave the flush on line 3 of this method to land on the far
side of its own change.

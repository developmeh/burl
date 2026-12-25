module Burl
  module UI
    # What the footer bar *says* -- its three text zones and its mode
    # chips, as a function of the database, the autosavers, and whatever
    # operation is in progress. Drawing them is `app_draw.cr`'s job
    # (`App#draw_footer`); deciding them is here.
    #
    # Its own raylib-free module, like `rich_text.cr`/`settings.cr` and
    # the todo.txt parser (`todotxt/src/todotxt.cr`, its own shard
    # since #280)
    # before it, and for the same concrete reason:
    # `checks.burl-ui-spec` runs `crystal spec` with no raylib-cr
    # vendored, no GPU and no display, so everything below is covered by
    # ordinary specs rather than only by a photograph of a window. Two of
    # the four save states this has to get right (see `.save_state`) are
    # not reachable through the running app at all today, and a spec is
    # the only place they can be asserted.
    #
    # ## ASCII only, deliberately
    #
    # docs/design/mockups.html (rev 2) writes these strings with real
    # typography: `research.burl · 4.2 MB · 412 notes`, `writing 4.2 MB…`,
    # `unsaved — never written`, `move "Backup strategy" → burl`. When
    # this was written none of those characters could be drawn:
    # `Fonts.load` baked raylib's default 95 ASCII glyphs, so `·`, `…`,
    # `—` and `→` came out as the fallback glyph. The atlas bakes
    # `Fonts::CODEPOINTS` now (`fonts_charset.cr`, 350 codepoints since
    # plan note 255 slice 1), which carries all four, and a codepoint
    # outside it draws as `?`. The ASCII substitutions below (` - `,
    # `...`, ` -- `, `->`) stay anyway: they are the ones the markdown and
    # todo.txt renderers make for bullets and checkboxes (`"- "`,
    # `"[x] "`), an ASCII string cannot depend on what the atlas carries,
    # and changing them is a footer change with goldens downstream of it
    # -- a decision, not a clean-up.
    module Footer
      # `·` in the mockup. Separates the fields of one zone.
      SEPARATOR = " - "
      # The proposal pane's link at the end of the file details (MR-PANE,
      # note 1068; REVIEW 1045, the footer frame).
      PROPOSALS_LINK = "[ Proposals ]"

      # Plan 185's frame R9, reworded by X1 (Paul, 2026-11-16, REVIEW 1328
      # item 3): remarks removed by another writer, found when the open
      # note's remarks were refreshed. The writer may be a drain, another
      # burl or an agent on this same file, so the footer names none of
      # them. A remark whose card was open keeps an undo row (X1).
      def self.removed_elsewhere(n : Int32) : String
        "#{n} remark#{n == 1 ? "" : "s"} removed elsewhere"
      end

      # `—` in the mockup. Separates a state from its qualifier, and is
      # deliberately a *different* mark from `SEPARATOR` so
      # `unsaved -- never written` cannot be misread as a third field.
      DASH = " -- "
      # `…` in the mockup.
      ELLIPSIS = "..."
      # `→` in the mockup.
      ARROW = "->"
      # What the file zone says for a database with no file behind it.
      # Not reachable through the app today (see `.save_state`), but it
      # is what the empty-state screen will show, and the string it shows
      # is decided here rather than there.
      NO_FILE = "no file - in-memory"
      # A drop at the top level, which has no parent note to name.
      ROOT = "root"

      # What the file zone says just after another process wrote to this
      # `.burl` and the app adopted the change (ADR-0015, ticket #30).
      #
      # In the file zone rather than as a fourth mode chip, because the
      # chips answer "where is the keyboard" -- a pair with exactly one
      # lit -- and this is not a mode the user is in. The file zone is
      # already the transient status line for things happening *to* the
      # database (see `.drag_status`), which is precisely what this is.
      #
      # Says "reloaded", not "changed", because the reload has already
      # happened by the time this is drawn: a message that only reported
      # a change would leave the user wondering whether they were looking
      # at it. ASCII only, like every other string here -- this file's
      # header says why.
      EXTERNAL_CHANGE = "changed by another program - reloaded"

      # ...and what it says when that reload has been failing for a
      # while (#311).
      #
      # The pair above and this one are one story told at two speeds, and
      # the wording is deliberately built on the same first half so it
      # reads as one: `changed by another program - reloaded` is the
      # ordinary outcome, and this is what stands in its place while the
      # app can see that the file moved and cannot yet read it. Every
      # `burl-mcp` write costs a frame or two of exactly this state and
      # must show nothing at all; `App::TORN_READ_SECONDS_BEFORE_NOTICE`
      # argues where the line between "a save" and "something is wrong"
      # is drawn and why it is drawn there.
      #
      # Present tense, and it says what the app is doing about it: the
      # message has to be true for as long as it is up, and unlike
      # `EXTERNAL_CHANGE` -- which narrates something finished -- this one
      # is a state that persists until it stops. Also not an error: a
      # retry every 16 ms against a millisecond-long window is the design
      # working, and the person's file is not damaged.
      UNREADABLE = "changed by another program - cannot read it yet"

      # #545: this note's `rich_spans` column could not be parsed, so
      # the formatting it describes cannot be drawn -- and the edit just
      # saved did NOT overwrite it. Said at the moment of the save
      # rather than on open, because that is the moment the column was
      # at risk: before #545 the emptied parse was written straight back
      # and every span in the note was gone, silently, with the note
      # rendering as text that had never been styled.
      SPANS_UNREADABLE = "this note's formatting could not be read - kept, not overwritten"

      # Mode chips. `NAV` is the tree, `SRC` the body editor; `MOVE`
      # replaces `NAV` while a tree drag is in progress. `FIND` is
      # declared but unused: find-as-you-type is a separate item, and
      # `.chips` already handles it, so that item adds a `Mode` case and
      # nothing here.
      NAV  = "nav"
      SRC  = "src"
      MOVE = "move"
      FIND = "find"
      # #496's search drawer, the strip across the bottom, while it has
      # the keys.
      SEARCH = "search"
      # #180's top-level task list, which is the outline column's third
      # possible occupant and therefore the third thing the tree-side
      # chip can say. `.chips` needed nothing for it, exactly as it
      # needed nothing for `FIND`: that method has always taken whichever
      # name is active and only ever special-cases `SRC`.
      TASKS = "tasks"
      # #252's word list, the outline column's fourth possible occupant
      # and so the fourth thing the tree-side chip can say. `.chips`
      # needed nothing for it either.
      #
      # Abbreviated where the panel and its menu row are not, and that is
      # this zone's own convention rather than a shortage of room: the
      # chips are the one place in the app that already speaks in three
      # and four letters (`nav`, `src`, `move`), and `dictionary` would
      # be twice the width of the widest of them in a strip that shares a
      # 500px minimum window with the file details.
      DICT = "dict"

      # Plan 409 slice 4 (frames F4a, F4b): the changes view's switch, a
      # third chip **left of** the pair rather than a state of it, grey
      # while off and lit while on. Offered only on a note with unseen
      # changes, while reading it (`App#changes_chip?`), and the one chip
      # here a click acts on (`footer.changes`).
      CHANGES = "changes"

      # Open 360 (note 257, frames R1c and A1): the one chip that replaces
      # nav/src on a view that cannot be edited -- a file opened while
      # another process holds its write lock, or an archived note. Paul's
      # rulings: one chip rather than a chip and a "not writable"
      # ("duplicative"), and it *replaces* the pair rather than sitting
      # beside it.
      READ_ONLY = "read-only"

      # R2: the file zone's transient line the moment a held file becomes
      # writable, after the file's name. The one place its wording lives.
      # Paul ruled the neutral text (note 257, Q1): the drawn "the previous
      # session finished" is false when the holder was not a burl.
      WRITABLE_NOW = "writable now"

      # R1c: `waiting 7 s`, in the save zone's slot for as long as another
      # process holds the lock -- whole seconds, counting up.
      def self.waiting(seconds : Int32) : String
        "waiting #{seconds} s"
      end

      # Plan 2623 slice 3, frames q2-2 and q2-3 (REVIEW 2684 item 1): the
      # changes waiting for the lock, from 2 s, and who holds it, or
      # "another program" when burl cannot name it.
      def self.changes_waiting(count : Int32, holder : String?) : String
        "#{count} #{count == 1 ? "change" : "changes"} waiting for #{holder || "another program"}"
      end

      # Note 2897 unit 4, frame rq-04 (REVIEW 2917 Q3): what cannot wait in
      # the queue while a recipe works a list out.
      def self.when_recipe_ended(what : String, title : String) : String
        "You can #{what} when #{title} has ended."
      end

      # Note 2897 unit 4, frame rq-03 (REVIEW 2917 Q3): edits made while a
      # recipe works a list out, at once.
      def self.waiting_for_recipe(count : Int32) : String
        count == 1 ? "1 edit waits for the recipe" : "#{count} edits wait for the recipe"
      end

      # Plan 2623 slice 4, frame q4-1 (REVIEW 2684 item 2): closing while
      # changes wait, at once, with no 2 s delay.
      def self.queue_closing(count : Int32, holder : String?) : String
        "closing#{SEPARATOR}#{changes_waiting(count, holder)}#{SEPARATOR}Ctrl+Q again closes now"
      end

      # Frame q4-2: still held at 5 s, for 2 s before the window closes.
      def self.queue_kept(count : Int32, queue_file : String, notebook : String) : String
        "#{count} #{count == 1 ? "change" : "changes"} kept in #{queue_file}#{SEPARATOR}added when you next open #{notebook}"
      end

      # Plan 2623 slice 5a, frames q5-1 and q5-2 (Paul, REVIEW 2685 item 1):
      # the actions a close left, not run, each as the File menu names it,
      # in the order they were clicked.
      def self.not_run_after_closing(names : Array(String)) : String
        "not run after closing: #{names.join(", ")}"
      end

      # Frame q4-3, in the file zone: what a close left, added.
      def self.queue_from_last_time(notebook : String, count : Int32) : String
        "#{notebook}#{SEPARATOR}#{count} #{count == 1 ? "change" : "changes"} from last time added"
      end

      # ADR-0074 section 3, frame q7-2 (Paul, REVIEW 2694 item 1, option
      # B): waiting changes the notebook would not take, kept in the
      # recovered folder. One is named by what it was; more are counted.
      def self.set_aside(what : Array(String), folder : String) : String
        if what.size == 1
          "could not add #{what.first}#{SEPARATOR}it is in #{folder}"
        else
          "could not add #{what.size} changes#{SEPARATOR}they are in #{folder}"
        end
      end

      # Plan 2623, REVIEW 2768 items 1 and 2 (frames w1 to w4, w3b): a
      # waiting move the notebook did not take, and why. One is named;
      # several in one landing are counted.
      def self.not_moved(moves : Array(Burl::WriteQueue::NotMoved)) : String
        return "#{moves.size} moves did not land: the notes changed meanwhile" unless moves.size == 1
        move = moves.first
        parent = move.parent_title || "the note it was moved under"
        why = case move.why
              in .archived?        then "it was archived meanwhile"
              in .deleted?         then "it was deleted meanwhile"
              in .gone?            then "it is gone"
              in .parent_archived? then "#{parent} was archived meanwhile"
              in .parent_deleted?  then "#{parent} was deleted meanwhile"
              in .parent_gone?     then "#{parent} is gone"
              in .parent_under?    then "#{parent} is now under it"
              end
        "#{move.title || "A note"} was not moved: #{why}"
      end

      # Plan 2623 slice 2a, interim until slice 7 queues record kinds: a
      # change the queue does not keep yet, made while another program
      # holds the notebook. `what` is the thing and its outcome, "File not
      # attached". Paul's wording, REVIEW 2701: no closing sentence.
      def self.not_while_held(what : String) : String
        "#{what}: another program is writing this notebook"
      end

      # ADR-0074 section 5, frame q7-3 (REVIEW 2694 item 2): a queue file
      # beside the notebook that this burl cannot add, left where it is.
      def self.queue_not_added(file : String, why : Burl::WriteQueue::Unusable::Why) : String
        reason = case why
                 in .newer?          then "a newer burl wrote it"
                 in .other_notebook? then "it was made for another notebook"
                 in .unreadable?     then "a line in it cannot be read"
                 end
        "#{file} was not added: #{reason}"
      end

      # The save zone's line for a notebook replaced on disk, until a
      # reopen, and the same line naming the folder the unsaved text went
      # to. Paul approved both words on plan 285's replaced-notebook
      # footer review (2026-10-17).
      REPLACED_ON_DISK = "replaced on disk - reopen to edit"

      def self.replaced_kept(folder : String) : String
        "replaced on disk - unsaved text kept in #{folder} - reopen to edit"
      end

      # The save zone's line once a read of the notebook has failed with a
      # SQLite error, until it is closed: SQLite's own message after the
      # colon. Paul's words, REVIEW 2026 item 2, answer B (2026-12-01).
      def self.damaged(reason : String) : String
        "damaged - read only: #{reason}"
      end

      # The save zone's line for a notebook whose file was not writable on
      # disk when it was opened (RO-CRASH, plan 2320). In the shape of the
      # newer-file line, `read-only: <why>`, where the why is the thing a
      # person changes to edit again. Not "not writable": Paul ruled that
      # word duplicative beside the `read-only` chip (see `READ_ONLY`).
      NOT_WRITABLE = "read-only: this file's permissions do not allow saving"

      # The save zone's line once a save went to the write log: a newer
      # burl upgraded the file while it was open, and the window keeps
      # taking typing (Paul, REVIEW 2322 footer item 1, answer a; ADR-0070
      # section 6, plan 2320 WLOG-8).
      KEPT = "upgraded by a newer burl - changes kept for it to add"

      # The one-second flash when a change that cannot be kept is refused
      # in such a window: a move, a delete, a remark, a setting.
      #
      # Paul's one sentence for every such change (REVIEW 2375, plan
      # 2320: "One sentence for all", not one naming each gesture).
      NOT_KEPT = "Change not kept - upgrade burl to make it"

      # The save zone's line while nothing is at the notebook's path, moved
      # or deleted. Paul's answer to the review on BUG A1-A3 (note 666),
      # 2026-10-17: (b), true whether the file was moved or deleted, and it
      # names the one thing that fixes it.
      NOT_AT_PATH = "not at its path#{SEPARATOR}put it back to save"

      # The line a quit says when what was typed could not be written
      # anywhere, so the quit was refused once (plan 285, NEWERQUITLOSS-R2;
      # Paul: "Refuse the quit once, say so, and keep the window open").
      # The wording is a draft, awaiting his answer on the REVIEW under
      # plan 285.
      QUIT_NOT_KEPT = "not quit#{SEPARATOR}your text could not be saved#{SEPARATOR}quit again to leave without it"

      # The same, where the recovered folder holds the text as it is now.
      # The folder comes first, so a narrow window cuts the rest before it.
      def self.quit_kept(folder : String) : String
        "not quit#{SEPARATOR}a copy is in #{folder}#{SEPARATOR}your text could not be saved#{SEPARATOR}quit again to leave"
      end

      # Plan SAVEKEEPS slice 4: the next open's offer of text kept when a save
      # failed, its two links, and "Open it" that could not make the note.
      KEPT_OPEN_LINK    = "[ Open it ]"
      KEPT_NOT_NOW_LINK = "[ Not now ]"

      # The offer without the title, where the whole sentence does not fit.
      KEPT_OFFER_SHORT = "unsaved text was kept"

      def self.kept_offer(title : String) : String
        %(text of "#{title}" was kept when it could not be saved)
      end

      def self.kept_not_opened(folder : String) : String
        "could not make the note#{SEPARATOR}the text is still in #{folder}"
      end

      # A switch to another notebook refused because a remark draft could
      # not be written (plan 285, burl-support2's M1). No line said this, so
      # these are the words REVIEW 1604's question 24 proposes, standing in
      # until Paul answers it.
      SWITCH_NOT_KEPT = "not opened#{SEPARATOR}your text could not be saved#{SEPARATOR}free some space, then open again"

      # The save zone's line for a held notebook whose upgrade raised, until
      # a reopen: `couldn't become writable - <reason> - reopen to edit`,
      # with the raise's own words as the reason (Paul's answers on
      # HELDRAISE's footer review, note 866, 2026-10-30).
      #
      # "reopen to edit" is never cut (burl-coordinator's ruling on 866's
      # Q2 and Q3): the reason is cut with `..` to fit `max_width`; when
      # not one character of it fits, the line drops it and reads
      # `couldn't become writable - reopen to edit`, Q2's own alternative;
      # and that line is returned whole even when it is wider than
      # `max_width`, because the save zone is drawn whole and the file
      # zone's name is cut instead. The stderr line always has the reason.
      HELD_FAILED_HEAD = "couldn't become writable#{SEPARATOR}"
      HELD_FAILED_TAIL = "#{SEPARATOR}reopen to edit"
      HELD_FAILED_BARE = "couldn't become writable#{SEPARATOR}reopen to edit"

      def self.held_failed(reason : String, max_width : Int32, & : String -> Int32) : String
        whole = "#{HELD_FAILED_HEAD}#{reason}#{HELD_FAILED_TAIL}"
        return whole if yield(whole) <= max_width
        n = reason.size - 1
        while n > 0
          candidate = "#{HELD_FAILED_HEAD}#{reason[0, n]}..#{HELD_FAILED_TAIL}"
          return candidate if yield(candidate) <= max_width
          n -= 1
        end
        HELD_FAILED_BARE
      end

      # An import link that arrived while nothing is at the notebook's path:
      # said with that line, as a refused remark is, instead of reaching the
      # switch or the write the away state refuses (plan 285, BUG
      # AWAYREADERS).
      IMPORT_LINK_AWAY = "import link not used: #{NOT_AT_PATH}"

      KB = 1024_i64
      MB = 1024_i64 * 1024
      GB = 1024_i64 * 1024 * 1024

      # `research.burl · 4.2 MB · 412 notes`, or `no file · in-memory`
      # for a database that isn't on disk.
      #
      # `name` is a basename, not a path, and that is the mockup's own
      # choice rather than a truncation: the directory is both the
      # widest and the least interesting thing about a `.burl`'s
      # location, and the window has one database open at a time.
      #
      # ## The fourth field, and why it is here rather than anywhere else
      #
      # `conflicts` is the number of rows a past drain left unresolved in
      # `merge_conflicts` (#230), and it is drawn only when there are
      # any: `research.burl - 4.2 MB - 412 notes - 3 conflicts`.
      #
      # It is a *field of this zone* rather than a transient status line
      # or a fourth chip, and both of those alternatives are wrong for
      # the same reason. `.drag_status`/`.linked_notes`/`EXTERNAL_CHANGE`
      # replace this string for a couple of seconds because they narrate
      # something that just happened; a queued conflict is not an event,
      # it is a property of the file that survives quitting the app
      # (an unresolved `merge_conflicts` row is a GC root precisely so it
      # does -- #361; this used to say `Import.apply!` pinned all three
      # sides, which was never true of mine). And
      # the chips answer "where is the keyboard", a pair with exactly one
      # lit, which this is not.
      #
      # Which leaves the zone that already says what this database *is*,
      # beside its size and its note count -- and #230's actual complaint
      # is that a database with a stranded queue looked identical to one
      # without. Phrased like `.note_count` and pluralised the same way,
      # so `1 conflict` reads as the same kind of fact as `1 note` two
      # fields away.
      #
      # Defaulted rather than required, because zero is not a special
      # case here: it is what every database that has never been drained
      # into reports, and the field's absence is the ordinary reading.
      # ## The live write's count is not a field here (plan 2052 S8)
      #
      # #338 put "N marked lines" here, and #457 made it a click target.
      # It was cut with the file details and replaced with them by any
      # status, so Paul never saw it: "I need a way to list and find
      # conflicts the footer was never useful". The count is the footer's
      # conflicts chip now (`App#footer_conflict_chip`), laid out before
      # this zone and never cut.
      #
      # ## The sixth field (plan 185 S2a)
      #
      # `remarked_lines` is how many lines in the file carry a live
      # remark, drawn in frames C1-C6 as "- 2 remarked lines". File-wide
      # on this zone's rule (coordinator, 2026-10-06): every field here
      # says what the database is, and one per-note number would be the
      # only exception. Lines, not remarks, as the conflicts chip counts:
      # three remarks on one line are one mark. Not a queue -- nothing is
      # owed -- so it is last, after the two that are.
      #
      # ## The seventh (plan 409 slice 4)
      #
      # `seen` is what changed in the open note since you looked, already
      # worded (`App#seen_footer_text`): "2 changed - 1 removed since you
      # looked" in the source view, "3 changes since you looked" reading.
      # **The one per-note field, and the exception the paragraph above
      # says would be one**: the frames Paul approved (F2g, F4a, F4b on
      # note 409) count the note you are looking at, "after any marked
      # or remarked count", and the clause carries its scope in its own
      # words. Last, after the remarks, as drawn.
      def self.file_details(name : String?, size_bytes : Int64?, notes : Int64,
                            conflicts : Int32 = 0,
                            remarked_lines : Int32 = 0, seen : String? = nil) : String
        return NO_FILE unless name && size_bytes
        text = "#{name}#{SEPARATOR}#{human_size(size_bytes)}#{SEPARATOR}#{note_count(notes)}"
        text += "#{SEPARATOR}#{conflict_count(conflicts)}" if conflicts > 0
        text += "#{SEPARATOR}#{remarked_line_count(remarked_lines)}" if remarked_lines > 0
        text += "#{SEPARATOR}#{seen}" if seen
        text
      end

      # `1 remarked line`, `2 remarked lines`.
      def self.remarked_line_count(lines : Int32) : String
        lines == 1 ? "1 remarked line" : "#{lines} remarked lines"
      end

      # `move "Backup strategy" -> burl · esc cancels`.
      #
      # The file zone doubles as the transient status line during an
      # operation (mockup frame 5's own reasoning: one place for ambient
      # text, rather than a second widget that is empty almost always),
      # so this is a *replacement* for `.file_details`, not an addition
      # beside it.
      def self.drag_status(title : String, parent_title : String?) : String
        %(move "#{title}" #{ARROW} #{parent_title || ROOT}#{SEPARATOR}esc cancels)
      end

      # `linked 3 notes to "Ideas"` (ticket #42).
      #
      # What creating or renaming a note just did to *other* notes: every
      # one of them that was already writing `[[Ideas]]` now carries a
      # real link to it, ids and all (`Notes#resync_referrers!`). The
      # file zone again, and for the reason `.drag_status` establishes --
      # it is the transient status line for things happening to the
      # database, and this is the loudest thing burl does without being
      # asked.
      #
      # `.note_count` rather than a second pluralisation, so `1 note`
      # reads the same here as it does two fields away in the file
      # details. Quoted like `.drag_status`'s title, for the same reason:
      # a title with a space in it is otherwise indistinguishable from
      # the words around it.
      # An undo or a redo that found nothing on its stack (plan 285
      # backlog, lane-undorefuse): master said nothing at all, so a Ctrl+Z
      # after another program's change looked like a key that did not
      # arrive. `NOTHING_TO_UNDO_DROPPED` is for the case that explains
      # most of them -- an outside change to the notes clears the history
      # by design (`EditController#clear_history!`).
      NOTHING_TO_UNDO         = "nothing to undo"
      NOTHING_TO_UNDO_DROPPED = "nothing to undo#{SEPARATOR}another program changed the notes"
      NOTHING_TO_REDO         = "nothing to redo"
      # Ctrl+Z in the reading view took back the newest edit, a question's
      # answer (plan 285, Q15).
      ANSWER_UNDONE = "answer undone"
      ANSWER_REDONE = "answer redone"
      # The same key taking back a column added or removed from the reading
      # view (plan 1009, TABLE-COLUMNS).
      COLUMN_UNDONE = "column change undone"
      COLUMN_REDONE = "column change redone"
      # And a recipe's lint fix (RECIPEFIX, REVIEW 2151 item 1).
      FIX_UNDONE = "fix undone"
      FIX_REDONE = "fix redone"

      # After a recipe's lint fix: how many marked lines it fixed, and the
      # key that takes it back (RECIPEFIX, frame fix-03-applied).
      def self.recipe_fixed(lines : Int32) : String
        "#{lines} #{lines == 1 ? "line" : "lines"} fixed#{SEPARATOR}Ctrl+Z undoes it"
      end

      def self.linked_notes(count : Int32, title : String) : String
        %(linked #{note_count(count.to_i64)} to "#{title}")
      end

      # `copied reference to "Getting started" - note 2` (ticket #154).
      #
      # The acknowledgement for a clipboard write, which is the one
      # thing that separates "Copy reference" from a menu entry that did
      # nothing: the clipboard is invisible, and the app draws no other
      # trace of having touched it. Same zone and same mechanism as
      # `.linked_notes` above (`@link_status`/`LINK_STATUS_FRAMES`) --
      # the file zone is already this app's transient status line for
      # things that just happened *to* the database or because of it.
      #
      # It names the id as well as the title, and that is deliberate
      # rather than decoration: the id is what `burl-mcp` addresses a
      # note by, and ticket #154's whole complaint is that it appears
      # nowhere in the UI. This is the one place it now does, which also
      # gives the user a way to sanity-check a pasted payload against
      # the note they meant.
      #
      # Kept short on purpose. The file zone is truncated to whatever is
      # left between the menu button and the mode chips
      # (`App#draw_footer`), and a message that had to be cut down to
      # `copied reference to "Getting sta..` would be a worse
      # acknowledgement than a terse one that fits.
      def self.copied_note_ref(id : Int64, title : String) : String
        %(copied reference to "#{title}"#{SEPARATOR}note #{id})
      end

      # The same acknowledgement for the other row of `Copy reference >`
      # (#481): `copied link to "Getting started" - note 2`.
      #
      # **A second message rather than a parameter on the first**, and
      # the reason is the whole point of the submenu: the clipboard is
      # invisible, the two rows write *different things*, and a person
      # who picked the wrong one has no way to find out except by
      # pasting. An acknowledgement that said `copied reference` for
      # both would be technically true and would answer the one question
      # this feedback exists to answer with the one word that does not
      # distinguish them.
      #
      # It still names the id rather than the `stable_id` the link
      # actually carries. That looks inconsistent and is not: the id is
      # what `.copied_note_ref` above put here for #154's reason -- it is
      # the short number a person can check a note by -- and a 32-hex
      # string in the footer would be unreadable, untruncatable (every
      # character is load-bearing) and would crowd out the title. What
      # was copied is on the clipboard; what this says is *which note*.
      def self.copied_note_link(id : Int64, title : String) : String
        %(copied link to "#{title}"#{SEPARATOR}note #{id})
      end

      # The third row of `Copy reference >`, `as embed` (plan 188 slice
      # 4): `copied reference to a line of "A nested note" - note 4`,
      # worded as frame S4-5 draws it. A third message for #481's reason
      # above -- the clipboard is invisible, so the footer has to say
      # which shape went onto it -- and "a line of" is the one phrase
      # that tells it from `.copied_note_ref`. Which line is not named:
      # the reading caret is still on it, and the words would crowd out
      # the title in a zone that is cut to fit.
      def self.copied_line_ref(id : Int64, title : String) : String
        %(copied reference to a line of "#{title}"#{SEPARATOR}note #{id})
      end

      # `attached "shot.png" to "Getting started"` (ticket #269).
      #
      # The acknowledgement for a file dropped onto the window, which like
      # a clipboard write is invisible: the drop happened over wherever
      # the pointer was, the tag landed at the caret, and the CONTEXT
      # column's ATTACHMENTS list -- the other place the file's name now
      # appears -- may be scrolled or off the user's attention. The file
      # zone is already this app's transient status line for things that
      # just happened *to* the database, so it rides the same
      # `@link_status` ivar and expiry the link acknowledgement uses
      # rather than minting a second one -- a drop and a link edit are
      # both "a gesture the user just made", and two ivars with one
      # expiry would be the second copy this file's comments exist to
      # delete.
      #
      # No storage-tier claim on purpose: whether the bytes went into the
      # database or a shortcut stayed behind depends on the threshold
      # setting (`Attachments#add_file`), and a message that has to
      # explain three tiers is a worse acknowledgement than one that
      # names the file. The CONTEXT column is where the tier is visible.
      def self.attached_file(filename : String, title : String) : String
        %(attached "#{filename}" to "#{title}")
      end

      # Plan 418 slice 1b (frames 1b-2 to 1b-4): an SVG attached, and
      # what happened to the local pictures it names.
      def self.attached_with_pictures(filename : String, count : Int32, title : String) : String
        %(attached "#{filename}" and #{pictures(count)} to "#{title}")
      end

      def self.svg_pictures_not_copied(filename : String, count : Int32) : String
        %(attached "#{filename}"; #{pictures(count)} not copied)
      end

      # burl-ff's break pass of 94df1db8. F1: the SVG names files that
      # exist and that burl will not copy (not a picture by their bytes,
      # or a system file).
      def self.svg_pictures_refused(filename : String, count : Int32) : String
        %(attached "#{filename}"; #{count == 1 ? "1 file it names is" : "#{count} files it names are"} not a picture burl copies)
      end

      # F2: Copy finished with rows that failed; the offer stays open
      # over them, each saying why.
      def self.svg_pictures_some_failed(filename : String, copied : Int32, failed : Int32) : String
        %(attached "#{filename}" and #{pictures(copied)}; #{pictures(failed)} could not be copied)
      end

      # F4: the pictures were copied, and the SVG's names for them could
      # not be rewritten; the SVG is as it was.
      def self.svg_names_not_rewritten(filename : String, reason : String) : String
        %(copied the pictures; "#{filename}" still names the originals: #{reason})
      end

      def self.svg_pictures_not_found(filename : String, count : Int32) : String
        %(attached "#{filename}"; its #{count} local #{count == 1 ? "picture was" : "pictures were"} not found)
      end

      # The offer panel's first button (1b-1, 1b-5).
      def self.copy_pictures_label(count : Int32) : String
        "Copy #{pictures(count)}"
      end

      private def self.pictures(count : Int32) : String
        count == 1 ? "1 picture" : "#{count} pictures"
      end

      # `archived "Q3 notes"` (#538).
      #
      # The acknowledgement for the archive gesture, and it says nothing
      # about versions -- which is a correction rather than a choice.
      #
      # ## What this method used to say, and why it was false
      #
      # It reported a count: `dropped 12 older versions`, with
      # `no older versions to drop` for the zero case. The reasoning was
      # that `Archive.archive!` ends in `Merkle#squash_note!`, so
      # archiving costs history and a person should be told.
      #
      # Both halves of that are wrong, and the second one is the
      # interesting one. `#squash_note!` deletes
      # `WHERE kind = 'note' AND <this note> AND hash NOT IN reachable`.
      # `Merkle#gc!` deletes `WHERE hash NOT IN reachable` -- **the same
      # CTE with no filter at all** -- and `Database#compact!` calls
      # `gc!`, which `App#save_or_compact!` calls whenever
      # `needs_compaction?`. So the squash's deleted set is a strict
      # subset of what the app already deletes, unasked, on its own
      # schedule. Archiving does not cost a version that was not already
      # going; it only brings one note's collection forward.
      #
      # A count here therefore attributed a loss to the gesture that the
      # gesture does not cause, and it did so **in the one place a
      # person is watching** -- which is worse than silence, because a
      # number shown at the moment of an action reads as that action's
      # price.
      #
      # It is worth keeping the shape of how that error survived: the
      # count was true, the measurement behind it was real, the zero
      # case was reasoned about carefully and ruled on, and a spec
      # asserted both branches and was mutation-verified. Everything
      # downstream of the premise was sound. Nobody read `gc!`.
      def self.archived_note(title : String) : String
        %(archived "#{title}")
      end

      # `note 1 "Welcome" is stored in a form this burl cannot read`, while
      # that note is selected and its stored object does not parse (plan
      # 280, lane-openbad; frame A on REVIEW note 989). The sentence is the
      # backend's, so the footer says exactly what `burl-backend stats` and
      # burl-mcp say (lane-unreadname).
      def self.unreadable_note(id : Int64, title : String) : String
        Burl::Merkle.unreadable_note_sentence(id, title)
      end

      # `un-archived "Q3 notes"` (#538).
      #
      # What an undo of the archive gesture says, and it claims nothing
      # about what could not be restored -- because everything still
      # reachable is restored, exactly as a delete's undo restores it.
      # See `.archived_note` above for why the earlier
      # `12 older versions stay dropped` was false.
      def self.un_archived_note(title : String) : String
        %(un-archived "#{title}")
      end

      # Plan 285, BUG TREEJUMP (REVIEW note 1505, Paul 2026-11-18): another
      # writer moved the note you have selected under a collapsed parent, so
      # the parent opened; and the note you have selected was deleted, so
      # the nearest surviving one is selected (or none is, when nothing near
      # it survived).
      def self.tree_opened_for_move(parent : String, title : String) : String
        %(opened "#{parent}": "#{title}" was moved there elsewhere)
      end

      def self.tree_selection_deleted(title : String, now : String?) : String
        now ? %("#{title}" was deleted elsewhere; selected "#{now}") : %("#{title}" was deleted elsewhere)
      end

      # Apply's merge deleted the note you had open (plan 285, N3).
      def self.apply_note_deleted(title : String, now : String?) : String
        now ? %("#{title}" was deleted by the merge; opened "#{now}") : %("#{title}" was deleted by the merge)
      end

      # `"slides.pdf" is absent - this copy was exported without
      # attachment bytes` (#333, ADR-0037).
      #
      # The acknowledgement for clicking an attachment whose handle is
      # here and whose bytes are not, on `.write_refused`'s precedent:
      # a gesture the person made and did not get, narrated rather than
      # swallowed. It rides the same `@link_status` expiry as everything
      # else in this zone.
      #
      # **The second clause is the entire point of the message.** The
      # first half alone would read as damage, which is the failure
      # ADR-0037 names -- a stripped file must look light rather than
      # corrupt. Saying *why* turns it into a fact about how this copy
      # was made, and points at the thing to do about it: open the file
      # it was exported from. No content hash: it is the reliable name
      # for these bytes and it is 64 hex characters, which is not a
      # footer, and `burl_attachment_list` reports it for the caller who
      # actually needs it.
      def self.attachment_absent(filename : String) : String
        %("#{filename}" is absent#{SEPARATOR}this copy was exported without attachment bytes)
      end

      # `could not open "talk.pdf" - /home/me/talks/talk.pdf is not there`
      # (#420): a shortcut or linked file whose path on this machine has
      # nothing at it. The path, not just the name, because the path is
      # the thing the person can go and check, and it is the one fact the
      # row does not show.
      def self.attachment_not_there(filename : String, path : String) : String
        %(could not open "#{filename}"#{SEPARATOR}#{path} is not there)
      end

      # `not opening "talk.pdf" - its path was chosen on pauls-mbp:
      # /home/me/.local/bin/talk.pdf` (D2, ADR-0055 section 3): a shortcut
      # a drain brought in, whose path another machine chose. `machine`
      # arrives already through `display_name`.
      def self.attachment_from_elsewhere(filename : String, machine : String, path : String) : String
        %(not opening "#{filename}"#{SEPARATOR}its path was chosen on #{machine}: #{path})
      end

      # `not opening "../x" - its name is not allowed`: an embedded
      # attachment whose stored name is not a single file name, so it is
      # neither written out nor opened.
      def self.attachment_name_not_allowed(filename : String) : String
        %(not opening "#{filename}"#{SEPARATOR}its name is not allowed)
      end

      # `wrote notes-light.burl - 2 attachments left behind - 262.1 KB ->
      # 226.9 KB` (#336, ADR-0037), the acknowledgement for *File >
      # Export without attachments...*.
      #
      # ## Why a measured pair of sizes rather than the report's own
      # "bytes left behind"
      #
      # `Strip::Report` carries two byte totals and ADR-0037 §3 tells
      # every surface to print both, because printing only one makes a
      # stripped export of prose look like it saved everything or one of
      # media look like it saved nothing. That rule is about a *claimed*
      # saving, and this surface can do better than claim one: both
      # files exist by the time this is built, so `was_bytes` and
      # `now_bytes` are two `File.size` results and the reader does the
      # subtraction.
      #
      # That matters because the report's `bytes` -- the *stored* size
      # that did not travel -- is not the saving. #333 measured a 40 KB
      # highly compressible attachment leaving **exactly zero bytes** of
      # file behind: what leaves is a few hundred compressed bytes, and
      # the `files`/`note_files` rows minted in their place cost whole
      # pages. A footer reporting `bytes` would have said "35.2 KB
      # saved" about a file that got no smaller. `262.1 KB -> 262.1 KB`
      # says the true thing and needs no adjective.
      #
      # It also refuses to attribute the difference. Some of it is the
      # `VACUUM` every publication runs, not the strip; a pair of
      # measurements says what the two files weigh and claims nothing
      # about why, which is the only honest thing a footer has room for.
      #
      # `named_bytes` is the report's `raw_bytes`: the original size the
      # handles still name, i.e. how much content this copy can no
      # longer open. It rides in the parenthesis after the count because
      # it qualifies the count -- two attachments, and this is how much
      # of them.
      #
      # ## Field order is priority order
      #
      # `App#draw_footer` truncates this zone to whatever is left of the
      # chips, tail first, and records the truncated string. So the
      # fields are ordered by what survives being cut: that the write
      # happened, then how much is now out of reach, then the sizes. A
      # person who cannot see the tail has still been told the thing
      # they cannot find out any other way.
      #
      # `was_bytes` is nilable for the session that has never been
      # written (`App#db_file_size`'s own type): there is no "before" to
      # measure, and an in-memory database publishing a stripped copy of
      # itself is a real path through this code.
      def self.stripped_export(filename : String, attachments : Int32,
                               named_bytes : Int64, collapsed : Int32, renamed : Int32,
                               was_bytes : Int64?, now_bytes : Int64) : String
        sizes = if before = was_bytes
                  "#{human_size(before)} -> #{human_size(now_bytes)}"
                else
                  human_size(now_bytes)
                end
        fields = ["wrote #{filename}",
                  "#{attachment_count(attachments)} left behind (#{human_size(named_bytes)})",
                  sizes]
        # ADR-0037 §7: byte-identical content under two filenames on one
        # note collapses to a single attachment, because `note_files` is
        # keyed `(note_id, file_id, role)`. Counted rather than refused
        # -- nothing is lost from the source, which still has both rows
        # -- and shown only when it happened, on this app's standing
        # policy that a field saying "0" of something most people never
        # meet is a field that teaches nothing and costs the tail of
        # every other message.
        fields << "#{collapsed} collapsed" if collapsed > 0
        # #418: a note that came out under another note's name for the
        # same bytes. Counted the same way, beside it, and shown only when
        # it happened. Since format v44 (#418-b) each note keeps its own
        # name in `note_files`, so this is 0 unless that breaks again.
        fields << "#{renamed} renamed" if renamed > 0
        fields.join(SEPARATOR)
      end

      # `serving 127.0.0.1:7373 - code 123456 (18s)` (#394, ADR-0034 §6's
      # 2026-09-06 amendment).
      #
      # The file zone again, on `.drag_status`'s own reasoning: this is
      # the ongoing state of the database itself for as long as
      # `Burl::Serve::Host` is listening, not a gesture that narrates
      # itself and fades -- so unlike `.linked_notes`/`.copied_note_ref`
      # it carries **no expiry** in `app_footer.cr`, on `UNREADABLE`'s own
      # "describes a state, not an event" rule. It replaces
      # `.file_details` outright rather than joining it as a fifth field:
      # a database that is reachable from the network right now is a more
      # urgent fact than its size or its note count, and the two would
      # not fit this zone's width together in any case.
      #
      # Nothing here says whether the network can reach the notebook: the
      # address does, and what is not encrypted is on the Serve panel
      # (Paul, REVIEW 2916).
      def self.serving_status(address : String, port : Int32, code : String? = nil,
                              seconds_remaining : Int32? = nil) : String
        line = "serving #{address}:#{port}"
        code && seconds_remaining ? "#{line}#{SEPARATOR}code #{code} (#{seconds_remaining}s)" : line
      end

      # `could not save - another program is writing`,
      # `could not resolve - another program is writing` (#313).
      #
      # The acknowledgement for a write the person asked for and did not
      # get, because another connection had the file: a Ctrl+S, or an
      # answer to a merge conflict. It rides the same `@link_status`
      # expiry as the two above for their reason -- it narrates a gesture
      # that just happened, and there is exactly one such zone -- and it
      # joins `app_attachments.cr`'s `could not attach "x": ...` as the
      # second thing in this app that fails a gesture out loud rather
      # than silently.
      #
      # A verb rather than two strings, because the two callers differ in
      # nothing else and a copy of the second half is what would rot: the
      # cause is one cause and the sentence about it should be one
      # sentence. Deliberately *not* offered to the two autosaves --
      # `App::WRITE_RETRY_FRAMES_MIN` argues why a message they flickered
      # sixty times a second would be worse than the silence they get.
      #
      # "another program is writing" rather than `database is locked`,
      # which is what SQLite calls it: the person did not ask for a
      # database and cannot act on a lock, and what is actually true --
      # somebody else has the file right now, try again -- is the shorter
      # sentence anyway.
      #
      # `hint` is what the person can do about it, added after one more
      # separator: the rename's `press Enter to try again` (Paul,
      # 2026-10-14, plan 285: the field stays open and nothing retries by
      # itself).
      def self.write_refused(verb : String, hint : String? = nil) : String
        sentence = "could not #{verb}#{SEPARATOR}another program is writing"
        hint ? "#{sentence}#{SEPARATOR}#{hint}" : sentence
      end

      # A write refused because it could not be signed (plan 411, ID1-ROOT):
      # identity is on and ssh-agent does not hold the key, or no agent is
      # running. Paul's text, REVIEW 1163 item 4: *"As drawn: not saved:
      # your key is not in ssh-agent - run ssh-add ~/.ssh/burl_ed25519 -
      # your text is kept"*. `key` is the key identity uses, as the person
      # would type it.
      def self.key_not_in_agent(key : String) : String
        "not saved: your key is not in ssh-agent#{SEPARATOR}run ssh-add #{key}#{SEPARATOR}your text is kept"
      end

      def self.no_agent(key : String) : String
        "not saved: no ssh-agent is running#{SEPARATOR}start one, then run ssh-add #{key}#{SEPARATOR}your text is kept"
      end

      # Either of the two above when others can read the key's file (plan
      # 2542, ATREST L3): burl does not sign from such a file and ssh-add
      # does not load one, so chmod is the first fix whether or not an
      # agent runs. Approved by security-coordinator, 2026-12-13.
      def self.key_file_wide(key : String) : String
        "not saved: others can read #{key}#{SEPARATOR}run chmod 600 #{key}#{SEPARATOR}your text is kept"
      end

      # burl-coordinator's ruling on F2, on the pattern of Paul's approved
      # line above; shown to Paul by burl-coordinator.
      AGENT_SILENT = "not saved: ssh-agent did not answer#{SEPARATOR}is a passphrase prompt waiting?#{SEPARATOR}your text is kept"

      # `rename-commit failed - see stderr`: an action raised an error no
      # rescue arm lists, and burl kept running (plan 285, rescue per
      # action). `verb` is the name the action table registered it under,
      # the same name stderr's line and `BURL_UI_ACTION_LOG` carry, so the
      # footer says what to look for. Paul chose these words on note 936
      # (2026-10-30).
      #
      # `cause` replaces `see stderr` when the error can say what went
      # wrong in a person's words: `accept-guidance failed - note 4
      # "Parent" is stored in a form this burl cannot read` (plan 280,
      # lane-unreadactions). stderr still gets its line.
      # A save that failed and will be tried again (plan SAVEKEEPS; Paul,
      # 2026-12-24): the footer's two ends.
      SAVE_FAILED = "not saved"

      def self.save_failed(full : Bool) : String
        cause = full ? "#{SEPARATOR}the disk is full" : ""
        "could not save#{cause}#{SEPARATOR}your text is still here#{SEPARATOR}Ctrl+S tries again"
      end

      def self.action_failed(verb : String, cause : String = "see stderr") : String
        "#{verb} failed#{SEPARATOR}#{cause}"
      end

      # `#note_title_refused!`'s line: a title that held only control
      # characters and spaces (plan 285, BUG NULTITLE).
      TITLE_FOLDS_EMPTY = "a note title must keep some text#{SEPARATOR}that one is only control characters and spaces"

      # The rename's hint for `write_refused`.
      RETRY_WITH_ENTER = "press Enter to try again"

      # `could not attach "shot.png" - "Q3 notes" is read-only` (plan 285,
      # burl-ff's R1): an attach or a drop on a note the editor refuses --
      # archived, or in a file another program holds. It says
      # `read-only`, the word the footer's chip already shows for both
      # (`READ_ONLY`), rather than naming which of the two it is: the chip
      # beside it and the tree's own marking already say that, and the
      # person's question here is only "why did nothing happen".
      def self.attach_refused(filename : String, title : String) : String
        %(could not attach "#{filename}"#{SEPARATOR}"#{title}" is #{READ_ONLY})
      end

      # `could not attach "notes.burl" - it is the notebook open here`: the
      # open notebook offered as an attachment to itself, which
      # `Attachments#add_file` refuses (`Attachments::OpenNotebookError`).
      def self.attach_open_notebook(filename : String) : String
        %(could not attach "#{filename}"#{SEPARATOR}it is the notebook open here)
      end

      # `could not tick a task - "Q3 notes" is read-only` (plan 285): any
      # other write an archived note refuses, in `#attach_refused`'s
      # shape and word, the verb being the gesture the person made.
      def self.archived_refused(verb : String, title : String) : String
        %(could not #{verb}#{SEPARATOR}"#{title}" is #{READ_ONLY})
      end

      # Why a fork's guidance from home cannot be edited (plan 412, F1b),
      # in Paul's words (F1b review, 2026-10-31). Shared by this footer
      # line and the guidance box's own `GUIDANCE_NOT_SAVED_FROM_HOME`.
      GUIDANCE_FROM_HOME_REASON = "it comes from home, #{READ_ONLY} in this fork"

      # `could not edit guidance - it comes from home, read-only in this
      # fork`: the guidance editor refused at its door on a fork's top
      # note, in `#archived_refused`'s shape.
      def self.guidance_from_home_refused : String
        "could not edit guidance#{SEPARATOR}#{GUIDANCE_FROM_HOME_REASON}"
      end

      # `could not create a note - nothing new goes inside the Archive`
      # (Paul, in burl, 2026-10-06: every new note inside the Archive is
      # refused). It names the section rather than the note under the
      # selection, because the rule is about where, and says the way in
      # is the Archive command.
      def self.archive_create_refused : String
        "could not create a note#{SEPARATOR}nothing new goes inside the Archive; use Archive on a note"
      end

      # `not saved: "Q3 notes" was archived - your text is on the clipboard`
      # (plan 285, the coordinator's ruling on burl-ff's blocker, 2026-10-07):
      # the note was archived by another program under unsaved typing, and
      # the typing went to the clipboard rather than into the archived note
      # or nowhere. REMARK_LINE_GONE's shape for the same kind of loss.
      #
      # With `folder`, the text was also written to the recovered folder,
      # and the footer names it (BUG REFUSEDKEEP, note 822): on X11 the
      # clipboard dies with the process, so a person who quits after
      # reading this lost the text. Without it, writing that file failed.
      def self.archived_unsaved(title : String, folder : String? = nil) : String
        gone_unsaved(title, "archived", folder)
      end

      # The same line for a note deleted by another program under an open
      # guidance box (plan 285, GUIDEHIDESTRAND).
      def self.deleted_unsaved(title : String, folder : String? = nil) : String
        gone_unsaved(title, "deleted", folder)
      end

      # `not saved: guidance - it comes from home, read-only in this fork -
      # your text is ...`: a fork's guidance from home, kept rather than
      # dropped when a drop, a link or a switch took the window (plan 285,
      # GUIDEHIDESTRAND). The reason is `#guidance_from_home_refused`'s.
      def self.from_home_unsaved(folder : String? = nil) : String
        %(not saved: guidance#{SEPARATOR}#{GUIDANCE_FROM_HOME_REASON}#{SEPARATOR}#{kept_where(folder)})
      end

      private def self.gone_unsaved(title : String, what : String, folder : String?) : String
        %(not saved: "#{title}" was #{what}#{SEPARATOR}#{kept_where(folder)})
      end

      private def self.kept_where(folder : String?) : String
        folder ? "your text is on the clipboard and in #{folder}" : "your text is on the clipboard"
      end

      # The four states of mockup rev 2's "Footer states" strip, in the
      # order they have to be tested rather than the order they are drawn
      # in:
      #
      #   `writing 4.2 MB...`       a `Database#save` is in flight
      #   `unsaved -- never written` nothing of this database is on disk
      #   `unsaved - autosave in 5s` edits pending, counting down
      #   `saved 14:32`              everything is on disk
      #
      # **The two middle states are not reachable through the app as it
      # stands**, and that is a fact about `Burl::Database`, not an
      # omission here: `.create` writes the file (and its lean tail)
      # before it returns and `.open` refuses a path that does not exist,
      # so every `App` holds a database whose file is already there.
      # `ui.cr` has no third way to construct one. They are built and
      # specced anyway because they are what the empty-state screen (its
      # own item) will show the moment a path-less database exists, and
      # because `on_disk` is genuinely false for the one case that *can*
      # happen today -- the file being deleted out from under a running
      # app.
      #
      # `saved_at` arrives pre-formatted rather than as a `Time` so this
      # module stays a pure string function with no clock in it; `App`
      # owns where the time comes from.
      def self.save_state(writing : Bool, dirty : Bool, on_disk : Bool,
                          size_bytes : Int64?, seconds_to_save : Float64,
                          saved_at : String?) : String
        return "writing #{human_size(size_bytes || 0_i64)}#{ELLIPSIS}" if writing
        return "unsaved#{DASH}never written" unless on_disk
        return "unsaved#{SEPARATOR}autosave in #{countdown(seconds_to_save)}" if dirty
        saved_at ? "saved #{saved_at}" : "saved"
      end

      # The save zone while an export runs off the frame (plan 196 S3,
      # frames S3-1 and S3-6 as Paul ruled them): its name, how many more
      # are queued behind it, and, in front, an earlier export's failure,
      # which stays until this one lands (S3-7). The frames draw "…" and
      # " · "; the footer spells them `ELLIPSIS` and `SEPARATOR`, as its
      # "writing 330.1 KB..." already does for the frame S4-1 drew as "…".
      def self.exporting(name : String, queued : Int32, failed : String? = nil) : String
        running = "exporting #{name}#{ELLIPSIS}"
        running += "#{SEPARATOR}#{queued} queued" if queued > 0
        failed ? "#{failed}#{SEPARATOR}#{running}" : running
      end

      # S3-2: an export landed.
      def self.exported(name : String) : String
        "exported #{name}"
      end

      # A fork was written (plan 412, frame fork-written, marks 1 and 2):
      # the file zone says what and how much, and the save zone says
      # "forked", as an export says "exported".
      def self.fork_written(name : String, notes : Int32, bytes : Int64) : String
        count = notes == 1 ? "1 note" : "#{notes} notes"
        "wrote #{name}#{SEPARATOR}#{count}#{SEPARATOR}#{human_size(bytes)}"
      end

      def self.forked(name : String) : String
        "forked #{name}"
      end

      # S3-3 and P2: an export failed, said with today's sentence.
      def self.export_failed(name : String, message : String?) : String
        "could not write #{name}: #{message}"
      end

      # S3-5 and P3b: a quit asked for while exports are running waits for
      # them, and says so. A switch to another notebook waits the same way
      # (Paul, 2026-10-14: "switching notebooks while an export runs waits,
      # like quit"), and says `switching`.
      def self.export_finishing(name : String, queued : Int32, then verb : String = "quitting") : String
        queue = queued > 0 ? ", #{queued} queued" : ""
        "finishing #{name}#{queue}, then #{verb}#{ELLIPSIS}"
      end

      # A Save As copy written after the exports it waited for, when the
      # window did not switch to it: a later Open or a quit took its switch
      # (burl-3a's W3, the coordinator's ruling and wording).
      def self.copy_saved(name : String) : String
        "saved a copy as #{name}"
      end

      # ...and the same copy failing, worded as the write it was.
      def self.copy_failed(name : String, message : String) : String
        "could not save a copy as #{name}: #{message}"
      end

      # The chip row: the tree-side state and the body-side one, both
      # always shown, exactly one lit -- the mockup draws both in every
      # frame and highlights the active one, which is what makes the pair
      # readable as "these are the two places the keyboard can be"
      # rather than as a label that changes.
      #
      # `active` is whichever chip is lit; when that is `SRC` the
      # tree-side chip falls back to `NAV`, since "the caret is in the
      # body" says nothing about what the tree would be doing.
      def self.chips(active : String) : Array({String, Bool})
        tree_side = active == SRC ? NAV : active
        [{tree_side, active != SRC}, {SRC, active == SRC}]
      end

      # `4.2 MB`, `812 B`. One decimal from KB up, because the mockup's
      # own example is `4.2 MB` and because a whole-number MB figure
      # would sit unchanged through a hundred saves of a small database.
      def self.human_size(bytes : Int64) : String
        case
        when bytes < KB then "#{bytes} B"
        when bytes < MB then "%.1f KB" % (bytes / KB.to_f)
        when bytes < GB then "%.1f MB" % (bytes / MB.to_f)
        else                 "%.1f GB" % (bytes / GB.to_f)
        end
      end

      # Rounded *up*, so a countdown never shows "0s" for a whole second
      # while the save it is counting down to has not happened yet, and
      # never claims a shorter wait than the one actually remaining.
      def self.countdown(seconds : Float64) : String
        "#{Math.max(seconds, 0.0).ceil.to_i}s"
      end

      def self.note_count(notes : Int64) : String
        notes == 1 ? "1 note" : "#{notes} notes"
      end

      # What a drain the app applied could not take, said after Apply (#376):
      # both sides reordered the same note, and this file's order stood. The
      # CLI's sentence (`burl-backend merge`), with its "note(s)", so the
      # two say one thing (burl-fb, 2026-10-17); the preview already said it
      # as a row before Apply, and this is the after-the-fact half.
      def self.import_reorders_declined(source : String, count : Int32) : String
        "imported #{source}#{SEPARATOR}#{count} note(s) reordered on both sides, this file's order kept"
      end

      # `3 conflicts`, `1 conflict` (#230). `.note_count`'s twin, and
      # written out rather than sharing one pluralise helper for the
      # reason that helper would need a second argument to be worth
      # having: two one-line methods say the whole thing.
      def self.conflict_count(conflicts : Int32) : String
        conflicts == 1 ? "1 conflict" : "#{conflicts} conflicts"
      end

      # What a copy carries beyond its notes, as the tail of a Save As or
      # export hint (#420, #433): `, including 3 open conflicts; 2
      # shortcuts stay on this machine`. Empty when there is neither, so
      # the hint ends at "copies the whole notebook". Counts take a
      # thousands separator: the frames drew 1,248 conflicts.
      def self.copy_carries(conflicts : Int32, shortcuts : Int32) : String
        carried = ""
        if conflicts > 0
          carried += ", including #{conflicts.format} open #{conflicts == 1 ? "conflict" : "conflicts"}"
        end
        if shortcuts > 0
          carried += "; #{shortcuts.format} #{shortcuts == 1 ? "shortcut stays" : "shortcuts stay"} on this machine"
        end
        carried
      end

      # `2 attachments`, `1 attachment` (#336). The third of these, on
      # the reasoning the pair above already settled: a shared
      # pluralise helper would need a second argument to be worth
      # having, and three one-line methods say the whole thing.
      def self.attachment_count(attachments : Int32) : String
        attachments == 1 ? "1 attachment" : "#{attachments} attachments"
      end

      # `text` shortened until it measures no wider than `max_width`,
      # with `..` marking that it was cut.
      #
      # Takes a measuring block rather than a character budget because
      # the UI font is proportional -- the same reason `App#measure_text`
      # exists at all, and the same bug (a flat px-per-character guess)
      # this codebase already had to find by hand once. The block is the
      # caller's `#measure_text`, so what is measured here is what will
      # be drawn there.
      def self.truncate(text : String, max_width : Int32, & : String -> Int32) : String
        return text if yield(text) <= max_width
        n = text.size - 1
        while n > 0
          candidate = "#{text[0, n]}.."
          return candidate if yield(candidate) <= max_width
          n -= 1
        end
        ""
      end

      # `text` whole when it fits `max_width`, otherwise its two ends with
      # ".." between them, as much of each as fits.
      def self.shorten_middle(text : String, max_width : Int32, & : String -> Int32) : String
        return text if yield(text) <= max_width
        shown = ->(kept : Int32) { "#{text[0, kept - kept // 2]}..#{text[text.size - kept // 2, kept // 2]}" }
        fits, over = 1, text.size
        while over - fits > 1
          kept = (fits + over) // 2
          yield(shown.call(kept)) <= max_width ? (fits = kept) : (over = kept)
        end
        shown.call(fits)
      end

      # The first of `rungs` that fits `max_width` **whole**, or `""`
      # when none of them does.
      #
      # For the refusal labels -- `MATRIX_NARROW_LABEL`,
      # `CALENDAR_SMALL_LABEL` -- where `.truncate` above is not merely
      # imperfect but actively wrong (#466). Those two strings exist to
      # say *the pane cannot hold the view, move the divider*, and a
      # truncation of one is not a shorter way of saying it: `Too n..`
      # says nothing about what to do, and a reader cannot tell it from
      # the view having failed to draw -- which is the one reading the
      # label exists to prevent. A message that will not fit whole is
      # better replaced than cut.
      #
      # So the caller supplies the shorter versions itself, longest
      # first, and every rung is a message somebody wrote rather than a
      # prefix of one. `MATRIX_NARROW_LABEL`'s own comment already names
      # the half that has to survive -- "a message that has thrown away
      # the half that said what to do" -- and that is the half a ladder
      # can keep all the way down: `Too narrow`, then `Narrow`, then a
      # mark saying a message is here that will not fit.
      #
      # **`""` rather than a truncation of the last rung** when even the
      # shortest will not fit. Two reasons, and the second is the one
      # that is not a preference: a cut glyph is not a message at all,
      # and the body pane's region is declared at `@body_pane_width`
      # (`app_regions.cr`), so ink wider than the budget is ink outside
      # a declared region -- which fails every render scenario at once
      # rather than merely looking wrong. `.truncate` reaches the same
      # `""` by the same reasoning on a budget nothing fits.
      #
      # Not a flag on `.truncate`, for `.truncate_keeping`'s reason: its
      # other callers hand it one string that genuinely is one thing and
      # would all have to pass the flag saying so, and the fallback here
      # -- draw nothing -- is a different decision from "cut the tail"
      # rather than a parameter of it.
      def self.first_fitting(rungs : Enumerable(String), max_width : Int32,
                             & : String -> Int32) : String
        rungs.each { |rung| return rung if yield(rung) <= max_width }
        ""
      end

      # `text` broken across as many lines of `max_width` as it needs,
      # up to `max_lines`, with everything past the cap folded into the
      # last line and `.truncate`d there.
      #
      # Greedy on whitespace and measured with the caller's own block,
      # for `.truncate`'s reason: the UI font is proportional, so a
      # characters-per-line budget is the flat px-per-character guess
      # this codebase has already had to find by hand once.
      #
      # **This is the file browser's hint wrap, lifted rather than
      # copied** (#197, #200, #378). It had been the one wrapping
      # algorithm in the app and it lived inside `#browse_hint_lines`,
      # private to the panel that needed it; the conflict resolver's
      # refusal (#378) is the second panel with a sentence whose whole
      # job is to be read, and a second greedy wrapper beside the first
      # is precisely the duplicate this module's comments exist to
      # delete. The behaviour is unchanged in both directions — same
      # split, same cap, same `Footer.truncate` on the folded tail — so
      # the file browser's goldens are the regression test for the
      # extraction.
      #
      # The cap matters and is not a safety valve: an unbounded wrap is
      # a message that can eat the list or the three sides it is drawn
      # over. What it costs is that the tail can still be cut, which is
      # invisible in a well-formed array of lines — so both callers
      # report the untruncated string beside the drawn lines and the
      # render harness compares them (`rules.cr`'s hint invariant, and
      # the conflict-refusal one beside it).
      #
      # `break_words: true` breaks a word no line can hold at the edge
      # instead of giving it a line of its own that runs past the panel.
      # Opt-in, for the two panels' refusals: the file browser's hint
      # (plan note 284, slice 4: a refusal's path ran off File > Open's
      # panel) and the conflict panel's (`ConflictRefusal`, plan 284's
      # backlog: an attachment's filename did the same). The default keeps
      # a too-wide word whole on its own line, as its example asserts.
      def self.wrap(text : String, max_width : Int32, max_lines : Int32,
                    break_words : Bool = false, & : String -> Int32) : Array(String)
        wrapped = [] of String
        current = ""
        text.split(' ').each do |word|
          candidate = current.empty? ? word : "#{current} #{word}"
          if current.empty? || yield(candidate) <= max_width
            current = candidate
          else
            wrapped << current
            current = word
          end
          # Only ever a lone word: a candidate with a space in it that did
          # not fit was sent to the next line above.
          while break_words && current.size > 1 && yield(current) > max_width
            cut = 1
            while cut < current.size && yield(current[0, cut + 1]) <= max_width
              cut += 1
            end
            wrapped << current[0, cut]
            current = current[cut..]
          end
        end
        wrapped << current
        return wrapped if wrapped.size <= max_lines

        kept = wrapped[0, max_lines - 1]
        kept << truncate(wrapped[(max_lines - 1)..].join(' '), max_width) { |s| yield s }
        kept
      end

      # `prefix + elastic + suffix` shortened to `max_width` by eating
      # the tail of **`elastic` only**, so the two fixed parts arrive
      # whole or not at all (#343).
      #
      # ## Why this is a second method and not a flag on the first
      #
      # `.truncate` above eats the tail of whatever it is handed, which
      # is right for a row that is one thing -- a note title, a
      # conflict's subject line, a theme's attribution. It is wrong for
      # a row that is a *name plus a fact about it*, because the name is
      # the recoverable half and the fact is not.
      #
      # ADR-0037 SS6 put `absent` at the end of an attachment row and
      # gave this method's behaviour as the reason: "`Footer.truncate`
      # eats the tail of the filename and never the parenthesis, so the
      # word survives every width the 170px column draws at." It does
      # not, it never did, and the claim was never measured.
      # `outline.md (1.2 KB absent)` fits the CONTEXT column and
      # `test-card.png (3.1 KB absent)` does not -- three characters of
      # filename -- so a light copy drew `test-card.png (3.1 KB abse..`
      # and a stripped attachment became indistinguishable from a whole
      # one. That is the exact failure ADR-0037 SS4 exists to prevent: a
      # stripped file has to read as *light*, not as complete and not as
      # corrupt.
      #
      # A flag on `.truncate` was the obvious shape and is the wrong
      # one. Every one of its eleven other call sites hands it a single
      # string with no elastic part in it, and would have to pass the
      # flag saying so; and the fallback below -- what happens when the
      # fixed parts alone do not fit -- is a different decision from
      # "cut the tail", not a parameter of it. `.truncate` is unchanged
      # and untouched, which is also what keeps this ticket off those
      # eleven callers.
      #
      # ## What is sacrificed, and in which order
      #
      # The name, first and as far as it goes: `test-c.. (3.1 KB
      # absent)`. The state is the load-bearing half of the row -- it is
      # the only thing on screen saying the bytes are gone until
      # somebody clicks the row -- and the filename is recoverable, from
      # the footer message on that click and from
      # `burl_attachment_list`. A row that has lost characters off its
      # name still says which *kind* of thing it is; a row that has lost
      # `absent` is a lie.
      #
      # When even `prefix + ".." + suffix` will not fit there is no
      # arrangement that keeps the fixed parts whole, and the honest
      # answer is the old one: fall back to `.truncate` of the whole
      # row. That is a worse row, and it is reached only by a column
      # narrow enough that nothing would have fitted -- but it is
      # reached silently, so a caller that must not degrade this way
      # should compare the result against its own input rather than
      # trust the width.
      def self.truncate_keeping(prefix : String, elastic : String, suffix : String,
                                max_width : Int32, & : String -> Int32) : String
        whole = "#{prefix}#{elastic}#{suffix}"
        return whole if yield(whole) <= max_width
        n = elastic.size - 1
        while n > 0
          candidate = "#{prefix}#{elastic[0, n]}..#{suffix}"
          return candidate if yield(candidate) <= max_width
          n -= 1
        end
        truncate(whole, max_width) { |s| yield s }
      end
    end
  end
end

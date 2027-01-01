require "./app"
require "./conflict_refusal"

module Burl
  module UI
    # Reintegration's two user-facing halves (#149): the verb that drains
    # a published copy back in, and the surface that retires what the
    # drain could not merge.
    #
    # They live in one file because they are one path. `Burl::Import`
    # never blocks a drain on a conflict — a block it cannot merge keeps
    # **mine** and parks theirs in `merge_conflicts` — so "import" and
    # "resolve" are not two features a user chooses between; the second
    # is where the first lands whenever there is anything to decide.
    # `#import_copy!` is what routes between the two outcomes. It was for
    # a long time the *only* caller of `#open_conflicts!`, which is #230:
    # the resolver opened on the frame the conflicted drain landed and
    # never again, so a queue left unanswered outlived the session that
    # made it with nothing able to show it. The system menu's "Resolve
    # conflicts (n)" is the second caller, and the reason the queue is
    # reachable at all a session later.
    #
    # ## Why the resolver shows one conflict at a time
    #
    # The alternative was the obvious two-pane one: a list of conflicts
    # on the left, the selected one's three sides on the right. It loses
    # twice at the sizes this window actually reaches. The window's
    # minimum is 500x300 (`ui.cr`), a list column costs ~180 of those 500
    # horizontally, and what is left has to hold three independent pieces
    # of text side by side — base, mine and theirs are all *lines of a
    # note*, so they are wide and they are the entire content. Truncating
    # them to fit a list nobody is reading while they decide is trading
    # the thing being decided for navigation furniture.
    #
    # One at a time also matches what the queue is. A conflict is not an
    # item in an inventory to be browsed; it is a question with two
    # answers, and the honest surface for a queue of those is the next
    # one, with a count so the size of the job is never hidden.
    @[Part("window")]
    class App
      CONFLICT_MAX_W   = 520
      CONFLICT_MAX_H   = 330
      CONFLICT_MARGIN  =  16
      CONFLICT_PAD     =  10
      CONFLICT_TITLE_H =  26

      private def conflict_border_color : Raylib::Color
        Chrome.border
      end

      CONFLICT_BUTTON_H   = 28
      CONFLICT_BUTTON_GAP =  8
      # Lines of each side shown before the text is cut off. Three,
      # because blocks are lines (#40) and the overwhelmingly common
      # conflict is therefore *one* line per side — three leaves room for
      # a note-scalar row, which renders one `field: value` per field
      # still in question, without letting a pathological one push the
      # buttons off the panel.
      #
      # "Still in question" is narrower than "differing" as of #385, and
      # the cap is what feels it: a row whose fields the drain already
      # settled renders those as one shared context line rather than as
      # a line in each of three sides, so the common two-field row costs
      # 3x1 + 1 rows where it used to cost 3x2. The cap is unchanged
      # because the pathological row it exists for — three or more
      # fields genuinely undecided — is unchanged too.
      CONFLICT_SIDE_LINES = 3
      # Lines the refusal may wrap to before its tail is folded into the
      # last one and truncated (#378).
      #
      # Four, and the number is measured rather than picked. #358's
      # sentence is 163 characters. The panel's text column is 500px
      # wherever the window is wide enough for `CONFLICT_MAX_W`, and
      # `conflict-cycle-refused.png` draws 73 characters of this
      # sentence on its first line there; at `ui.cr`'s 500x300 minimum
      # the column is 448px, i.e. about 65. Three lines at either size,
      # and four leaves one of headroom for a longer refusal without
      # letting an unbounded one reach the buttons — exactly the trade
      # `HINT_MAX_LINES` makes in the file browser.
      CONFLICT_REFUSAL_MAX_LINES = 4

      # A table conflict's muted lines, smaller than the sides, as frames
      # R2, R3a and R4 draw them (review 1034): what a choice does not
      # touch, which other cell of the row is a conflict of its own, and
      # why a row is chosen whole.
      CONFLICT_NOTE_FONT_SIZE = 14
      CONFLICT_NOTE_LINE_H    = 18
      CONFLICT_NOTE_MAX_LINES =  2
      CONFLICT_COLUMNS_DIFFER = "The copies' columns differ, so this row is chosen whole."

      # The muted sentence under a card's three lanes (review 1846, item 1).
      CONFLICT_LANE_NOTE = "Both moved this card. Choosing puts it at the end of that lane; " \
                           "nothing else on the board changes."
      # A card's list marker and checkbox, which the dialog's subject drops
      # to name the card by its words.
      CARD_MARKER = /\A\s*[-*+]\s*\[[ xX]\]\s*/

      # The queue as it was when the panel opened, and which row of it is
      # on screen.
      #
      # A snapshot rather than a query per frame, and that is a
      # correctness choice rather than a performance one: `#pending`
      # resolves three store objects per row, and — more to the point —
      # re-reading it every frame would renumber the list *under the
      # pointer* the moment a resolution lands, so "1 of 3" would become
      # "1 of 2" with a different conflict under the same index and the
      # next click would answer a question the user never read.
      # `#resolve_current!` advances this list explicitly instead.
      @conflicts = [] of Burl::Conflicts::Pending
      @conflict_index = 0

      # Each row's place in the queue as the panel opened, 1-based, by
      # conflict id, and how many there were (plan 280, CONFLICTCOUNT).
      # Answered rows leave `@conflicts`, so its size and an index into it
      # count what is left; the title and the cell note count the drain,
      # "1 of 7", "2 of 7", as Paul expected rather than "1 of 7", "1 of 6".
      @conflict_numbers = {} of Int64 => Int32
      @conflict_total = 0

      # The refusal on screen, as `{conflict id, reason}` (#378).
      #
      # **Keyed by row id rather than cleared on every move**, and that
      # is the whole of why `"conflict-next"`/`"conflict-prev"` needed no
      # edit. A `Conflicts::Refused` is not an event that happened to the
      # session, it is a durable fact about *that row*: theirs files the
      # note under its own descendant, and it still does a minute later.
      # So paging away hides it because the row is not on screen, paging
      # back shows it again because it is still true, and answering the
      # row retires both together. A frame-count expiry — the footer's
      # answer for a gesture that failed — would be the wrong lifetime
      # for something that is either true or gone.
      #
      # One slot rather than a hash: the panel shows one row at a time
      # (see the header), so a second refusal can only be the one you are
      # looking at now.
      @conflict_refusal : Tuple(Int64, String)? = nil

      # ADR-0056 NH-2: what choosing the copy's name would do, for the row
      # it was asked of. One slot for the same reason as the refusal's, and
      # asked once per row rather than every frame: `Conflicts.name_choice`
      # previews S1-2's rename over every note sharing the file.
      @conflict_name_choice : Tuple(Int64, Int64, Burl::Conflicts::NameChoice?)? = nil

      # Drains `path` into the open database — the "Import from a copy..."
      # landing point, in two halves since #434: `#preview_copy!` asks
      # what a drain would do and shows it, `#apply_merge_preview!` is
      # the only thing that writes. Both live in `app_merge_preview.cr`;
      # what stayed here is the reasoning that outlived the split, because
      # it is about this landing point rather than about either half.
      #
      # `flush_body!` first, and gated on the autosaver rather than on
      # `@mode`, for the reason `#open_database!` and
      # `#confirm_browse_destination` both spell out: by the time this
      # runs the mode is `FileBrowser`, so a mode check could never fire
      # and the merge would read a database missing whatever was typed
      # just before the menu opened. Here that would be worse than
      # elsewhere — an unflushed block is a block the merge sees at its
      # *old* text, so mine loses an edit silently and the conflict queue
      # is computed against a state that never existed. It moved to
      # `#preview_copy!` rather than being dropped, and it belongs on the
      # *preview* rather than on the apply: the report a person is shown
      # has to describe the database they are actually editing, or they
      # would be approving a merge computed against a state that never
      # existed — which is the same sentence one step earlier.
      #
      # Three outcomes, three different things to do with the panel:
      #
      #   * **nothing to do** — the copy is already consumed at exactly
      #     this state. Not an error and not phrased as one, but the
      #     browser stays open, because the next move is almost always to
      #     pick a different file out of the list already on screen. This
      #     one is still answered at preview time, before any panel opens:
      #     there is nothing to show a person about a drain that would do
      #     nothing.
      #   * **merged clean** — close everything, land in the tree with
      #     the tree rebuilt.
      #   * **merged with conflicts** — close the browser and open the
      #     resolver on the queue.
      #
      # The last two now happen after an explicit Apply rather than on
      # the click that picked the file, which is #434's whole change:
      # the one surface where a click landed a merge into the file being
      # edited was the only one that applied without showing anything
      # first.
      #
      # `Burl::Import::Refused` is deliberately *not* caught. The
      # caller's broad `rescue` already turns any failure into the
      # panel's hint line, and a refusal is exactly what that line is for
      # — "this is not a copy of this database" is something the user
      # acts on by clicking a different row. It fires from `#preview_copy!`
      # now, which is strictly better: a copy of a different database is
      # refused before anything is written rather than after.

      # Opens the resolver on whatever is queued. Closes straight back to
      # the tree when nothing is — which is not dead code, and is now
      # reached rather than merely anticipated: `"resolve-conflicts"`
      # (#230) can be dispatched by a script with an empty table, and an
      # empty modal is a mode with nothing in it. The menu row itself is
      # not drawn in that case, so a person clicking is never how this
      # arm is taken.
      #
      # It re-reads the table every time rather than trusting
      # `@queued_conflicts`, and the two are answering different
      # questions: that ivar decides whether to *offer* the row, this
      # decides what the panel is *showing*, and only the second may be a
      # list. See the snapshot note above `@conflicts` for why the panel
      # then holds still.
      #
      # `flush_body!` first, and it is `#import_copy!`'s sentence one
      # panel over (#384). Since that ticket a row's `mine` side is read
      # out of `blocks` rather than off `mine_hash`, so the snapshot
      # taken here is only as true as the database is — and an unflushed
      # block is a block this read sees at its *old* text. Without it a
      # person types a line, opens the resolver from the menu, and
      # presses "Take theirs" on a row still showing what the line said
      # before: `#resolve_current!`'s own flush then lands the typed
      # text a moment before theirs is written over it, and the one
      # value nobody ever saw on screen is the one that was discarded.
      #
      # Gated on the autosaver rather than on `@mode` for
      # `#import_copy!`'s reason, which holds identically here: both
      # callers arrive through the system menu, so by the time this runs
      # `@mode` is nowhere near `EditBody` and a mode check could never
      # fire. It is a second flush on the `#import_copy!` path, where it
      # is a no-op the autosaver's own `dirty?` skips, and the first one
      # on the `"resolve-conflicts"` path, which is the one that had no
      # flush at all.
      def open_conflicts! : Nil
        flush_body! if @body_autosaver.dirty?
        @conflicts = @db.pending_conflicts
        @conflict_index = 0
        @conflicts_from_proposals = false
        number_conflicts!
        # Dropped on the way in rather than left to the id match below.
        # The match is what makes paging safe; this is about a *different*
        # queue — a second drain in the same session mints new rows, and a
        # refusal held over from the first would be answering about a row
        # that is not in this snapshot.
        @conflict_refusal = nil
        @conflict_name_choice = nil
        if @conflicts.empty?
          @mode = Mode::Tree
          return
        end
        @mode = Mode::Conflicts
      end

      # Plan 186 slice 9b: the list `#open_conflicts!` reads, for the panel
      # Decorate mode freezes. No flush, since nothing is resolved from a
      # frozen panel, and no mode. True when there is a conflict to show;
      # with none, the panel is frozen as its shell (DM10s).
      def prepare_frozen_conflicts! : Bool
        @conflicts = @db.pending_conflicts
        @conflict_index = 0
        number_conflicts!
        @conflict_refusal = nil
        @conflict_name_choice = nil
        !@conflicts.empty?
      end

      # The row on screen, or nil once the queue is exhausted.
      def current_conflict : Burl::Conflicts::Pending?
        @conflicts[@conflict_index]?
      end

      def conflict_count : Int32
        @conflicts.size
      end

      def conflict_position : Int32
        @conflict_index
      end

      # The queue as the panel opened: every row's place, and the total.
      private def number_conflicts! : Nil
        @conflict_numbers = @conflicts.each_with_index.to_h { |c, i| {c.id, i + 1} }
        @conflict_total = @conflicts.size
      end

      # A row's place in the queue as the panel opened, 1-based.
      private def conflict_number(conflict : Burl::Conflicts::Pending) : Int32
        @conflict_numbers[conflict.id]? || @conflicts.index(conflict).try(&.+(1)) || 0
      end

      # The panel's title: the row on screen's place in the drain's queue,
      # of the drain's total, however many have been answered since.
      def conflict_title : String
        return "" unless conflict = current_conflict
        "Merge conflict #{conflict_number(conflict)} of #{{@conflict_total, @conflicts.size}.max}"
      end

      # Why the row on screen refused a resolution, or nil (#378).
      #
      # Gated on the row rather than on a clock, per `@conflict_refusal`.
      # The id comparison is also what keeps a refusal off the wrong
      # panel: `#resolve_current!` removes the answered row from the
      # snapshot, so the id of a refusal that is somehow still held can
      # never match whatever slid into its index.
      def conflict_refusal : String?
        return nil unless refusal = @conflict_refusal
        return nil unless conflict = current_conflict
        refusal[0] == conflict.id ? refusal[1] : nil
      end

      # The same sentence, wrapped to the panel and capped — what
      # `#draw_conflicts` puts on screen, and what the manifest reports
      # so `rules.cr` can hold the two against each other.
      #
      # Empty when there is no refusal, which is what keeps the harness's
      # invariant off every frame that never had one.
      def conflict_refusal_lines : Array(String)
        reason = conflict_refusal
        return [] of String unless reason
        _, _, w, _ = conflict_panel_bounds
        ConflictRefusal.lines(reason, w - 2 * CONFLICT_PAD, CONFLICT_REFUSAL_MAX_LINES) do |s|
          measure_text(s, MENU_FONT_SIZE)
        end
      end

      # Retires the row on screen and moves to the next.
      #
      # The resolved row is *removed* from the snapshot rather than
      # skipped over, so "n of m" counts what is left rather than what
      # arrived — a queue that says "2 of 5" after three answers is
      # describing history, not work. When the last one goes the panel
      # closes itself: there is nothing for it to show, and leaving an
      # empty modal up to be dismissed is a keystroke charged for
      # nothing.
      #
      # The index deliberately does not move. Removing element *i* slides
      # the next one into *i*, so staying put is what "advance to the
      # next" means here; clamping is only for the case where the one
      # removed was last.
      # `edited_text` is only ever non-nil for `Resolution::Edited`
      # (ADR-0027, #215) -- `app_merge_editor.cr`'s "Confirm" is the one
      # caller that passes it, with the Resolution pane's own buffer
      # text. `Burl::Conflicts.resolve!` is what actually raises if the
      # two disagree (`edited?` true with no text, or vice versa); this
      # method does not re-check that, the same "the backend is the one
      # source of truth for its own invariant" restraint every other
      # `@db` call here already has.
      # MR-PANE (note 1068): Edit... on one item of the proposal pane opens
      # today's merge editor on that row alone; answering it, or cancelling,
      # goes back to the pane rather than to this resolver.
      @conflicts_from_proposals = false

      def edit_proposal_row!(row : Burl::Conflicts::Pending) : Nil
        @conflicts = [row]
        @conflict_index = 0
        @conflict_refusal = nil
        @conflicts_from_proposals = true
        open_merge_editor!
      end

      # Where the merge editor goes back to when it closes.
      def merge_editor_return_mode : Mode
        @conflicts_from_proposals ? Mode::Proposals : Mode::Conflicts
      end

      def resolve_current!(resolution : Burl::Conflicts::Resolution, edited_text : String? = nil) : Nil
        conflict = current_conflict || return
        # `flush_body!` before the write, and gated on the autosaver
        # rather than on `@mode`, for `#import_copy!`'s reason plus one
        # this path has that the drain does not.
        #
        # The reason they share: by the time a resolution is answered the
        # mode is `Conflicts`, so a mode check could never fire, and an
        # unflushed block is a block the resolver writes *beside* at its
        # old text -- mine loses an edit silently, exactly as it would in
        # the merge one method up.
        #
        # The reason only this one has, and why the line is here and not
        # after the write: the reload below flushes too (#240 --
        # `#reload_from_disk!` saves the human's typing before re-reading,
        # which is right for its own caller), and a dirty buffer reaching
        # *that* flush would write the editor's copy of mine straight back
        # over the theirs we just resolved to. Ordering, not politeness.
        #
        # ## The two halves are under two rescues, not one (#313)
        #
        # Both can raise `SQLite3::Exception` -- a resolution is a write
        # and a reload is eight reads, and ADR-0015 puts another writer
        # on this file by design -- and the two failures need opposite
        # answers, which is the whole reason the split is here rather
        # than one `rescue` around the method.
        #
        # **Above the queue line**: nothing landed. The row is still
        # unanswered in `merge_conflicts` and must stay in `@conflicts`,
        # so the panel holds still with the same conflict on it and
        # pressing the button again *is* the retry. Reporting it matters
        # here in a way it does not for the frame's autosaves: this is a
        # deliberate act at a moment the person has already been told
        # something went wrong, and a button that silently does nothing
        # is the worst possible answer to that.
        #
        # **Below it**: the resolution landed and only the *view* of it
        # failed, so the queue bookkeeping has to run anyway -- see
        # `#reload_after_resolution!` for why that one can be left to
        # #311's machinery rather than retried here.
        #
        # ## Three exceptions, two answers, and the split is #378
        #
        # #358 folded `Burl::Conflicts::Error` into the one rescue below
        # on the grounds that a refusal is a resolution that did not
        # land, which is the sentence this branch already answers. True,
        # and it lost the only part worth reading: a tree-cycle row's
        # "Take theirs" is refused with a specific, actionable sentence
        # -- theirs files this note under its own descendant, move that
        # descendant out or keep mine -- and `refuse_write!` renders a
        # fixed string per verb with nowhere to put it. The CLI printed
        # it (`cli.cr`); the app said `could not resolve - another
        # program is writing`, which is not merely terse but *false*.
        #
        # The fix is not a reason parameter on `refuse_write!`. Six call
        # sites use it and five of them rescue `SQLite3::Exception`
        # alone, whose reason is `database is locked` -- a machine
        # string `Footer.write_refused` deliberately does not pass
        # through, because a person did not ask for a database and
        # cannot act on a lock. A reason nobody but this one caller
        # could ever pass is a parameter that exists to be misused. Nor
        # can it be the *footer*, and that is measured rather than
        # assumed: the longest string the acknowledgement zone is known
        # to draw untruncated is 85 characters
        # (`stripped-image-absent.rules`, at 800x450), and the zone is
        # whatever is left between the menu button and the mode chips,
        # so it loses 300px -- of the order of forty characters -- at
        # `ui.cr`'s 500x300 minimum. This sentence is 163, and
        # `Footer.truncate` eats the tail, so the half saying what to do
        # is exactly the half that would not survive.
        #
        # So the two arms answer differently because they *mean*
        # differently:
        #
        #   * `Burl::Conflicts::Refused` -- impossible, not busy. The
        #     row can never take theirs while the tree stands as it
        #     does, so pressing again is not a retry and a message that
        #     expires in 150 frames is describing the wrong lifetime.
        #     It goes on the panel, under the row it is about, and stays
        #     until that row is answered or gone.
        #   * `SQLite3::Exception` and any other `Conflicts::Error` --
        #     busy, or a broken row. Unchanged: the fixed
        #     acknowledgement, because "another program is writing" *is*
        #     the whole of what a person can act on, and `no note
        #     <stable id>` is not a sentence to put in front of anyone.
        #
        # Both arms keep what this branch was always for. Nothing was
        # written, the row stays in `@conflicts`, the panel holds still.
        begin
          flush_body! if @body_autosaver.dirty?
          @db.resolve_conflict!(conflict.id, resolution, edited_text)
        rescue ex : Burl::Conflicts::Refused
          @conflict_refusal = {conflict.id, ex.reason}
          return
        rescue ex : SQLite3::Exception | Burl::Conflicts::Error
          refuse_write!("resolve", cause: ex)
          return
        end
        retract_refusal!("resolve")
        @conflicts.delete_at(@conflict_index)
        # Before the empty check rather than after it, which is half of
        # #240: the refresh used to sit at the bottom of this method, so
        # the *last* answer of a queue -- which is every answer of the
        # overwhelmingly common queue of one -- returned above it and
        # refreshed nothing at all.
        reload_after_resolution!
        if @conflicts.empty?
          if @conflicts_from_proposals
            @mode = Mode::Proposals
            refresh_proposals!
          else
            @mode = Mode::Tree
          end
          return
        end
        @conflict_index = @conflict_index.clamp(0, @conflicts.size - 1)
      end

      # Adopts what the resolution just wrote, without leaving the
      # resolver.
      #
      # `#reset_to!` would land in `Mode::Tree` and throw the panel away
      # mid-queue, which is why this is not simply that. What it used to
      # be instead was a hand-rolled pair of lines -- a fresh `TreeView`,
      # a fresh `EditController` -- and #240 is the list of what that pair
      # did not include. The body pane's four ivars are loaded only by
      # `#reload_body_from_tree!`; `#sync_body_to_selection!` returns
      # early when the selected id has not moved; and a resolution is
      # precisely the event that moves the *text* under a selection that
      # stays put. So "Take theirs" wrote theirs into `blocks`, stamped
      # the row, and left the pane showing mine -- with the CONTEXT
      # column's dangling-link rows (`#refresh_dangling_links!` scans the
      # editor buffer, not the database) stale beside it.
      #
      # This is not a third refresh, and that is the whole argument for
      # the shape of the fix. ADR-0015 already needed this exact one for a
      # *different* writer: `#reload_from_disk!` is documented as "the
      # third thing: same file, same place, new contents", and a
      # resolution is that sentence. Reusing it also picks up four things
      # the hand-rolled version got wrong or was one caller away from
      # getting wrong -- it keeps `@expanded` (`#replace_items` rather
      # than a new `TreeView`, which collapsed the whole outline on every
      # answer), it restores the selection with `#reveal` rather than
      # `#select_item`'s documented no-op on a row buried in a collapsed
      # parent, it declines to rebuild the editor when the caret is in it,
      # and it refreshes an open find or task list.
      #
      # Its early return earns its keep rather than being tolerated:
      # `Resolution::Mine` writes nothing but `merge_conflicts.resolution`,
      # so `Notes#all` compares equal, the reload stops at one comparison,
      # and the undo stack survives an answer that changed no note.
      #
      # `#clear_history!` for `#detect_external_change!`'s reason, which a
      # resolution shares exactly: an undo closure captured before theirs
      # landed replays by writing its captured rows back, so undoing an
      # unrelated rename would quietly take the resolution with it. The
      # old code got that for free by allocating a new `EditController`;
      # it is said out loud here instead, and only when something moved.
      #
      # ## Why the rescue here does nothing but count the frame (#313)
      #
      # This is the second road to `#reload_from_disk!` -- #311
      # consolidated the frame's eight reads into
      # `#refresh_from_database!` and guarded that, and never saw this
      # one -- and the recovery it needs is the recovery #311 already
      # built, reached rather than reimplemented.
      #
      # `#reload_from_disk!` sets `@reload_incomplete` before the first
      # thing it mutates and clears it as its last statement, so a run
      # that raises half-way leaves the flag *set* by itself. That is the
      # whole of what this path has to get right, and #311 explains why:
      # a naive retry would find `fresh` equal to the tree it had already
      # replaced, take the equality guard, return `false`, and report
      # "nothing differed" -- undo history not cleared, panels stale,
      # footer silent. A crash traded for a quieter wrong answer.
      #
      # With the flag set, `#detect_external_change!` refuses its own
      # early return on the very next frame and re-runs the whole reload,
      # `#clear_history!` included (it does that itself, for this same
      # reason and in the same words). So there is nothing for this
      # rescue to retry, nothing for it to undo, and nothing to say to
      # the person: the resolution they asked for *did* land, and the
      # screen catches up 16 ms later. Counting the frame is all that is
      # left, and `#note_torn_read!` is what stops a frame in which the
      # reload and the frame's own reads both failed from counting twice.
      private def reload_after_resolution! : Nil
        @ctl.clear_history! if reload_from_disk!
      rescue SQLite3::Exception
        note_torn_read!
      end

      def conflict_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {CONFLICT_MAX_W, @window_w - 2 * CONFLICT_MARGIN}.min
        h = {CONFLICT_MAX_H, content_h - 2 * CONFLICT_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      # Button `index` out of `count` (0 = keep mine, 1 = take theirs,
      # and -- for a block conflict, ADR-0027/#215 -- 2 = "Edit..."),
      # sharing the panel's bottom strip the way the file browser's pair
      # does. `count` varies with `conflict.scalar?`: a note-scalar row
      # has no block to open a three-way diff on (ADR-0027 says so
      # explicitly), so it keeps the original two-button strip rather
      # than showing a third button that does nothing.
      def conflict_button_bounds(index : Int32, count : Int32 = 2) : Raylib::Rectangle
        x, y, w, h = conflict_panel_bounds
        inner = w - 2 * CONFLICT_PAD
        bw = (inner - (count - 1) * CONFLICT_BUTTON_GAP) // count
        Raylib::Rectangle.new(
          x: (x + CONFLICT_PAD + index * (bw + CONFLICT_BUTTON_GAP)).to_f32,
          y: (y + h - CONFLICT_PAD - CONFLICT_BUTTON_H).to_f32,
          width: bw.to_f32, height: CONFLICT_BUTTON_H.to_f32)
      end

      private def update_conflicts : Nil
        return if dispatch_keys(Keys::Chain::ConflictsCommit) { |row| fire!(row); true }
        # `M` and `T` rather than Enter-for-the-default, because there is
        # no defensible default here. Both answers lose something a
        # person wrote, and a resolver whose Enter key silently picks one
        # is the shape of affordance that gets pressed on the way past.
        dispatch_keys(Keys::Chain::ConflictsKeys) do |row|
          case row.action
          when "conflict-take-theirs"
            next false unless conflict_theirs_takeable?
          when "conflict-edit"
            # `E` for "Edit..." (ADR-0027, #215), gated to a block conflict
            # the same way the button below is -- a note-scalar row has no
            # three-way diff to open, so the key does nothing rather than
            # opening a mode with nothing in it.
            c = current_conflict
            next false if c.nil? || c.scalar? || c.attachment? || c.order? || c.lane
          end
          fire!(row)
          true
        end
      end

      private def draw_conflicts : Nil
        return unless conflict = current_conflict
        x, y, w, h = conflict_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, conflict_border_color)
        record_thin_outline("panel.conflicts.border", x, y, w, h)

        draw_text(conflict_title, x + CONFLICT_PAD, y + 5, MENU_FONT_SIZE, Palette.text)
        draw_hrule(x + 1, y + CONFLICT_TITLE_H, w - 2, conflict_border_color)

        text_w = w - 2 * CONFLICT_PAD
        row = y + CONFLICT_TITLE_H + 6
        # Three subjects since #525, not two. "one block" on a guidance
        # row would send a person looking in the note's body for a line
        # that is not there -- the same misdirection `cli.cr` prints and
        # `burl_conflict_list` emits, in the surface where it is most
        # expensive because the person is about to press a button.
        #
        # **Wording only; the treatment is unchanged and deliberately
        # so.** The tree gutter's guidance mark draws with an alert
        # treatment because unaccepted guidance is a debt of a different
        # kind, and a queued merge decision must not borrow it: two
        # debts that look alike is #510's whole failure, and a person
        # owing an acceptance is not a person owing a merge answer. This
        # line stays `Palette.muted` like its neighbours.
        draw_text(Footer.truncate(conflict_subject(conflict), text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
          x + CONFLICT_PAD, row, MENU_FONT_SIZE, Palette.muted)
        row += ROW_HEIGHT
        # R4: a table row whose copies' columns differ cannot be asked by
        # cell, and the line under the subject says so.
        if conflict.columns_differ
          draw_text(Footer.truncate(CONFLICT_COLUMNS_DIFFER, text_w) { |s| measure_text(s, CONFLICT_NOTE_FONT_SIZE) },
            x + CONFLICT_PAD, row - 4, CONFLICT_NOTE_FONT_SIZE, Palette.muted)
          row += CONFLICT_NOTE_LINE_H + 10
        end

        # A refusal takes the space the three sides had, rather than
        # squeezing in beside them (#378).
        #
        # The arithmetic is why. Between the subject line and the buttons
        # this panel has 238px at 800x450 and 156px at `ui.cr`'s 500x300
        # minimum. Three sides at their *shortest* — one line each, which
        # is what a cycle row renders — cost 22 + 18 apiece, so 120px,
        # leaving 36px at the small size: two lines where the sentence
        # needs three. And a scalar row with more fields in it costs
        # `CONFLICT_SIDE_LINES` per side, i.e. 228px, which overruns the
        # buttons at *both* sizes before a refusal is drawn at all.
        # Keeping the sides means cutting the refusal exactly where it is
        # hardest to read, and the tail it would lose is the half that
        # says what to do.
        #
        # #385 moved those numbers and did not change this argument.
        # Narrowing the sides to the fields still in question takes the
        # ordinary two-field scalar row from 3x(22 + 2x18) = 174px to
        # 3x(22 + 1x18) + 18 = 138px, which is the first time that row
        # has fitted the 156px the 500x300 minimum has; the worst case is
        # 18px *worse* than before (three undecided fields with a context
        # line under them, 246px against 228px), in a corner that
        # overruns either way and that #389 is open for.
        #
        # Giving up the sides costs less than it looks like on this row.
        # `base`, `mine` and `theirs` are the material for *choosing*, and
        # a refusal is the app saying one of the two choices is not
        # available; on a cycle row in particular they read `parent:
        # (unset)` twice and `parent: <32 hex characters>` once, which
        # names no note anybody can go and move. The buttons stay, the
        # subject stays, and the sides come back the moment the row does
        # — page away and back, or answer it. `conflict-cycle-row` and
        # `conflict-cycle-refused` are the two goldens of exactly that
        # pair.
        #
        # This is `#file_browser_chrome_h`'s decision one panel over: a
        # refusal that must be read is given the room by shrinking what
        # it is drawn over, because the other two ways out are clipping
        # it (the bug) or growing the panel past the window.
        refusal = conflict_refusal_lines
        if refusal.empty?
          # The context half of a scalar row, above the question rather
          # than below it (#385).
          #
          # `Burl::Conflicts::Pending` splits a scalar row's fields into
          # the ones the note does not hold theirs' value for -- which
          # the three sides now render, and only those -- and the ones it
          # already does. The second list is a statement of fact, so it
          # gets one muted line naming the fields and no values: the
          # values are on the note, they are theirs', and repeating them
          # three times is exactly the noise this ticket is about.
          #
          # Drawn *before* the sides for a layout reason rather than a
          # reading one. A scalar row's sides can reach
          # `CONFLICT_SIDE_LINES` each and overrun the buttons at the
          # 500x300 minimum already (#389); a context line under them
          # would be the first thing that overrun ate, and a line that
          # disappears exactly when the row is complicated is worse than
          # no line. Above, it costs the sides one row of the space they
          # were already short of and cannot itself vanish.
          #
          # Inside `refusal.empty?` with the sides, on #378's reasoning
          # and not by accident: a refused row gives its whole middle to
          # the sentence, and "icon already matches theirs" is not what
          # somebody who has just been told the move is impossible needs
          # to read.
          unless conflict.settled_fields.empty?
            settled = "already matches theirs: #{conflict.settled_fields.join(", ")}"
            draw_text(Footer.truncate(settled, text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
              x + CONFLICT_PAD, row, MENU_FONT_SIZE, Palette.muted)
            row += ROW_HEIGHT - 4
          end

          if conflict.nothing_to_decide?
            # Every field this row was queued for now holds theirs'
            # value, so there is no question left and three sides would
            # be three empty gutters under three labels. Said in a
            # sentence instead, with what the buttons still do -- the row
            # is real and does have to be retired, which is the one thing
            # a blank panel would not tell anybody.
            draw_text("nothing left to decide - the note already holds theirs",
              x + CONFLICT_PAD, row, MENU_FONT_SIZE, Palette.text)
            row += ROW_HEIGHT - 4
            draw_text("either answer just retires the row.",
              x + CONFLICT_PAD, row, MENU_FONT_SIZE, Palette.muted)
          else
            draw_conflict_sides(conflict, x, row, text_w)
          end
        else
          draw_text(conflict.lane ? "cannot keep it in #{conflict.lane.not_nil!.theirs}" : "cannot take theirs",
            x + CONFLICT_PAD, row, MENU_FONT_SIZE, Palette.muted)
          row += ROW_HEIGHT
          refusal.each do |line|
            draw_text(line, x + CONFLICT_PAD, row, MENU_FONT_SIZE, Palette.text)
            row += ROW_HEIGHT - 4
          end
        end

        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)
        draw_conflict_buttons(conflict)
      end

      # The three sides, and under them, on a light copy's attachment row,
      # why Take theirs is off (ADR-0055, answer 5), as the
      # `conflict-light-copy-bytes-absent` frame draws it.
      private def draw_conflict_sides(conflict : Burl::Conflicts::Pending, x : Int32, row : Int32,
                                      text_w : Int32) : Nil
        row = draw_conflict_side(x, row, text_w, "base", conflict_side_text(conflict, "base"))
        row = draw_conflict_side(x, row, text_w, "mine", conflict_side_text(conflict, "mine"))
        row = draw_conflict_side(x, row, text_w, "theirs", conflict_side_text(conflict, "theirs"))
        conflict_cell_note_lines(conflict).each do |line|
          draw_text(line, x + CONFLICT_PAD, row, CONFLICT_NOTE_FONT_SIZE, Palette.muted)
          row += CONFLICT_NOTE_LINE_H
        end
        return draw_name_choice(conflict, x, row, text_w) if conflict_same_file?(conflict)
        return if conflict_theirs_takeable?
        row += ROW_HEIGHT - 4
        ATTACHMENT_ABSENT_LINES.each do |line|
          draw_text(line, x + CONFLICT_PAD, row, MENU_FONT_SIZE, Palette.text)
          row += ROW_HEIGHT - 4
        end
      end

      # ADR-0056 NH-2, as REVIEW 1538 draws it: the question, then which
      # notes the copy's name reaches and how many links follow it (item 2),
      # or what blocks it (item 3).
      private def draw_name_choice(conflict : Burl::Conflicts::Pending, x : Int32, row : Int32,
                                   text_w : Int32) : Nil
        row += ROW_HEIGHT - 4
        NAME_CHOICE_QUESTION.each do |line|
          draw_text(line, x + CONFLICT_PAD, row, MENU_FONT_SIZE, Palette.text)
          row += ROW_HEIGHT - 4
        end
        row += 6
        refused = conflict_name_choice(conflict).try(&.refused)
        text = refused || name_choice_reach(conflict)
        return unless text
        color = refused ? Palette.text : Palette.muted
        Footer.wrap(text, text_w - CONFLICT_PAD, 2) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |line|
          draw_text(line, x + CONFLICT_PAD, row, MENU_FONT_SIZE, color)
          row += ROW_HEIGHT - 4
        end
      end

      NAME_CHOICE_QUESTION = ["The same file, under another name in the copy.",
                              "Which name should it keep?"]

      # REVIEW 1538 item 2's muted line: the notes the name is shared by,
      # and the links that follow it. nil when there is nothing to say.
      def name_choice_reach(conflict : Burl::Conflicts::Pending) : String?
        choice = conflict_name_choice(conflict) || return nil
        return nil if choice.holders.empty?
        links = case choice.links
                when 0 then ""
                when 1 then ", and 1 link that names it follows"
                else        ", and #{choice.links} links that name it follow"
                end
        "The name you choose is the one in every note that attaches it " \
        "(#{choice.holders.join(", ")})#{links}."
      end

      # The row's name choice, asked once per row.
      # Keyed on the row AND the database's data version (burl-support2,
      # Q2): a holder archived, unarchived or renamed by another program
      # while the panel is up re-asks, so Use is never drawn enabled or
      # disabled off a stale preview. A busy database answers nil for this
      # frame, uncached, rather than raising out of the draw (F1).
      def conflict_name_choice(conflict : Burl::Conflicts::Pending) : Burl::Conflicts::NameChoice?
        cached = @conflict_name_choice
        return cached[2] if cached && cached[0] == conflict.id && cached[1] == @db_data_version
        choice = begin
          Burl::Conflicts.name_choice(@db, conflict)
        rescue SQLite3::Exception
          return nil
        end
        @conflict_name_choice = {conflict.id, @db_data_version, choice}
        choice
      end

      # The dialog's subject: the note, then what kind of thing is asked
      # about. A table cell is named by its row's first cell and its
      # column (R2).
      def conflict_subject(conflict : Burl::Conflicts::Pending) : String
        kind =
          if conflict.lane
            "a card in two lanes: #{conflict.theirs_text.sub(CARD_MARKER, "")}"
          elsif conflict.scalar?
            "note fields"
          elsif conflict.order?
            "the order of its lines"
          elsif conflict.attachment?
            "one attachment"
          elsif conflict.guidance?
            "one guidance line"
          elsif cell = conflict.cell
            "one table cell: row #{conflict.row_label || "?"}, #{conflict_column(conflict, cell)}#{conflict_removed_by(conflict)}"
          else
            "one block"
          end
        "#{conflict.note_title || "(untitled)"} - #{kind}"
      end

      # Review 1823: an added row's cell in a column the other side removed
      # says who removed it. Empty for any other cell.
      private def conflict_removed_by(conflict : Burl::Conflicts::Pending) : String
        case conflict.held_side
        when "mine"   then " (a column the copy removed)"
        when "theirs" then " (a column home removed)"
        else               ""
        end
      end

      private def conflict_column(conflict : Burl::Conflicts::Pending, cell : Int32) : String
        conflict.column || "column #{cell + 1}"
      end

      # The muted sentence under a table cell's sides, wrapped to the
      # panel. With another cell of the row still queued, it names that
      # cell and its place in the queue (R3a; U2 for three or more).
      # Otherwise it says what the merge already brought into the row and
      # that choosing changes this cell only (R2; U1 drops a half nobody
      # changed, U4 leaves out a sibling already answered). Empty for any
      # other row.
      def conflict_cell_note_lines(conflict : Burl::Conflicts::Pending) : Array(String)
        if conflict.lane
          _, _, w, _ = conflict_panel_bounds
          return Footer.wrap(CONFLICT_LANE_NOTE, w - 2 * CONFLICT_PAD, CONFLICT_NOTE_MAX_LINES) do |s|
            measure_text(s, CONFLICT_NOTE_FONT_SIZE)
          end
        end
        return [] of String unless cell = conflict.cell
        _, _, w, _ = conflict_panel_bounds
        Footer.wrap(conflict_cell_note(conflict, cell), w - 2 * CONFLICT_PAD, CONFLICT_NOTE_MAX_LINES) do |s|
          measure_text(s, CONFLICT_NOTE_FONT_SIZE)
        end
      end

      private def conflict_cell_note(conflict : Burl::Conflicts::Pending, cell : Int32) : String
        if side = conflict.held_side
          button = side == "mine" ? "Keep mine" : "Take theirs"
          kept = side == "mine" ? conflict.mine_text : conflict.theirs_text
          return "The rest of the row is already in the table, under its own columns. " \
                 "Choosing changes #{conflict_column(conflict, cell)} only: #{button} keeps #{kept} as an extra cell."
        end
        siblings = [] of {String, Int32}
        @conflicts.each do |other|
          next if other.id == conflict.id || other.cell.nil?
          next unless other.import_id == conflict.import_id && other.block_stable_id == conflict.block_stable_id
          siblings << {conflict_column(other, other.cell.not_nil!), conflict_number(other)}
        end
        unless siblings.empty?
          names = english_list(siblings.map(&.[0]))
          places = english_list(siblings.map(&.[1].to_s))
          total = {@conflict_total, @conflicts.size}.max
          if siblings.size == 1
            return "#{names} in this row is conflict #{places} of #{total}, chosen on its own."
          end
          return "#{names} in this row are conflicts #{places} of #{total}, each chosen on its own."
        end
        column = conflict_column(conflict, cell)
        merged = conflict.merged_from_theirs.map { |c| "#{c} from the copy" } +
                 conflict.merged_from_mine.map { |c| "#{c} from here" }
        return "Choosing changes #{column} only." if merged.empty?
        "The rest of the row is already merged: #{merged.join(", ")}. Choosing changes #{column} only."
      end

      # "a", "a and b", "a, b and c".
      private def english_list(items : Array(String)) : String
        return items.join if items.size < 2
        "#{items[0..-2].join(", ")} and #{items.last}"
      end

      # The row's answers, along the panel's foot.
      private def draw_conflict_buttons(conflict : Burl::Conflicts::Pending) : Nil
        # Three buttons for a block conflict, two for a note-scalar one
        # (ADR-0027/#215's "Note-scalar conflicts stay outside this
        # view" -- there is no three-way diff to open on one). The fast
        # path stays reachable either way: this ADR is additive to
        # `Keep mine`/`Take theirs`, not a replacement of them.
        # An attachment row has two as well (ADR-0055): bytes have no
        # three-way text to edit.
        count = conflict.scalar? || conflict.attachment? || conflict.order? || conflict.lane ? 2 : 3
        keep, take_label = conflict_button_labels(conflict)
        @actions["conflict-keep-mine"].call if Raygui.button(conflict_button_bounds(0, count), keep) != 0
        # Disabled while theirs' bytes are absent. `GuiSetState`, not
        # `Raygui.disable`, for `app_todo_context.cr`'s reason, and reset in
        # an `ensure` because the state is raygui's one global.
        takeable = conflict_theirs_takeable?
        take = begin
          Raygui.set_state(Raygui::State::Disabled.value) unless takeable
          Raygui.button(conflict_button_bounds(1, count), take_label)
        ensure
          Raygui.set_state(Raygui::State::Normal.value) unless takeable
        end
        @actions["conflict-take-theirs"].call if takeable && take != 0
        if count == 3
          @actions["conflict-edit"].call if Raygui.button(conflict_button_bounds(2, count), "Edit...") != 0
        end
      end

      # What a light copy's attachment row says under its sides, as the
      # `conflict-light-copy-bytes-absent` frame draws it (ADR-0055).
      ATTACHMENT_ABSENT_LINES = ["Take theirs needs those bytes: rehydrate this notebook",
                                 "from a machine that has them."]

      # Whether Take theirs can apply the current row. An attachment row
      # holding the same bytes on both sides says no (ADR-0056), and so does
      # one whose theirs' bytes did not travel (Paul's answer 5,
      # 2026-11-04); the button is drawn disabled and `T` does nothing.
      def conflict_theirs_takeable? : Bool
        return true unless (c = current_conflict) && c.attachment?
        if conflict_same_file?(c)
          choice = conflict_name_choice(c)
          return !choice.nil? && choice.refused.nil?
        end
        c.attachment_theirs.try(&.present) != false
      end

      # The two answers' labels. A same-file row's are the two names, as
      # REVIEW 1538 draws them (`Keep same-x.txt`, `Use same-y.txt`).
      def conflict_button_labels(conflict : Burl::Conflicts::Pending) : {String, String}
        if lane = conflict.lane
          return {lane_button(lane.mine), lane_button(lane.theirs)}
        end
        if conflict_same_file?(conflict)
          {"Keep #{conflict.attachment_mine.not_nil!.filename}", "Use #{conflict.attachment_theirs.not_nil!.filename}"}
        else
          {"Keep mine", "Take theirs"}
        end
      end

      # A lane row's button: the lane the card would stay or go to. A lane
      # whose name is unknown (the import's own copy of the board is no
      # longer kept) leaves the plain label.
      private def lane_button(name : String?) : String
        name ? "Keep in #{name}" : "Keep mine"
      end

      # Whether `conflict` is the same bytes under two names: both sides
      # one digest. Its answers are which name the file keeps (NH-2).
      def conflict_same_file?(conflict : Burl::Conflicts::Pending) : Bool
        return false unless conflict.attachment?
        mine, theirs = conflict.attachment_mine, conflict.attachment_theirs
        !mine.nil? && !theirs.nil? && mine.digest == theirs.digest
      end

      # One side of the current row as the panel draws it. A text row's
      # side is its text; an attachment row's is the file, its size and a
      # short digest -- the digest alone on the base, whose bytes home may
      # never have held -- as the `conflict-same-name-different-bytes`
      # frame draws it. The frame's "…" is `Footer::ELLIPSIS`, as the
      # footer spells every one.
      #
      # The hidden ids of its links and places are left out, as everywhere a
      # line is shown.
      def conflict_side_text(conflict : Burl::Conflicts::Pending, side : String) : String?
        stored_side_text(conflict, side).try { |text| BodyDisplay.strip(text) }
      end

      private def stored_side_text(conflict : Burl::Conflicts::Pending, side : String) : String?
        if lane = conflict.lane
          return case side
          when "base" then lane.base
          when "mine" then lane.mine
          else             lane.theirs
          end
        end
        unless conflict.attachment?
          return case side
          when "base" then conflict.base_text
          when "mine" then conflict.mine_text
          else             conflict.theirs_text
          end
        end
        found = case side
                when "base" then conflict.attachment_base
                when "mine" then conflict.attachment_mine
                else             conflict.attachment_theirs
                end
        return nil unless found
        digest = "#{found.digest[0, 8]}#{Footer::ELLIPSIS}"
        text = found.size ? "#{found.filename}  #{Footer.human_size(found.size.not_nil!)}  #{digest}" : "#{found.filename}  #{digest}"
        found.present ? text : "#{text}  (not in this file)"
      end

      # One labelled side. Returns the y the next side starts at, so the
      # three stack without any caller doing the arithmetic twice.
      #
      # A nil side is drawn as a word rather than left blank, and the two
      # cases mean different things: `base` is absent when the block is
      # new on both sides (no common ancestor to show), `mine` when mine
      # deleted what theirs edited and the engine's deletion-loses-to-edit
      # rule put theirs back. Saying "(none)" for the first and
      # "(deleted)" for the second is the difference between a resolver
      # that explains the row and one that shows a gap.
      private def draw_conflict_side(x : Int32, y : Int32, text_w : Int32,
                                     label : String, text : String?) : Int32
        draw_text(label, x + CONFLICT_PAD, y, MENU_FONT_SIZE, Palette.muted)
        row = y + ROW_HEIGHT - 4
        body = text || (label == "base" ? "(none)" : "(deleted)")
        body.lines.first(CONFLICT_SIDE_LINES).each do |line|
          draw_text(Footer.truncate(line, text_w - CONFLICT_PAD) { |s| measure_text(s, MENU_FONT_SIZE) },
            x + CONFLICT_PAD * 2, row, MENU_FONT_SIZE, Palette.text)
          row += ROW_HEIGHT - 4
        end
        row + 4
      end
    end
  end
end

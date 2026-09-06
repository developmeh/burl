require "./app"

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
    class App
      CONFLICT_MAX_W      = 520
      CONFLICT_MAX_H      = 330
      CONFLICT_MARGIN     =  16
      CONFLICT_PAD        =  10
      CONFLICT_TITLE_H    =  26
      CONFLICT_BORDER     = Raylib::DARKGRAY
      CONFLICT_BUTTON_H   = 28
      CONFLICT_BUTTON_GAP =  8
      # Lines of each side shown before the text is cut off. Three,
      # because blocks are lines (#40) and the overwhelmingly common
      # conflict is therefore *one* line per side — three leaves room for
      # a note-scalar row, which renders one `field: value` per differing
      # field, without letting a pathological one push the buttons off
      # the panel.
      CONFLICT_SIDE_LINES = 3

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

      # Drains `path` into the open database — the "Import from a copy..."
      # landing point.
      #
      # `flush_body!` first, and gated on the autosaver rather than on
      # `@mode`, for the reason `#open_database!` and
      # `#confirm_browse_destination` both spell out: by the time this
      # runs the mode is `FileBrowser`, so a mode check could never fire
      # and the merge would read a database missing whatever was typed
      # just before the menu opened. Here that would be worse than
      # elsewhere — an unflushed block is a block the merge sees at its
      # *old* text, so mine loses an edit silently and the conflict queue
      # is computed against a state that never existed.
      #
      # Three outcomes, three different things to do with the panel:
      #
      #   * **nothing to do** — the copy is already consumed at exactly
      #     this state. Not an error and not phrased as one, but the
      #     browser stays open, because the next move is almost always to
      #     pick a different file out of the list already on screen.
      #   * **merged clean** — close everything, land in the tree with
      #     the tree rebuilt.
      #   * **merged with conflicts** — close the browser and open the
      #     resolver on the queue.
      #
      # `Burl::Import::Refused` is deliberately *not* caught here. The
      # caller's broad `rescue` already turns any failure into the
      # panel's hint line, and a refusal is exactly what that line is for
      # — "this is not a copy of this database" is something the user
      # acts on by clicking a different row.
      def import_copy!(path : String) : Nil
        flush_body! if @body_autosaver.dirty?
        result = @db.import_from!(path)

        if result.nothing_to_do
          @browse_error = result.detail || "nothing to import: already drained"
          return
        end

        # The whole tree may have moved: the drain creates, deletes,
        # renames and reparents. `#reset_to!` against the *same* database
        # is the existing way to say "everything derived from this file
        # is stale" — it rebuilds the tree view, drops the find results
        # and the task list, and lands in `Mode::Tree`.
        close_file_browser!
        reset_to!(Notes.new(@db.db), @db)
        open_conflicts! if result.conflict_count > 0
      end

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
      def open_conflicts! : Nil
        @conflicts = @db.pending_conflicts
        @conflict_index = 0
        if @conflicts.empty?
          @mode = Mode::Tree
          return
        end
        @mode = Mode::Conflicts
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
        # `Burl::Conflicts::Error` joins `SQLite3::Exception` here
        # because it lands in exactly the same place (#358): a
        # tree-cycle row's "Take theirs" is *refused* -- theirs files the
        # note under one of its own descendants and no tree can hold
        # that -- and a refusal is a resolution that did not land, which
        # is the sentence this branch already exists to answer. Nothing
        # was written, the row stays queued, the panel holds still. What
        # is lost is the refusal's own sentence, which `refuse_write!`
        # has nowhere to put; the footer's acknowledgement zone carrying
        # a reason is its own piece of work.
        begin
          flush_body! if @body_autosaver.dirty?
          @db.resolve_conflict!(conflict.id, resolution, edited_text)
        rescue SQLite3::Exception | Burl::Conflicts::Error
          refuse_write!("resolve")
          return
        end
        @conflicts.delete_at(@conflict_index)
        # Before the empty check rather than after it, which is half of
        # #240: the refresh used to sit at the bottom of this method, so
        # the *last* answer of a queue -- which is every answer of the
        # overwhelmingly common queue of one -- returned above it and
        # refreshed nothing at all.
        reload_after_resolution!
        if @conflicts.empty?
          @mode = Mode::Tree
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
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["escape"].call
          return
        end
        @actions["conflict-prev"].call if Raylib::KeyboardKey::Left.pressed? ||
                                          Raylib::KeyboardKey::Up.pressed?
        @actions["conflict-next"].call if Raylib::KeyboardKey::Right.pressed? ||
                                          Raylib::KeyboardKey::Down.pressed?
        # `M` and `T` rather than Enter-for-the-default, because there is
        # no defensible default here. Both answers lose something a
        # person wrote, and a resolver whose Enter key silently picks one
        # is the shape of affordance that gets pressed on the way past.
        @actions["conflict-keep-mine"].call if Raylib::KeyboardKey::M.pressed?
        @actions["conflict-take-theirs"].call if Raylib::KeyboardKey::T.pressed?
        # `E` for "Edit..." (ADR-0027, #215), gated to a block conflict
        # the same way the button below is -- a note-scalar row has no
        # three-way diff to open, so the key does nothing rather than
        # opening a mode with nothing in it.
        if Raylib::KeyboardKey::E.pressed? && (c = current_conflict) && !c.scalar?
          @actions["conflict-edit"].call
        end
      end

      private def draw_conflicts : Nil
        return unless conflict = current_conflict
        x, y, w, h = conflict_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, CONFLICT_BORDER)

        title = "Merge conflict #{@conflict_index + 1} of #{@conflicts.size}"
        draw_text(title, x + CONFLICT_PAD, y + 5, MENU_FONT_SIZE, Palette.text)
        draw_hrule(x + 1, y + CONFLICT_TITLE_H, w - 2, CONFLICT_BORDER)

        text_w = w - 2 * CONFLICT_PAD
        row = y + CONFLICT_TITLE_H + 6
        subject = conflict.scalar? ? "#{conflict.note_title || "(untitled)"} - note fields" : "#{conflict.note_title || "(untitled)"} - one block"
        draw_text(Footer.truncate(subject, text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
          x + CONFLICT_PAD, row, MENU_FONT_SIZE, Palette.muted)
        row += ROW_HEIGHT

        row = draw_conflict_side(x, row, text_w, "base", conflict.base_text)
        row = draw_conflict_side(x, row, text_w, "mine", conflict.mine_text)
        draw_conflict_side(x, row, text_w, "theirs", conflict.theirs_text)

        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)
        # Three buttons for a block conflict, two for a note-scalar one
        # (ADR-0027/#215's "Note-scalar conflicts stay outside this
        # view" -- there is no three-way diff to open on one). The fast
        # path stays reachable either way: this ADR is additive to
        # `Keep mine`/`Take theirs`, not a replacement of them.
        count = conflict.scalar? ? 2 : 3
        @actions["conflict-keep-mine"].call if Raygui.button(conflict_button_bounds(0, count), "Keep mine") != 0
        @actions["conflict-take-theirs"].call if Raygui.button(conflict_button_bounds(1, count), "Take theirs") != 0
        if count == 3
          @actions["conflict-edit"].call if Raygui.button(conflict_button_bounds(2, count), "Edit...") != 0
        end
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

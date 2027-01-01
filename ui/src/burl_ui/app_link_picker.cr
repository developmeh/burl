require "raylib-cr"
require "./app"
require "./link_picker"

module Burl
  module UI
    # The wikilink dropdown (ticket #41), raylib half: where it sits, how
    # it is driven, and what it draws. The raylib-free half is
    # `link_picker.cr` -- the open-`[[` parser, the candidate ranking and
    # the text an accepted row inserts -- and it is specced against a real
    # `.burl` with no window, exactly the way `find.cr` is.
    #
    # ## Why this is a prerequisite and not a nicety
    #
    # Since #43 a link carries its target's `stable_id`
    # (`[[Text::<32 hex>]]`, ADR-0016 part 2). **Nobody hand-types a
    # 32-character identifier**, so this dropdown is the only thing in
    # burl that can produce a correct bound link while a person is
    # writing. It also retires machinery rather than adding it:
    # `Notes#sync_links!`'s own comment explains that `resync_referrers!`
    # exists because people "mention it, then make it", and the
    # create-on-miss row serves that workflow *at the moment of typing* --
    # the id is known immediately, so the link is never dangling and
    # there is nothing to re-resolve later.
    #
    # ## Why it is not a `Mode`
    #
    # Every other floating surface in this app is one (`Settings`,
    # `ContextMenu`, `FileMenu`, `FileBrowser`), and this one deliberately
    # is not: **the caret does not move**. The query is not a field of its
    # own, it is the text the user is typing into the note, and every
    # keystroke has to keep reaching `@body_editor` while the list is up.
    # A mode would have had to hand `#type_char` (app_body.cr) a second
    # destination that immediately forwarded to the first, and would have
    # told the footer's `#mode_chip` that the caret is somewhere it is
    # not. So the picker is a *sub-state of `Mode::EditBody`*, dispatched
    # from the one `when Mode::EditBody` arm in `App#update`, and
    # `#update_link_picker` handles the four keys it owns and delegates
    # everything else -- typing very much included -- straight to
    # `#update_edit_body`.
    #
    # That also keeps it off the list of ad-hoc overlay input paths
    # ticket #21 warns about: there is exactly one place that decides
    # whether this surface owns a frame's input (`#link_picker_open?`),
    # one that decides whether a click landed on it
    # (`#link_picker_row_at`), and no second copy of either.
    #
    # ## What is shared with `app_find.cr`, and what is not
    #
    # The dropdown is structurally the find panel anchored to the caret,
    # so the two mechanical parts are literally the same code:
    # `#stepped_selection` (clamped Up/Down) and `#each_visible_list_row`
    # (scrollbar update, keep-the-selection-visible, the visible window),
    # both of which live in `app_find.cr` with a comment saying why. What
    # is *not* shared is what a row says and what choosing one does -- a
    # find hit reveals a note in the tree, a picker row rewrites the text
    # under the caret -- and sharing those would have meant a callback per
    # difference and no code saved.
    @[Part("window")]
    class App
      # How long the query must sit still before it is re-run.
      #
      # Find-as-you-type deliberately has no debounce at all
      # (`#refresh_find_results!` says why: the whole feature is the word
      # "as"), and this is the case where that reasoning stops holding.
      # The find panel replaces the outline column and runs one search per
      # keystroke against an otherwise idle frame. This one runs *inside*
      # the body editor's frame -- which #33/#34/#36 have just finished
      # making affordable by memoising the parse, the tokenizer and the
      # text measurement -- and adds two SQL round trips and a second
      # drawn list to it. 120ms is under the ~150ms a keystroke burst
      # spans at a fast typist's rate, so a word typed at speed costs one
      # query instead of five, and it is short enough that the list has
      # settled before a hand can reach the arrow keys.
      #
      # Leading-edge: the *first* change after a quiet period runs
      # immediately and only the burst behind it is coalesced. A trailing
      # debounce would have made the list appear 120ms after `[[` in the
      # one case it matters most -- the moment the user is looking for it.
      LINK_PICKER_DEBOUNCE_SECONDS = 0.12

      # Rows on screen at once. The list floats over the paragraph being
      # written, so every row costs the user a line of their own text;
      # `LinkPicker::DEFAULT_LIMIT` may hand over more than this and the
      # rest are scrolled to.
      LINK_PICKER_VISIBLE_ROWS = 6

      LINK_PICKER_PAD   =   6
      LINK_PICKER_MIN_W = 160
      # Air between the caret's line and the box, so the dropdown does not
      # touch the glyphs it is completing.
      LINK_PICKER_GAP = 2

      private def link_picker_border_color : Raylib::Color
        Chrome.border
      end

      private def link_picker_detail_color : Raylib::Color
        Chrome.hint
      end

      # Is the picker owning this frame's Up/Down/Enter/Escape?
      #
      # Rows, not merely "open": an open picker with nothing to offer
      # (the frame right after `[[`, before a single letter has been
      # typed) must leave Enter alone, or typing `[[` and pressing Return
      # would swallow the newline and do nothing at all.
      def link_picker_open? : Bool
        @link_picker_open && !@link_picker_results.empty?
      end

      # --- state -------------------------------------------------------
      #
      # Declared here rather than in `App#initialize` -- the same shape
      # `app_context_menu.cr` uses, and legal for the same reason: each
      # has a default, so Crystal is not being asked to initialize them
      # indirectly.

      @link_picker_open : Bool = false
      # Which logical line the opener is on, and its column in that line.
      # The pair is the picker's identity: the caret leaving either one
      # closes it, and Escape remembers exactly this pair so that typing
      # on does not reopen what was just dismissed.
      @link_picker_row : Int32 = 0
      @link_picker_start : Int32 = 0
      # The query the current *results* were computed from, and the one
      # seen since that has not been run yet. Two fields rather than one
      # because that difference is the debounce.
      @link_picker_query : String = ""
      @link_picker_pending : String? = nil
      # Stamped from `App#elapsed`, so it is a count of frame time and
      # not a wall clock (#268).
      @link_picker_ran_at : Float64 = 0.0
      @link_picker_results : LinkPicker::Results = LinkPicker::EMPTY
      @link_picker_selected : Int32 = 0
      @link_picker_scroll : RaylibWidgets::Scrollbar = RaylibWidgets::Scrollbar.new
      # `{row, start}` of an opener Escape dismissed. Not a bool: the
      # dismissal is about *that* `[[`, so moving to another one (or
      # deleting and retyping this one) offers the list again.
      @link_picker_dismissed : Tuple(Int32, Int32)? = nil
      # The box as it was last drawn, which is what a click hit-tests
      # against -- the geometry follows the caret and the body scroll
      # offset, and both are settled by `#draw_body_pane` rather than by
      # anything `#update` can read. A click resolves against what the
      # user actually saw, which is last frame's box.
      @link_picker_x : Int32 = 0
      @link_picker_y : Int32 = 0
      @link_picker_w : Int32 = 0
      @link_picker_h : Int32 = 0

      # --- detection ---------------------------------------------------

      # **The one hook in `#update_edit_body`.** Called at the end of
      # every editing frame (and, through `#update_link_picker` below,
      # every frame the list is up): is the caret inside an unclosed
      # `[[`, and what has been typed since it?
      #
      # Everything about *when* the dropdown exists is decided here and
      # nowhere else, which is what keeps the hook a single call. Note
      # that it deliberately reads the caret rather than being told what
      # was typed: undo, redo, a click, an arrow key and a paste all move
      # the caret in or out of an opener, and none of them is a
      # "keystroke" any typing path could have reported.
      def sync_link_picker! : Nil
        # A recipe slot being filled owns `[[` (plan 430 slice 2, frame
        # auto-slot): its list offers the slot's values, notes included.
        if recipe_slot_active?
          close_link_picker!
          return
        end
        # One caret, no selection. A completion has one place to insert,
        # and `TextEditor#insert_text` writes at *every* cursor -- so a
        # multi-caret picker would silently paste the same link into
        # several unrelated places. Ctrl+D's second caret closes it.
        if @body_editor.cursors.size > 1 || @body_editor.selecting?
          close_link_picker!
          return
        end
        cursor = @body_editor.cursor
        unless opening = LinkPicker.opening(@body_editor.line(cursor.row), cursor.col)
          # No opener at all: the dismissal has nothing left to be about,
          # so retyping `[[` in the same place offers the list again.
          @link_picker_dismissed = nil
          close_link_picker!
          return
        end
        here = {cursor.row, opening.start}
        # Escape leaves the literal `[[` typed (dismissing the helper is
        # not undoing the keystroke), which means the caret is still
        # sitting inside an open link -- so without this the very next
        # frame would reopen the list Escape had just closed.
        return if @link_picker_dismissed == here
        if @link_picker_open && @link_picker_row == cursor.row && @link_picker_start == opening.start
          refresh_link_picker!(opening.query)
        else
          open_link_picker!(here, opening.query)
        end
      end

      # A different opener (or the first one): fresh state, and the query
      # runs *now* rather than after the debounce. The first result is
      # the one the user is waiting for; the burst behind it is what the
      # debounce is for.
      private def open_link_picker!(here : Tuple(Int32, Int32), query : String) : Nil
        @link_picker_open = true
        @link_picker_dismissed = nil
        @link_picker_row, @link_picker_start = here
        @link_picker_pending = nil
        @link_picker_scroll = RaylibWidgets::Scrollbar.new
        run_link_picker_query!(query)
      end

      # Every change to the query goes through here, from the one place
      # that can see one (`#sync_link_picker!`) -- the same single
      # committing path `#refresh_find_results!` documents, with a clock
      # in front of it.
      private def refresh_link_picker!(query : String) : Nil
        @link_picker_pending = query unless query == @link_picker_query
        flush_link_picker_query!
      end

      # Runs the pending query if the debounce has elapsed. Called from
      # `#refresh_link_picker!` (the keystroke that made it pending) and
      # again from the top of `#update_link_picker` (the frames after it,
      # where no keystroke arrives but the list still has to catch up).
      #
      # `#elapsed`, not `Raylib.get_time`, and this line is the whole of
      # #268. The two clocks are the same clock in production -- `#elapsed`
      # is `get_frame_time` accumulated -- and they are not the same clock
      # under the render harness, where `BURL_UI_FRAME_TIME` pins the one
      # and cannot reach the other. Read off `get_time` this comparison
      # asks how long the frames before the capture happened to take,
      # which is a question about how busy the machine was, and it does
      # not answer it with a digit in the footer the way #263 did: it
      # answers it with **which rows the picker is showing**. See
      # `App::FRAME_TIME_OVERRIDE`.
      private def flush_link_picker_query! : Nil
        return unless pending = @link_picker_pending
        return if @elapsed - @link_picker_ran_at < LINK_PICKER_DEBOUNCE_SECONDS
        run_link_picker_query!(pending)
      end

      private def run_link_picker_query!(query : String) : Nil
        @link_picker_query = query
        @link_picker_pending = nil
        @link_picker_ran_at = @elapsed
        # `@tree.items` rather than a fresh `Notes#all`: the app already
        # holds every note, refreshed on every structural edit and by
        # `#detect_external_change!`, and a second full read per query
        # would cost more than both SQL round trips together while being
        # no fresher than the tree the same frame is drawing from.
        @link_picker_results = LinkPicker.run(@notes, @tree.items, query)
        # Back to the top on every change, exactly as the find panel
        # does: the previous selection was an index into a list that no
        # longer exists, and keeping the number would land on an
        # unrelated note.
        @link_picker_selected = 0
        @link_picker_scroll.scroll_to(0)
      end

      # The list is the editor's, and goes with it (plan 285 backlog,
      # burl-support2 on UPCRASH): its own hook runs only in editing frames
      # and its host surface draws in every mode, so a list up when a tree
      # click left the editor was drawn over the reading view. Called where
      # the editor is left and at the start of every frame, as
      # `#close_stale_recipe_complete!` is.
      private def close_stale_link_picker! : Nil
        close_link_picker! if @mode != Mode::EditBody # rule:linkpickerleave
      end

      private def close_link_picker! : Nil
        return unless @link_picker_open
        @link_picker_open = false
        @link_picker_pending = nil
        @link_picker_query = ""
        @link_picker_results = LinkPicker::EMPTY
        @link_picker_selected = 0
        @link_picker_w = 0
        @link_picker_h = 0
      end

      # Escape: put the list away and leave the `[[` exactly where it is.
      #
      # Dismissing a helper is not undoing a keystroke -- the two
      # characters are the user's text, and deleting them would make
      # Escape a destructive edit that no other Escape in this app is.
      private def dismiss_link_picker! : Nil
        @link_picker_dismissed = {@link_picker_row, @link_picker_start}
        close_link_picker!
      end

      private def move_link_picker_selection(delta : Int32) : Nil
        return unless @link_picker_open
        # An arrow hands the view back to the selection even when the
        # selection is already at the end it is being pushed against
        # (ticket #75); `Scrollbar#follow` re-arms itself for every case
        # where the index does change.
        @link_picker_scroll.follow!
        @link_picker_selected =
          stepped_selection(@link_picker_selected, delta, @link_picker_results.rows.size)
      end

      # --- input -------------------------------------------------------

      # One frame with the list up. Four keys are the picker's; everything
      # else is still the body editor's, which is why this ends by
      # calling straight into it rather than reimplementing any part of
      # it.
      #
      # Each of the four returns instead of falling through, and that is
      # not tidiness: Enter would otherwise also split the line, Up/Down
      # would also move the caret out of the link, and Escape would also
      # flush the note and hand the keyboard back to the tree. A key this
      # surface consumes has to be consumed.
      #
      # Nothing is lost by returning early on a frame that also had
      # characters queued -- raylib holds typed characters until someone
      # drains them, so they arrive on the next frame instead.
      private def update_link_picker : Nil
        flush_link_picker_query!

        # One arm, each key ending the frame. The arrows repeat (ticket
        # #32): a list is the case where a missing repeat is most obvious
        # -- holding Down on a dropdown that moves one row and stops reads
        # as the app having ignored the key. Down before Up so a keyboard
        # reporting both in one frame does something rather than nothing.
        return if dispatch_keys(Keys::Chain::LinkPickerCommit) { |row| fire!(row); true }
        # A click on a row chooses it. Handled here rather than in
        # `App#handle_click` because this surface floats *inside* the
        # body pane: by the time that router has decided the press
        # belongs to the body, the editor has already been given it. That
        # is the same occlusion problem ticket #21 records for the
        # context menu, solved by checking the overlay first rather than
        # by adding a second router.
        if Raylib::MouseButton::Left.pressed?
          if index = link_picker_row_at(Raylib.get_mouse_x, Raylib.get_mouse_y)
            @link_picker_selected = index
            as_typed { @actions["link-picker-accept"].call }
            return
          end
        end

        # The wheel, while the pointer is over the box: scroll *this*
        # list and consume the frame. Without the hit test it would be
        # the body's wheel (`#update_edit_body`), which is a strange
        # thing for it to be -- scrolling the text under an open dropdown
        # moves the caret's pixel and so drags the dropdown across the
        # screen, since the box is positioned from `caret_y` every frame.
        #
        # Added with ticket #75 rather than before it because until that
        # ticket the wheel could not have worked here anyway: the draw
        # pass pinned the offset back to the selection on the same frame.
        if (wheel = Raylib.get_mouse_wheel_move) != 0 &&
           link_picker_hit?(Raylib.get_mouse_x, Raylib.get_mouse_y)
          @link_picker_scroll.scroll(-(wheel * 3).to_i)
          return
        end

        update_edit_body
      end

      # Is (`px`, `py`) inside the box at all -- the half of the hit test
      # a wheel needs, which has no row to land on. Against the box as it
      # was last *drawn*, see `@link_picker_x`.
      private def link_picker_hit?(px : Int32, py : Int32) : Bool
        return false if @link_picker_w.zero? || @link_picker_h.zero?
        return false unless px >= @link_picker_x && px < @link_picker_x + @link_picker_w
        py >= @link_picker_y && py < @link_picker_y + @link_picker_h
      end

      # Which row is under (`px`, `py`), or nil for a pixel outside the
      # box.
      private def link_picker_row_at(px : Int32, py : Int32) : Int32?
        return nil unless link_picker_hit?(px, py)
        index = @link_picker_scroll.offset + (py - @link_picker_y - LINK_PICKER_PAD) // ROW_HEIGHT
        return nil unless @link_picker_results.rows[index]?
        index
      end

      # --- accepting ---------------------------------------------------

      # Enter, or a click on a row: replace the half-typed `[[query` with
      # a whole bound link and leave the caret past it.
      def accept_link_picker! : Nil
        return unless @link_picker_open
        return unless row = @link_picker_results.rows[@link_picker_selected]?
        candidate = if ci = row.candidate_index
                      @link_picker_results.candidates[ci]?
                    else
                      create_link_picker_note!
                    end
        return unless candidate
        insert_link_at_caret!(LinkPicker.insertion(candidate))
        close_link_picker!
      end

      # Create-on-miss: the row offered when nothing already carries the
      # typed title.
      #
      # **As a child of the note being written**, which is the one
      # decision here that could reasonably have gone another way. burl's
      # tree is the primary structure, so a new note has to land
      # *somewhere* a person can find it again -- and the note that
      # mentioned it is the most specific true thing known about it at
      # this moment. A root note would be findable but unrelated; a
      # sibling would claim a peer relationship nothing said. The link is
      # bound either way, so nothing about *resolution* depends on this,
      # and moving the note afterwards costs one drag and breaks nothing.
      #
      # The body is flushed first, under the format it was typed in, for
      # the reason `#set_selected_format!` gives for the same call:
      # `Notes#create` runs `resync_referrers!` for the new title, which
      # rewrites the links of every note mentioning it -- and doing that
      # against a stale stored body would resolve links out of text the
      # editor has already moved on from.
      private def create_link_picker_note! : LinkPicker::Candidate?
        return nil unless title = @link_picker_results.create_title
        return nil unless parent_id = @body_note_id
        flush_body! if @body_autosaver.dirty?
        # **Through the controller, not `Notes#create` (#512).** This was
        # the one note creation in burl that `Ctrl+Z` could not touch:
        # it wrote straight to `Notes` and pushed no `Edit`, so a note
        # made by typing `[[New title` was the only one in the app that
        # could not be taken back.
        #
        # It also put a child under the note being edited without the
        # undo stack knowing, which is how #509's narrow capture was
        # found: `notes.parent_id` cascades, so undoing the *parent's*
        # create took this note with it. #509 made that survivable by
        # capturing the subtree; this makes the creation itself
        # reversible, which is the half a capture cannot give.
        #
        # `#create_child_of` rather than `#create_child_of_selected`
        # because the parent here is the note being *written in*, which
        # is not necessarily the row the outline has selected -- and
        # because that method moves the selection, which is exactly what
        # the paragraph below says must not happen.
        return nil unless note = @ctl.create_child_of(parent_id, title)
        # `#create_child_of` re-projects the tree through the
        # controller's own `#refresh`, which is where the
        # `@tree.replace_items` that used to stand here has gone -- and
        # which also fires `on_notes_changed`, so the saved-view band is
        # rebuilt too. This path never notified it before.
        #
        # Deliberately still no `reveal`: the selection belongs to the
        # note being written, and yanking the outline to a note the user
        # has not finished linking to yet would move the body pane out
        # from under the caret.
        @tail_autosaver.edited
        # `archived: false` is a fact, not a default: this note was created
        # by the picker a moment ago and `Notes#create` cannot produce an
        # archived one. Archiving is a transition a person or the MCP
        # makes later.
        LinkPicker::Candidate.new(id: note.id, title: note.title,
          stable_id: note.stable_id, path: "", archived: false)
      end

      # The text edit itself: delete the opener and everything typed
      # since, insert the bound link.
      #
      # The opener is re-read from the *live* caret rather than taken
      # from `@link_picker_start`, and that is what makes the debounce
      # safe: `@link_picker_query` is by construction allowed to lag the
      # buffer by up to `LINK_PICKER_DEBOUNCE_SECONDS`, and deleting that
      # many characters would leave the last few keystrokes stranded
      # after the link.
      #
      # `#delete_backward` per character rather than a range delete
      # because `TextEditor` has no range API and this is the operation it
      # does have -- at most `2 + LinkPicker::MAX_QUERY` of them, on one
      # cursor, once per accepted link.
      #
      # `#sync_rich_spans!` and `@body_autosaver.edited` are called here
      # rather than being left to `#update_edit_body`'s own before/after
      # compare, because this frame returned before reaching it. Spans are
      # character offsets into the body, so an insertion that did not
      # remap them would silently move every bold run after the caret --
      # the worst failure available in this file.
      private def insert_link_at_caret!(text : String) : Nil
        cursor = @body_editor.cursor
        return unless opening = LinkPicker.opening(@body_editor.line(cursor.row), cursor.col)
        before = body_text
        # **Still two undo entries, and it is #79's defect at range
        # granularity.** The deletions coalesce into one snapshot and
        # `#insert_text` pushes its own, so one gesture undoes to the
        # state between them. `TextEditor#replace_line` fixed the
        # whole-row callers; this is a *range*, and the primitive for it
        # would be a range replace of which `#replace_line` is the
        # whole-row instance. Named on #79 rather than left here.
        opening.size.times { @body_editor.delete_backward }
        @body_editor.insert_text(text)
        after = body_text
        return if after == before
        sync_rich_spans!(before, after)
        @body_autosaver.edited
      end

      # --- drawing -----------------------------------------------------

      # The dropdown, drawn *inside* `#draw`'s body-pane scissor (see the
      # call site in `app_draw.cr`). That is not incidental: the scissor
      # is exactly the "body" rectangle `app_manifest.cr` declares, so a
      # box anchored near the pane's edge is clipped rather than becoming
      # ink outside a declared region -- which would fail every render
      # scenario at once.
      def draw_link_picker : Nil
        rows = @link_picker_results.rows
        return if rows.empty?
        return unless anchor = link_picker_caret_pixel
        caret_x, caret_y = anchor
        visible = {rows.size, LINK_PICKER_VISIBLE_ROWS}.min
        w = link_picker_width(rows)
        h = visible * ROW_HEIGHT + 2 * LINK_PICKER_PAD

        # Below the caret's own line, flipped above it when there is no
        # room -- the same clamp-and-flip `#open_context_menu_at` makes
        # for the tree's context menu, against `content_h` for the same
        # reason (the footer owns the pixels below it).
        y = caret_y + ROW_HEIGHT + LINK_PICKER_GAP
        y = caret_y - h - LINK_PICKER_GAP if y + h > content_h
        y = y.clamp(0, {content_h - h, 0}.max)
        x = caret_x.clamp(@body_pane_x, {@body_pane_x + @body_pane_width - w, @body_pane_x}.max)
        @link_picker_x, @link_picker_y, @link_picker_w, @link_picker_h = x, y, w, h

        # Filled, then outlined: this floats over the user's own
        # paragraph, and a transparent list would be unreadable against
        # the text it covers. `Palette.background` rather than white so it stays
        # the app's own paper colour.
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, link_picker_border_color)

        each_visible_list_row(rows, @link_picker_scroll, y + LINK_PICKER_PAD,
          visible, @link_picker_selected) do |row, i, row_y|
          selected = i == @link_picker_selected
          Raylib.draw_rectangle(x + 1, row_y - 2, w - 2, ROW_HEIGHT, Chrome.selection) if selected
          draw_text(row.text, x + LINK_PICKER_PAD, row_y, @settings.font_size, Chrome.ink)
          # The archived marker (#538), and it is drawn **before** the
          # `next` below rather than beside the path, for two reasons
          # that are both about this exact line.
          #
          # A row whose note is at the root has an empty `detail`, and
          # `next if row.detail.empty?` skips everything after it -- so a
          # marker placed with the path would be missing on precisely the
          # notes whose titles are least qualified by anything else.
          #
          # And it takes room from the path's budget below rather than
          # overlapping it: `fit_path` is given what is left after the
          # title, and a marker that did not subtract itself would be
          # painted over by a long path.
          #
          # A marker on the row and **not** a section header over a group
          # of rows. The picker's own design is "one array, one row grid,
          # one hit test and one selection index", and `candidate_index:
          # nil` already means "the create row" -- a header would need a
          # third meaning for it and arrow navigation would have to learn
          # to skip. A completion popup is a list of identities you move
          # through, not a document you read.
          #
          # `link_picker_detail_color`, the same muted chrome as the path:
          # both are things *about* the candidate rather than the name
          # you are choosing, and the name is the only black text here.
          # **This branch is degradation, not a rule with a witness, and
          # the width fix above is why.** `#link_picker_width` now asks
          # for title + marker + path, so the marker only competes with
          # the path in the sliver of widths where the pane can fit
          # title-plus-path but not title-plus-marker-plus-path. No
          # window size the corpus runs samples that sliver: at 1440x900
          # the popup gets everything (`link-picker-archived-wide` draws
          # marker AND path), and at 800x450 the pane clamps so hard that
          # `link-picker-open` draws no path either -- with no marker
          # anywhere in it. So the two frames cannot isolate the marker's
          # effect on the path, because at the narrow width the path is
          # already gone for a different reason.
          #
          #
          # **And it got smaller because the bug got fixed.** Before
          # `#link_picker_width` counted the marker, this branch fired
          # whenever a row was archived; now it fires only when even the
          # enlarged request cannot be met. A rule shrinking under a fix
          # is the right direction, and is the difference between a
          # branch that is unreachable because it was written for a case
          # that no longer happens and one that is unreachable because
          # nobody looked.
          # Recorded as **unreachable at every width the corpus runs**
          # rather than "untested", which is the stronger and the true
          # statement. Kept rather than deleted because `fit_path`
          # returns `""` for a budget it cannot meet and the row then
          # skips its path -- so this branch is the thing that makes the
          # marker survive a squeeze instead of both being cut. Deleting
          # it would not simplify the code; it would just leave the
          # subtraction unexplained.
          # And when the two compete for a narrow popup, **the marker
          # wins**: it is drawn unconditionally and the path is given
          # what is left. That is a choice, not an accident of ordering.
          # A person cannot opt out of being offered archived notes here,
          # so the label is the one fact they cannot discover any other
          # way; the path is disambiguation they can also get from the
          # tree, and `fit_path` degrades it gracefully to `... /
          # Examples` where a marker would simply be missing.
          #
          # At the default window the popup is too narrow to draw a path
          # at all -- `link-picker-open` and this scenario are both
          # title-only -- so today the subtraction changes nothing
          # visible. It is there for the width where it would.
          marker_w = 0
          if row.archived
            marker = LinkPicker::ARCHIVED_MARKER
            draw_text(marker,
              x + LINK_PICKER_PAD + measure_text(row.text, @settings.font_size) + LINK_PICKER_PAD,
              row_y + (@settings.font_size - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE,
              link_picker_detail_color)
            marker_w = measure_text(marker, MENU_FONT_SIZE) + LINK_PICKER_PAD
          end
          next if row.detail.empty?
          # The tree path, right-aligned and in the chrome font: it is
          # what tells two notes with the same title apart
          # (`Notes#resolve_title` silently picks the lowest rowid, and a
          # dropdown that offered "Notes" twice would be asking the user
          # to guess which).
          #
          # Shortened from the left when it does not fit, rather than
          # dropped: the body pane is the narrowest column in the window,
          # so at the default size a full path almost never fits beside a
          # title, and `... / Examples` is a real disambiguation while
          # nothing at all is not. `LinkPicker.fit_path` owns that rule
          # and is specced; this only has to say how much room is left.
          detail = LinkPicker.fit_path(row.detail, w - measure_text(row.text, @settings.font_size) -
                                                   marker_w -
                                                   3 * LINK_PICKER_PAD) { |t| measure_text(t, MENU_FONT_SIZE) }
          next if detail.empty?
          draw_text(detail, x + w - LINK_PICKER_PAD - measure_text(detail, MENU_FONT_SIZE),
            row_y + (@settings.font_size - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE,
            link_picker_detail_color)
        end
      end

      # Wide enough for the widest row it will draw, within the pane.
      # Measured rather than fixed for the reason `#find_chip_bounds`
      # measures its chips: the font is proportional and settable, so no
      # constant is right for two different font sizes.
      #
      # **The archived marker is part of a row's width (#538)**, and
      # leaving it out was a real defect rather than a rounding error:
      # the popup would size itself for title-plus-path, the marker would
      # then take its room out of that budget, and the path would be
      # truncated at widths where the popup could simply have been wider.
      # Asking for the space is what makes the precedence rule in
      # `#draw_link_picker` apply only when the **pane** is too narrow --
      # which is the case it was written for -- instead of whenever a row
      # happens to be archived.
      private def link_picker_width(rows : Array(LinkPicker::Row)) : Int32
        widest = rows.max_of do |row|
          measure_text(row.text, @settings.font_size) +
            (row.archived ? measure_text(LinkPicker::ARCHIVED_MARKER, MENU_FONT_SIZE) + LINK_PICKER_PAD : 0) +
            (row.detail.empty? ? 0 : measure_text(row.detail, MENU_FONT_SIZE) + LINK_PICKER_PAD)
        end
        (widest + 2 * LINK_PICKER_PAD).clamp(LINK_PICKER_MIN_W, {@body_pane_width - 2, LINK_PICKER_MIN_W}.max)
      end

      # Where the caret's glyph cell is on screen, or nil when the caret
      # has been scrolled out of the body pane.
      #
      # The same three calls `#draw_body_pane`'s own caret loop makes --
      # `wrapped_lines`, `visual_index_of`, and `#prefix_width` of the
      # line's prefix, all over the drawn buffer (`#body_layout`), where a
      # bound link's id is hidden -- because a dropdown anchored by any other
      # arithmetic would drift away from the caret it is completing,
      # which is the exact bug this codebase already had to find by hand
      # once for clicks (`App#visual_column_for_pixel`).
      #
      # `#prefix_width` and not a bare `#measure_text` since ticket
      # #155: completing a `[[` on a heading line puts the caret past
      # glyphs drawn in the bold atlas, and a picker anchored on the
      # regular face's width would sit several pixels to the left of the
      # caret it belongs to.
      private def link_picker_caret_pixel : Tuple(Int32, Int32)?
        layout = body_layout
        wrapped = layout.wrapped_lines(@body_wrap)
        cursor = display_pos(@body_editor.cursor)
        return nil unless visual = layout.visual_index_of(cursor, wrapped)
        return nil unless wl = wrapped[visual]?
        # `visual` is a wrapped index; where it is drawn is a visual row,
        # which a card slot above the caret moves (plan 185 S2b).
        rows = body_rows(wrapped)
        row = rows.visual_of(visual)
        screen_row = row - @body_scroll.offset
        return nil if screen_row < 0 || screen_row >= body_visible_rows
        col = (cursor.col - wl.start_col).clamp(0, wl.text.size)
        {body_text_x + prefix_width(wl.text, segment_face_ranges(wl), col),
         rows.y_of(row, @body_scroll.offset, body_text_top)}
      end
    end
  end
end

require "./app_kit"
require "./app"
require "./footer"
require "./footer_surface"
require "./tracing_notice"

module Burl
  module UI
    # The footer bar's raylib half: the geometry every other surface is
    # now defined against (`#content_h`/`#footer_y`), the per-frame
    # decisions about what its three text zones say, and the drawing.
    # Split out of `app.cr`/`app_draw.cr` the way `app_rich_text.cr` was,
    # and for the same reason: state, update and draw here are all about
    # one strip of chrome nothing else owns, scattered across two large
    # files by *kind* rather than kept together as one thing.
    #
    # The raylib-free half already lives elsewhere: `footer.cr` holds the
    # pure string decisions (`Footer.save_state`, `Footer.file_details`,
    # `Footer.chips`, `Footer.truncate`) and is specced without a window.
    # This file is the part that knows what a pixel is, plus the App
    # state those pure functions are fed from.
    #
    # `#content_h` and `#footer_y` live here rather than in `app.cr`
    # because they are the footer's whole geometric weight -- pure
    # functions of `@window_h` and `FOOTER_H`, nothing else -- even
    # though nearly every file reads them (the same way `app.cr` reads
    # `settings_panel_bounds` from `app_settings.cr`: one reopened
    # class).
    #
    # What deliberately stays behind, and where:
    #   - `app.cr` keeps the ivars (`@footer_file_text`, `@saving`,
    #     `@db_file_size`, ...) in `initialize` (Crystal rejects indirect
    #     initialization), keeps `SAVE_ANNOUNCE_FRAMES` beside its only
    #     consumer (`#update`'s announce-then-write save dance), and
    #     keeps the per-frame refresh of `@db_file_size`/`@note_count`
    #     inside `#update` with the rest of the layout recompute.
    #   - `app_file_menu.cr` keeps `#update_file_menu`: the menu the
    #     footer's button opens is the File menu's own concern; the
    #     button here only dispatches `"file-menu"`/`"escape"` by name.
    @[Part("window")]
    class App
      # The footer bar (docs/design/mockups.html rev 2, frame 1): one
      # strip across the bottom of the window carrying the system menu,
      # the file details, the mode chips and the save state.
      #
      # 20px is the mockup's own figure and is kept literally, unlike its
      # 26px rows -- a bar of fixed chrome has no reason to track
      # `ROW_HEIGHT` (which is the *document's* row grid and moves with
      # the font size the settings panel controls), and 20px is what the
      # zones below were laid out against.
      #
      # Every other region in the window is now `#content_h` tall rather
      # than `@window_h` tall, which is the whole geometric weight of
      # this item: the tree, the divider and the body pane all stop at
      # the footer's top edge, and `@visible_rows` counts rows into the
      # smaller space.
      FOOTER_H = 20
      # Chrome, so a fixed size rather than `@settings.font_size` -- the
      # same call `MENU_FONT_SIZE` already makes for the popup menus, and
      # for the same reason: a 20px bar cannot grow with the document's
      # font. Smaller than `MENU_FONT_SIZE` because it has to fit inside
      # 20px rather than 22 and sits next to nothing it needs to match.
      FOOTER_FONT_SIZE = 14

      # The trigger's width, the zone padding and the chip spacing moved
      # with the drawing into `FooterSurface` (#571 slice 2), the only
      # code that read them.

      # --- the footer bar: geometry, then what it says ------------------
      #
      # Geometry first because everything else in the window is defined
      # against it now. `#content_h` is what `@window_h` used to be for
      # every pane and for `@visible_rows`; `#footer_y` is the one line
      # they all stop at.
      #
      # Methods rather than ivars recomputed in `#update`, unlike the
      # rest of the layout: both are pure functions of `@window_h`, so
      # there is nothing to keep in step and no frame in which they can
      # be stale -- including the frames before the first `#update` runs
      # at all, which is where `#run_script` and `#build_actions` (the
      # menu's upward anchor) read them from.

      # The bottom of where *content* is drawn: the window, less the
      # footer, less whatever chrome is reserved above it.
      #
      # Today that chrome is the shader-trust offer (ADR-0023 §5, ticket
      # #124) and nothing else, and `#shader_offer_h` is 0 on every frame
      # the offer is not up -- which is every frame there is.
      #
      # **The reason is not the one this used to give.** It said "every
      # `.burl` that carries no shaders, including all the render
      # goldens", which is true of the fixtures and is not the operative
      # fact. `ShaderFeature::ENABLED` is `false`, so
      # `ShaderInventory.by_name` returns an empty map whatever the file
      # holds, an empty source set digests to nil, and
      # `#shader_offer_visible?` is false for **every** database --
      # including one carrying GLSL. So this stays bit-for-bit the
      # expression it has always been until somebody flips that constant,
      # not until somebody opens a file with a shader in it.
      #
      # The difference is load-bearing, because the old wording told a
      # reader that adding a shader to a fixture would move goldens. It
      # would not, and #516 was filed and deferred on that misreading.
      #
      # Reserving rather than floating is the whole reason this is one
      # subtraction in one method: every pane, the divider, `@visible_rows`
      # and every hit test are already defined against `#content_h`, so
      # nothing is drawn under the strip and nothing has to be described
      # as occluded. See `app_shader_offer.cr`.
      def content_h : Int32
        Math.max(footer_y - shader_offer_h - search_drawer_h - guidance_offer_h - pairing_strip_h, 1)
      end

      # The footer's own top edge, which is a function of the window and
      # `FOOTER_H` alone -- it is pinned to the bottom, so no amount of
      # chrome above it moves it.
      #
      # This used to be defined as `#content_h` and the two used to be
      # the same number. They stopped being the same number when
      # something came to sit between them, and the pair is now the right
      # way round: `#content_h` is derived from this, not this from
      # `#content_h`, because `#shader_offer_h` is positioned against the
      # footer.
      def footer_y : Int32
        Math.max(@window_h - FOOTER_H, 1)
      end

      # The same number, handed to the thing that knows what a floating
      # panel is allowed to do with it (#191, #256).
      #
      # Here rather than in `app_settings.cr` or `app_file_menu.cr`
      # because it is the third pure function of `@window_h` this file
      # already owns, and because the whole point of `Overlay::Budget` is
      # that there is one of it -- a second panel constructing its own
      # from `@window_h` instead of `#content_h` is exactly the drift the
      # paragraph above is about.
      def overlay_budget : Overlay::Budget
        Overlay::Budget.new(content_h)
      end

      # The `☰ menu` trigger's rectangle. One definition, read by
      # `#draw_footer` (which draws the real `Raygui.button` there) and
      # by `#update_file_menu` (which has to know not to treat a press on
      # it as a click-away) -- the same "computed once, not twice" rule
      # `file_browser_bounds` follows.
      def footer_menu_bounds : Tuple(Int32, Int32, Int32, Int32)
        FooterSurface.menu_rect(footer_rect).to_tuple
      end

      def in_footer_menu?(px : Int32, py : Int32) : Bool
        x, y, w, h = footer_menu_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # What a press on the footer can be for: plan 409 slice 4's `changes`
      # chip, plan 369 slice 2's bell, the Proposals link, plan 2052 S4's
      # conflicts chip and plan 411's Sync.
      enum FooterTarget
        Changes
        Bell
        Proposals
        Conflicts
        Sync
        Recipe
        KeptOpen
        KeptNotNow
      end

      # The footer's target under a press, or nil. The editor
      # (`#edit_body_press`), `#footer_target_clicked!` and `#pane_chrome_at`
      # all ask it, so a target cannot be drawn and answered in one view only.
      # Each is absent on a frame that did not draw it.
      private def footer_target_at(px : Int32, py : Int32) : FooterTarget?
        return nil if py < footer_y
        return FooterTarget::Changes if in_footer_changes?(px, py)
        return FooterTarget::Bell if in_footer_bell?(px, py)
        return FooterTarget::Proposals if in_footer_proposals?(px, py)
        return FooterTarget::Conflicts if in_footer_conflicts?(px, py)
        return FooterTarget::Sync if in_footer_sync?(px, py)
        return FooterTarget::Recipe if in_footer_recipe?(px, py)
        return FooterTarget::KeptOpen if in_footer_link?(@footer_open_rect, px, py)
        return FooterTarget::KeptNotNow if in_footer_link?(@footer_not_now_rect, px, py)
        nil
      end

      # What a press on `target` does. `bell_tab` is the tab a press on the
      # bell asks for (`#footer_bell_tab_at`), read where the press landed.
      private def press_footer_target!(target : FooterTarget, bell_tab : BellFace::Tab) : Nil
        case target
        in .changes?      then @actions["toggle-changes"].call
        in .bell?         then bell_footer_click!(bell_tab)
        in .proposals?    then @actions["open-proposals"].call
        in .conflicts?    then @actions["open-conflicts"].call # the Conflicts view (plan 2052 S7)
        in .sync?         then @actions["sync"].call
        in .recipe?       then @actions["open-running-recipe"].call
        in .kept_open?    then kept_open!
        in .kept_not_now? then kept_not_now!
        end
      end

      # The footer's targets, asked before every pane arm in `#handle_click`.
      # True when the press was one of them and has been acted on.
      private def footer_target_clicked!(px : Int32, py : Int32) : Bool
        # Plan 369 slice 2: while the bell's popup is open, a press is its
        # own -- a row, a link, or a click away -- for a scripted `click:` as
        # for the real mouse (`#update_bell`). First, so no pane under the
        # popup takes it.
        if @mode == Mode::Bell
          bell_click(px, py)
        elsif target = footer_target_at(px, py)
          press_footer_target!(target, footer_bell_tab_at(px))
        else
          return false
        end
        true
      end

      # The footer's targets for a view that fills the panes, which takes its
      # own presses: Proposals and a line's conflict card. The block gets the
      # target first, closes the view for one that shows something under it,
      # and answers false for one to leave alone. True when the press was on
      # a target. A view that goes back to the editor leaves it for the target
      # as a press from the editor does.
      private def view_footer_pressed?(px : Int32, py : Int32, & : FooterTarget -> Bool) : Bool
        target = footer_target_at(px, py) || return false
        return true unless yield target
        if @mode == Mode::EditBody
          leave_body_editor_for_footer!(target, px)
        else
          press_footer_target!(target, footer_bell_tab_at(px))
        end
        true
      end

      # `BURL_UI_CLOCK` pins what the `saved HH:MM` indicator prints, the
      # same testability pattern `BURL_UI_SETTINGS`/`SCREENSHOT`/
      # `MANIFEST`/`SCRIPT` already use -- and this one is not optional
      # decoration: a wall clock in a pixel-exact golden would make every
      # committed image expire after a minute. Only the *display* is
      # pinned; whether there is a save to report at all still comes from
      # `Autosaver#last_saved_at`.
      CLOCK_OVERRIDE = ENV["BURL_UI_CLOCK"]?

      private def saved_at_text : String?
        return nil unless at = @tail_autosaver.last_saved_at
        CLOCK_OVERRIDE || at.to_s("%H:%M")
      end

      # How long until the next autosave of either tier -- whichever is
      # nearer, counting only the tiers that actually have something
      # pending. Both count, because both are "work that is not on disk
      # yet" from the user's side of the screen: the short one flushes
      # the editor buffer into SQLite, the long one rebuilds the lean
      # tail (see `Autosaver`'s own comment for the split).
      private def seconds_to_autosave : Float64
        pending = [] of Float64
        pending << @body_autosaver.seconds_until_due if @body_autosaver.dirty?
        pending << @tail_autosaver.seconds_until_due if @tail_autosaver.dirty?
        pending.min? || 0.0
      end

      # Whether the save zone, as `#footer_save_state` last chose it, is
      # a failure (P2), alone or in front of a running export (S3-7).
      # Declared beside its only writer, for `checks.burl-seams`.
      @footer_save_error = false

      def footer_save_error? : Bool
        @footer_save_error
      end

      def footer_save_state : String
        # #563: recorded before any early return, because the manifest
        # reports what this frame *was*, and a frame that took the
        # import-notice branch below is still a frame on a read-only
        # file. See `#record_read_only_drawn!` for why the manifest
        # cannot simply ask.
        record_read_only_drawn!
        # Only the export branch below ever sets it (plan 196 S3-3).
        @footer_save_error = false
        # Open 360 (note 257, R1c): while another process holds the lock,
        # this zone counts the wait instead -- this process is not the
        # one saving. Ahead of everything below, including the newer-file
        # sentence, because nothing below is true while nothing can be
        # written: an edit that failed is ignored silently, as ruled.
        # A notebook replaced on disk says so ahead of everything, the held
        # count included: it lasts until a reopen (`app_replaced.cr`).
        return replaced_save_text if replaced_on_disk?
        # A notebook whose reads failed (`app_damaged.cr`): below a
        # replacement, whose line says to reopen, which is the remedy for
        # both, and above every line below, none of which is true of a file
        # nothing will write to again. In the error ink, as drawn.
        if reason = @db.damaged
          @footer_save_error = true
          return Footer.damaged(reason)
        end
        # Nothing at the notebook's path (Paul, 2026-10-17, the review on BUG
        # A1-A3): below a replacement, which has a file there, and above
        # every `waiting N s`, which would count a wait that may never end.
        # No read-only chip: typing is still accepted, and kept.
        return Footer::NOT_AT_PATH if notebook_away?
        # Below the away line, which says what to do for the one cause a
        # person is likely to meet, and in place of the count: a window
        # whose upgrade failed has stopped waiting.
        if held_elsewhere? && (reason = held_upgrade_failure)
          return held_failure_text(reason)
        end
        return Footer.waiting(held_waiting_seconds) if held_read_only?
        return Footer.waiting(busy_read_seconds) if read_busy?
        # Plan SAVEKEEPS: the save failed, and the text is still here. Ahead of
        # the queue's counts, which would say the changes are only waiting.
        if @save_failure
          @footer_save_error = true
          return Footer::SAVE_FAILED
        end
        # Plan 2623 slice 4 (frames q4-1, q4-2): closing while changes wait.
        if line = queue_close_line
          return line
        end
        # ADR-0074 (frames q7-2, q7-3): changes set aside, or a queue file
        # left beside the notebook, until the next change.
        if line = queue_line
          return line
        end
        # Plan 2623 slice 3 (frames q2-2, q2-3): from 2 s, the changes that
        # wait for the lock, and who holds it.
        if line = queue_count_line
          return line
        end
        # The same drawn state for an autosave another process's lock has
        # refused for TORN_READ_SECONDS_BEFORE_NOTICE (plan 285; the
        # coordinator's ruling (i)): the window keeps drawing and the save
        # keeps retrying, and this is the footer saying why it has not
        # happened. Before the two seconds an ordinary contention stays
        # invisible, as #313 wants.
        # Plan 411 ID1-ROOT, j1-save-refused mark 2: nothing was written,
        # because nothing could be signed. Ahead of `waiting N s`, which a
        # run of refused autosaves would otherwise show: nobody else holds
        # the file, so there is nothing to wait for but ssh-add.
        if sign_refused?
          @footer_save_error = true
          return "not saved"
        end
        if waited = write_waiting_seconds
          return Footer.waiting(waited)
        end
        # An import link this session did not use (#520 S3): refused for
        # naming this machine, or cancelled at the picker. Said in the
        # slot that would otherwise read "unsaved -- never written", and
        # only while the session still has no file -- the moment it has
        # one, the save state is the thing worth knowing again.
        if (notice = link_notice) && @db_file_size.nil?
          return notice
        end
        # Note 203: a guidance write that failed, until one succeeds. The
        # state of the person's own save, so it answers here, in the slot
        # that already says whether their work is on disk.
        return GUIDANCE_NOT_SAVED if guidance_write_failed
        # Plan 308's short-answer field: an answer that did not land,
        # and why, while the text is still in the field (burl-ff's break
        # 2). The same slot, for the same reason as the line above.
        if notice = question_notice_text
          return notice
        end
        # #563: this field's whole job is to say when this file was last
        # written to, and on a read-only file the honest answer is that
        # it will not be -- `saved 14:22` on a file nothing can write to
        # is a sentence that disagrees with itself.
        #
        # **It carries the whole message now, not the word `read-only`.**
        # Paul's first answer was a strip across the top of the window;
        # he reversed it (*"the banner was the wrong choice"*) and put
        # the sentence here instead. So this zone is the only thing a
        # person sees of it, and it says both what is true and what to
        # do -- and, for about a second after a refused edit, what just
        # happened to the gesture they made. See `#read_only_message`.
        return read_only_message if read_only?
        # A newer burl's file this window still writes to, through the
        # write log: the kept sentence, or the flash for a change that
        # cannot be kept (WLOG-8, `#kept_save_text`).
        if kept = kept_save_text
          return kept
        end
        # An export off the frame (plan 196 S3): "exporting ...", then
        # "exported ..." or the failure, until the zone's next message. A
        # save in progress says "writing ..." instead, and the export's
        # text comes back after it (S3-1's caption).
        if !saving? && (export = export_save_text)
          @footer_save_error = export[1]
          return export[0]
        end
        Footer.save_state(
          writing: saving?,
          # A change waiting in the queue is not on disk either (frame q2-1).
          dirty: @body_autosaver.dirty? || @tail_autosaver.dirty? || queue_waiting?,
          # No file, no size: `#update` leaves this nil for a path that
          # isn't there, which is the one signal the app has for "none of
          # this is on disk".
          on_disk: !@db_file_size.nil?,
          size_bytes: @db_file_size,
          seconds_to_save: seconds_to_autosave,
          saved_at: saved_at_text)
      end

      # The file-details zone, which doubles as the transient status line
      # while an operation is in progress (mockup rev 2, frame 5) rather
      # than being a second widget that is empty almost always.
      # The conflict field (#230) rides `Footer.file_details` rather than
      # joining the chain of transient messages above it, which is the
      # whole point: a stranded queue outlives the session that made it,
      # so a notice that expired after 150 frames would be describing it
      # wrongly. `Footer` argues the placement at length.
      def footer_file_details : String
        @recipe_finishing.try(&.line) || recipe_writing_text || drag_status_text || sign_refusal_text || save_failed_text || live_refusal_text || remark_act_hover_text || citation_hover_text || embed_follow_hover_text || sync_hover_text || unreadable_text || queue_last_time_text || held_notice_text || serve_notice_text || serving_status_text || link_status_text || recipe_running_text || sync_running_text || kept_offer_text ||
          spans_unreadable_text || tracing_notice_text || external_change_text || unreadable_note_text || Footer.file_details(
          file_zone_size ? File.basename(@db.path) : nil, file_zone_size, @note_count,
          proposal_footer_text ? 0 : @queued_conflicts, @remarked_lines, seen_footer_text) +
          (proposal_footer_text.try { |t| " · #{t}" } || "")
      end

      # The size the file zone shows: the file's, or while it is not at its
      # path, the last size it had (`#refresh_db_file_size`).
      private def file_zone_size : Int64?
        @db_file_size || (notebook_away? ? @last_db_file_size : nil)
      end

      # The zone is showing a refused write (plan 185, frame R7): the text
      # it shows is the live status, and that status is the last refusal.
      def footer_file_error? : Bool
        shown = footer_file_details
        return true if (sign = sign_refusal_text) && shown == sign
        return true if (failed = save_failed_text) && shown == failed
        return true if (sync_line = sync_hover_text) && shown == sync_line && shown != Footer::SYNC_ANSWER_FIRST
        return true if (note_line = unreadable_note_text) && shown == note_line
        refusal = link_status_refusal || return false
        link_status_text == refusal && shown == refusal
      end

      # The selected note's refusal (plan 280, lane-openbad; Paul,
      # 2026-10-31: "Open it; refuse the note", then frame A of REVIEW
      # note 989): its stored object does not parse, so its guidance is not
      # shown, while its text still draws from its rows.
      #
      # Last in the chain, just ahead of the file line it takes the place
      # of in frame A: every notice and transient status wins its frames
      # and the line comes back after (burl-support's break pass -- ahead
      # of them, it hid the held and serving notices, the pairing code and
      # every status for as long as the note stayed selected). No expiry,
      # on `unreadable_text`'s rule: a state true of the screen while it
      # lasts. It goes when the selection moves off the note, or when a
      # write re-mints the note's object from its rows -- an edit, and also
      # a rename, move, archive, icon or format change, or any change below
      # the note, since its object hashes its children's.
      #
      # Keyed on the note's live hash, not `observed_version`, which stays
      # put for this connection's own writes, so the person's own repairing
      # edit would have left the line up. One indexed lookup a frame, and
      # the parse only when the hash moves.
      @unreadable_note_key : {Int64, String}? = nil
      @unreadable_note_line : String? = nil

      private def unreadable_note_text : String?
        id = @tree.selected_row.try(&.item.id) || return nil
        hash = @db.merkle.hash_of(id) || return nil
        key = {id, hash}
        unless key == @unreadable_note_key
          @unreadable_note_key = key
          reason = @db.merkle.unreadable_note_reason(hash)
          @unreadable_note_line = reason && @notes.find(id).try { |note| Footer.unreadable_note(id, note.title) }
        end
        @unreadable_note_line
      end

      # A refused write, while it is still the live status: ahead of the
      # hover hints in the chain (burl-ff's A1, note 391). After a press the
      # pointer is still on the control, so a hint placed first hid the
      # refusal for its whole lifetime. Behind a drag only: that is the
      # hand, right now.
      private def live_refusal_text : String?
        refusal = link_status_refusal || return nil
        link_status_text == refusal ? refusal : nil
      end

      # `serving 127.0.0.1:7373 - code 123456 (18s)` (#394), for as long
      # as `@serve_host` is up -- whether or not the Serve panel is even
      # open, which is the whole point: closing the panel does not stop
      # the server (`Mode::Serve`'s own comment), so this is the only
      # place left that says a fetch is possible right now.
      #
      # Ahead of `link_status_text`/`external_change_text` in the chain
      # and behind `unreadable_text`, on that method's own ordering rule:
      # this describes a *state* that is true of the screen right now,
      # which outranks a notice about something that already finished,
      # and "I cannot read the file" outranks even that -- a person
      # cannot fetch a database this app cannot itself read. Ahead of a
      # drag it is not: a drag is the user's hand, right now, and nothing
      # here competes with that.
      #
      # No expiry, on `unreadable_text`'s own reasoning: this is a fact
      # about the file for as long as it holds, not an event to be read
      # once and let recede.
      # `code copied`, for a moment after a click on the Serve panel's
      # code or address.
      #
      # **Ahead of `serving_status_text`, and that placement is the whole
      # of it.** Everything else in this chain is ordered by "whose hand
      # is on it", and by that rule a standing state outranks a notice
      # about something that finished -- which is the argument
      # `#serving_status_text` makes for itself. But `@serve_host` is
      # non-nil for the entire life of the server, so a notice behind it
      # would never appear at all: a person clicks the code, nothing
      # changes, and a click that worked is indistinguishable from a
      # click that missed. That is the failure this exists to prevent,
      # so it wins for 150 frames and the serving line comes straight
      # back.
      #
      # Frames rather than wall-clock, on `LINK_STATUS_FRAMES`' own
      # reasoning: it behaves identically under
      # `BURL_UI_SCREENSHOT_FRAMES` and needs no clock override, which
      # is what keeps a golden of this frame reproducible.
      SERVE_NOTICE_FRAMES = 150

      @serve_notice : String? = nil
      @serve_notice_frame = 0

      private def serve_notice!(text : String) : Nil
        @serve_notice = text
        @serve_notice_frame = @frame
        async_changed!
      end

      private def serve_notice_text : String?
        return nil unless text = @serve_notice
        return nil if @frame - @serve_notice_frame >= SERVE_NOTICE_FRAMES
        redraw_at_frame(@serve_notice_frame + SERVE_NOTICE_FRAMES)
        text
      end

      private def serving_status_text : String?
        # The notice that a code was used takes the code's place, and stays
        # after Stop (Paul, REVIEW 3026 item 4, drawing 8).
        notice = code_use_footer
        return notice unless host = @serve_host
        return notice unless address = host.address
        return "#{Footer.serving_status(address.address, address.port)}#{Footer::SEPARATOR}#{notice}" if notice
        # No code, so none in the line (REVIEW 2939).
        return Footer.serving_status(address.address, address.port) unless host.gate.showing?
        # The panel's placeholder, for the panel's reason
        # (`#serve_code_line`): under BURL_UI_CLOCK only, the drawn code
        # and countdown are fixed, and the gate is not asked.
        code, left = if CLOCK_OVERRIDE # rule:servefooterpin
                       {SERVE_PLACEHOLDER_DIGITS, SERVE_PLACEHOLDER_SECONDS}
                     else
                       # Plan 1509 IDLECPU: the countdown turns each wall-clock second.
                       redraw_next_wall_second
                       {host.gate.code, host.gate.seconds_remaining}
                     end
        Footer.serving_status(address.address, address.port, code, left)
      end

      # `changed by another program - cannot read it yet`, once
      # `#detect_external_change!` has failed for long enough that it is
      # no longer describing a save (#311).
      #
      # Second in the chain, behind the drag and ahead of both the link
      # status and the external-change notice, and the split is the one
      # the comments on those two already draw. A drag is a gesture the
      # user's hand is in *right now* and the footer is narrating it live,
      # so it keeps the zone. Everything below is an after-the-fact notice
      # about something that already finished -- and "I cannot read the
      # file" is neither of those: it is a thing that is true of the
      # screen the user is looking at while they are looking at it, which
      # outranks a report about two seconds ago.
      #
      # No expiry, unlike its two neighbours, and that is the same
      # distinction `Footer` draws for the conflict count: those narrate
      # an event and time out because the event recedes, this describes a
      # state and is only true while it lasts. `@torn_read_since` goes
      # back to nil on the first poll that comes back whole, which is
      # what takes it down -- usually a frame or two later, and if it does
      # not, the message is still true.
      #
      # Wall clock rather than a frame count since #351: `Pacer` has
      # dropped an idle window to 15fps by the time a run of torn reads
      # gets going, so the frame threshold this replaced meant two
      # seconds only on paper and eight in the window.
      private def unreadable_text : String?
        return nil unless since = @torn_read_since
        if @elapsed - since < TORN_READ_SECONDS_BEFORE_NOTICE
          # Plan 1509 IDLECPU: it appears on the clock, with nothing else moving.
          redraw_by(since + TORN_READ_SECONDS_BEFORE_NOTICE)
          return nil
        end
        Footer::UNREADABLE
      end

      # --- ticket #42: `linked 3 notes to "Ideas"` ----------------------
      #
      # How long the message stays up, in frames. The same number
      # `EXTERNAL_CHANGE_FRAMES` uses and for the same reasons -- read at
      # a glance, gone before it becomes furniture -- and frames rather
      # than wall-clock so it behaves identically under
      # `BURL_UI_SCREENSHOT_FRAMES` and needs no clock override.
      LINK_STATUS_FRAMES = 150

      # Declared here with defaults rather than in `app.cr`'s
      # `initialize`, on the standing precedent `@drawn_body_links` and
      # the body memos set: this belongs beside the zone that shows it,
      # and neither needs a constructor argument.
      @link_status : String? = nil
      # A message and the same in fewer words, for a footer too narrow for it.
      @link_status_short : {String, String}? = nil

      # A message and how to fit it to a width, for one whose end must not
      # be what a narrow footer cuts.
      @link_status_fit : {String, Proc(Int32, Proc(String, Int32), String)}? = nil

      # `FooterSurface::Host`: the message being shown, fitted.
      def footer_file_fit(details : String, room : Int32, measure : String -> Int32) : String?
        @link_status_fit.try { |(message, fit)| fit.call(room, measure) if message == details }
      end

      # `FooterSurface::Host`: the short form of the message being shown.
      def footer_file_short(details : String) : String?
        @link_status_short.try { |(message, short)| short if message == details }
      end

      @link_status_frame = 0

      # Between the drag status and the external-change notice in the
      # chain, which is the order of "whose hand is on it": a drag is a
      # gesture happening *now*, this is the result of one the user just
      # made, and the external-change notice is somebody else's program.
      private def link_status_text : String?
        return nil unless text = @link_status
        return nil if @frame - @link_status_frame >= LINK_STATUS_FRAMES
        redraw_at_frame(@link_status_frame + LINK_STATUS_FRAMES)
        text
      end

      # --- ticket #545: a column that could not be read ----------------

      @spans_unreadable_frame = -1_000_000

      # `this note's formatting could not be read - kept, not
      # overwritten`, for a short while after a flush that met an
      # unreadable `rich_spans` column.
      #
      # **Said at the save, not at the open, because the save is where
      # the loss used to happen.** A note whose column cannot be parsed
      # renders as unstyled text, which is indistinguishable from a note
      # that was never styled -- that is exactly how #545 survived. The
      # flush is the moment there is something to report: the column was
      # unreadable, an edit was written, and the column was remapped
      # rather than replaced by this buffer's empty parse.
      #
      # Behind `link_status_text` in the chain on that method's own
      # ordering rule -- a link the user just made is the result of their
      # own gesture, this is a fact about the file they did not ask
      # about -- and ahead of the external-change notice, which is
      # somebody else's program rather than this note's data.
      #
      # Expires, unlike `unreadable_text`: that one describes a state
      # that is true until it stops, this narrates an event that has
      # finished. The same distinction, and the same frame count as its
      # neighbour so the two read alike.
      #
      # **No scenario renders this, and it is not reachable today.**
      # Written down rather than left as a surprise, because the whole
      # of #545 is about a failure whose defining property is silence,
      # and this notice is the part that fixes that — so it is the one
      # part with no frame behind it.
      #
      # The sequence it needs is *malformed column present → the user
      # edits → flush*, and the harness cannot produce it:
      # `BURL_UI_SCRIPT` runs entirely **before the first frame** while
      # `BURL_UI_EXTERNAL_WRITE` (#543) fires **at a named frame**, so
      # the typing always precedes the corruption. Composing them the
      # other way does not help either, and the reason is
      # `#reload_from_disk!`: it flushes a dirty buffer FIRST — with the
      # column still readable, so no notice — and then **skips the body
      # reload precisely because it flushed**, so `@rich_spans_unreadable`
      # never becomes true. Without a dirty buffer the reload does set
      # it, and then nothing flushes.
      #
      # What would close it is a frame-indexed SCRIPT STEP, the natural
      # completion of #543's frame-indexed write. That is harness work
      # rather than this ticket's, and it is on *Open* beside the four
      # external-change surfaces #543's hook could cover and does not.
      private def spans_unreadable_text : String?
        return nil if @frame - @spans_unreadable_frame >= LINK_STATUS_FRAMES
        redraw_at_frame(@spans_unreadable_frame + LINK_STATUS_FRAMES)
        Footer::SPANS_UNREADABLE
      end

      # Raised by `#flush_body!` when it wrote a body whose note's spans
      # column it could not read.
      private def note_spans_unreadable! : Nil
        @spans_unreadable_frame = @frame
        async_changed!
      end

      # `changed by another program - reloaded`, for a short while after
      # ADR-0015's reload actually adopted something.
      #
      # After the drag status in that chain rather than before it: a drag
      # is a gesture the user is making right now and the footer is
      # narrating it live, whereas this is an after-the-fact notice with
      # a couple of seconds to run. Both want the same zone; the one the
      # user's hand is in wins.
      #
      # Frames rather than wall-clock, so it behaves identically under
      # `BURL_UI_SCREENSHOT_FRAMES` and needs no clock override the way
      # `saved HH:MM` did.
      # #563's one line on the first tracing failure (note 201, option A).
      # Where it sits in this chain is where the frame drew it: below
      # everything a hand or the file is doing now, above the notice about
      # an external change. Paul, 2026-09-26, on collisions between notices:
      # "lets just leave it as is if they collide and plan out a notices
      # dialog to hold the history" -- so no collision logic here.
      @tracing_notice = TracingNotice.new
      @tracing_notice_line : String? = nil

      private def tracing_notice_text : String?
        @tracing_notice_line
      end

      private def external_change_text : String?
        return nil if @frame - @external_change_frame >= EXTERNAL_CHANGE_FRAMES
        # Plan 1509 IDLEUPDATE: it goes on its frame, with nothing else moving.
        redraw_at_frame(@external_change_frame + EXTERNAL_CHANGE_FRAMES)
        Footer::EXTERNAL_CHANGE
      end

      # `move "Another one" -> Getting started - esc cancels`, or nil
      # when no drag is in progress.
      #
      # Reads the drag state `#handle_tree_mouse` already keeps
      # (`@drag_item_id` becomes non-nil only once a hold has lifted the
      # row and it has then moved past `DRAG_THRESHOLD_PX` -- Open 365 --
      # and `@drag_target` is recomputed every frame for the insertion
      # line) -- this adds no state to the drag and does not touch it.
      # Titles come from the same `visible_rows` snapshot the rows are
      # drawn from, so the footer can only ever name a row that is on
      # screen.
      private def drag_status_text : String?
        return nil unless id = @drag_item_id
        # No target while the pointer is outside the tree (#582): the
        # status line would otherwise read "-> <root>" for a release that
        # moves nothing. Paul ruled 2026-09-26 that the footer falls back
        # to file details then, and the `move` chip and the carried copy
        # are the signs a drag is still live.
        return nil unless target = @drag_target
        rows = @tree.visible_rows
        return nil unless dragged = rows.find { |r| r.item.id == id }
        parent_id = target.parent_id
        parent = parent_id ? rows.find { |r| r.item.id == parent_id }.try(&.item.title) : nil
        Footer.drag_status(dragged.item.title, parent)
      end

      # Which mode chip is lit.
      #
      # A drag wins over the mode because it is the only one of these
      # that is a *gesture in progress* rather than a resting state --
      # the tree keeps `Mode::Tree` throughout a drag, so without this
      # the chip would say `nav` during the one operation the footer is
      # simultaneously narrating.
      #
      # Every modal overlay (`Settings`/`ThemeEditor`/`FileMenu`/
      # `ContextMenu`/`FileBrowser`/`Rename`) falls to `nav` through the
      # `else`, which
      # is deliberate rather than unhandled: the `Mode` enum's own
      # comment calls them modal overlays *over the tree*, not a third
      # place the keyboard can be. `Mode::Find` is the one that is, and
      # it displaced that `else` exactly as predicted here -- one `when`
      # and nothing else, because `Footer::FIND` was already declared
      # and `Footer.chips` already handled a third chip name.
      private def mode_chip : String
        return Footer::MOVE if @drag_item_id
        case @mode
        # `SpellMenu` reads as `src` alongside `EditBody`, and that is
        # the rule above rather than an exception to it: the `else` is
        # for overlays *over the tree*, where the keyboard has left the
        # body. This one opens over the body from inside the editor, the
        # caret is still sitting in the text behind it, and Escape puts
        # you back there -- so a footer saying `nav` would be describing
        # a place the keyboard is not (#115).
        # `ThemeEditor` (#166) deliberately has no arm and takes the
        # `else`. It is an overlay over the tree opened from the
        # settings panel -- the keyboard was in the tree before it and
        # is back there after Escape -- so it is the `Settings` case,
        # not the `SpellMenu` one, and the rule above already covers it.
        when Mode::EditBody, Mode::SpellMenu then Footer::SRC
          # A remark typed in the reading view leaves the note there (NR4).
        when Mode::EditRemark then remark_reading? ? Footer::NAV : Footer::SRC
        when Mode::Find       then Footer::FIND
          # `Mode::Tasks` (#180) gets an arm because the keyboard is in the
          # task list -- Up/Down move a selection there, Tab cycles its
          # chips. Since #495 that list is a virtual note in the *body*
          # pane (ADR-0041), and the tree stays in the outline column
          # without the keys, so a chip saying `nav` would put them in the
          # wrong pane.
        when Mode::Tasks then Footer::TASKS
          # The search drawer (#496) has the keys: the chip says so for
          # `Find`'s reason, and the strip is on screen either way.
        when Mode::Search then Footer::SEARCH
          # `Mode::Dictionary` (#252) gets an arm for `Mode::Find`'s
          # reason: it is not an overlay over the tree, it *is* what the
          # outline column currently is, and the keyboard is in it --
          # Up/Down move a selection there and Delete answers a question
          # only that panel is asking.
        when Mode::Dictionary then Footer::DICT
        else                       Footer::NAV
        end
      end

      # --- drawing ----------------------------------------------------
      #
      # Since #571 slice 2 the footer is `FooterSurface`
      # (`footer_surface.cr`), a surface of the composition kit, drawn and
      # recorded through the kit's canvas. What is left here is `App`'s
      # side: the rectangle, the one instance, and `FooterSurface::Host`,
      # which the surface asks in the order the old `#draw_footer`
      # computed each value.

      include FooterSurface::Host

      # The footer's rectangle: the whole window width, `FOOTER_H` tall,
      # at `#footer_y`. The layout region, the draw and the menu's hit
      # test all read it.
      def footer_rect : RaylibCompose::Rect
        RaylibCompose::Rect.new(0, footer_y, @window_w, FOOTER_H)
      end

      @footer_surface : FooterSurface? = nil

      private def footer_surface : FooterSurface
        @footer_surface ||= FooterSurface.new(self, FOOTER_FONT_SIZE)
      end

      # After both panes and all three overlays, and before the file
      # browser (`App#draw`'s order, unchanged).
      private def draw_footer : Nil
        # A reaching edge band's part in the footer, behind its text
        # (REVIEW 1947 B).
        paint_ground_in("footer", reach_panes[:footer]) # its ground first (plan 1857 G2)
        paint_reach_bands_in(reach_panes[:footer])
        draw_kit_surface(footer_surface, footer_rect)
      end

      # Open 360 (note 257): the `read-only` chip replaces nav/src on any
      # view that cannot be edited -- the whole file, while another
      # process holds its lock (R1c), or the selected note, when it is
      # archived (A1). Paul: *"readonly can also be the description when
      # viewing something archived"*. And a file written by a newer burl
      # (#563), which keeps its sentence in the save zone beside the chip
      # (frame N1 on note 257, approved 2026-09-26).
      # And a notebook replaced on disk, whose line in the save zone says
      # so (plan 285, A1).
      def footer_read_only? : Bool
        replaced_on_disk? || held_read_only? || archived_selection? || read_only?
      end

      # The pair, and the changes view's chip before it while that is
      # offered (plan 409 slice 4, F4a and F4b).
      def footer_chips : Array({String, Bool})
        chips = Footer.chips(mode_chip)
        changes_chip? ? [{Footer::CHANGES, changes_view?}] + chips : chips
      end

      # The trigger fired. It toggles rather than only opening, because
      # a menu button that cannot close its own menu is a menu button
      # people click twice; `#update_file_menu` ignores presses inside
      # the trigger so its click-away and this toggle do not both fire.
      #
      # Drawn in every mode -- the footer is chrome, and a trigger that
      # vanished while a panel was open would read as the app losing its
      # menu -- but inert in the two modes that own input with something
      # unfinished in hand: the "Open database" browser (no click-away
      # dismissal, so this would open a menu *over* a live modal) and an
      # in-progress rename (it would silently discard the typed title).
      # Stated as an exclusion, so a mode added later defaults to
      # working.
      #
      # raygui fires on *release* inside the bounds, from inside the draw
      # call, and this dispatches through `@actions` by name like every
      # other clickable thing here.
      #
      # **EditGuidance is excluded too, and is only ever still the mode
      # here after a refused leave** (plan 285, GUIDEHIDESTRAND). The
      # press left the editor first (`#guidance_editor_press?`), so a
      # leave that went made the mode Tree before this release; one that
      # was refused kept the box, its line and the text, and opening the
      # menu over them would orphan the text and drop it at quit.
      def footer_menu_pressed : Nil
        return if @mode == Mode::FileBrowser || @mode == Mode::Rename || @mode == Mode::EditGuidance
        @actions[@mode == Mode::FileMenu ? "escape" : "file-menu"].call
      end

      # Recorded as drawn, for `#write_manifest` -- the truncated string,
      # not the one that was asked for, on the same "the manifest cannot
      # disagree with the pixels" contract `@drawn_rows` keeps. The chip
      # is read now, after the draw, as it was.
      def footer_drawn(file_text : String, save_text : String) : Nil
        @footer_file_text = file_text
        @footer_save_text = save_text
        @footer_chip = footer_read_only? ? Footer::READ_ONLY : mode_chip
      end
    end
  end
end

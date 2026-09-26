require "raylib-cr/raygui"
require "./app"
require "./footer"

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
      # The `☰ menu` trigger's width. Wide enough for the label at
      # `FOOTER_FONT_SIZE` with raygui's own padding either side.
      FOOTER_MENU_W = 64
      # Gap between footer zones, and from the window's edges.
      FOOTER_PAD = 8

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
        Math.max(footer_y - shader_offer_h - search_drawer_h - guidance_offer_h, 1)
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
        {0, footer_y + 1, FOOTER_MENU_W, FOOTER_H - 1}
      end

      def in_footer_menu?(px : Int32, py : Int32) : Bool
        x, y, w, h = footer_menu_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # The marked-line count's rectangle (#457), or `nil` on a frame
      # that did not draw one -- nothing marked, or the count truncated
      # out of the file zone.
      #
      # Set by `#draw_footer` rather than computed here, unlike
      # `#footer_menu_bounds` next door, and the asymmetry is the point:
      # that button's rectangle is a pure function of the window, while
      # this one depends on the *text that was drawn* after truncation.
      # A version of this that recomputed it would be re-deriving
      # `Footer.file_details`' composition and could disagree with the
      # pixels -- which for a click target means a click that lands on
      # nothing, or on the filename.
      @footer_marked_bounds : Tuple(Int32, Int32, Int32, Int32)? = nil

      def in_footer_marked?(px : Int32, py : Int32) : Bool
        return false unless b = @footer_marked_bounds
        x, y, w, h = b
        px >= x && px < x + w && py >= y && py < y + h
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

      private def footer_save_state : String
        # #563: recorded before any early return, because the manifest
        # reports what this frame *was*, and a frame that took the
        # import-notice branch below is still a frame on a read-only
        # file. See `#record_read_only_drawn!` for why the manifest
        # cannot simply ask.
        record_read_only_drawn!
        # An import link this session did not use (#520 S3): refused for
        # naming this machine, or cancelled at the picker. Said in the
        # slot that would otherwise read "unsaved -- never written", and
        # only while the session still has no file -- the moment it has
        # one, the save state is the thing worth knowing again.
        if (notice = import_link_notice) && @db_file_size.nil?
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
        Footer.save_state(
          writing: saving?,
          dirty: @body_autosaver.dirty? || @tail_autosaver.dirty?,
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
      private def footer_file_details : String
        drag_status_text || unreadable_text || serve_notice_text || serving_status_text || link_status_text ||
          spans_unreadable_text || external_change_text || Footer.file_details(
          @db_file_size ? File.basename(@db.path) : nil, @db_file_size, @note_count,
          @queued_conflicts, @queued_write_conflicts)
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
      end

      private def serve_notice_text : String?
        return nil unless text = @serve_notice
        return nil if @frame - @serve_notice_frame >= SERVE_NOTICE_FRAMES
        text
      end

      private def serving_status_text : String?
        return nil unless host = @serve_host
        return nil unless address = host.address
        Footer.serving_status(address.address, address.port,
          host.gate.code, host.gate.seconds_remaining, !address.loopback?)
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
        return nil if @elapsed - since < TORN_READ_SECONDS_BEFORE_NOTICE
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
      @link_status_frame = 0

      # Between the drag status and the external-change notice in the
      # chain, which is the order of "whose hand is on it": a drag is a
      # gesture happening *now*, this is the result of one the user just
      # made, and the external-change notice is somebody else's program.
      private def link_status_text : String?
        return nil unless text = @link_status
        return nil if @frame - @link_status_frame >= LINK_STATUS_FRAMES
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
        Footer::SPANS_UNREADABLE
      end

      # Raised by `#flush_body!` when it wrote a body whose note's spans
      # column it could not read.
      private def note_spans_unreadable! : Nil
        @spans_unreadable_frame = @frame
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
      private def external_change_text : String?
        return nil if @frame - @external_change_frame >= EXTERNAL_CHANGE_FRAMES
        Footer::EXTERNAL_CHANGE
      end

      # `move "Another one" -> Getting started - esc cancels`, or nil
      # when no drag is in progress.
      #
      # Reads the drag state `#handle_tree_mouse` already keeps
      # (`@drag_item_id` becomes non-nil only past `DRAG_THRESHOLD_PX`,
      # and `@drag_target` is recomputed every frame for the insertion
      # line) -- this adds no state to the drag and does not touch it.
      # Titles come from the same `visible_rows` snapshot the rows are
      # drawn from, so the footer can only ever name a row that is on
      # screen.
      private def drag_status_text : String?
        return nil unless id = @drag_item_id
        rows = @tree.visible_rows
        return nil unless dragged = rows.find { |r| r.item.id == id }
        parent_id = @drag_target.try(&.parent_id)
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
        when Mode::Find                      then Footer::FIND
          # `Mode::Tasks` (#180) gets an arm for `Mode::Find`'s reason and
          # not for `ThemeEditor`'s: it is not an overlay over the tree, it
          # *is* what the outline column currently is, and the keyboard is
          # in it -- Up/Down move a selection there, Tab cycles its chips.
          # A chip saying `nav` would be describing the tree, which is not
          # on screen.
        when Mode::Tasks then Footer::TASKS
          # The search drawer (#496) has the keys: the chip says so for
          # `Find`'s reason, and the strip is on screen either way.
        when Mode::Search then Footer::SEARCH
          # `Mode::Dictionary` (#252) gets an arm for the reason those two
          # do: it is not an overlay over the tree, it *is* what the
          # outline column currently is, and the keyboard is in it --
          # Up/Down move a selection there and Delete answers a question
          # only that panel is asking.
        when Mode::Dictionary then Footer::DICT
        else                       Footer::NAV
        end
      end

      # --- drawing ----------------------------------------------------

      private def footer_line_color : Raylib::Color
        Chrome.rule
      end

      private def footer_text_color : Raylib::Color
        Chrome.text
      end

      private def footer_chip_off_color : Raylib::Color
        Chrome.hint
      end

      private def footer_chip_on_color : Raylib::Color
        Chrome.ink
      end

      # Horizontal padding inside a chip, and the gap between two of
      # them. Small: the pair is one control, not two buttons.
      FOOTER_CHIP_PAD = 4
      FOOTER_CHIP_GAP = 4

      # `☰` in the mockup, and it is not drawn here for the reason
      # `Burl::UI::Footer`'s own comment gives at length: the font atlas
      # holds raylib's default 95 ASCII glyphs and nothing else, so a
      # U+2630 TRIGRAM FOR HEAVEN would render as a tofu box. The word
      # is what the mockup puts beside the glyph anyway.
      FOOTER_MENU_LABEL = "menu"

      # The footer: a 1px rule, the system-menu trigger, the file details
      # (or the current operation's status line), the mode chips, and the
      # save state. Laid out from both ends -- the trigger is pinned
      # left, the save state right, the chips just inside it -- so the
      # zone that can be any length (the file details) is the one that
      # gets whatever is left and is truncated to fit.
      #
      # No filled background bar, unlike the mockup's grey strip: every
      # other surface in this app is `Palette.background` with 1px rules dividing
      # it (the pane divider is exactly this), and a filled bar here
      # would also make the render harness's "is the footer actually
      # drawn" ink check trivially true no matter what was in it.
      private def draw_footer : Nil
        y = footer_y
        # A 1px rule as a *rectangle*, not `draw_line` (#324). GL line
        # rasterisation's diamond-exit rule is asymmetric in y, so a
        # horizontal line drawn into a flipped render texture lands one
        # row lower than the same line drawn straight to the
        # framebuffer. Measured: with `BURL_UI_COMPOSITE=1` this rule and
        # `app_context_pane.cr`'s matching one were the *only* pixels in
        # the window that moved, and the vertical rule in that same file
        # did not -- which is what named the cause. A filled rect
        # rasterises identically down either path.
        #
        # This was the first of the two sites #324 converted by hand;
        # #329 finished the other nine and gave all eleven one spelling,
        # which is where the argument above now lives in full.
        draw_hrule(0, y, @window_w, footer_line_color)
        # The rule as a region (#250, ADR-0024 §10 D2: edges carry character
        # first): the rectangle `#draw_hrule` fills, from the same arguments
        # and through the same `ThinLines` arithmetic, zero-width guard
        # included, so a decoration can bind to the edge alone.
        record_hrule("footer.rule", 0, y, @window_w)
        # Vertically centred by the same arithmetic the chips use, so
        # text and chip fills sit on one baseline.
        text_y = y + (FOOTER_H - FOOTER_FONT_SIZE) // 2

        draw_footer_menu_button

        save_text = footer_save_state
        save_w = measure_text(save_text, FOOTER_FONT_SIZE)
        save_x = @window_w - FOOTER_PAD - save_w
        draw_text(save_text, save_x, text_y, FOOTER_FONT_SIZE, footer_text_color)
        # Ticket #140. Every zone below is recorded with the width it was
        # actually measured at, not a nominal one -- the same "cannot
        # disagree with the pixels" contract `@footer_file_text` keeps for
        # the strings, extended to the rectangles.
        #
        # The band is `y + 2` by `FOOTER_H - 4` rather than the text's own
        # glyph box, matching the fill the active chip already draws. A
        # shader bound to a zone paints the strip the text sits in, which
        # is what "decorate the footer's save indicator" means to anyone
        # asking for it; a box clipped to the glyphs would leave the
        # decoration a different height on every frame as the wording
        # changed between "saved" and "saving...".
        record_region("footer.save", save_x, y + 2, save_w, FOOTER_H - 4)

        chips = Footer.chips(mode_chip)
        widths = chips.map { |(label, _)| measure_text(label, FOOTER_FONT_SIZE) + 2 * FOOTER_CHIP_PAD }
        chips_x = save_x - FOOTER_PAD - (widths.sum + (chips.size - 1) * FOOTER_CHIP_GAP)
        x = chips_x
        chips.each_with_index do |(label, lit), i|
          # A filled band for the active chip rather than an outlined box
          # for both: `draw_rectangle_lines` is the thin primitive
          # HANDOFF.md records rasterising differently between hardware
          # GL and llvmpipe, and the filled selection band is already
          # this app's word for "this is the active one" everywhere else.
          Raylib.draw_rectangle(x, y + 2, widths[i], FOOTER_H - 4, HIGHLIGHT) if lit
          draw_text(label, x + FOOTER_CHIP_PAD, text_y, FOOTER_FONT_SIZE,
            lit ? footer_chip_on_color : footer_chip_off_color)
          x += widths[i] + FOOTER_CHIP_GAP
        end
        # The chip strip as one target rather than one per chip. A chip is
        # a mode indicator, and there are five of them: promoting each
        # would be five names promised forever for a row of 30px boxes
        # nobody has asked to decorate individually. `footer.chips` covers
        # the strip, and splitting it later is additive in the way §1
        # describes -- whereas un-promising `footer.chip.find` would not
        # be. The trailing `- FOOTER_CHIP_GAP` undoes the gap the loop
        # added past the last chip.
        record_region("footer.chips", chips_x, y + 2,
          {x - FOOTER_CHIP_GAP - chips_x, 0}.max, FOOTER_H - 4)

        _, _, menu_w, _ = footer_menu_bounds
        file_x = menu_w + FOOTER_PAD
        file_text = Footer.truncate(footer_file_details, chips_x - FOOTER_PAD - file_x) do |s|
          measure_text(s, FOOTER_FONT_SIZE)
        end
        draw_text(file_text, file_x, text_y, FOOTER_FONT_SIZE, footer_text_color)
        # The *truncated* string's width, for the same reason
        # `@footer_file_text` records the truncated string: the zone is as
        # wide as what reached the framebuffer, not as wide as the path
        # would have liked to be. A region measured from the untruncated
        # text would claim pixels the footer never drew into, and would
        # do it precisely on the long-filename frames where the claim is
        # least checkable by eye.
        record_region("footer.file", file_x, y + 2,
          measure_text(file_text, FOOTER_FONT_SIZE), FOOTER_H - 4)

        # #457: the marked-line count is a target, not just a number.
        #
        # **Measured out of the string that was actually drawn**, which
        # is the only honest way to do it: `file_text` above is
        # `Footer.truncate`d to whatever room the chips left, so on a
        # narrow window the count may be cut in half or gone entirely.
        # A rectangle computed from the untruncated details would claim
        # pixels the footer never drew into -- exactly the mistake the
        # `footer.file` region's own comment describes -- and would put
        # a live click target over a filename.
        #
        # `#index` on the drawn text rather than an arithmetic offset
        # into the fields: the zone is built from several fields joined
        # by `SEPARATOR`, and re-deriving where this one starts would be
        # a second copy of `Footer.file_details`' composition that could
        # disagree with it. Finding the substring cannot.
        #
        # Absent when nothing is marked, so the region is not a promise
        # of a rectangle that is empty almost always.
        marked = Footer.marked_line_count(@queued_write_conflicts)
        offset = @queued_write_conflicts > 0 ? file_text.index(marked) : nil
        @footer_marked_bounds =
          if offset
            prefix_w = measure_text(file_text[0, offset], FOOTER_FONT_SIZE)
            {file_x + prefix_w, y + 2,
             measure_text(marked, FOOTER_FONT_SIZE), FOOTER_H - 4}
          end
        if b = @footer_marked_bounds
          record_region("footer.marked", b[0], b[1], b[2], b[3])
        end

        # Recorded as drawn, for `#write_manifest` -- the truncated
        # string, not the one that was asked for, on the same "the
        # manifest cannot disagree with the pixels" contract
        # `@drawn_rows` keeps.
        @footer_file_text = file_text
        @footer_save_text = save_text
        @footer_chip = mode_chip
      end

      # The system-menu trigger: a real `Raygui.button`, not a hand-drawn
      # rectangle with a label on it.
      #
      # raygui is a live, already-font-synced dependency here
      # (`Fonts.load` calls `GuiSetFont`; the rename row is a real
      # `Raygui.text_box`), and a menu trigger is the single most stock
      # control there is -- reimplementing its border, its hover state
      # and its press state by hand would be inventing a worse copy of
      # something already linked in.
      #
      # Being immediate-mode, it is its own hit test: raygui reports the
      # click from inside this draw call, and it fires on *release*
      # inside the bounds. That is why `#handle_tree_mouse`'s press half
      # needs no footer case beyond the `tree_item_at` guard -- and why
      # this dispatches through `@actions` by name like every other
      # clickable thing in the app rather than calling anything directly.
      #
      # It toggles rather than only opening, because a menu button that
      # cannot close its own menu is a menu button people click twice.
      # `#update_file_menu` deliberately ignores presses inside these
      # bounds so that its click-away path and this toggle do not both
      # fire on the same gesture (close, then immediately reopen).
      private def draw_footer_menu_button : Nil
        x, y, w, h = footer_menu_bounds
        # The one footer zone whose rectangle was already a method, since
        # `#in_footer_menu?` hit-tests against it. Recording it here
        # rather than in `#layout_regions` keeps every footer zone
        # declared from the routine that draws it, so a button that stops
        # being drawn stops being decoratable in the same edit.
        record_region("footer.menu", x, y, w, h)
        # raygui sizes its own text from a global style property rather
        # than from the font it was handed, and that default is 10px --
        # the same trap `#draw`'s rename box documents. Set per draw
        # because the rename box sets it to a different value on any
        # frame it draws.
        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, FOOTER_FONT_SIZE)
        bounds = Raylib::Rectangle.new(x: x.to_f32, y: y.to_f32,
          width: w.to_f32, height: h.to_f32)
        return if Raygui.button(bounds, FOOTER_MENU_LABEL) == 0
        # Drawn in every mode -- the footer is chrome, and a trigger that
        # vanished while a panel was open would read as the app losing
        # its menu -- but inert in the two modes that own input with
        # something unfinished in hand: the "Open database" browser
        # (which has no click-away dismissal, so this would open a menu
        # *over* a live modal) and an in-progress rename (where it would
        # silently discard the typed title). Stated as an exclusion
        # rather than as a list of the modes where it *does* work, so a
        # mode added later defaults to working -- HANDOFF.md's own
        # lesson from the `== Mode::Tree` check that stopped being true
        # the moment three more modes existed.
        return if @mode == Mode::FileBrowser || @mode == Mode::Rename
        @actions[@mode == Mode::FileMenu ? "escape" : "file-menu"].call
      end
    end
  end
end

require "raylib-cr/raygui"
require "./app"
require "./footer"
# The deliberate reversal of ADR-0034 §6, done the way that section's own
# comment asked for: "a clear require, not something buried" (#394).
#
# `backend/src/burl.cr` -- the file `ui/`'s shard depends on and the file
# `serve.cr`'s own header names as the boundary -- still does not
# require `./serve` or `./totp`, and `serve_spec.cr`'s "does not require
# the serve tree" example is unchanged. What is new is this second,
# independent require, reaching `Burl::Serve::Host` the same way
# `backend/src/burl/cli.cr` always has: directly, and by name, rather
# than through `burl.cr`. `packages.burl-ui` now links a listening
# socket, and this line is where that stops being implicit -- see
# ADR-0034 §6's 2026-09-06 amendment for what that costs and what still
# bounds it (nothing here constructs a `Burl::Serve::Host` except
# `#start_serving!`, which nothing calls except the "Serve" action a
# person clicks).
require "burl-backend/burl/serve"

module Burl
  module UI
    # The "Serve" panel (#394, epic #323 phase 1): the UI half of a
    # backend that has existed since ADR-0034 with no door into it from
    # `burl-ui` at all. Reopens `App` on `app_help.cr`'s pattern -- a
    # fixed centred panel, mostly text, Escape and click-away both leave
    # it -- with two raygui controls added for the two decisions a
    # person actually has to make here: whether to reach the LAN, and
    # when to stop.
    #
    # ## What this file does not do
    #
    # It does not checkpoint the database before serving. That looks
    # like an omission next to ADR-0034's own framing of #323 ("serve a
    # drained file or refuse") and it is not one: ADR-0034 §1 corrects
    # that framing on the backend's own account -- `Burl::Serve::Host`
    # answers `GET /burl` with `Database#publish_snapshot_to`, a
    # `VACUUM INTO` from a read transaction that sees committed WAL
    # content with **no checkpoint required**, per request, for as long
    # as the server runs. `Burl::Database::CheckpointBusy` is `#save`'s
    # exception, and this file never calls `#save`. Serving is complete
    # by construction on every fetch; there is nothing for this panel to
    # do about it, and adding a checkpoint call here would be solving a
    # problem the backend does not have while doing nothing about the one
    # it does.
    #
    # It does not build mDNS/discovery, phase 2's reintegration UI, or a
    # phone client -- all explicitly out of scope for #394, per #323's
    # own comment thread and ADR-0034 §8.
    class App
      SERVE_PANEL_MAX_W = 440
      # 380 since the panel gained its lower half (#434). Worst case is
      # the running serve state at its `SERVE_TEXT_MAX_LINES` cap over
      # the pull section at its own: ~110 + rule + ~90 of fields + up to
      # 3 status lines + 2 error lines + the buttons, which lands near
      # 350. `#serve_panel_bounds` still clamps to `content_h` so the
      # panel cannot overhang the footer whatever this says (#265).
      SERVE_PANEL_MAX_H  = 380
      SERVE_PANEL_MARGIN =  16
      SERVE_PANEL_PAD    =  10
      SERVE_TITLE_H      =  26
      SERVE_LINE_H       =  20
      SERVE_CONTROL_H    =  22
      SERVE_BUTTON_H     =  28

      private def serve_border_color : Raylib::Color
        Chrome.border
      end

      SERVE_ERROR = Raylib::RED
      # How many lines `Footer.wrap` may spend on either of this panel's
      # two instruction sentences (#436) -- `app_conflicts.cr`'s
      # `CONFLICT_REFUSAL_MAX_LINES` and `app_file_menu.cr`'s
      # `HINT_MAX_LINES` own precedent for "capped, not unbounded", sized
      # to what the two actual sentences need at `SERVE_PANEL_MAX_W`
      # (one line each) with a line of slack for a narrower window rather
      # than for a longer sentence -- `Footer.wrap` truncates the folded
      # remainder rather than growing past the cap, so a cap that turns
      # out too small loses a tail instead of overflowing the panel.
      SERVE_TEXT_MAX_LINES = 2
      # Same red the CLI's own "this is reachable from the network" line
      # earns nowhere -- the terminal has no colour there, and this panel
      # can afford one for the one sentence in it that is a warning
      # rather than a status.
      SERVE_WARNING = Raylib::RED

      # The live server, or `nil` for "not serving". Declared here with
      # its default, on `@browse_purpose`'s own precedent (Crystal
      # accepts a declaration-with-default from any file reopening the
      # class) -- it belongs beside the panel that shows it.
      #
      # **Deliberately not reset by the `"serve"` action that opens the
      # panel, and not reset by `"escape"` either.** A `Burl::Serve::Host`
      # is a live socket, not panel state: closing the panel must not
      # silently drop a connection a person on another machine may be
      # mid-fetch through (`Mode::Serve`'s own comment). The only writers
      # are `#start_serving!`, `#stop_serving!`, and the three places in
      # `app.cr` that must not outlive the `@database` a running host
      # reads (`#open_database!`, `#new_database!`, `#shutdown!`).
      @serve_host : Burl::Serve::Host? = nil

      # The "Allow connections from other devices on this network"
      # checkbox's own state -- read only by `#start_serving!`, at the
      # moment a server is actually constructed, which is what makes it
      # an *intent* rather than a live fact about the address a running
      # host is bound to. `#draw_serve_panel` reads the running host's
      # own `@address` for the truth once one exists; this field only
      # matters again the next time `#start_serving!` runs.
      #
      # Off by default, on ADR-0034 §6's own rule restated for this
      # surface: reaching the LAN is a second, explicit decision, never
      # the default a person gets by pressing the one button that starts
      # serving at all.
      @serve_lan : Bool = false

      # Whether a device holding the code may **send a `.burl` back**
      # and have it drained into this database (#448's receive route).
      #
      # Its own checkbox rather than a second meaning for the LAN one,
      # and off by default, on exactly the rule that gave LAN its own
      # tick: ADR-0034 SS6 says reaching further is always a second
      # explicit decision, never something a person gets by pressing the
      # one button that starts serving. LAN widens who can *read*; this
      # widens what they can *do*, which is the larger of the two --
      # `Serve::Host` gates the route on `@receive_enabled` for the same
      # reason and defaults it false.
      #
      # The app could not set it at all before this: `#start_serving!`
      # built the `Host` with no `receive_enabled:`, so the only way to
      # a receiving server was `burl-backend serve --receive=true` from
      # a terminal, and serving from the app answered "receiving is
      # disabled on this host" to every upload.
      @serve_receive : Bool = false

      # What `#start_serving!` says when binding failed -- a port already
      # taken by something else, most plausibly. Cleared when the panel
      # is (re)opened, on `@browse_error`'s own "cleared on the way in"
      # rule, so a session that closes the panel and reopens it does not
      # keep showing a refusal from an attempt two minutes ago.
      @serve_error : String? = nil

      # Every pixel this panel is responsible for, on `#help_panel_bounds`'s
      # own "one source rather than a second guess" argument -- read by
      # the draw, the click-away test, and `#modal_overlay_bounds`.
      def serve_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {SERVE_PANEL_MAX_W, @window_w - 2 * SERVE_PANEL_MARGIN}.min
        h = {SERVE_PANEL_MAX_H, content_h - 2 * SERVE_PANEL_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      private def in_serve_panel?(px : Int32, py : Int32) : Bool
        x, y, w, h = serve_panel_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # Toggles the LAN checkbox -- the keyboard/script equivalent of
      # clicking it, on `"font-increase"`'s own reason for existing
      # beside a control a mouse can already reach.
      #
      # A no-op while serving, on the same "read but not editable" rule
      # `#draw_serve_panel` draws that state with: changing the bind
      # address takes a stop and a fresh start, and a checkbox that
      # silently changed while it was describing a socket already open
      # would be lying about which address that socket is actually
      # listening on.
      def toggle_serve_lan! : Nil
        return if @serve_host
        @serve_lan = !@serve_lan
      end

      # `#toggle_serve_lan!`'s twin, and a no-op while serving for its
      # reason restated: a socket is already accepting or refusing
      # uploads, and a checkbox that changed under it would be
      # describing a decision the running process never took.
      def toggle_serve_receive! : Nil
        return if @serve_host
        @serve_receive = !@serve_receive
      end

      # Starts `Burl::Serve::Host` against this session's own `@db`, the
      # one construction site ADR-0034 §6's amendment names as the whole
      # of the gate: nothing else in this binary calls
      # `Burl::Serve::Host.new`, and nothing calls this method except the
      # panel's own "Start" control and a script's `"serve-start"` step.
      #
      # ## The sequence, and why it is the CLI's own
      #
      # `backend/src/burl/cli.cr`'s `serve` verb is the one working
      # reference for this: load the persistent host key (`HostKey.load`,
      # which is what makes the fingerprint the same across sessions --
      # a fresh unsaved key every time would make every returning
      # client's pin fail), mint a fresh `Gate` (a new TOTP secret per
      # serve *session*, ADR-0034 §7 -- pairing again is starting again),
      # construct the `Host` against it, and bind. Nothing here invents a
      # second sequence.
      #
      # ## The one thing this method does not do, restated
      #
      # No checkpoint, no drain, nothing that calls `#save`. See this
      # file's own header for why that is ADR-0034 §1's decision and not
      # a gap in this one.
      #
      # A bind failure -- most plausibly `DEFAULT_PORT` already taken by
      # another `burl-backend serve` or a second `burl-ui` window on this
      # machine -- is caught and shown in the panel rather than raised:
      # the broad rescue is `#open_recent!`'s own shape, reporting the
      # exception's class and message rather than swallowing either.
      def start_serving! : Nil
        return if @serve_host
        @serve_error = nil
        begin
          host_key = Burl::Serve::HostKey.load
          gate = Burl::Serve::Gate.new
          host = Burl::Serve::Host.new(@db, gate, host_key: host_key,
            receive_enabled: @serve_receive)
          bind = @serve_lan ? "0.0.0.0" : Burl::Serve::Host::DEFAULT_BIND
          host.bind(bind, Burl::Serve::Host::DEFAULT_PORT)
          spawn { host.listen }
          @serve_host = host
        rescue ex
          @serve_error = "could not start: #{ex.class}: #{ex.message}"
        end
      end

      # Stops the server -- the panel's "Stop" button, a script's
      # `"serve-stop"` step, and the three places in `app.cr` that must
      # close it before the `@database` a running host reads stops being
      # this session's own (`#open_database!`, `#new_database!`,
      # `#shutdown!`). Idempotent, since all four call it unconditionally
      # rather than checking first.
      def stop_serving! : Nil
        return unless host = @serve_host
        host.close
        @serve_host = nil
      end

      private def update_serve : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["escape"].call
          return
        end

        # The fetch fibre's handoff, first: a frame that arrives after
        # the transfer finished should open the preview on this frame
        # rather than the next, and once it has, `Mode::Serve` is gone
        # and nothing below should still be reading this panel's input.
        return if pull_handoff?

        # The address and code fields have the keyboard whenever the
        # panel is open and not mid-fetch. Tab moves between them; the
        # rest is `app_text_field.cr`'s router, on every other
        # field-bearing mode's shape.
        # Editable in every stage but `fetching`, for
        # `#draw_pull_section`'s reason: a person holding an error about
        # an address must be able to change the address. Only a transfer
        # in flight locks the fields, and only because its values are
        # already captured.
        unless @pull_stage == "fetching"
          if @accel_down.call
            # Ctrl+A/C/X/V, and **Ctrl+V is the point** (Paul: "I want to
            # be able to paste in the code"). An address and a six-digit
            # code are exactly what is on a clipboard when somebody
            # reaches this panel, because the other machine is showing
            # both.
            #
            # This is a second handler, not a longer version of the one
            # below: `#update_text_field_keys` is caret motion and
            # deletion, `#update_text_field_accel` is the chords, and
            # every other field-bearing mode calls both. Wiring only the
            # first is why the paste did nothing -- found by pressing
            # Ctrl+V on a real display and watching the field not
            # change, which is the only way to find it.
            update_text_field_accel
          else
            @actions["pull-focus-next"].call if Raylib::KeyboardKey::Tab.pressed?
            update_text_field_keys
            while (ch = Raylib.get_char_pressed) > 0
              focused_field.try(&.insert_char(ch.chr))
            end
          end
          leave_link_pull_if_typed!
          # **An edit invalidates the check.** `related`'s answer -- how
          # many roots are shared, which base a merge would use, which
          # host was pinned -- belongs to the address that was checked.
          # Leaving it on screen beside a field somebody has since
          # retyped would be the panel describing a host it is no longer
          # pointed at, which is the same species of lie as a button
          # whose label does not match its state.
          if @pull_stage == "related" &&
             (@pull_url_field.text != @pull_checked_url ||
             @pull_code_field.text != @pull_checked_code)
            @pull_stage = "ask"
            @pull_base = nil
            @pull_shared = 0
            @pull_destination = nil
          end
        end

        # The pointer says what a click would do, before the click --
        # `#update_body_link_cursor`'s own reason one pane over. A code
        # and an address that respond to a click but look like prose are
        # a feature nobody finds, which is #441's shape: Paul was told
        # the calendar existed and could not find it.
        Raylib.set_mouse_cursor(
          (serve_hot?(@serve_url_rect) || serve_hot?(@serve_code_rect) ? Raylib::MouseCursor::PointingHand : Raylib::MouseCursor::Default).value)

        # **On the release edge, not the press.** burl's clicks fire on
        # release everywhere else and a hit test that reads `pressed?`
        # eats them silently -- which is written down and has bitten this
        # codebase before. Asked before the click-away block below, which
        # reads `pressed?` and would otherwise never see these because
        # `#in_serve_panel?` returns early on them anyway.
        if Raylib::MouseButton::Left.released?
          if serve_hot?(@serve_code_rect)
            @actions["serve-copy-code"].call
            return
          end
          if serve_hot?(@serve_url_rect)
            @actions["serve-open-url"].call
            return
          end
        end

        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # A press inside the panel belongs to whichever raygui control is
        # under it, which hit-tests itself later this same frame in
        # `#draw` -- `#update_settings`'s own reason for the identical
        # early return.
        return if in_serve_panel?(mx, my)
        @actions["escape"].call
      end

      # `code 123456 (18s)`, read fresh every frame rather than cached:
      # `Gate#code`/`#seconds_remaining` are cheap HMAC-SHA1 arithmetic
      # over the wall clock (`Totp.now`), not a value anything has to
      # remember between frames, and a cached copy would be the one way
      # to draw a code that has already rotated.
      private def serve_code_line(gate : Burl::Serve::Gate) : String
        "code #{gate.code}  (#{gate.seconds_remaining}s)"
      end

      # The two clickable lines in the running panel, recomputed every
      # frame by `#draw_serve_running` and read by `#update_serve` on the
      # next one.
      #
      # Measured from the drawn string rather than from a layout guess,
      # on the manifest's own rule: `#serve_hit_rect` asks
      # `measure_text` the same question `draw_text` will, so the target
      # cannot disagree with the ink about where it is. The code's text
      # changes every second (`(18s)`) and the address changes when the
      # LAN checkbox moves the bind, so neither can be cached.
      #
      # Nil while the panel is not running, which is also the answer
      # while it is not open at all -- so a stale rect cannot make a
      # click land on a line that is no longer drawn.
      @serve_url_rect : Tuple(Int32, Int32, Int32, Int32)? = nil
      @serve_code_rect : Tuple(Int32, Int32, Int32, Int32)? = nil
      # What the click acts on, kept beside the rect that triggers it:
      # the URL without its "serving " prefix, and the code without its
      # countdown. Drawing and acting on the same value is what stops
      # "copy the code" from one day copying `code 123456  (18s)`.
      @serve_url_target : String? = nil
      @serve_code_target : String? = nil

      # The bounding box of one drawn line, with a little vertical slack
      # so a target the height of a glyph is not a target the width of a
      # hair.
      private def serve_hit_rect(x : Int32, y : Int32, text : String) : Tuple(Int32, Int32, Int32, Int32)
        {x, y - 2, measure_text(text, MENU_FONT_SIZE), MENU_FONT_SIZE + 4}
      end

      private def serve_hot?(rect : Tuple(Int32, Int32, Int32, Int32)?) : Bool
        return false unless r = rect
        px, py = Raylib.get_mouse_x, Raylib.get_mouse_y
        px >= r[0] && px < r[0] + r[2] && py >= r[1] && py < r[1] + r[3]
      end

      # Copy the code, and say so.
      #
      # `Raylib.set_clipboard_text` takes the `String` directly -- the
      # binding is `LibC::Char*` and Crystal converts. (The *read* side
      # is the broken one: `get_clipboard_text` is declared `Char*`,
      # which is Crystal's 4-byte `Char`, and needs `.as(UInt8*)`. This
      # does not need it, and the note is here so the next person does
      # not copy the wrong neighbour.)
      def copy_serve_code! : Nil
        return unless code = @serve_code_target
        Raylib.set_clipboard_text(code)
        serve_notice!("code copied")
      end

      # Open the address in whatever the desktop uses.
      #
      # `Platform.open_url`, which already exists and already refuses
      # anything that is not an allowed scheme -- not a new seam. #94 is
      # the Platform seam ticket and this is not it.
      def open_serve_url! : Nil
        return unless url = @serve_url_target
        # "opening", not "opened", and the difference is what burl
        # actually knows. `Platform.open_url` reports whether the
        # *spawn* succeeded -- `launch` starts `xdg-open` and does not
        # wait to see whether a browser ever appeared. Under a bare Xvfb
        # with no browser installed it returns true and nothing opens,
        # which is exactly the case this wording is honest about:
        # burl handed the address to the desktop, and what the desktop
        # did with it is not burl's to claim.
        serve_notice!(Platform.open_url(url) ? "opening #{url}" : "could not open #{url}")
      end

      private def draw_serve_panel : Nil
        x, y, w, h = serve_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, serve_border_color)
        record_thin_outline("panel.serve.border", x, y, w, h)

        # The panel does both directions since #434, so the title says
        # both. Paul's own framing was "it either starts or pulls from an
        # address", and the title borrows his verbs rather than inventing
        # a noun for the pair.
        title = "Serve or pull"
        draw_text(title, x + SERVE_PANEL_PAD, y + 5, MENU_FONT_SIZE, Palette.text)
        draw_hrule(x + 1, y + SERVE_TITLE_H, w - 2, serve_border_color)

        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)

        text_w = w - 2 * SERVE_PANEL_PAD
        # The two halves return the row they stopped at and nothing reads
        # it: the button is anchored to the panel bottom (`y + h`) rather
        # than flowed after the content, so it sits still while the
        # running half grows a line. Assigning that return would be a
        # variable that looks load-bearing and is not.
        #
        # Revisited rather than assumed for #436's wrapping: worst case
        # (both `SERVE_TEXT_MAX_LINES`-capped sentences at their cap) is
        # 130px of running-state content against 226px available between
        # the title rule and the button at `SERVE_PANEL_MAX_H`, so the
        # fixed anchor still holds without growing the panel.
        row = y + SERVE_TITLE_H + SERVE_PANEL_PAD

        row = if host = @serve_host
                draw_serve_running(x, row, text_w, host)
              else
                draw_serve_stopped(x, row, text_w)
              end

        # The two halves of one idea -- a connection between two
        # notebooks -- separated by a rule rather than by a mode. Above
        # it, what this machine offers; below it, what it can reach.
        row += SERVE_PANEL_PAD // 2
        draw_hrule(x + SERVE_PANEL_PAD, row, text_w, serve_border_color)
        row += SERVE_PANEL_PAD
        draw_pull_section(x + SERVE_PANEL_PAD, row, text_w)

        # **Both buttons, always, side by side** -- Paul's own words are
        # "when I serve that modal provides a start or pull button", and
        # neither may hide the other. One button whose label changed with
        # whether the address field had text would be #403's shape: a
        # control that lies about which state you are in, which cost a
        # golden re-record this afternoon.
        #
        # Serving and pulling at once is a real state rather than an
        # error -- the host is a `spawn`ed fiber and a fetch is another
        # -- so nothing here disables one because the other is running.
        button_y = y + h - SERVE_PANEL_PAD - SERVE_BUTTON_H
        half = (text_w - SERVE_PANEL_PAD) // 2
        serve_btn = Raylib::Rectangle.new(
          x: (x + SERVE_PANEL_PAD).to_f32, y: button_y.to_f32,
          width: half.to_f32, height: SERVE_BUTTON_H.to_f32)
        pull_btn = Raylib::Rectangle.new(
          x: (x + SERVE_PANEL_PAD + half + SERVE_PANEL_PAD).to_f32, y: button_y.to_f32,
          width: half.to_f32, height: SERVE_BUTTON_H.to_f32)
        if @serve_host
          @actions["serve-stop"].call if Raygui.button(serve_btn, "Stop") != 0
        else
          @actions["serve-start"].call if Raygui.button(serve_btn, "Start") != 0
        end
        # The Pull button's *label* follows the stage rather than its
        # meaning: "Pull" asks the host what a merge would use before a
        # byte moves (ADR-0034 SS5), "Fetch" is the transfer that answer
        # authorises, and while bytes are moving there is nothing for a
        # second press to do. Three labels for one verb's three steps is
        # not the thing #403 warns about -- that is two *different*
        # actions sharing a control.
        case @pull_stage
        when "fetching"
          Raygui.label(pull_btn, "fetching...")
        when "related"
          @actions["pull-fetch"].call if Raygui.button(pull_btn, "Fetch") != 0
        else
          @actions["pull-check"].call if Raygui.button(pull_btn, "Pull") != 0
        end
      end

      # The panel's lower half: the address and code to reach, whatever
      # the last attempt learned, and any refusal.
      private def draw_pull_section(left : Int32, row : Int32, text_w : Int32) : Int32
        # **The fields are drawn in every stage**, which is the fix for
        # "i cannot change the pull host if it errors" (Paul).
        #
        # A failed fetch used to put the stage back to `"related"` and
        # leave the error beside it -- and `related` drew no fields at
        # all, while `#update_serve` accepted keys only in `"ask"`. So a
        # person holding "connection refused" about a mistyped address
        # could neither see nor edit the address. The property this now
        # satisfies is stronger than a Back button: **an error must never
        # leave somebody somewhere they cannot correct the thing the
        # error is about**, and every one of these errors -- wrong
        # address, wrong code, host gone away -- is corrected by typing
        # in a field.
        row = draw_pull_ask(left, row, text_w)
        row = case @pull_stage
              when "fetching" then draw_pull_fetching(left, row, text_w)
              when "related"  then draw_pull_related(left, row, text_w)
              else                 row
              end
        if message = @pull_error
          Footer.wrap(message, text_w, PULL_TEXT_MAX_LINES) { |s|
            measure_text(s, MENU_FONT_SIZE)
          }.each do |chunk|
            draw_text(chunk, left, row, MENU_FONT_SIZE, PULL_ERROR)
            row += PULL_LINE_H
          end
        end
        row
      end

      # The not-yet-serving half of the panel: what pressing "Start"
      # will do, the LAN checkbox, and a refusal if the last attempt
      # failed. Returns the next free row, on `#draw_conflict_side`'s own
      # "each drawer says where the next one starts" shape.
      private def draw_serve_stopped(x : Int32, row : Int32, text_w : Int32) : Int32
        Footer.wrap(
          "Starts a server other machines on this network can fetch a copy of this database from.",
          text_w, SERVE_TEXT_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |line|
          draw_text(line, x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, Palette.muted)
          row += SERVE_LINE_H
        end
        row += SERVE_PANEL_PAD

        lan = @serve_lan
        checkbox = Raylib::Rectangle.new(
          x: (x + SERVE_PANEL_PAD).to_f32, y: row.to_f32,
          width: SERVE_CONTROL_H.to_f32, height: SERVE_CONTROL_H.to_f32)
        # `GuiCheckBox` returns 0 unconditionally in raygui 4.0 and
        # toggles through the pointer instead -- `app_settings.cr`'s own
        # note on this, and the same reason the change is read back by
        # comparison rather than believed from the return value.
        Raygui.check_box(checkbox, Pointer(LibC::Char).null, pointerof(lan))
        if lan != @serve_lan
          @serve_lan = lan
        end
        draw_text("Allow connections from other devices on this network (LAN)",
          x + SERVE_PANEL_PAD + SERVE_CONTROL_H + 6, row + 2,
          MENU_FONT_SIZE, Palette.text)
        row += SERVE_LINE_H + SERVE_PANEL_PAD // 2

        # #448's receive route, its own tick for the reason
        # `@serve_receive` gives: the one above widens who can read, this
        # widens what they can do, and ADR-0034 SS6 makes each of those a
        # separate decision rather than one a person gets by making the
        # other.
        receive = @serve_receive
        receive_box = Raylib::Rectangle.new(
          x: (x + SERVE_PANEL_PAD).to_f32, y: row.to_f32,
          width: SERVE_CONTROL_H.to_f32, height: SERVE_CONTROL_H.to_f32)
        Raygui.check_box(receive_box, Pointer(LibC::Char).null, pointerof(receive))
        if receive != @serve_receive
          @serve_receive = receive
        end
        draw_text("Let a device with the code send changes back",
          x + SERVE_PANEL_PAD + SERVE_CONTROL_H + 6, row + 2,
          MENU_FONT_SIZE, Palette.text)
        row += SERVE_LINE_H + SERVE_PANEL_PAD

        if error = @serve_error
          draw_text(Footer.truncate(error, text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
            x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, SERVE_ERROR)
          row += SERVE_LINE_H
        end
        row
      end

      # The serving half: address, host fingerprint, the rotating code,
      # and the network warning the CLI's own `serve` verb prints when
      # the bind reaches past loopback (ADR-0034's security section made
      # this a bounded claim, not a secret to leave the person to
      # discover).
      private def draw_serve_running(x : Int32, row : Int32, text_w : Int32, host : Burl::Serve::Host) : Int32
        address = host.address
        if address
          reachable = !address.loopback?
          url = "http://#{address.address}:#{address.port}"
          url_line = Footer.truncate("serving #{url}", text_w) { |s| measure_text(s, MENU_FONT_SIZE) }
          @serve_url_target = url
          @serve_url_rect = serve_hit_rect(x + SERVE_PANEL_PAD, row, url_line)
          draw_text(url_line, x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE,
            serve_hot?(@serve_url_rect) ? Palette.link : Palette.text)
          row += SERVE_LINE_H
          if reachable
            draw_text(Footer.truncate(
              "reachable from the network -- the transfer is not encrypted",
              text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
              x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, SERVE_WARNING)
            row += SERVE_LINE_H
          end
          # Said out loud while it is true, for the reason the line above
          # it is: a person handing out a code should be able to see from
          # the panel that the far end can *write*, not only read.
          # `burl-backend serve --receive=true` already prints the same
          # fact on the terminal, and this panel should not be quieter
          # about it than the terminal is.
          if host.receive_enabled?
            draw_text(Footer.truncate(
              "a device with the code can send changes back into this database",
              text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
              x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, SERVE_WARNING)
            row += SERVE_LINE_H
          end
        end
        row += SERVE_PANEL_PAD // 2

        draw_text(Footer.truncate("host #{host.host_key.fingerprint}",
          text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
          x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, Palette.muted)
        row += SERVE_LINE_H

        code_line = serve_code_line(host.gate)
        @serve_code_target = host.gate.code
        @serve_code_rect = serve_hit_rect(x + SERVE_PANEL_PAD, row, code_line)
        draw_text(code_line, x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE,
          serve_hot?(@serve_code_rect) ? Palette.link : Palette.text)
        row += SERVE_LINE_H + SERVE_PANEL_PAD // 2

        Footer.wrap(
          "Read this code aloud, or hand it to the other machine -- it changes every 30 seconds.",
          text_w, SERVE_TEXT_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |line|
          draw_text(line, x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, Palette.muted)
          row += SERVE_LINE_H
        end
        row
      end
    end
  end
end

require "raylib-cr/raygui"
require "raylib-widgets/line_edit"
require "./app"
require "./footer"
require "./tracing_status"

module Burl
  module UI
    # The Tracing panel (#563 S6b, ADR-0044 §4 and §7): whether burl
    # sends timings about this notebook to a collector, where that
    # collector is, and — the part the whole section exists for —
    # **whether it is actually arriving**.
    #
    # ## Why a panel rather than three settings rows
    #
    # `app_settings.cr` argues the precedent in its own words, about the
    # row this one sits beside: *"'Edit theme...' is a menu row rather
    # than an eighth form row … every form row **is** a value, and this
    # one is a door."* The same test decides this. `tracing_enabled` is a
    # value and would make a fine checkbox; an endpoint, a CA path, a
    # health line and a test button are not values, they are a
    # configuration with a state — and a form whose rows are six
    # different shapes is a panel that has not admitted it yet.
    #
    # ## Two `LineEdit`s, never `Raygui.text_box`
    #
    # `app_text_field.cr`'s header is the whole argument and it is not
    # repeated here: raygui reads the keyboard inside its own draw call,
    # every `BURL_UI_SCRIPT` step runs before the first frame, so a
    # raygui field is invisible to the render harness **by
    # construction**. #166 found that the hard way. Both fields here are
    # hand-built and route through `#focused_field`, so `type:` reaches
    # them and a `.rules` file can assert what they hold.
    #
    # ## What this panel does not do
    #
    # **It does not start an exporter.** Installing a tracer is an entry
    # point's job, once, after it has resolved its configuration —
    # `Burl::Trace`'s own header says so by name (`ui.cr` for burl-ui)
    # — and as of this commit nothing in any burl binary calls
    # `Trace.tracer=` at all. So the checkbox writes `settings.json` and
    # the status line says *On. Takes effect the next time burl starts.*,
    # which is the honest rendering of that and is ADR-0044 §7's rule
    # applied to the one state the ADR did not have to imagine: a
    # checkbox that is on while nothing is exporting must never say it
    # is sending.
    #
    # **And it does not invent a second health record.** Everything on
    # the status line is derived from `Burl::Trace.tracer.health` by
    # `TracingStatus.line`, which is a pure function in a raylib-free
    # file precisely so a spec can reach the states no scripted frame
    # can.
    class App
      # `SERVE_PANEL_MAX_W`'s 440, and for its reason rather than by
      # imitation: `app_pull.cr` records a 520-wide panel overlapping the
      # CONTEXT column at the render suite's 800x450, found by driving
      # the real binary. 440 centred stops well short of it.
      TRACING_PANEL_MAX_W = 440
      # Worst case, added up rather than guessed: title 26, the two-line
      # explanation at 18 each, the checkbox row at 22, a rule, two
      # label/field/hint stacks at 18+24+18+6, a wrapped status line at
      # 2x18, a test-result line at 18, and the button row at 28 — which
      # lands near 350. `#tracing_panel_bounds` still clamps to
      # `content_h` so the panel cannot overhang the footer whatever this
      # says (#265).
      TRACING_PANEL_MAX_H  = 380
      TRACING_PANEL_MARGIN =  16
      TRACING_PANEL_PAD    =  10
      TRACING_TITLE_H      =  26
      TRACING_LINE_H       =  18
      TRACING_CONTROL_H    =  22
      TRACING_FIELD_H      =  24
      TRACING_BUTTON_H     =  28

      private def tracing_border_color : Raylib::Color
        Chrome.border
      end

      # The refusal colour, on `SERVE_ERROR`'s terms: the one line in
      # this panel that is a warning rather than a status earns a colour
      # the rest of it does not.
      TRACING_ERROR = Raylib::RED
      # How many lines `Footer.wrap` may spend on the explanation and on
      # the status sentence, on `SERVE_TEXT_MAX_LINES`' own "capped, not
      # unbounded" precedent. Three rather than two because a failure
      # sentence carries a diagnosis *and* a drop count (`The collector
      # answered 400. Check the address scheme is https. 512 spans
      # dropped, retrying.`), which is the longest line this panel can
      # hold and does not fit in two at `TRACING_PANEL_MAX_W`.
      TRACING_TEXT_MAX_LINES = 3

      # Which of the two fields has the keyboard: `"endpoint"` or
      # `"ca"`. A `String` rather than a `Bool` on `@pull_focus`'s own
      # terms one panel over — the third field this design eventually
      # grows should widen a vocabulary, not invert a flag.
      @tracing_focus : String = "endpoint"

      # The collector address, as typed. Seeded from `settings.json` on
      # the way in and committed back on every edit, which is the
      # settings panel's own contract for its spinners
      # (`#set_font_size!` saves on each step) rather than a second
      # "apply" gesture nobody would find.
      @tracing_endpoint_field : RaylibWidgets::LineEdit = RaylibWidgets::LineEdit.new

      # The CA that signed the collector's certificate. Seeded from the
      # **raw** setting rather than the expanded one, so a person who
      # typed `~/.config/burl/observability-ca.crt` sees that again next
      # time rather than their home directory spelled out —
      # `Settings#tracing_ca_file` expands on the way *out* for OpenSSL's
      # benefit, and this field is the way in.
      @tracing_ca_field : RaylibWidgets::LineEdit = RaylibWidgets::LineEdit.new

      # Why the checkbox refused to latch on, or `nil`.
      #
      # **This is the whole of ADR-0044 §7's "refuse at the moment it is
      # made".** A CA path that will not load is a statement about the
      # local filesystem that is false the instant it is typed and will
      # never become true on its own, so it is refused while the person
      # is looking at the panel — before any socket, before any export,
      # before there is a `Health` with an opinion. Cleared on the way
      # into the panel and on every edit to either field, on
      # `@serve_error`'s own "cleared on the way in" rule: a refusal
      # about a path somebody has since retyped is the panel describing a
      # configuration it is no longer holding.
      @tracing_refusal : String? = nil

      # What the "Send a test span" button last reported, or `nil`.
      #
      # The trace id is printed **before** anybody goes looking for it in
      # a trace viewer, which is the entire reason the button exists: a
      # person who has to find their own span in Grafana by guessing at
      # the time window cannot tell "it did not arrive" from "I searched
      # wrong".
      @tracing_test_result : String? = nil

      # The status sentence **as it was drawn**, truncated and all, on
      # the same "report the frame that happened" contract
      # `@drawn_settings_shader_message` and the footer's text zones
      # keep. Read by `#manifest_tracing`.
      @drawn_tracing_status : String = ""

      # Where the two fields ended up this frame, so a click can focus
      # one. Recomputed by the draw and read by `#update_tracing` on the
      # next frame, exactly as `@serve_url_rect` is; `nil` while the
      # panel is shut, so a stale rect cannot take a click for a field
      # that is not on screen.
      @tracing_endpoint_rect : Tuple(Int32, Int32, Int32, Int32)? = nil
      @tracing_ca_rect : Tuple(Int32, Int32, Int32, Int32)? = nil

      # `#open_theme_editor!`'s flag, for its reason and not by
      # imitation: the door into this panel is the settings popup's
      # `Tracing...` row, raygui responds to a button that is *held*
      # rather than only to one newly pressed, and this panel puts a
      # checkbox and two buttons over the strip that row sits in. A
      # mousedown on the row and a mouseup 50ms later would otherwise be
      # fifty milliseconds of a control underneath reading a pointer
      # inside itself.
      @tracing_press_swallowed : Bool = false

      # Every pixel this panel is responsible for, on
      # `#serve_panel_bounds`' own "one source rather than a second
      # guess" argument — read by the draw, the click-away test,
      # `#modal_overlay_bounds` and `app_regions.cr`'s declaration.
      def tracing_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {TRACING_PANEL_MAX_W, @window_w - 2 * TRACING_PANEL_MARGIN}.min
        h = {TRACING_PANEL_MAX_H, content_h - 2 * TRACING_PANEL_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      private def in_tracing_panel?(px : Int32, py : Int32) : Bool
        x, y, w, h = tracing_panel_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # The door, from the settings panel's `Tracing...` row and from a
      # scripted `tracing` step.
      def open_tracing_panel! : Nil
        @mode = Mode::Tracing
        @tracing_press_swallowed = Raylib::MouseButton::Left.down?
        prepare_tracing_state!
      end

      # Plan 186 slice 9b: the panel Decorate mode freezes, set up as
      # `#open_tracing_panel!` sets it up, with no mode and no press
      # swallowed (`#prepare_frozen_theme_editor!` says why).
      def prepare_frozen_tracing! : Nil
        @tracing_press_swallowed = false
        prepare_tracing_state!
      end

      private def prepare_tracing_state! : Nil
        # Both dropdowns and the strip cleared on the way *out* of the
        # settings panel, exactly as `#open_theme_editor!` does: the flag
        # is the control's whole memory, and leaving one set would reopen
        # that panel with a list hanging under a row nobody clicked.
        @wrap_dropdown_open = false
        @theme_dropdown_open = false
        @settings_menu.close
        @tracing_endpoint_field.set(@settings.tracing_endpoint)
        @tracing_ca_field.set(@settings.tracing_ca_file_typed)
        @tracing_focus = "endpoint"
        @tracing_refusal = nil
        @tracing_test_result = nil
      end

      def tracing_focus_next! : Nil
        @tracing_focus = @tracing_focus == "endpoint" ? "ca" : "endpoint"
      end

      # `type:` and the real keyboard both land here, through
      # `App#type_char`'s router — the reason `#theme_type_char` exists
      # one panel over: a field a script cannot type into is a field
      # nothing verifies.
      def tracing_type_char(ch : Char) : Nil
        return unless field = focused_field
        commit_tracing_fields! if field.insert_char(ch)
      end

      # Both fields write straight through to `settings.json`, and the
      # single method is why: the checkbox validates the CA *path that is
      # currently set*, so a field holding text the settings do not have
      # would make the refusal describe a configuration nobody is in.
      #
      # An edit also clears the refusal, on `@tracing_refusal`'s own
      # rule -- and clears the test result, because `Queued. Trace id ...`
      # names a span queued for the address that was in the field when
      # the button was pressed.
      def commit_tracing_fields! : Nil
        @settings.tracing_endpoint = @tracing_endpoint_field.text
        @settings.tracing_ca_file = @tracing_ca_field.text
        @tracing_refusal = nil
        @tracing_test_result = nil
        @settings.save
      end

      # The checkbox, and **the one place in this slice where a refusal
      # happens** (ADR-0044 §7).
      #
      # Turning it *off* is unconditional: a person switching telemetry
      # off may not be blocked by the configuration being wrong, which is
      # the state they are most likely to be switching it off from.
      #
      # Turning it *on* builds the TLS context first.
      # `Transport.tls_context` is `SSL_CTX_load_verify_locations` behind
      # one method, it raises `ConfigurationError` for a CA file that is
      # missing, unreadable or not a certificate, and that is precisely
      # the property §7 leans on: *"the checkbox cannot latch on over a
      # CA path that was typed wrong, because there is no object to
      # enable"*. A checkbox showing on while nothing exports is the
      # failure that section exists to forbid.
      #
      # It is built for **any** endpoint scheme rather than only for
      # `https`, and that is deliberate. A CA supplied beside a plain
      # `http` endpoint is a person who believes they have TLS and does
      # not — `Transport`'s constructor refuses that pairing outright for
      # the same reason — and a panel that only checked the file when it
      # happened to matter would be silent in exactly the case where the
      # person's belief is furthest from the truth.
      def toggle_tracing_enabled! : Nil
        @tracing_test_result = nil
        if @settings.tracing_enabled
          set_tracing_enabled!(false)
          return
        end
        @tracing_refusal = nil
        ca = @settings.tracing_ca_file
        unless ca.empty?
          begin
            Burl::OTel::Transport.tls_context(ca)
          rescue Burl::OTel::ConfigurationError
            # The wireframe's own sentence rather than OpenSSL's, which
            # is `error:80000002:system library::No such file or
            # directory` and names neither the file nor the repair.
            # `TracingStatus` owns the wording for every other failure;
            # this one is written here because it is the only refusal
            # that happens outside a `Health` record entirely.
            @tracing_refusal = "Cannot read that certificate file. Nothing is being sent."
            return
          end
        end
        set_tracing_enabled!(true)
      end

      # The committing method every surface meets at, on the settings
      # panel's own `set_*!` shape — so "clicked the checkbox" and
      # "dispatched `tracing-toggle`" cannot drift apart in what they
      # persist.
      private def set_tracing_enabled!(value : Bool) : Nil
        return if value == @settings.tracing_enabled
        @settings.tracing_enabled = value
        @settings.save
      end

      # One span, now, and say which one.
      #
      # `Burl::Trace.tracer` rather than a tracer built here: this panel
      # must not be the second place a burl process decides what its
      # tracer is (`Burl::Trace`'s header — *"the first one to need a
      # second tracer would have found three answers to which one is
      # live"*). With nothing installed that is the disabled singleton,
      # whose span carries OTLP's all-zero invalid context, so the id is
      # not printed and the button says what actually happened instead.
      def send_test_span! : Nil
        unless Burl::Trace.active?
          @tracing_test_result = "Tracing is not running in this burl. Nothing was sent."
          return
        end
        trace_id = ""
        Burl::Trace.tracer.span("burl.tracing.test") do |span|
          trace_id = span.trace_id.hexstring
        end
        # **"Queued", not "Sent", and the real-display pass is why.**
        #
        # The comment this replaces already conceded the point -- *"the
        # span reached the exporter's queue"* -- and said `Sent.` anyway.
        # Driven on a real display the two lines appear together, and
        # they contradict each other in the panel:
        #
        #     On. Nothing has been sent yet.
        #     Sent. Trace id c97da0c2df044e3e02f26deda89ab510.
        #
        # Both are true. The status line is `Health`, which knows what
        # left the process; this line is the button, which knows what
        # entered the queue. **Measured: nothing had reached a real sink
        # at 2.5 s, and 733 bytes had at 9 s** -- the batch boundary is
        # five seconds, so the gap is a design property rather than a
        # race, and it is wide enough for a person to read both lines.
        #
        # Claiming a send burl has not made is ADR-0044 §7's shape in
        # miniature, which is the one thing this panel exists not to do.
        # The trace id is still printed, because printing it BEFORE
        # anybody goes looking is the whole point of the button.
        #
        # **PROPOSED WORDING, pending Paul.** User-facing text is his
        # call rather than mine; *Open* carries it beside the crash
        # notice, with the measurement above.
        @tracing_test_result = "Queued. Trace id #{trace_id}."
      end

      # What the panel says about whether telemetry is arriving.
      #
      # Every term comes from `Burl::Trace.tracer.health` — ADR-0044 §7's
      # *"one record ... and no second source of truth"* — except the
      # refusal, which exists precisely because it happens before any
      # export and therefore before that record can know anything.
      def tracing_status_line : String
        TracingStatus.line(Burl::Trace.tracer.health,
          enabled: @settings.tracing_enabled,
          refusal: @tracing_refusal)
      end

      private def update_tracing : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["escape"].call
          return
        end

        # The fields have the keyboard whenever the panel is open. Tab
        # moves between them; the rest is `app_text_field.cr`'s router,
        # on every other field-bearing mode's shape.
        if @accel_down.call
          update_text_field_accel
        else
          @actions["tracing-focus-next"].call if Raylib::KeyboardKey::Tab.pressed?
          update_text_field_keys
          while (ch = Raylib.get_char_pressed) > 0
            tracing_type_char(ch.chr)
          end
        end

        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # A click into a field takes the keyboard. Tab alone would make
        # the second field reachable only by somebody who already knew,
        # which is #441's shape (Paul was told the calendar existed and
        # could not find it) — and the panel draws no Tab hint, because
        # the approved frames do not have one.
        if tracing_hit?(@tracing_endpoint_rect, mx, my)
          @tracing_focus = "endpoint"
          return
        end
        if tracing_hit?(@tracing_ca_rect, mx, my)
          @tracing_focus = "ca"
          return
        end
        # A press inside the panel belongs to whichever raygui control is
        # under it, which hit-tests itself later this same frame in
        # `#draw` — `#update_settings`' and `#update_serve`'s own reason
        # for the identical early return.
        return if in_tracing_panel?(mx, my)
        @actions["escape"].call
      end

      private def tracing_hit?(rect : Tuple(Int32, Int32, Int32, Int32)?,
                               px : Int32, py : Int32) : Bool
        return false unless r = rect
        px >= r[0] && px < r[0] + r[2] && py >= r[1] && py < r[1] + r[3]
      end

      private def draw_tracing_panel : Nil
        x, y, w, h = tracing_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, tracing_border_color)
        record_thin_outline("panel.tracing.border", x, y, w, h)

        # `#draw_theme_editor`'s own read-then-clear, and its comment's
        # warning with it: the flag is cleared on the frame the button
        # comes up, so re-reading it after the clear would skip the
        # unlock and leave raygui locked for the rest of the session.
        swallow = @tracing_press_swallowed
        @tracing_press_swallowed = false unless Raylib::MouseButton::Left.down?
        Raygui.lock if swallow

        draw_text("Tracing", x + TRACING_PANEL_PAD, y + 5, MENU_FONT_SIZE, Palette.text)
        draw_hrule(x + 1, y + TRACING_TITLE_H, w - 2, tracing_border_color)

        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)

        left = x + TRACING_PANEL_PAD
        text_w = w - 2 * TRACING_PANEL_PAD
        row = y + TRACING_TITLE_H + TRACING_PANEL_PAD

        # **"No note text" is in the sentence a person reads**, not only
        # in ADR-0044 §3 and not only in `Redact`. The whole feature asks
        # somebody to let their editor talk to a server, and the answer
        # to "what does it send" belongs where the decision is made.
        row = draw_tracing_wrapped(
          "Sends timings about this notebook's saves and reloads to a " \
          "collector you run. No note text.",
          left, row, text_w, Palette.muted)
        row += TRACING_PANEL_PAD

        row = draw_tracing_checkbox(left, row)
        row += TRACING_PANEL_PAD // 2
        draw_hrule(left, row, text_w, tracing_border_color)
        row += TRACING_PANEL_PAD

        row = draw_tracing_field_block("Collector address", @tracing_endpoint_field,
          "https://host:4318", left, row, text_w, @tracing_focus == "endpoint")
        @tracing_endpoint_rect = @tracing_last_field_rect
        row = draw_tracing_field_block("Certificate authority file", @tracing_ca_field,
          "The CA that signed the collector's certificate",
          left, row, text_w, @tracing_focus == "ca")
        @tracing_ca_rect = @tracing_last_field_rect

        # A blank line before the status, as the approved frames draw it:
        # it is a sentence about the whole panel rather than a hint about
        # the field above it, and abutting the CA hint made it read as
        # one.
        row += TRACING_PANEL_PAD // 2
        row = draw_tracing_status(left, row, text_w)
        if result = @tracing_test_result
          draw_text(Footer.truncate(result, text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
            left, row, MENU_FONT_SIZE, Palette.text)
        end

        draw_tracing_buttons(x, y, w, h, text_w)
        Raygui.unlock if swallow
      end

      # Where `#draw_tracing_field_block` left its box, so the caller can
      # keep it for the next frame's hit test. An ivar rather than a
      # second return value because the row this method returns is what
      # every other drawer in this file returns, and a `Tuple` of the two
      # would make the common caller unpack something it does not want.
      @tracing_last_field_rect : Tuple(Int32, Int32, Int32, Int32)? = nil

      private def draw_tracing_wrapped(text : String, x : Int32, row : Int32,
                                       text_w : Int32, colour : Raylib::Color) : Int32
        Footer.wrap(text, text_w, TRACING_TEXT_MAX_LINES) { |s|
          measure_text(s, MENU_FONT_SIZE)
        }.each do |line|
          draw_text(line, x, row, MENU_FONT_SIZE, colour)
          row += TRACING_LINE_H
        end
        row
      end

      # `GuiCheckBox` returns 0 unconditionally in raygui 4.0 and toggles
      # through the pointer instead — `app_settings.cr`'s own note, and
      # the same reason the change is read back by comparison rather than
      # believed from the return value.
      #
      # **The read-back dispatches the action rather than assigning**,
      # which is the difference between this checkbox and the serve
      # panel's two: `#toggle_tracing_enabled!` may refuse, and a direct
      # assignment here would latch the box on over a CA that cannot
      # load — the exact thing ADR-0044 §7 forbids, arrived at by
      # copying a neighbour.
      private def draw_tracing_checkbox(left : Int32, row : Int32) : Int32
        enabled = @settings.tracing_enabled
        box = Raylib::Rectangle.new(
          x: left.to_f32, y: row.to_f32,
          width: TRACING_CONTROL_H.to_f32, height: TRACING_CONTROL_H.to_f32)
        Raygui.check_box(box, Pointer(LibC::Char).null, pointerof(enabled))
        @actions["tracing-toggle"].call if enabled != @settings.tracing_enabled
        draw_text("Send traces to a collector",
          left + TRACING_CONTROL_H + 6, row + 2, MENU_FONT_SIZE, Palette.text)
        row + TRACING_LINE_H
      end

      # A label, the field, and a hint under it — the approved frames'
      # own stack, and `#draw_pull_ask`'s reason for a label per field
      # rather than one caption over both: *"width implies it and
      # implication is not a label"*.
      private def draw_tracing_field_block(label : String,
                                           field : RaylibWidgets::LineEdit,
                                           hint : String,
                                           x : Int32, row : Int32, text_w : Int32,
                                           focused : Bool) : Int32
        draw_text(label, x, row, MENU_FONT_SIZE, Palette.muted)
        row += TRACING_LINE_H
        Raylib.draw_rectangle(x, row, text_w, TRACING_FIELD_H, RENAME_FIELD_BG)
        draw_thin_outline(x, row, text_w, TRACING_FIELD_H,
          focused ? Palette.text : find_border_color)
        text_y = row + (TRACING_FIELD_H - MENU_FONT_SIZE) // 2
        # **Only the focused field draws a caret**, as in the Serve panel
        # (`#draw_pull_field`). Two boxes each with a bar say the keyboard
        # is in both, and the focus outline alone does not separate them:
        # `Palette.text` against `find_border_color` is two dark greys,
        # side by side, at 16px.
        # Both draw only the part of the text in view, as the Serve fields
        # do, so a long address scrolls rather than drawing past the box
        # (plan 285 backlog). The box, the text drawn and the caret are
        # recorded so a rule can hold the last two inside the first.
        field_w = text_w - 8
        shown = line_edit_shown(field, field_w, MENU_FONT_SIZE)
        record_region("panel.tracing.field", x, row, text_w, TRACING_FIELD_H)
        shown_w = measure_text(shown, MENU_FONT_SIZE)
        record_region("panel.tracing.field_text", x + 4, text_y, shown_w, MENU_FONT_SIZE) if shown_w > 0
        if focused
          draw_line_edit(field, x + 4, text_y, MENU_FONT_SIZE, width: field_w)
          record_region("panel.tracing.caret", line_edit_caret_x(field, x + 4, MENU_FONT_SIZE), text_y,
            FIND_CARET_W, MENU_FONT_SIZE)
        else
          draw_text(shown, x + 4, text_y, MENU_FONT_SIZE, Chrome.ink)
        end
        @tracing_last_field_rect = {x, row, text_w, TRACING_FIELD_H}
        row += TRACING_FIELD_H + 2
        draw_text(Footer.truncate(hint, text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
          x, row, MENU_FONT_SIZE, Palette.muted)
        row + TRACING_LINE_H + TRACING_PANEL_PAD // 2
      end

      # The sentence, and the one place it is recorded for the manifest.
      #
      # Red when it is a refusal, on `SERVE_WARNING`'s terms: the panel
      # can afford a colour for the one line in it that is a warning
      # rather than a status, and this is the line a person has to act
      # on before anything works at all.
      private def draw_tracing_status(x : Int32, row : Int32, text_w : Int32) : Int32
        line = tracing_status_line
        @drawn_tracing_status = line
        draw_tracing_wrapped(line, x, row, text_w,
          @tracing_refusal ? TRACING_ERROR : Palette.text)
      end

      # Both buttons, always, side by side and anchored to the panel
      # bottom rather than flowed after the content — `#draw_serve_panel`'s
      # own arrangement, so the pair sits still while the status line
      # grows from one wrapped line to three.
      private def draw_tracing_buttons(x : Int32, y : Int32, w : Int32, h : Int32,
                                       text_w : Int32) : Nil
        button_y = y + h - TRACING_PANEL_PAD - TRACING_BUTTON_H
        half = (text_w - TRACING_PANEL_PAD) // 2
        test_btn = Raylib::Rectangle.new(
          x: (x + TRACING_PANEL_PAD).to_f32, y: button_y.to_f32,
          width: half.to_f32, height: TRACING_BUTTON_H.to_f32)
        close_btn = Raylib::Rectangle.new(
          x: (x + TRACING_PANEL_PAD + half + TRACING_PANEL_PAD).to_f32, y: button_y.to_f32,
          width: half.to_f32, height: TRACING_BUTTON_H.to_f32)
        @actions["tracing-test"].call if Raygui.button(test_btn, "Send a test span") != 0
        @actions["escape"].call if Raygui.button(close_btn, "Close") != 0
      end

      # One of `#build_actions`' tables; see `app_actions.cr` for how they
      # are merged. Every gesture this panel has is here by name, on that
      # method's own rule: a control reachable only by a mouse press is a
      # control no render scenario can drive, and a checkbox that decides
      # whether an editor talks to the network is the last one that
      # should be exercised by a path no test takes.
      private def tracing_actions : Hash(String, Proc(Nil))
        verb_table({
          # The door, from the settings panel's `Tracing...` row and from
          # a scripted step — `"theme-editor"`'s shape exactly.
          "tracing" => -> { open_tracing_panel! },
          # The checkbox's own verb, and the one that may refuse. Named
          # rather than left to the raygui read-back for the reason
          # `"trust-shaders"` gives one panel over: a decision about
          # whether this editor talks to the network reachable only
          # through a mouse press is a decision no spec and no render
          # scenario can drive.
          "tracing-toggle"     => -> { toggle_tracing_enabled! },
          "tracing-focus-next" => -> { tracing_focus_next! },
          "tracing-test"       => -> { send_test_span! },
        })
      end
    end
  end
end

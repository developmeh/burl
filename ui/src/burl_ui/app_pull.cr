require "raylib-cr/raygui"
require "./app"
require "./footer"

module Burl
  module UI
    # Pull a snapshot from a host and preview draining it (#434, #323
    # phase 2).
    #
    # ## The door it does not open
    #
    # **No `require "burl-backend/burl/serve"` here, deliberately.**
    # `app_serve.cr` opens that door and `ui/spec/serve_require_spec.cr`
    # asserts it is the only file under `ui/src` that does -- the
    # guarantee that replaced "the serve tree is not linked at all" when
    # #394 linked it. A require here would be a second opener, and the
    # spec would fail, correctly: it is checking that a door opens
    # because somebody decided to open it. This file *uses* what that
    # one opened, which is not the same act, and the constant resolves
    # because requires are global to the binary rather than to the file.
    #
    # ## Three steps, and the first one moves no bytes
    #
    # `burl-backend pull` established the order and ADR-0034 SS5 the
    # reason: ask `/roots` first, because a fetch that was never going to
    # be drainable is tens of megabytes nobody needed. So:
    #
    # 1. **Check** -- `/roots`, then `Import.shared_base`, which raises
    #    `Refused` when the two files share no history. The panel says
    #    which base a merge would use, before anything is transferred.
    # 2. **Fetch** -- to a named path shown *before* the button, with the
    #    footer counting bytes.
    # 3. **Preview** -- straight into `Mode::MergePreview`, which is
    #    #434a's panel and knows nothing about the network. The drain is
    #    still a decision made at this screen, which is ADR-0034 SS11 and
    #    #149 both: there is no network verb that applies.
    #
    # ## Why the fetch is on a fiber, and why the progress hook yields
    #
    # `Serve::Client.fetch` streams to completion. Called from the frame
    # loop it would freeze the window for the length of a 63 MB
    # transfer, so it is `spawn`ed -- and `ui.cr`'s frame loop has a
    # `Fiber.yield` whose comment anticipates exactly this ("a `spawn`
    # added here later for an unrelated reason should not have to
    # remember to also add this line").
    #
    # That gives the fetch a turn per frame. The opposite hazard is the
    # one that needs handling here: a fiber runs until it *blocks*, and
    # on a fast link the socket usually has more bytes ready, so the
    # fetch could hold the scheduler for a long stretch and stall the
    # window it is supposed to be drawing progress into. The progress
    # callback is called once per buffer, which makes it the natural
    # yield point -- so this one records the count **and yields**. The
    # hook earns its keep twice: it is how the footer knows, and it is
    # how the frame gets back.
    class App
      # 440, matching `SERVE_PANEL_MAX_W` rather than the preview's 520,
      # and found by driving the real binary rather than by the golden.
      #
      # At 520 the panel spans x 340..860 in the default 800x450 window,
      # and the CONTEXT column starts at 830 -- so it overlapped, and the
      # column's text drew *over* the panel, because the panes are drawn
      # after the overlays. The `pull-panel-open` golden could not show
      # it: that scenario asks for 1000x700 (the two-pane ink-ratio
      # floor, #241), where 520 centred stops at 760 and never reaches
      # the column. The serve panel has never hit this because 440 is
      # narrow enough, which is the width this now borrows.
      #
      # The draw order is the deeper answer and is deliberately not
      # changed here: an overlay drawn under a pane is #265's class
      # (overlays overhanging the footer) and wants one decision across
      # every panel rather than a fourth surface quietly working around
      # it.
      PULL_PANEL_MAX_W    = 440
      PULL_PANEL_MAX_H    = 260
      PULL_PANEL_MARGIN   =  16
      PULL_PANEL_PAD      =  10
      PULL_TITLE_H        =  26
      PULL_LINE_H         =  18
      PULL_FIELD_H        =  24
      PULL_BUTTON_H       =  28
      PULL_BORDER         = Raylib::DARKGRAY
      PULL_ERROR          = Raylib::RED
      PULL_TEXT_MAX_LINES = 2
      # Where a pulled snapshot lands, beside the notebook.
      #
      # A directory rather than a sibling file, and named per host and
      # timestamp rather than reused: `Serve::Client.fetch` refuses an
      # existing destination (`refuse_existing!`), so a reused name makes
      # the second pull fail on housekeeping rather than on anything
      # real. Unique names also mean a person can find and delete what
      # accumulated without guessing which of two files is which.
      #
      # Shown in the panel **before** the fetch starts rather than
      # reported after it -- say where the bytes are going before the
      # button, which is what #433 is asking for across every other
      # surface that writes a file.
      PULL_DIR = ".pulls"

      # Which of the three steps the panel is on. A string rather than an
      # enum for the reason the manifest reads it: it is drawn, it is
      # asserted by a render rule, and an enum would be spelled one way
      # here and another way there.
      @pull_stage : String = "ask"
      # `RaylibWidgets::LineEdit`, not `Raygui.text_box`, and this is not
      # a preference. `app_text_field.cr`'s header: raygui reads the
      # keyboard *inside its own draw call*, and every step of a
      # `BURL_UI_SCRIPT` scenario runs before the first frame -- so a
      # raygui field is invisible to the render harness by construction,
      # which #166 found the hard way. Typing routes through
      # `App#type_char`, and `#focused_field` gains one arm.
      #
      # Two fields is the first time that router has had to choose
      # *within* a mode. `@pull_focus` is that choice and Tab moves it,
      # because a host is an address and a code and neither is guessable
      # from the other.
      @pull_url_field = RaylibWidgets::LineEdit.new
      @pull_code_field = RaylibWidgets::LineEdit.new
      @pull_focus : String = "url"
      @pull_error : String? = nil
      # What `#pull_check!` learned: the base a drain would use, and how
      # many roots the two files share. Nil until asked.
      @pull_base : String? = nil
      @pull_shared : Int32 = 0
      # The host's identity, kept from step one so step two fetches
      # against the same key rather than re-authenticating and
      # re-pinning. `@pull_verdict` is the sentence the panel draws.
      @pull_identity : Burl::Serve::Client::Identity? = nil
      @pull_fingerprint : String? = nil
      @pull_verdict : String? = nil
      # The fetch in flight: where it is going, how far it has got, and
      # how big the host said it would be. `@pull_done` is the fiber's
      # only way to speak to the frame loop -- set last, after the file
      # is whole, so a frame that sees it can trust everything above it.
      @pull_destination : String? = nil
      @pull_bytes : Int64 = 0
      @pull_total : Int64? = nil
      @pull_done : Bool = false
      @pull_failed : String? = nil

      def pull_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {PULL_PANEL_MAX_W, @window_w - 2 * PULL_PANEL_MARGIN}.min
        h = {PULL_PANEL_MAX_H, content_h - 2 * PULL_PANEL_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      private def in_pull_panel?(px : Int32, py : Int32) : Bool
        x, y, w, h = pull_panel_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      def open_pull! : Nil
        @mode = Mode::Pull
        @pull_stage = "ask"
        @pull_error = nil
        @pull_base = nil
        @pull_shared = 0
        @pull_destination = nil
        @pull_identity = nil
        @pull_fingerprint = nil
        @pull_verdict = nil
        @pull_bytes = 0
        @pull_total = nil
        @pull_done = false
        @pull_failed = nil
      end

      def close_pull! : Nil
        # The fetch fiber is deliberately **not** cancelled, because it
        # cannot be: Crystal has no way to interrupt a fiber blocked in
        # IO, and a half-written `.partial` is exactly what
        # `Serve::Client`'s resume path exists for. Closing the panel
        # abandons the *interest*, not the transfer; the bytes on disk
        # stay resumable and the next pull to the same host finds them.
        @pull_stage = "ask"
        @pull_error = nil
      end

      # Step one: ask `/roots` and work out the base, before a byte
      # moves. Synchronous on purpose -- this is one small JSON response
      # off a socket, against a 16-66ms frame budget, and the whole
      # reason it comes first is that it is the cheap question.
      def pull_check! : Nil
        @pull_error = nil
        url = @pull_url_field.text.strip
        code = @pull_code_field.text.strip
        if url.empty? || code.empty?
          @pull_error = "a host address and a code are both required"
          return
        end
        begin
          # **Authenticate before asking anything**, which is what
          # `burl-backend pull` does through `#host_identity` and is not
          # optional politeness: `Serve::Client.authenticate` is what
          # pins the host's key in `KnownHosts` on first sight and
          # verifies it on every sight after (ADR-0034). Passing no
          # identity would compile, work, and quietly give this surface
          # a weaker guarantee than the CLI it is modelled on -- so the
          # verdict is kept and drawn rather than discarded, because
          # "new; pinned" and "pinned" are the two states trust-on-first-
          # use exists to let a person tell apart.
          identity, verdict = Burl::Serve::Client.authenticate(url, code)
          @pull_identity = identity
          @pull_fingerprint = identity.fingerprint
          @pull_verdict = case verdict
                          in Burl::Serve::KnownHosts::Verdict::Matched    then "pinned"
                          in Burl::Serve::KnownHosts::Verdict::Pinned     then "new; pinned now"
                          in Burl::Serve::KnownHosts::Verdict::Unpinnable then "not pinned: that address names no host"
                          end
          answer = Burl::Serve::Client.roots(url, code, identity)
          @pull_shared = answer.shared_with(@db.merkle.roots.map(&.hash)).size
          @pull_base = Burl::Import.shared_base(@db, answer.roots.map(&.hash))
          @pull_destination = pull_destination_for(url)
          @pull_stage = "related"
        rescue ex
          # `Import::Refused` reads well on its own -- "no shared root:
          # this database names no tree that host also names..." is
          # written for a terminal and is the sentence a person needs
          # here too. Anything else is named by class, on
          # `#start_serving!`'s shape.
          @pull_error = ex.is_a?(Burl::Import::Refused) ? ex.message : "#{ex.class}: #{ex.message}"
        end
      end

      # Step two: fetch, on a fiber, with the footer counting.
      def pull_fetch! : Nil
        return unless @pull_stage == "related"
        url = @pull_url_field.text.strip
        code = @pull_code_field.text.strip
        # Chosen at *check* time and reused here, not recomputed: the
        # panel drew this path before the button, and recomputing would
        # let the fetch go somewhere other than where the person was
        # told it would.
        destination = @pull_destination
        return unless destination
        @pull_bytes = 0
        @pull_total = nil
        @pull_done = false
        @pull_failed = nil
        @pull_stage = "fetching"

        Dir.mkdir_p(File.dirname(destination))
        spawn do
          begin
            Burl::Serve::Client.fetch(url, code, destination,
              identity: @pull_identity,
              progress: ->(so_far : Int64, total : Int64?) do
                @pull_bytes = so_far
                @pull_total = total
                # See the header: the hook is the yield point as well as
                # the counter, or a fast link starves the frame loop the
                # progress is being drawn into.
                Fiber.yield
                nil
              end)
          rescue ex
            @pull_failed = "#{ex.class}: #{ex.message}"
          ensure
            # Last, so a frame that sees this can trust everything above
            # it -- including a `@pull_failed` set on the way through.
            @pull_done = true
          end
        end
      end

      # `.pulls/<host>.burl` beside the notebook, or `<host>-2.burl`,
      # `-3` and so on when earlier pulls are still there.
      #
      # **A counter rather than a timestamp, and that is a decision the
      # render harness forced.** The first draft was
      # `<host>-20260907-192312.burl`, which is unique by construction
      # and is what a script would pick. It is also drawn in the panel
      # before the button (#433: say where the bytes are going), so it
      # would have made this panel's golden unreproducible for exactly
      # the reason `import-preview-open`'s base line did -- a wall clock
      # in drawn text is a golden that cannot be stable, and #449 is the
      # ticket for the missing override.
      #
      # Having been caught by that once already this afternoon, the
      # answer here is to not need it: a counter is deterministic given
      # the directory, so a scenario starting from an empty `.pulls/`
      # always draws the same name. It is also the better name to read --
      # `laptop.burl` and `laptop-2.burl` say which host and how many
      # times, where a timestamp says neither at a glance.
      #
      # Uniqueness is still what `Serve::Client.fetch`'s
      # `refuse_existing!` needs, and a file appearing between this
      # choice and the fetch is caught there rather than raced over
      # here.
      private def pull_destination_for(url : String) : String
        host = url.sub(%r{^https?://}, "").gsub(/[^A-Za-z0-9._-]/, "-")
        host = host[0, 40] if host.size > 40
        host = "host" if host.empty?
        dir = File.join(File.dirname(@db.path), PULL_DIR)
        candidate = File.join(dir, "#{host}.burl")
        n = 2
        while File.exists?(candidate)
          candidate = File.join(dir, "#{host}-#{n}.burl")
          n += 1
        end
        candidate
      end

      private def draw_pull_panel : Nil
        x, y, w, h = pull_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, PULL_BORDER)
        draw_text("Pull from a host", x + PULL_PANEL_PAD, y + 5,
          MENU_FONT_SIZE, Palette.text)
        draw_hrule(x + 1, y + PULL_TITLE_H, w - 2, PULL_BORDER)

        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)

        left = x + PULL_PANEL_PAD
        text_w = w - 2 * PULL_PANEL_PAD
        row = y + PULL_TITLE_H + PULL_PANEL_PAD

        case @pull_stage
        when "fetching"
          row = draw_pull_fetching(left, row, text_w)
        when "related"
          row = draw_pull_related(left, row, text_w)
        else
          row = draw_pull_ask(left, row, text_w)
        end

        if message = @pull_error
          # `SERVE_TEXT_MAX_LINES`' cap for its reason: `Footer.wrap`
          # truncates the folded remainder rather than growing past the
          # cap, so a refusal too long for the panel loses a tail
          # instead of overflowing it. Two, because `Import::Refused`'s
          # sentences are written to #200's length budget and fit.
          Footer.wrap(message, text_w, PULL_TEXT_MAX_LINES) { |s|
            measure_text(s, MENU_FONT_SIZE)
          }.each do |chunk|
            draw_text(chunk, left, row, MENU_FONT_SIZE, PULL_ERROR)
            row += PULL_LINE_H
          end
        end

        button_y = y + h - PULL_PANEL_PAD - PULL_BUTTON_H
        button = Raylib::Rectangle.new(
          x: left.to_f32, y: button_y.to_f32,
          width: text_w.to_f32, height: PULL_BUTTON_H.to_f32)
        case @pull_stage
        when "fetching"
          # No verb while bytes are moving. Escape closes the panel and
          # leaves the transfer resumable (`#close_pull!` says why), so
          # there is nothing for a button to offer that Escape does not.
          Raygui.label(button, "fetching...")
        when "related"
          @actions["pull-fetch"].call if Raygui.button(button, "Fetch") != 0
        else
          @actions["pull-check"].call if Raygui.button(button, "Check") != 0
        end
      end

      # Step one's fields. Two, because a host is an address and a code,
      # and neither is guessable from the other.
      private def draw_pull_ask(left : Int32, row : Int32, text_w : Int32) : Int32
        # A label per field rather than one caption over both. The first
        # golden had "Address of the host, and the code it is showing:"
        # above a wide box and a narrow one, and nothing said which was
        # which -- width implies it and implication is not a label. A
        # code typed into the address field is the mistake this costs,
        # and it is one a person would blame on the code.
        draw_text("Address of the host", left, row, MENU_FONT_SIZE, Palette.muted)
        row += PULL_LINE_H
        draw_pull_field(@pull_url_field, left, row, text_w, @pull_focus == "url")
        row += PULL_FIELD_H + 6
        draw_text("Code it is showing", left, row, MENU_FONT_SIZE, Palette.muted)
        row += PULL_LINE_H
        draw_pull_field(@pull_code_field, left, row, 120, @pull_focus == "code")
        row += PULL_FIELD_H + 4
        draw_text("Tab moves between them", left, row, MENU_FONT_SIZE, Palette.muted)
        row + PULL_LINE_H
      end

      # `#draw_theme_hex_field`'s shape, plus a focus outline, because
      # this is the first panel with two fields and "which one has the
      # keyboard" is otherwise invisible.
      private def draw_pull_field(field : RaylibWidgets::LineEdit,
                                  x : Int32, y : Int32, w : Int32,
                                  focused : Bool) : Nil
        Raylib.draw_rectangle(x, y, w, PULL_FIELD_H, RENAME_FIELD_BG)
        draw_thin_outline(x, y, w, PULL_FIELD_H, focused ? Palette.text : FIND_BORDER)
        draw_line_edit(field, x + 4, y + (PULL_FIELD_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE)
      end

      # Step one's answer, which is the whole reason `/roots` is asked
      # before a byte moves: what a merge would use, and who the host
      # turned out to be.
      private def draw_pull_related(left : Int32, row : Int32, text_w : Int32) : Int32
        draw_text("#{@pull_shared} shared root(s)", left, row, MENU_FONT_SIZE, Palette.text)
        row += PULL_LINE_H
        if base = @pull_base
          draw_text("a merge would use #{base[0, 12]}", left, row,
            MENU_FONT_SIZE, Palette.text)
          row += PULL_LINE_H
        end
        # Both of the lines below **wrap**, and both were found
        # overflowing by driving the real binary rather than by the
        # golden -- which photographs the empty first stage at 1000x700
        # and can show neither. A `SHA256:` fingerprint is 43 characters
        # after its prefix and an absolute path is unbounded; at the
        # default 800x450 window both ran off the panel's right edge and
        # over the CONTEXT column.
        if fingerprint = @pull_fingerprint
          row = draw_pull_wrapped("host #{fingerprint} (#{@pull_verdict})",
            left, row, text_w)
        end
        row += PULL_LINE_H // 2
        # Where the bytes are going, before the button rather than after
        # (#433's ask, restated for this surface).
        #
        # Relative to the notebook, not absolute: the directory is the
        # one this database already lives in, so the interesting half is
        # `.pulls/<host>.burl` and the rest is the path the person is
        # already standing in -- the same argument `Footer.file_details`
        # makes for showing a basename.
        if destination = @pull_destination
          row = draw_pull_wrapped("into #{pull_relative(destination)}",
            left, row, text_w)
        end
        row
      end

      # A path shown the way the footer shows one: relative to the
      # notebook's own directory when it is under it, absolute only when
      # it is not.
      private def pull_relative(path : String) : String
        base = File.dirname(@db.path)
        path.starts_with?("#{base}/") ? path[(base.size + 1)..] : path
      end

      private def draw_pull_wrapped(text : String, left : Int32, row : Int32,
                                    text_w : Int32) : Int32
        Footer.wrap(text, text_w, PULL_TEXT_MAX_LINES) { |s|
          measure_text(s, MENU_FONT_SIZE)
        }.each do |line|
          draw_text(line, left, row, MENU_FONT_SIZE, Palette.muted)
          row += PULL_LINE_H
        end
        row
      end

      private def draw_pull_fetching(left : Int32, row : Int32, text_w : Int32) : Int32
        have = @pull_bytes
        total = @pull_total
        line = if total
                 "#{Footer.human_size(have)} of #{Footer.human_size(total)}"
               else
                 Footer.human_size(have)
               end
        draw_text(line, left, row, MENU_FONT_SIZE, Palette.text)
        row += PULL_LINE_H
        if destination = @pull_destination
          draw_text("into #{File.basename(destination)}", left, row,
            MENU_FONT_SIZE, Palette.muted)
          row += PULL_LINE_H
        end
        row
      end

      private def update_pull : Nil
        # The fiber's handoff, checked before input so a frame that
        # arrives after the fetch finished acts on it immediately rather
        # than a frame later.
        if @pull_stage == "fetching" && @pull_done
          if failure = @pull_failed
            @pull_stage = "related"
            @pull_error = failure
          elsif destination = @pull_destination
            # Straight into #434a's panel, which knows nothing about the
            # network: the fetched file is a copy on this disk like any
            # other, and `#preview_copy!` is the same call the "Import
            # from a copy..." row makes.
            @pull_stage = "ask"
            preview_copy!(destination)
            return
          end
        end

        if Raylib::KeyboardKey::Escape.pressed?
          @actions["escape"].call
          return
        end
        if @pull_stage == "ask"
          @actions["pull-focus-next"].call if Raylib::KeyboardKey::Tab.pressed?
          # The field's own keys and its character drain, on every other
          # field-bearing mode's shape: caret motion is not text and a
          # chord is neither.
          update_text_field_keys
          while (ch = Raylib.get_char_pressed) > 0
            focused_field.try(&.insert_char(ch.chr))
          end
        end
        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        return if in_pull_panel?(mx, my)
        @actions["escape"].call
      end
    end
  end
end

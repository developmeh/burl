require "raylib-compose"
require "./footer"

module Burl
  module UI
    # The footer bar as a surface of the composition kit (#571 slice 2):
    # a 1px rule, the system-menu trigger, the file details (or the
    # current operation's status line), the mode chips, and the save
    # state. Laid out from both ends -- the trigger is pinned left, the
    # save state right, the chips just inside it -- so the zone that can
    # be any length (the file details) is the one that gets whatever is
    # left and is truncated to fit.
    #
    # What the footer SAYS is still `Footer` (`footer.cr`); this is how
    # it is drawn and recorded, moved out of `App#draw_footer` with every
    # expression and every call in the same order, because the goldens
    # were recorded from them (ADR-0046). Raylib-free, so
    # `footer_surface_spec.cr` drives it headless.
    #
    # No filled background bar, unlike the mockup's grey strip: every
    # other surface in this app is `Palette.background` with 1px rules
    # dividing it (the pane divider is exactly this), and a filled bar
    # here would also make the render harness's "is the footer actually
    # drawn" ink check trivially true no matter what was in it.
    #
    # ## Why it asks its host rather than being handed a snapshot
    #
    # The menu trigger is a live button, and a click on it runs the
    # `"file-menu"` verb *in the middle of the draw* -- before the save
    # state and the mode chips are read. On the frame the menu opens,
    # the chips already show the new mode, and they did before the move.
    # A snapshot taken before the draw would show the old one. So the
    # surface asks `Host` for each value at the moment the old code
    # computed it, and the order of those questions is part of what
    # moved unchanged.
    class FooterSurface
      include RaylibCompose::Surface

      # What the footer reads from, and reports to, the app it is drawn
      # for. `App` implements it (`app_footer.cr`).
      module Host
        # "saved 14:32", "saving...", and the rest (`Footer.save_state`).
        abstract def footer_save_state : String
        # `Footer.chips` for the current mode: each label, and whether
        # it is lit.
        abstract def footer_chips : Array({String, Bool})
        # Open 360: this view cannot be edited, so the one `read-only`
        # chip replaces the pair above (note 257, R1c and A1).
        abstract def footer_read_only? : Bool
        # The whole file-details string, before truncation.
        abstract def footer_file_details : String
        # That string is a refused write, drawn in `Role::Error` (R7).
        abstract def footer_file_error? : Bool
        # The end of that string that is the notice that a code was used, nil
        # without one, and drawing what is left of it after truncation, in
        # the notice's color, which is not one of the canvas's roles.
        abstract def footer_file_notice : String?
        abstract def footer_notice_draw(text : String, x : Int32, y : Int32, size : Int32) : Nil
        # Whether the save zone, as `#footer_save_state` chose it, is a
        # failure (plan 196 S3-3), drawn in `Role::Error` as the file zone's
        # refusals are.
        abstract def footer_save_error? : Bool
        # The trigger was clicked this frame.
        abstract def footer_menu_pressed : Nil
        # Draws Decorate mode's line in the file zone and returns what it
        # drew, or nil when the zone shows the file (plan 186 slice 9).
        abstract def footer_mode_line(x : Int32, text_y : Int32, max_w : Int32, size : Int32) : String?
        # What reached the framebuffer, for the manifest.
        abstract def footer_drawn(file_text : String, save_text : String) : Nil
        # The `changes` chip as drawn, for its click, or nil on every
        # frame it was not (plan 409 slice 4). Told on every frame, before
        # the file zone, so a frame that drops the chip drops its target.
        abstract def footer_changes_drawn(rect : RaylibCompose::Rect?) : Nil
        # MR-PANE (note 1068): where the file zone drew "[ Proposals ]", or
        # nil when it did not, so a click goes where the link was drawn.
        abstract def footer_proposals_drawn(rect : RaylibCompose::Rect?) : Nil

        # The end of the file zone that a narrow window does not cut, or nil
        # (plan SAVEKEEPS slice 4), and where its two links were drawn.
        abstract def footer_file_tail : String?
        # A shorter form of the file zone's line `details`, used when the
        # zone cannot hold it, or nil when it has none.
        abstract def footer_file_short(details : String) : String?

        # `details` fitted to `room` by the host, when it has a way that keeps
        # more than a cut at the end does; nil for none. `measure` is the
        # width of a text in the zone.
        def footer_file_fit(details : String, room : Int32, measure : String -> Int32) : String?
          nil
        end

        abstract def footer_offer_drawn(open : RaylibCompose::Rect?, not_now : RaylibCompose::Rect?) : Nil

        # Where the file zone's line was drawn.
        abstract def footer_file_drawn(rect : RaylibCompose::Rect) : Nil
        # The bell (plan 369 slice 2, frames U2 and U3), drawn by the host
        # with its right edge at `right`, in the footer band at `y`, `h`
        # tall; the left edge it drew to, or nil for no bell. The host
        # draws it, as it draws the mode line, because the frames' counts
        # are bold and the questions' outline is the link colour, and the
        # kit has neither.
        abstract def footer_bell(right : Int32, y : Int32, h : Int32) : Int32?
        # The write conflicts' chip (plan 2052 S4), drawn by the host left
        # of the bell, with its right edge at `right`; its left edge, or nil
        # when nothing is owed. Laid out before the file zone, so the count
        # is never cut.
        abstract def footer_conflict_chip(right : Int32, y : Int32, h : Int32) : Int32?
        # Sync (plan 411, SYNCBUTTON), drawn by the host left of the mode
        # chips, with its right edge at `right`; its left edge, or nil when
        # this notebook has no computer to sync with. The bell and the
        # conflicts chip move left of it.
        abstract def footer_sync(right : Int32, y : Int32, h : Int32) : Int32?
      end

      # The `☰ menu` trigger's width. Wide enough for the label at
      # `FOOTER_FONT_SIZE` with raygui's own padding either side.
      MENU_W = 64
      # Gap between footer zones, and from the window's edges.
      PAD = 8
      # Horizontal padding inside a chip, and the gap between two of
      # them. Small: the pair is one control, not two buttons.
      CHIP_PAD = 4
      CHIP_GAP = 4
      # The `read-only` chip's fill and ink, each in one place. A grey
      # band with background-coloured text: the approved frames draw the
      # grey at 160, and no theme role is that grey, so this is the
      # nearest one that follows the theme (base04, #828282 in `BURL`).
      READ_ONLY_FILL = RaylibCompose::Role::Hint
      READ_ONLY_INK  = RaylibCompose::Role::Background
      # `☰` in the mockup, and it is not drawn here for the reason
      # `Burl::UI::Footer`'s own comment gives at length: U+2630 TRIGRAM
      # FOR HEAVEN is not in `Fonts::CODEPOINTS`, so it would draw as `?`.
      # The word is what the mockup puts beside the glyph anyway.
      MENU_LABEL = "menu"

      # The trigger's rectangle inside the footer's: pinned left, one
      # pixel under the rule, the rest of the bar's height. `App`'s
      # `#footer_menu_bounds` hit-tests against this same method.
      def self.menu_rect(footer : RaylibCompose::Rect) : RaylibCompose::Rect
        RaylibCompose::Rect.new(footer.x, footer.y + 1, MENU_W, footer.h - 1)
      end

      def initialize(@host : Host, @font_size : Int32)
      end

      # The chips' left edge: the right PAD, the save line, PAD, then the
      # chips and the gaps between them. `#draw` lays them out with this,
      # and the bell's popup anchors to it between frames (plan 369 slice
      # 2), when nothing drawn is there to ask: a script runs its steps
      # before the first frame.
      def self.chips_left(footer : RaylibCompose::Rect, save_w : Int32, chip_widths : Array(Int32)) : Int32
        save_x = footer.x + footer.w - PAD - save_w
        save_x - PAD - (chip_widths.sum + (chip_widths.size - 1) * CHIP_GAP)
      end

      # The widest save line that still leaves the file zone `keep_w` beside
      # the one `read-only` chip, by `#draw`'s own arithmetic: the right
      # PAD, the save line, PAD, the chip, PAD, the bell and PAD when there
      # is one (`bell_w`, plan 369 slice 2), the file zone, PAD, then the
      # menu trigger. Negative when the window cannot hold both.
      def self.save_room_beside_read_only(footer_w : Int32, keep_w : Int32, bell_w : Int32 = 0,
                                          & : String -> Int32) : Int32
        chip_w = yield(Footer::READ_ONLY) + 2 * CHIP_PAD
        bell = bell_w > 0 ? bell_w + PAD : 0
        footer_w - 4 * PAD - chip_w - bell - keep_w - MENU_W
      end

      def name : String
        "footer"
      end

      # The bell at the chips' left edge, minus PAD, so it moves with them
      # (plan 369 slice 2, U2), drawn by the host. Where the file zone ends:
      # the bell's left edge, or the chips' when there is no bell, and the
      # zone stops PAD short of it either way.
      private def draw_bell(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect, chips_x : Int32) : Int32
        bell_x = @host.footer_bell(chips_x - PAD, rect.y, rect.h) || return chips_x
        canvas.record("footer.bell", RaylibCompose::Rect.new(bell_x, rect.y + 2, chips_x - PAD - bell_x, rect.h - 4))
        bell_x
      end

      # Sync at the chips' left edge, minus PAD, recorded as `footer.sync`.
      # Where the zones left of it end now.
      private def draw_sync(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect, chips_x : Int32) : Int32
        x = @host.footer_sync(chips_x - PAD, rect.y, rect.h) || return chips_x
        canvas.record("footer.sync", RaylibCompose::Rect.new(x, rect.y + 2, chips_x - PAD - x, rect.h - 4))
        x
      end

      # The conflicts chip PAD left of `right_of` (the bell, or the chips),
      # recorded as `footer.conflicts`. Where the file zone ends now.
      private def draw_conflict_chip(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect, right_of : Int32) : Int32
        x = @host.footer_conflict_chip(right_of - PAD, rect.y, rect.h) || return right_of
        canvas.record("footer.conflicts", RaylibCompose::Rect.new(x, rect.y + 2, right_of - PAD - x, rect.h - 4))
        x
      end

      def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
        y = rect.y
        # A 1px rule as a *rectangle*, never `draw_line` (#324, #329):
        # the kit's `#hrule` fills `ThinLines.hrule_rect` and records the
        # same rectangle as `footer.rule`, so a decoration can bind to the
        # edge alone (#250, ADR-0024 §10 D2).
        canvas.hrule("footer.rule", rect.x, y, rect.w, RaylibCompose::Role::Rule)
        # Vertically centred by the same arithmetic the chips use, so
        # text and chip fills sit on one baseline.
        text_y = y + (rect.h - @font_size) // 2

        # Recorded by the button call itself, from the rectangle that is
        # its hit test, so a trigger that stops being drawn stops being
        # decoratable in the same edit.
        menu = FooterSurface.menu_rect(rect)
        @host.footer_menu_pressed if canvas.button("footer.menu", menu, MENU_LABEL, @font_size)

        save_text = @host.footer_save_state
        save_w = canvas.measure(save_text, @font_size)
        save_x = rect.x + rect.w - PAD - save_w
        canvas.text(save_text, save_x, text_y, @font_size,
          @host.footer_save_error? ? RaylibCompose::Role::Error : RaylibCompose::Role::Label)
        # Ticket #140. Every zone below is recorded with the width it was
        # actually measured at, not a nominal one. The band is `y + 2` by
        # `h - 4` rather than the text's own glyph box, matching the fill
        # the active chip draws, so a decoration bound to a zone paints
        # the strip the text sits in.
        canvas.record("footer.save", RaylibCompose::Rect.new(save_x, y + 2, save_w, rect.h - 4))

        read_only = @host.footer_read_only?
        chips = read_only ? [{Footer::READ_ONLY, true}] : @host.footer_chips
        widths = chips.map { |(label, _)| canvas.measure(label, @font_size) + 2 * CHIP_PAD }
        chips_x = FooterSurface.chips_left(rect, save_w, widths)
        x = chips_x
        changes_rect = nil
        chips.each_with_index do |(label, lit), i|
          # Plan 409 slice 4: the changes chip is a target of its own,
          # the band its fill would occupy, lit or not.
          if label == Footer::CHANGES && !read_only
            changes_rect = RaylibCompose::Rect.new(x, y + 2, widths[i], rect.h - 4)
            canvas.record("footer.changes", changes_rect)
          end
          # A filled band for the active chip rather than an outlined box
          # for both: the filled selection band is this app's word for
          # "this is the active one" everywhere else.
          fill = read_only ? READ_ONLY_FILL : RaylibCompose::Role::Highlight
          canvas.fill(RaylibCompose::Rect.new(x, y + 2, widths[i], rect.h - 4), fill) if lit
          ink = if read_only
                  READ_ONLY_INK
                else
                  lit ? RaylibCompose::Role::Ink : RaylibCompose::Role::Hint
                end
          canvas.text(label, x + CHIP_PAD, text_y, @font_size, ink)
          x += widths[i] + CHIP_GAP
        end
        # The strip as one target rather than one per chip (#140); the
        # trailing `- CHIP_GAP` undoes the gap the loop added past the
        # last chip.
        canvas.record("footer.chips", RaylibCompose::Rect.new(chips_x, y + 2,
          {x - CHIP_GAP - chips_x, 0}.max, rect.h - 4))
        @host.footer_changes_drawn(changes_rect)

        zone_end = draw_sync(canvas, rect, chips_x)
        zone_end = draw_bell(canvas, rect, zone_end)
        zone_end = draw_conflict_chip(canvas, rect, zone_end)

        file_x = menu.w + PAD
        # Decorate mode (plan 186 slice 9, ADR-0024 §10): the mode line
        # replaces the file details, as `footer.mode`, from the file zone's
        # left edge to the chips. `footer.file` is not emitted on these
        # frames, so a decoration bound to it never paints the mode line.
        if mode_text = @host.footer_mode_line(file_x, text_y, zone_end - PAD - file_x, @font_size)
          canvas.record("footer.mode", RaylibCompose::Rect.new(file_x, y + 2, zone_end - file_x, rect.h - 4))
          @host.footer_drawn(mode_text, save_text)
          return
        end
        file_text, tail = file_zone_text(canvas, zone_end - PAD - file_x)
        draw_file_text(canvas, file_text, file_x, text_y)
        # The *truncated* string's width: the zone is as wide as what
        # reached the framebuffer, not as wide as the path would have
        # liked to be.
        file_rect = RaylibCompose::Rect.new(file_x, y + 2,
          canvas.measure(file_text, @font_size), rect.h - 4)
        canvas.record("footer.file", file_rect)
        @host.footer_file_drawn(file_rect)
        link = file_text.index(Footer::PROPOSALS_LINK).try do |at|
          RaylibCompose::Rect.new(file_x + canvas.measure(file_text[0, at], @font_size), y + 2,
            canvas.measure(Footer::PROPOSALS_LINK, @font_size), rect.h - 4)
        end
        link.try { |r| canvas.record("footer.proposals", r) }
        @host.footer_proposals_drawn(link)
        draw_kept_links(canvas, rect, file_x, file_text, tail)

        @host.footer_drawn(file_text, save_text)
      end

      private def draw_file_text(canvas : RaylibCompose::Canvas, text : String, x : Int32, y : Int32) : Nil
        plain = text
        if notice = @host.footer_file_notice
          before = @host.footer_file_details.size - notice.size
          plain = text[0, before]
          @host.footer_notice_draw(text[before..], x + canvas.measure(plain, @font_size), y, @font_size) if text.size > before
        end
        canvas.text(plain, x, y, @font_size,
          @host.footer_file_error? ? RaylibCompose::Role::Error : RaylibCompose::Role::Label) unless plain.empty?
      end

      # The file zone's line, cut to `room`, and the end of it that is never cut.
      private def file_zone_text(canvas : RaylibCompose::Canvas, room : Int32) : {String, String}
        details = @host.footer_file_details
        tail = @host.footer_file_tail || ""
        room -= canvas.measure(tail, @font_size) unless tail.empty?
        words = details.rchop(tail)
        words = Footer::KEPT_OFFER_SHORT if !tail.empty? && canvas.measure(words, @font_size) > room
        if tail.empty? && canvas.measure(words, @font_size) > room
          measure = ->(text : String) { canvas.measure(text, @font_size) }
          words = @host.footer_file_fit(details, room, measure) || @host.footer_file_short(details) || words
        end
        text = Footer.truncate(words, room) do |s|
          canvas.measure(s, @font_size)
        end
        {text + tail, tail}
      end

      # The two links at the end of a kept text's offer (plan SAVEKEEPS slice 4).
      private def draw_kept_links(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect,
                                  file_x : Int32, file_text : String, tail : String) : Nil
        open, not_now = {Footer::KEPT_OPEN_LINK, Footer::KEPT_NOT_NOW_LINK}.map do |words|
          at = tail.empty? ? nil : file_text.rindex(words)
          next nil unless at
          RaylibCompose::Rect.new(file_x + canvas.measure(file_text[0, at], @font_size), rect.y + 2,
            canvas.measure(words, @font_size), rect.h - 4)
        end
        open.try { |r| canvas.record("footer.kept-open", r) }
        not_now.try { |r| canvas.record("footer.kept-not-now", r) }
        @host.footer_offer_drawn(open, not_now)
      end
    end
  end
end

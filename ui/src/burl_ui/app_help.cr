require "./app"
require "./help_text"

module Burl
  module UI
    # burl-ui(1) shown in-app (#352), so "how do I..." has an answer that
    # does not require a terminal. Follows on from #350 (the man pages
    # themselves) once that ticket had a page to show and nowhere in the
    # app pointed at it.
    #
    # ## Baked in at compile time, not shelled out to at runtime
    #
    # The text itself -- `HelpText::TEXT`/`LINES`/`.available?` -- lives
    # in `help_text.cr`, not here, on `fonts_charset.cr`'s own precedent:
    # this file `require`s `./app`, which wants raylib-cr, and
    # `checks.burl-ui-spec` vendors none, so the one thing worth
    # asserting about (that `mandoc`'s output stays inside
    # `Fonts::CODEPOINTS`, `help_text_spec.cr`) has to live somewhere a
    # raylib-free spec can reach. See that file for what it's built from
    # and why a missing build artifact degrades instead of failing the
    # compile.
    #
    # ## A new small viewer, not the body pane's machinery
    #
    # The body pane's wrap+scroll is `RaylibWidgets::TextEditor` --
    # cursor, undo, editing -- built for a note somebody is writing, not
    # a static string nobody can. Reusing it would mean either faking a
    # `Note` for text that is not one, or generalizing a widget three
    # other modes depend on for a fourth consumer that wants none of
    # what makes it a `TextEditor`. `HelpText::TEXT` is also already
    # wrapped, at build time, to a fixed column -- there is no runtime
    # reflow to do. What *is* reused is `RaylibWidgets::Scrollbar`: it
    # was already generic ("N items, M visible, an offset"), so
    # `@help_scroll` is a second instance of the same class the body
    # pane's own scroll is, not a new thing.
    class App
      # The panel, sized and clamped exactly the way `#conflict_panel_bounds`
      # is -- a fixed box centred on the window, shrunk to fit a small
      # one, nothing overhanging it.
      HELP_PANEL_MAX_W  = 560
      HELP_PANEL_MAX_H  = 380
      HELP_PANEL_MARGIN =  16
      HELP_PANEL_PAD    =  10
      HELP_LINE_H       =  16

      private def help_border_color : Raylib::Color
        Chrome.border
      end

      # Rebuilt fresh every time the "help" action opens the panel
      # (`app_actions.cr`), the same "nothing here survives a close"
      # rule `@conflicts`/`@theme_slot` follow for their own modes -- see
      # `Mode::Help`'s own comment for why `"escape"` needs no arm to
      # match.
      @help_scroll = RaylibWidgets::Scrollbar.new

      # Every pixel the panel can be responsible for. Bounds from this
      # one method, read by the draw, the click-away test and
      # `#modal_overlay_bounds`/`#emit_click_regions`, on
      # `#theme_panel_bounds`'s own "one source rather than a second
      # guess" argument.
      def help_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {HELP_PANEL_MAX_W, @window_w - 2 * HELP_PANEL_MARGIN}.min
        h = {HELP_PANEL_MAX_H, content_h - 2 * HELP_PANEL_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      private def in_help_panel?(px : Int32, py : Int32) : Bool
        x, y, w, h = help_panel_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      private def help_visible_rows(h : Int32) : Int32
        {(h - 2 * HELP_PANEL_PAD) // HELP_LINE_H, 1}.max
      end

      private def update_help : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["escape"].call
          return
        end
        _, _, _, h = help_panel_bounds
        @help_scroll.update(HelpText::LINES.size, help_visible_rows(h))
        wheel = Raylib.get_mouse_wheel_move
        @help_scroll.scroll(-(wheel * 3).to_i) unless wheel == 0

        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # A press inside the panel has nothing to route to -- there is
        # no control here, only text -- so it is swallowed rather than
        # read as a click-away the way `#update_theme_editor` reads one
        # outside its own panel.
        return if in_help_panel?(mx, my)
        @actions["escape"].call
      end

      # No drawn title of its own -- `HelpText::LINES[0]` already is one
      # (scdoc/mandoc's own `.TH` header names the page, centered,
      # exactly like this panel would have), and a second "burl-ui(1)"
      # above it read as a duplicate rather than a caption the first
      # time this was screenshotted.
      private def draw_help_panel : Nil
        x, y, w, h = help_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, help_border_color)
        record_thin_outline("panel.help.border", x, y, w, h)

        @help_scroll.update(HelpText::LINES.size, help_visible_rows(h))
        first = @help_scroll.offset
        last = {first + help_visible_rows(h), HelpText::LINES.size}.min
        row_y = y + HELP_PANEL_PAD
        (first...last).each do |i|
          draw_text(HelpText::LINES[i], x + HELP_PANEL_PAD, row_y, MENU_FONT_SIZE, Palette.text)
          row_y += HELP_LINE_H
        end
      end
    end
  end
end

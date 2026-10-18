require "raylib-compose"
require "raylib-widgets/scrollbar"
require "./help_text"

module Burl
  module UI
    # burl-ui(1) shown in-app (#352), as a panel of the composition kit
    # (#571 slice 1): the first of burl's panels drawn, recorded and named
    # through `RaylibCompose::Panel` rather than by `App` itself.
    #
    # Raylib-free, so `help_panel_spec.cr` can drive it headless; the
    # colours are roles, and `App#kit_canvas` resolves them. Every number
    # and every draw call is the one `app_help.cr` had before the move,
    # in the same order, because the render goldens were recorded from
    # them (ADR-0046).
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
    # was already generic ("N items, M visible, an offset"), so the
    # panel's scroll is a second instance of the same class the body
    # pane's own scroll is, not a new thing.
    class HelpPanel
      include RaylibCompose::Panel

      MAX_W  = 560
      MAX_H  = 380
      MARGIN =  16
      PAD    =  10
      LINE_H =  16

      # Sized and clamped exactly the way `#conflict_panel_bounds` is --
      # a fixed box centred on the window, shrunk to fit a small one,
      # nothing overhanging it.
      PLACEMENT = RaylibCompose::Placement::Centred.new(MAX_W, MAX_H, MARGIN)

      # Built fresh every time the "help" action opens the panel
      # (`app_actions_modes.cr`), the same "nothing here survives a
      # close" rule `@conflicts`/`@theme_slot` follow for their own modes
      # -- see `Mode::Help`'s own comment for why `"escape"` needs no arm
      # to match. `text_size` is `App::MENU_FONT_SIZE`, handed in so there
      # is one copy of it.
      def initialize(@text_size : Int32)
        @scroll = RaylibWidgets::Scrollbar.new
      end

      def name : String
        "panel.help"
      end

      def placement(view : RaylibCompose::Viewport) : RaylibCompose::Rect
        PLACEMENT.place(view)
      end

      # No drawn title of its own -- `HelpText::LINES[0]` already is one
      # (scdoc/mandoc's own `.TH` header names the page, centered,
      # exactly like this panel would have), and a second "burl-ui(1)"
      # above it read as a duplicate rather than a caption the first
      # time this was screenshotted.
      def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
        canvas.fill(rect, RaylibCompose::Role::Background)
        canvas.outline("panel.help.border", rect, RaylibCompose::Role::Border)

        @scroll.update(HelpText::LINES.size, visible_rows(rect.h))
        first = @scroll.offset
        last = {first + visible_rows(rect.h), HelpText::LINES.size}.min
        row_y = rect.y + PAD
        (first...last).each do |i|
          canvas.text(HelpText::LINES[i], rect.x + PAD, row_y, @text_size, RaylibCompose::Role::Text)
          row_y += LINE_H
        end
      end

      def update(input : RaylibCompose::Input, rect : RaylibCompose::Rect) : Outcome
        return Outcome::Dismiss if input.escape_pressed
        @scroll.update(HelpText::LINES.size, visible_rows(rect.h))
        wheel = input.wheel
        @scroll.scroll(-(wheel * 3).to_i) unless wheel == 0

        return Outcome::Stay unless input.left_pressed
        # A press inside the panel has nothing to route to -- there is
        # no control here, only text -- so it is swallowed rather than
        # read as a click-away the way `#update_theme_editor` reads one
        # outside its own panel.
        return Outcome::Stay if rect.contains?(input.mouse_x, input.mouse_y)
        Outcome::Dismiss
      end

      # A press outside the panel closes it (`#update`), the same answer
      # `HostPanel#clicks_away?` gives for the panels `App` still draws.
      def clicks_away? : Bool
        true
      end

      # The first line drawn, for a spec to watch the wheel move it.
      def scroll_offset : Int32
        @scroll.offset
      end

      private def visible_rows(h : Int32) : Int32
        {(h - 2 * PAD) // LINE_H, 1}.max
      end
    end
  end
end

require "raylib-cr"
require "./palette"
require "./theme"

module Burl
  module UI
    # The chrome's colours, by what a thing is for, **read from the live
    # colour scheme at draw time** (#250, ruled 2026-09-25 as option B of
    # note 181 in `burl.burl`).
    #
    # Every role reads a base16 slot of `Palette.current`, so a scheme
    # switch or an edit in the theme editor reaches the chrome on the next
    # frame. Under `Theme::BURL` every role lands on exactly the stock grey
    # it replaced (LIGHTGRAY 200, GRAY 130, DARKGRAY 80, BLACK 0). That is
    # what keeps the `BURL` frames identical, and it is a property of
    # `BURL`'s values, not of this file:
    #
    #   role           slot                    BURL value
    #   rule           base01                  #c8c8c8  thin separators: the
    #                                                   divider, the footer and
    #                                                   CONTEXT rules, search and
    #                                                   views rules, table
    #                                                   columns, calendar cells
    #   control        base01                  #c8c8c8  the fill of a button, chip
    #                                                   or scrollbar track
    #   faint          base01                  #c8c8c8  greyed-out text, dimmed chips
    #   selection_dim  base01                  #c8c8c8  a highlight band that is not
    #                                                   the live one
    #   hint           base04                  #828282  labels, details, counts,
    #                                                   credits, disabled controls,
    #                                                   off chips, the read caret
    #   border_quiet   base04                  #828282  an outline that recedes
    #   thumb          base04                  #828282  a scrollbar thumb
    #   border         Theme#chrome_dark       #505050  a panel, popup or field
    #   text           Theme#chrome_dark       #505050  secondary chrome text
    #   control_on     Theme#chrome_dark       #505050  a pressed or selected control
    #   ink            base07                  #000000  full-strength chrome text
    #                                                   and marks, the caret
    #   selection      base02                  #66bfff  the selection band: the
    #                                                   selected row, the chosen
    #                                                   chip or tab, selected text
    #
    # `chrome_dark` is `burl01` where a scheme sets it (`BURL` does, at
    # #505050), and otherwise base05 moved 30% toward base00. base05 alone
    # would tie every border to body prose. `theme.cr`'s `burl01` getter
    # has the argument.
    #
    # **raygui's controls** draw with three slots of their own, `burl04`
    # to `burl06` (`Theme#control_fill`, `#control_outline` and
    # `#control_text`; plan 1857, item 5b, B), which `BURL` sets to
    # raygui's own grays (0xc9c9c9 / 0x838383 / 0x686868), so its frames do
    # not move. A scheme that sets none follows its own base01, base04 and
    # base05 (REVIEW 2381). `RayguiControls.push` hands them to raygui each
    # frame. Only the
    # at-rest colors: hover, pressed and disabled stay raygui's (item 5b).
    # The selection band reads base02 (plan 1857, item 5d, A), which `BURL`
    # holds as raylib's SKYBLUE, so its frames do not move. `accent` is the
    # one color here no scheme reaches: SKYBLUE kept fixed for the few
    # things that drew the old fixed `HIGHLIGHT` and are not a selection
    # (`selection_sites_spec.cr` lists them).
    module Chrome
      private def self.color(c : Theme::RGB) : Raylib::Color
        Raylib::Color.new(r: c.r, g: c.g, b: c.b, a: 255_u8)
      end

      def self.rule : Raylib::Color
        color(Palette.current.base01)
      end

      def self.control : Raylib::Color
        color(Palette.current.base01)
      end

      def self.faint : Raylib::Color
        color(Palette.current.base01)
      end

      def self.selection_dim : Raylib::Color
        color(Palette.current.base01)
      end

      def self.hint : Raylib::Color
        color(Palette.current.base04)
      end

      def self.border_quiet : Raylib::Color
        color(Palette.current.base04)
      end

      def self.thumb : Raylib::Color
        color(Palette.current.base04)
      end

      def self.border : Raylib::Color
        color(Palette.current.chrome_dark)
      end

      def self.text : Raylib::Color
        color(Palette.current.chrome_dark)
      end

      def self.control_on : Raylib::Color
        color(Palette.current.chrome_dark)
      end

      def self.ink : Raylib::Color
        color(Palette.current.base07)
      end

      # The selection band: the selected row in the tree, a list, a menu or
      # a picker, the chosen chip or tab, and selected text. base16's
      # "Selection Background" is exactly that surface (plan 1857, item 5d,
      # Paul's A, 2026-11-26).
      def self.selection : Raylib::Color
        color(Palette.current.base02)
      end

      # SKYBLUE, fixed in every scheme: not a selection, so 5d left it as it
      # was. A primary button's fill, the frame round an open form, the reach
      # slider's fill, the bell's filled count, a hovered conflict choice and
      # the shader icons' `accent` uniform. `selection_sites_spec.cr` names
      # every file that draws it, so a new use has to be listed there.
      def self.accent : Raylib::Color
        Raylib::SKYBLUE
      end

      # A failure the person has to act on -- first the guidance editor's
      # "Not saved" line (note 203). `Theme#chrome_error`: `burl02`, or the
      # scheme's base08 (base16's red) softened as `#border` softens base05.
      def self.error : Raylib::Color
        color(Palette.current.chrome_error)
      end
    end

    # Hands raygui the live scheme's control fill, outline and text
    # (`burl04`-`burl06`), for every control at rest. Once a frame, before
    # anything draws (`App#draw`), because the scheme can change between
    # any two frames; raygui copies a DEFAULT color to every control
    # (`GuiSetStyle`). Not on `Chrome`, whose class methods are all color
    # roles (`chrome_slots_spec.cr` walks them).
    module RayguiControls
      def self.push : Nil
        theme = Palette.current
        {Raygui::ControlProperty::BaseColorNormal   => theme.control_fill,
         Raygui::ControlProperty::BorderColorNormal => theme.control_outline,
         Raygui::ControlProperty::TextColorNormal   => theme.control_text}.each do |property, rgb|
          color = Raylib::Color.new(r: rgb.r, g: rgb.g, b: rgb.b, a: 255_u8)
          Raygui.set_style(Raygui::Control::Default.value, property.value, Raylib.color_to_int(color))
        end
      end
    end
  end
end

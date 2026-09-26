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
    #
    # `chrome_dark` is `burl01` where a scheme sets it (`BURL` does, at
    # #505050), and otherwise base05 moved 30% toward base00. base05 alone
    # would tie every border to body prose. `theme.cr`'s `burl01` getter
    # has the argument.
    #
    # **What does not go through here, and why.** raygui draws its
    # controls in its own palette (0xc9c9c9 / 0x838383 / 0x686868), and no
    # `BURL` slot holds those greys, so pushing roles into raygui would
    # move every `BURL` frame. The merge editor's divider (160) and pane
    # (250) greys are in the same position. `App::HIGHLIGHT` stays a fixed
    # SKYBLUE. Each of those is its own decision, on Open.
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

      # A failure the person has to act on -- first the guidance editor's
      # "Not saved" line (note 203). `Theme#chrome_error`: `burl02`, or the
      # scheme's base08 (base16's red) softened as `#border` softens base05.
      def self.error : Raylib::Color
        color(Palette.current.chrome_error)
      end
    end
  end
end

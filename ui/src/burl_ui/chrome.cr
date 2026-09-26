require "raylib-cr"

module Burl
  module UI
    # **These roles do NOT follow the colour scheme yet**: every one
    # resolves to the stock Raylib grey it replaced, under every theme,
    # and that is deliberate (#250, ADR-0024 §10; note 82 §4 in
    # `burl.burl`).
    #
    # Reading base16 slots instead would move pixels by construction.
    # `theme-solarized-light` and `theme-one-light` render the whole chrome
    # under schemes whose spare slots are not these greys, and
    # `theme-editor-illegible` types `#f0f0f0` into base05. And one of the
    # four greys has no free slot to read at all: `DARKGRAY` (80) is held
    # only by base05, which is `Palette.text`, while base01 (200), base04
    # (130) and base06/base07 (0) are spare under `Theme::BURL`. Chrome
    # that follows the scheme is a visible change for anybody on those
    # themes, so it is its own slice, and it starts with before/after
    # frames rather than with this file.
    #
    # What this file IS, today: the one seam. The chrome's colour is
    # decided here, by what a thing is for, rather than by 118 stock
    # constants in 33 files. So when the scheme is allowed in, it comes in
    # at eleven readers, not at every call site. Each role is one grey
    # because every use it covers already drew that grey. The set was
    # measured from the uses, not designed first:
    #
    #   role           grey       what it is for
    #   rule           LIGHTGRAY  thin separators: the divider, the footer and
    #                             CONTEXT rules, search and views rules, table
    #                             columns, calendar cells
    #   control        LIGHTGRAY  the fill of a button, chip or scrollbar track
    #   faint          LIGHTGRAY  greyed-out text and dimmed chips
    #   selection_dim  LIGHTGRAY  a highlight band that is not the live one
    #   hint           GRAY       labels, details, counts, credits, disabled
    #                             controls, off chips, the read-mode caret
    #   border_quiet   GRAY       an outline that recedes: a dragged row, an
    #                             unselected swatch, a view field, a table rule
    #   thumb          GRAY       a scrollbar thumb
    #   border         DARKGRAY   the outline of a panel, popup or field
    #   text           DARKGRAY   secondary chrome text: the footer, CONTEXT,
    #                             the empty state, a menu row that does nothing
    #   control_on     DARKGRAY   a pressed or selected control
    #   ink            BLACK      full-strength chrome text and marks: panel
    #                             and list text, button labels, on chips,
    #                             the caret
    #
    # They are methods rather than constants so that call sites already
    # read at draw time, which is what the scheme-following slice needs.
    # **A constant assigned FROM a role (`FOOTER_LINE = Chrome.rule`)
    # captures it once**, at load. That is correct while roles are fixed
    # and is exactly what that slice has to undo: every `X = Chrome.*` in
    # `ui/src` becomes a read.
    #
    # raygui is a third set of greys and is not covered here. burl sets
    # only raygui's text size, so its buttons, dropdowns, spinners and
    # checkboxes draw in raygui's own default palette, which is none of
    # these four.
    module Chrome
      def self.rule : Raylib::Color
        Raylib::LIGHTGRAY
      end

      def self.control : Raylib::Color
        Raylib::LIGHTGRAY
      end

      def self.faint : Raylib::Color
        Raylib::LIGHTGRAY
      end

      def self.selection_dim : Raylib::Color
        Raylib::LIGHTGRAY
      end

      def self.hint : Raylib::Color
        Raylib::GRAY
      end

      def self.border_quiet : Raylib::Color
        Raylib::GRAY
      end

      def self.thumb : Raylib::Color
        Raylib::GRAY
      end

      def self.border : Raylib::Color
        Raylib::DARKGRAY
      end

      def self.text : Raylib::Color
        Raylib::DARKGRAY
      end

      def self.control_on : Raylib::Color
        Raylib::DARKGRAY
      end

      def self.ink : Raylib::Color
        Raylib::BLACK
      end
    end
  end
end

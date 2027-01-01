require "./app"
require "./bell_face"

module Burl
  module UI
    # The bell's popup in tabs, Changes, Remarks and Questions (BELLTABS, plan
    # 369; REVIEW 1165, frames BT1-BT5). Paul, 2026-11-06: *"if I click the
    # bell or the first chip I get the changes and if i hit the 2nd chip i
    # should see the open questions"*.
    #
    # - A press on the bell's glyph or its first number opens Changes, on
    #   its second number Questions (BT1, BT2). At "0 | 1" too: "Changes,
    #   always" (Paul, 2026-11-06).
    # - With tracking off the bell has one number, the questions, and opens
    #   Questions; Changes is dimmed and still clickable (item 3, B; BT4b).
    # - While the popup is open, a press on the number of the tab showing
    #   closes it, as a press on the bell did; on the other number it
    #   switches (burl-coordinator, 2026-11-06).
    # - The tabs sit in the header row, where the title was (item 1), and
    #   switch from inside the popup.
    #
    # `@bell_tab` is written here only; `app_bell.cr` draws from it.
    @[Part("window")]
    class App
      @bell_tab = BellFace::Tab::Changes

      # The tab a footer press at `px` asks for, from the bell's layout as
      # drawn now, by the number it lands on: Questions right of the last
      # separator, Remarks between the two (REVIEW 1522 item 1), Changes
      # left of the first, the glyph included. With tracking off there is
      # no Changes number, and the glyph opens Questions as it did.
      def footer_bell_tab_at(px : Int32) : BellFace::Tab
        bell = @bell || return BellFace::Tab::Changes
        parts = bell_parts(footer_chips_left - FooterSurface::PAD) || return BellFace::Tab::Changes
        return BellFace::Tab::Questions if px >= parts.open_x - 6
        return BellFace::Tab::Remarks if px >= parts.remarks_x - 6
        bell.tracking || bell_trust? ? BellFace::Tab::Changes : BellFace::Tab::Questions
      end

      # The tab the popup opens on when nothing asks for one: the
      # `open-bell` action, for a script or a key.
      def reset_bell_tab! : Nil
        to_accept_opened!
        @bell_tab = @bell.try(&.tracking) == false && !bell_trust? ? BellFace::Tab::Questions : BellFace::Tab::Changes
      end

      # Decorate's frozen popup: the tab and strips the opener would set.
      private def prepare_frozen_bell! : Nil
        reset_bell_tab!
        forget_cleared!
      end

      # A press on the bell in the footer, open or closed (`#bell_click`,
      # `#footer_target_clicked!`).
      def bell_footer_click!(tab : BellFace::Tab) : Nil
        if @mode == Mode::Bell
          tab == @bell_tab ? close_bell! : (@bell_tab = tab)
        else
          open_bell_on!(tab)
        end
      end

      # Opens the popup on `tab`: through the action table, which writes the
      # mode (`checks.burl-seams`) and picks the default tab, then the tab.
      def open_bell_on!(tab : BellFace::Tab) : Nil
        @actions["open-bell"].call
        @bell_tab = tab if @mode == Mode::Bell
      end

      private def pick_bell_tab!(tab : BellFace::Tab) : Nil
        @bell_tab = tab
        to_accept_ask! if tab.to_accept?
      end

      # The two tabs in the header row, left to right, each its label and
      # its rectangle: the draw and the press read this one placement.
      private def bell_tab_rects(bell : Burl::Bell::Summary) : Array({BellFace::Tab, String, Tuple(Int32, Int32, Int32, Int32)})
        x, y, _, _ = bell_popup_bounds
        tx = x + 10
        BellFace::Tab.values.map do |tab|
          number = bell_changes_number(bell)
          label = BellFace.tab_label(tab, !number.nil?, number || 0, bell.open, bell.remarks, to_accept_count)
          w = measure_text(label, BELL_FONT) + 12
          rect = {tx, y + 5, w, 16}
          tx += w + 4
          {tab, label, rect}
        end
      end

      # BT1-BT5: the lit tab a band in the lit chip's blue; Changes dimmed
      # with tracking off (BT4b), clickable all the same.
      private def draw_bell_tabs(bell : Burl::Bell::Summary) : Nil
        bell_tab_rects(bell).each do |(tab, label, (tx, ty, tw, th))|
          lit = tab == @bell_tab
          Raylib.draw_rectangle(tx, ty, tw, th, Chrome.selection) if lit
          ink = if lit
                  tasks_chip_on_color
                elsif tab.changes? && bell_changes_number(bell).nil?
                  tasks_chip_dim_color
                else
                  Palette.text
                end
          bell_text(label, tx + 6, ty + 12, BELL_FONT, ink)
        end
      end
    end
  end
end

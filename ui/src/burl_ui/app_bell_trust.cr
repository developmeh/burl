require "./app"
require "./bell_face"
require "./app_trust_since"

module Burl
  module UI
    # The bell's row for trust levels changed since Identity was last opened
    # (REVIEW 3080). It is what `#trust_since` holds, so it comes and goes
    # by the same read and the same keep as the footer's line.
    #
    # - The row is first on the Changes tab, above the notes, and the bell's
    #   first number counts it. With tracking off the bell draws that
    #   number for the row alone, a press opens Changes, and the row is
    #   above the line that says changes are not tracked.
    # - Clear all neither clears nor counts it: only Identity does, by
    #   drawing the change.
    # - A press on it opens Identity.
    class App
      # Under the row with tracking off: the strip's two lines.
      BELL_TRUST_STRIP_H = 44
      # How far the strip moves down under the row.
      BELL_TRUST_STRIP_DOWN = 58

      def bell_trust? : Bool
        !trust_since.empty?
      end

      # 1 while the popup shows Changes and the row is on it.
      private def bell_trust_rows : Int32
        @bell_tab.changes? && bell_trust? ? 1 : 0
      end

      # The bell's first number: the notes changed and the row. Nil when it
      # is not drawn, with tracking off and no row.
      def bell_changes_number(bell : Burl::Bell::Summary) : Int32?
        row = bell_trust? ? 1 : 0
        return bell.changed + row if bell.tracking
        row.zero? ? nil : row
      end

      def bell_idle?(bell : Burl::Bell::Summary) : Bool
        bell.idle? && !bell_trust?
      end

      # The row's words in `room` pixels at the row's size.
      private def bell_trust_words(room : Int32) : String
        words = BellFace.trust_row(trust_since, room) { |text| measure_text(text, 13) } || ""
        Footer.truncate(words, room) { |text| measure_text(text, 13) }
      end

      # The line under the tabs. On Changes it counts notes; with none
      # changed, or tracking off, the row stands under an empty line.
      private def bell_line(bell : Burl::Bell::Summary) : String
        return "" if @bell_tab.changes? && bell_trust_rows > 0 && (!bell.tracking || bell.changed.zero?)
        BellFace.tab_line(@bell_tab, bell.changed, bell.open, bell.holding, bell.remarked, to_accept_count || 0)
      end

      private def draw_bell_trust_row(x : Int32, y : Int32, w : Int32) : Nil
        bell_text(bell_trust_words(w - 20), x + 10, y + 70 + 8, 13, Palette.text)
      end

      # A press on the row: Identity, where the change is drawn and kept as
      # seen.
      private def open_bell_trust! : Nil
        close_bell!
        @actions["identity-machines"].call
      end
    end
  end
end

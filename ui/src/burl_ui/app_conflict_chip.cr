require "./app"

module Burl
  module UI
    # The footer's count of write conflicts (plan 2052 S4, REVIEW 2055
    # item 1, frame cl-1a-chip): a chip of its own, left of the bell,
    # reading "24 conflicts". Paul, 2026-12-02: *"I need a way to list and
    # find conflicts the footer was never useful"*.
    #
    # Before this the count was a field inside the file details ("24
    # marked lines"), cut with them by `Footer.truncate` and replaced with
    # them by any transient status. The chip is laid out before the file
    # zone gets its width, like the bell, so it is never cut, and a status
    # never replaces it. It is absent at 0.
    #
    # Drawn by the host, as the bell is, in the conflict blue of the
    # gutter mark. A press opens the Conflicts view (S7, below).
    @[Part("window")]
    class App
      CONFLICT_CHIP_PAD = 6

      # "24 conflicts", "1 conflict", or nil at 0.
      def conflict_chip_text : String?
        n = queued_write_conflicts
        return nil if n.zero?
        n == 1 ? "1 conflict" : "#{n} conflicts"
      end

      # `FooterSurface::Host`: drawn with its right edge at `right`; its
      # left edge, or nil when nothing is owed.
      def footer_conflict_chip(right : Int32, y : Int32, h : Int32) : Int32?
        text = conflict_chip_text || return nil
        w = measure_text(text, FOOTER_FONT_SIZE) + 2 * CONFLICT_CHIP_PAD
        x = right - w
        Raylib.draw_rectangle(x, y + 2, w, h - 4, Palette.link_dangling)
        draw_text(text, x + CONFLICT_CHIP_PAD, y + (h - FOOTER_FONT_SIZE) // 2, FOOTER_FONT_SIZE, Palette.background)
        x
      end

      # `footer.conflicts`, from the layout rather than the last frame, as
      # `#footer_bell_bounds` is: just left of the bell, or of the chips
      # when there is no bell.
      def footer_conflict_chip_bounds : Tuple(Int32, Int32, Int32, Int32)?
        text = conflict_chip_text || return nil
        right = (footer_bell_bounds.try(&.[0]) || footer_chips_left) - FooterSurface::PAD
        w = measure_text(text, FOOTER_FONT_SIZE) + 2 * CONFLICT_CHIP_PAD
        footer = footer_rect
        {right - w, footer.y + 2, w, footer.h - 4}
      end

      def in_footer_conflicts?(px : Int32, py : Int32) : Bool
        x, y, w, h = footer_conflict_chip_bounds || return false
        px >= x && px < x + w && py >= y && py < y + h
      end

      # --- the Conflicts view (plan 2052 S7) ----------------------------
      #
      # The built-in view is the search `kind:conflicts` alone (REVIEW 2055
      # item 2): one block per conflicted line with its context, notes
      # newest first, under "24 lines in 8 notes - newest first". It is a
      # held reference rather than a note, so it is in every file without
      # writing one, and SEARCHES lists it while it is held. The chip opens
      # it.
      #
      # It re-runs when the conflict queue moves, not only when a note does
      # (`#refresh_conflict_views!`), so an answer or a newly queued line
      # shows in an open view without a write to any note.

      @conflicts_view : VirtualNote::Reference? = nil
      # What the queue looked like at the last refresh: the row count, the
      # newest row, and the latest answer. Any queue or answer moves it.
      @write_conflicts_signature = ""

      def open_conflicts_view! : Nil
        ref = @conflicts_view
        if ref && @references.includes?(ref)
          ref.refresh!(@db.db)
        else
          # With archived notes: the chip counts their lines too (CONFLICTLIST).
          query = Burl::Search::Query.conflicts_view
          ref = VirtualNote::Reference.open(VirtualNote::SearchSource.new(query), @db.db)
          @references << ref
          @conflicts_view = ref
        end
        show_reference!(ref)
      end

      # Re-runs every held reference whose query asks for conflicts, when
      # the queue has moved since the last time. Called from
      # `#refresh_body_conflicts!`, which runs wherever the queue can move:
      # a load, an outside write, our own flush, and our own answer.
      def refresh_conflict_views! : Nil
        signature = @db.db.query_one(
          "SELECT count(*) || ':' || coalesce(max(id), 0) || ':' || coalesce(max(resolved_at), '') FROM write_conflicts",
          as: String)
        return if signature == @write_conflicts_signature
        @write_conflicts_signature = signature
        @references.each do |ref|
          source = ref.source
          next unless source.is_a?(VirtualNote::SearchSource) && source.query.kinds.includes?(Burl::Search::Kind::Conflicts)
          ref.refresh!(@db.db)
        end
      end
    end
  end
end

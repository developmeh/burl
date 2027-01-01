require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # The recent notebooks under the hints of the window with no file
      # (REVIEW 2026-12-28, note 3130): the rows of Open recent, a press
      # opens one, and a resting pointer shows its path.

      EMPTY_RECENT_HEAD  = "Recent"
      EMPTY_RECENT_ROW   =  22
      EMPTY_RECENT_WIDTH = 180
      EMPTY_RECENT_GAP   =  14
      # The place kept under the rows for the button that gets a notebook
      # from another computer, two lines high in a narrow pane.
      EMPTY_RECENT_BELOW = 40
      EMPTY_RECENT_TIP   =  6

      # One row as the last frame drew it: where, and the path it opens.
      record EmptyRecentRow, x : Int32, y : Int32, w : Int32, index : Int32, path : String

      @empty_recent_rows = [] of EmptyRecentRow
      # The row under the pointer, and whether that changed this frame.
      @empty_recent_over : Int32? = nil
      @empty_recent_moved = false

      # Label and path, newest first. None unless this window has no file
      # and no note, and nothing else is being said in their place.
      def empty_recent_entries : Array({String, String})
        return [] of {String, String} if !@db.in_memory? || !empty_tree? || @link_search
        paths = @settings.existing_recent_paths
        Settings.recent_labels(paths).zip(paths)
      end

      def open_empty_recent!(index : Int32) : Nil
        open_recent!(index)
      end

      # A path as the tip writes it: the home directory as ~, as the file
      # browser writes it.
      def self.empty_recent_shown(path : String) : String
        home = Path.home.to_s
        path.starts_with?("#{home}/") ? "~#{path[home.size..]}" : path
      end

      # How many of `count` rows a content area `height` high has room for,
      # beside the lines above them and the button's place below.
      def self.empty_recent_fit(height : Int32, count : Int32) : Int32
        head = EMPTY_TITLE_SIZE + 2 * EMPTY_TEXT_SIZE + 5 * EMPTY_LINE_GAP
        room = height - head - empty_recent_extra(0)
        (room // EMPTY_RECENT_ROW).clamp(0, count)
      end

      # What a list of `rows` rows adds to the empty page's height.
      def self.empty_recent_extra(rows : Int32) : Int32
        EMPTY_RECENT_GAP + EMPTY_TEXT_SIZE + EMPTY_LINE_GAP + rows * EMPTY_RECENT_ROW +
          EMPTY_RECENT_GAP + EMPTY_RECENT_BELOW
      end

      private def draw_empty_recent(entries : Array({String, String}), pane_x : Int32,
                                    pane_w : Int32, y : Int32) : Int32
        return y if entries.empty?
        y = draw_empty_line(EMPTY_RECENT_HEAD, pane_x, pane_w, y + EMPTY_RECENT_GAP,
          EMPTY_TEXT_SIZE, empty_hint_color)
        w = {EMPTY_RECENT_WIDTH, pane_w - 2 * EMPTY_PAD}.min
        return y if w <= 0
        x = pane_x + (pane_w - w) // 2
        entries.each_with_index do |(label, path), i|
          Raylib.draw_rectangle(x, y, w, EMPTY_RECENT_ROW, Chrome.selection) if @empty_recent_over == i
          draw_empty_line(label, pane_x, pane_w, y + (EMPTY_RECENT_ROW - EMPTY_TEXT_SIZE) // 2,
            EMPTY_TEXT_SIZE, empty_title_color)
          record_region("body.empty_recent", x, y, w, EMPTY_RECENT_ROW)
          @empty_recent_rows << EmptyRecentRow.new(x, y, w, i, path)
          y += EMPTY_RECENT_ROW
        end
        y
      end

      private def empty_recent_hit(px : Int32, py : Int32) : EmptyRecentRow?
        return nil unless @mode.tree? && empty_tree?
        @empty_recent_rows.find do |r|
          px >= r.x && px < r.x + r.w && py >= r.y && py < r.y + EMPTY_RECENT_ROW
        end
      end

      def click_empty_recent?(px : Int32, py : Int32) : Bool
        return false unless row = empty_recent_hit(px, py)
        open_empty_recent!(row.index)
        true
      end

      # Once a frame, so that a pointer that moved on or off a row redraws.
      private def tick_empty_recent : Nil
        px, py = @body_pointer_pinned || {Raylib.get_mouse_x, Raylib.get_mouse_y}
        over = empty_recent_hit(px, py).try(&.index)
        @empty_recent_moved = over != @empty_recent_over
        @empty_recent_over = over
      end

      private def empty_recent_repaint_hint? : Bool
        @empty_recent_moved
      end

      # The path of the row under the pointer, over everything the panes
      # drew, inside the window.
      private def draw_empty_recent_tip : Nil
        return unless @mode.tree? && empty_tree?
        return unless row = @empty_recent_over.try { |i| @empty_recent_rows.find { |r| r.index == i } }
        lines = link_wrap(App.empty_recent_shown(row.path), @window_w - 2 * (EMPTY_PAD + EMPTY_RECENT_TIP), EMPTY_TEXT_SIZE)
        return if lines.empty?
        step = EMPTY_TEXT_SIZE + 4
        w = lines.max_of { |line| measure_text(line, EMPTY_TEXT_SIZE) } + 2 * EMPTY_RECENT_TIP
        h = lines.size * step + EMPTY_RECENT_TIP
        x = {row.x + row.w // 2 - w // 2, @window_w - EMPTY_PAD - w}.min
        x = {x, EMPTY_PAD}.max
        y = row.y + EMPTY_RECENT_ROW
        y = row.y - h if y + h > content_h
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.border)
        lines.each_with_index do |line, k|
          draw_text(line, x + EMPTY_RECENT_TIP, y + EMPTY_RECENT_TIP // 2 + k * step + 2,
            EMPTY_TEXT_SIZE, Chrome.ink)
        end
        record_region("body.empty_recent.tip", x, y, w, h)
      end
    end
  end
end

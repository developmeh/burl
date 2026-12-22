module Burl
  module UI
    # A tree row's whole title, drawn over the row once the pointer has
    # rested on it (plan 285, BUG TOOLTIP). What it looks like and when it
    # shows are Paul's rulings on the review in burl.burl note 813, built
    # as that note's *Revision 1* draws them.
    #
    # No raylib here: `App` hands in the row under the pointer, the frame's
    # seconds and a text measurer, so `tree_tooltip_spec.cr` covers the
    # timing, the wrap and the placement under plain `crystal spec`.
    module TreeTooltip
      # How long the pointer rests on a row before its tooltip appears
      # (note 813, item 3). Idle frames run at 15 fps (`Pacer`), so it
      # arrives up to 1/15 s later than this.
      DELAY_SECONDS = 1.0

      # The box's padding around its text, and how far it stays inside the
      # area above the footer. With an 18 px font on 22 px lines, a
      # one-line box is 26 px tall and its text sits exactly on the row's.
      PAD_X  = 8
      PAD_Y  = 2
      MARGIN = 4

      # ASCII, as the File menu's recent list and the search drawer spell
      # it (`settings.cr`, `search_drawer.cr`).
      ELLIPSIS = "..."

      # Which row's tooltip is showing, one frame at a time.
      #
      # The wait is for the pointer to rest on a *row*: moving along the
      # same row does not restart it. Once a tooltip is showing, moving to
      # another row shows that row's at once (note 813, item 3). A key, a
      # click or a wheel turn hides it, and it stays hidden on that row
      # until the pointer leaves the row, so a keypress is not undone a
      # second later by the same resting pointer.
      #
      # `T` is what a row is keyed by: a tree item's id here, and a changed
      # line's stable id for the changes view's author card, which follows
      # this rule too (1104, burl-coordinator's ruling, 2026-11-01).
      class Hover(T)
        getter shown : T? = nil

        # The row the pointer is on, before and after its rest.
        getter row : T? = nil
        @rested = 0.0
        @dismissed = false

        # `row` is the tree row under the pointer, or nil when there is
        # none or a tooltip may not show (another mode, a press, a drag).
        # `dismiss` is a key, click or wheel turn this frame. Answers
        # whether the row shown changed, which is when the frame needs a
        # redraw that input alone would not cause.
        def tick(row : T?, seconds : Float64, dismiss : Bool) : Bool
          before = @shown
          if row.nil?
            @row = nil
            @rested = 0.0
            @dismissed = false
            @shown = nil
          elsif dismiss
            @row = row
            @dismissed = true
            @shown = nil
          elsif row != @row
            @row = row
            @rested = 0.0
            @dismissed = false
            @shown = row if @shown
          elsif !@dismissed
            @rested += seconds
            @shown = row if @rested >= DELAY_SECONDS
          end
          @shown != before
        end
      end

      # The widest a line of text may be in a window `window_w` wide: the
      # window less the margin and the padding on both sides.
      def self.max_text_width(window_w : Int32) : Int32
        window_w - 2 * (MARGIN + PAD_X)
      end

      # How many lines fit above the footer, `floor` being where it starts.
      def self.max_lines(floor : Int32, line_h : Int32) : Int32
        {(floor - 2 * (MARGIN + PAD_Y)) // line_h, 1}.max
      end

      # `title` as lines no wider than `max_w`, broken at spaces. A word
      # wider than a line breaks where the line ends. When there are more
      # than `max_lines`, the last line that fits ends in `ELLIPSIS`
      # (note 813, item 2 and Revision 1).
      def self.wrap(title : String, max_w : Int32, max_lines : Int32,
                    &measure : String -> Int32) : Array(String)
        lines = [] of String
        line = ""
        title.split(' ').each do |word|
          candidate = line.empty? ? word : "#{line} #{word}"
          if measure.call(candidate) <= max_w
            line = candidate
            next
          end
          lines << line unless line.empty?
          line = word
          while measure.call(line) > max_w && line.size > 1
            cut = longest_prefix(line, max_w, measure)
            lines << line[0, cut]
            line = line[cut..]
          end
        end
        lines << line
        return lines if lines.size <= max_lines

        kept = lines[0, max_lines]
        last = kept[-1]
        until last.empty? || measure.call(last + ELLIPSIS) <= max_w
          last = last[0, last.size - 1]
        end
        kept[-1] = last + ELLIPSIS
        kept
      end

      # The most characters of `text` that fit `max_w`, and at least one,
      # so a single glyph wider than a line still makes progress.
      private def self.longest_prefix(text : String, max_w : Int32,
                                      measure : String -> Int32) : Int32
        n = text.size
        while n > 1 && measure.call(text[0, n]) > max_w
          n -= 1
        end
        n
      end

      # The box, as `{x, y, w, h}`, for lines `text_w` wide whose first line
      # is drawn at the row's own text position (`title_x`, `text_y`): over
      # the row, then moved left when it would run past the window's right
      # edge and up when it would run past `floor`, each by just enough to
      # stay `MARGIN` inside (note 813, Revision 1).
      def self.place(title_x : Int32, text_y : Int32, text_w : Int32,
                     lines : Int32, line_h : Int32, font_size : Int32,
                     window_w : Int32, floor : Int32) : Tuple(Int32, Int32, Int32, Int32)
        w = text_w + 2 * PAD_X
        h = lines * line_h + 2 * PAD_Y
        x = {title_x - PAD_X, window_w - MARGIN - w}.min
        y = {text_y - text_inset(line_h, font_size), floor - MARGIN - h}.min
        { {x, MARGIN}.max, {y, MARGIN}.max, w, h }
      end

      # From the box's top to its first line's text.
      def self.text_inset(line_h : Int32, font_size : Int32) : Int32
        PAD_Y + (line_h - font_size) // 2
      end
    end
  end
end

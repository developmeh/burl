module Burl
  module UI
    # How wide `App#place_structured` will draw a row, kept while
    # `App#wrap_rows` builds it (plan note 188 backlog, lane-wrapdrop).
    #
    # Raylib-free, for `fence_window.cr`'s reason: it is arithmetic, and a
    # spec can hold arithmetic still. `S` is whatever names a run's style
    # -- the wrapper passes a `StyledSpan`, a spec passes a symbol.
    #
    # ## Why the wrapper cannot just add up its words
    #
    # It did, and a row could be drawn wider than the pane. The wrapper
    # measured every word and every space with `App#measure_text`, which
    # rounds, and summed the integers. The drawing does not round per
    # word: `#coalesce` merges a row back into runs, and
    # `#place_structured` advances the pen by each run's width, so the
    # glyphs land where the run's *unrounded* advances put them. At the
    # default size every advance is fractional (`BASE_FONT_SIZE` 20 drawn
    # at 18 is a 0.9 scale), and a space is the sharpest case: DejaVu's
    # 5px advance draws 4.5 wide and `measure_text(" ")` says 4, because
    # 4.5 rounds half to even. Half a pixel per gap, plus each word's own
    # rounding: measured on the demo fixture, a row the wrapper summed to
    # 639 of 640 was drawn 649.2 wide, and the scissor cut `yet.` to `ye`.
    #
    # ## What this counts instead
    #
    # The row as placement will see it: every run that has ended at
    # `measure_text` of its whole text (exactly `#span_width`, which is
    # what moves the pen past it), and the run still open at its pen
    # advance, unrounded, because that is where its last glyph ends. A box
    # is its own run, `box.w` wide.
    struct RowExtent(S)
      # The runs that have ended, at placement's width for each.
      getter closed : Int32
      # The open run's style, its text so far, and its unrounded advance.
      getter style : S?
      getter text : String
      getter pen : Float32

      def initialize(@closed : Int32 = 0, @style : S? = nil, @text : String = "",
                     @pen : Float32 = 0_f32)
      end

      # Where the row's last glyph ends.
      def width : Float32
        @closed + @pen
      end

      # This row with `text` drawn after it, in `style`. `same` says
      # whether `style` continues the open run (`#coalesce`'s rule, asked
      # by the caller, which owns it); `pen` is `text`'s unrounded advance.
      # A new run first closes the open one at the width the block gives
      # for its text and style -- placement's `#span_width`.
      def add(text : String, style : S, same : Bool, pen : Float32, & : String, S -> Int32) : RowExtent(S)
        if same && @style
          RowExtent(S).new(@closed, @style, @text + text, @pen + pen)
        else
          RowExtent(S).new(close { |t, s| yield t, s }, style, text, pen)
        end
      end

      # This row with a box `w` wide after it: a run of its own, closed.
      def add_box(w : Int32, & : String, S -> Int32) : RowExtent(S)
        RowExtent(S).new(close { |t, s| yield t, s } + w)
      end

      private def close(& : String, S -> Int32) : Int32
        if style = @style
          @closed + yield(@text, style)
        else
          @closed
        end
      end
    end
  end
end

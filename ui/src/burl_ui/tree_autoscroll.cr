module Burl
  module UI
    # Autoscroll while a tree row is carried (plan 285, SLICE TREEBAR (c);
    # Paul, 2026-11-18, REVIEW note 1499).
    #
    # A drag to a row that is off screen used to need the wheel mid-lift,
    # because nothing scrolled the tree under a held row. Paul's answer to
    # "Autoscroll while a row is lifted: how does it behave?" was *"A one-row
    # band top and bottom, speed ramping from 0 to 12 rows a second at the
    # edge"*, which is this: a band one row tall at the top of the rows and
    # one at the bottom; the speed is 0 where the pointer enters the band,
    # rises in a straight line, and is 12 rows a second at the pane's edge,
    # and stays 12 for a pointer beyond it. Outside the band it is 0.
    #
    # The ramp is the point of the "ramp": a fixed speed starts the moment
    # the band is entered, which is how a drop near the edge runs away from
    # the hand.
    #
    # Rows are whole and time is fractional, so it carries what it has not
    # yet paid out: at 12 rows a second and 60 frames a second a frame is
    # worth 0.2 of a row, and every fifth frame scrolls one. The carry is
    # dropped the moment the pointer leaves the band, so a pointer that
    # brushes the band does not scroll a row later. No window, no clock, no
    # raylib: the caller feeds it the seconds a frame cost and a pointer y,
    # so a spec drives it.
    class TreeAutoscroll
      # Rows a second at the pane's edge (Paul, 2026-11-18).
      MAX_ROWS_PER_SECOND = 12.0

      @carry : Float64 = 0.0

      # Signed rows a second for a pointer at `y`: negative scrolls up,
      # positive down. `top` and `bottom` are the pane's rows' first and
      # last pixel row; `band` is one row's height.
      def rows_per_second(y : Int32, top : Int32, bottom : Int32, band : Int32) : Float64
        if y < top + band
          depth = (top + band - y).clamp(0, band)
          -MAX_ROWS_PER_SECOND * depth / band
        elsif y > bottom - band
          depth = (y - (bottom - band)).clamp(0, band)
          MAX_ROWS_PER_SECOND * depth / band
        else
          0.0
        end
      end

      # The whole rows to scroll this frame (signed, down positive), for
      # `seconds` since the last one. The pointer's x is the caller's: a
      # pointer off the tree pane never reaches here.
      def step(seconds : Float64, y : Int32, top : Int32, bottom : Int32, band : Int32) : Int32
        rate = rows_per_second(y, top, bottom, band)
        if rate == 0.0
          @carry = 0.0
          return 0
        end
        @carry += rate * seconds
        whole = @carry.to_i
        @carry -= whole
        whole
      end

      # The carry is dropped: no row is being carried, or the pointer left
      # the pane.
      def reset! : Nil
        @carry = 0.0
      end
    end
  end
end

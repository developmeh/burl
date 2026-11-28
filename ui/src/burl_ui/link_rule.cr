module Burl
  module UI
    # Where the ink goes in the 1px rule under a link (#97).
    #
    # #77 gave a richtext wikilink an underline rather than a colour,
    # because a richtext body's colours are the user's and burl has no
    # rule for which of its two colour systems wins. That bought the
    # link signal for free and left one bit: underlined or not. A
    # dangling link -- one resolving to no note -- looked exactly like a
    # live one, in both views, which every other format says in
    # `Palette.link_dangling`.
    #
    # So the same channel carries the second bit. A solid rule is a link
    # that resolves; a broken one is the conventional "this points
    # nowhere", and it costs no colour, no second primitive and no
    # precedence rule -- the constraint #77 was blocked on is still
    # respected rather than worked around.
    #
    # **Raylib-free and specced**, on `rich_style_state.cr`'s and
    # `body_display.cr`'s pattern next door. The two views draw this
    # from different code -- `#draw_structured` for the read-only one and
    # `#draw_body_pane` for the editing one -- and the one property that
    # actually matters is that they agree. A link that looked dangling in
    # one view and live in the other would be worse than the bug this
    # fixes. Both call this, and a golden can only say the picture
    # changed.
    module LinkRule
      # Three on, two off. The period is small enough that the shortest
      # link in the corpus still shows several cycles, and `DASH > GAP`
      # so the rule still reads as a rule rather than as a dotted line
      # What a span's rule says, in one value rather than two booleans.
      #
      # `underline : Bool` plus a `broken : Bool` beside it would make
      # "not underlined, but broken" representable, and #101's colour
      # argument applies unchanged: the domain has three states and a
      # type that says so cannot hold a fourth by accident.
      enum Kind
        None
        Solid
        Broken

        def broken? : Bool
          self == Broken
        end
      end

      # somebody might take for a rendering fault.
      DASH = 3
      GAP  = 2

      # The `{x, width}` rectangles to fill for a rule of `width` pixels
      # starting at `x`.
      #
      # A solid rule is one rectangle, which is what was drawn before
      # this module existed -- so the live case is byte-identical and
      # only the dangling frames can move.
      def self.segments(x : Int32, width : Int32, broken : Bool) : Array({Int32, Int32})
        return [] of {Int32, Int32} if width <= 0
        return [{x, width}] unless broken

        # A link narrower than one dash still gets ink. The alternative
        # is a dangling link with NO rule under it, which reads as "not a
        # link" rather than as "a link to nowhere" -- the wrong of the
        # two mistakes, and the one this ticket is about.
        return [{x, width}] if width <= DASH

        out = [] of {Int32, Int32}
        cursor = 0
        while cursor < width
          # Clipped, so the last dash never runs past the glyphs it
          # belongs to. A rule a pixel wide of its span is the class of
          # escape the render harness catches as a region violation.
          run = {DASH, width - cursor}.min
          out << {x + cursor, run}
          cursor += DASH + GAP
        end
        out
      end

      # A recipe step's verb words take a dotted rule (plan 430,
      # VERBLINKS item 1, frame VL-A, Paul 2026-11-28: "a dotted
      # underline"). Dotted rather than the dash above, because the dash
      # already says "this link points nowhere" in a richtext body, and a
      # verb that resolves must not look like one that does not. Two on,
      # two off: the approved frame's spacing.
      DOT     = 2
      DOT_GAP = 2

      # The `{x, width}` rectangles of a dotted rule `width` pixels wide
      # from `x`, the last dot clipped to the span and a span narrower
      # than one dot inked whole, as `.segments` does for its dashes.
      def self.dots(x : Int32, width : Int32) : Array({Int32, Int32})
        return [] of {Int32, Int32} if width <= 0
        out = [] of {Int32, Int32}
        cursor = 0
        while cursor < width
          out << {x + cursor, {DOT, width - cursor}.min}
          cursor += DOT + DOT_GAP
        end
        out
      end
    end
  end
end

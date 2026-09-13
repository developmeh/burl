require "./rich_text"

module Burl
  module UI
    # What the rich toolbar reports, and what a button press with no
    # selection queues up (#102, ADR-0020 sections 1 and 2).
    #
    # Raylib-free and `App`-free on the pattern `body_display.cr` and
    # `body_tokens.cr` set next door, for the reason #102 gives: every
    # part of this is an off-by-one risk -- which characters a pending
    # style covers when typing starts, whether a selection's runs agree,
    # what happens with the caret at offset 0 or on a run boundary -- and
    # a golden can only say the picture changed. `checks.burl-ui-spec`
    # runs `crystal spec` here with no raylib-cr, no GPU and no display.
    #
    # (#102 says this lives "beside `BodyDisplay` and `BodySelection`".
    # There is no `BodySelection`; the neighbours it means are
    # `body_display.cr` and `body_tokens.cr`.)
    module RichStyleState
      # What a toolbar button says about the text it describes.
      #
      # Deliberately three values and not a `Bool?`. A mixed selection is
      # **not** "off", and ADR-0020 names drawing it as off the lie: one
      # press would then wipe styling the user cannot see. `nil` would
      # also have to serve as "not worked out yet", which is a different
      # claim -- the same distinction `RaylibWidgets::Button::Toggle`
      # draws at its own declaration, mirrored here rather than imported
      # because that shard is raylib's and this module must not be.
      enum Tri
        Off
        On
        Mixed
      end

      # A style pressed with no selection, waiting for characters to
      # land on.
      #
      # `nil` per attribute means "nothing queued for this one", exactly
      # as it does in `RichText.apply`, so a pending bold and a pending
      # red compose instead of replacing each other.
      record Pending,
        bold : Bool? = nil,
        italic : Bool? = nil,
        color : RichText::ColorArg = nil do
        def empty? : Bool
          bold.nil? && italic.nil? && color.nil?
        end

        # The same press applied to a pending style rather than to text:
        # pressing B with bold already queued un-queues it, which is what
        # makes a lit button clear in the no-selection case too.
        def toggle_bold : Pending
          Pending.new(bold == true ? false : true, italic, color)
        end

        def toggle_italic : Pending
          Pending.new(bold, italic == true ? false : true, color)
        end

        # A swatch is not a toggle between two values: pressing red when
        # red is queued removes the colour rather than queueing "not
        # red", which has no meaning.
        def toggle_color(want : Tuple(UInt8, UInt8, UInt8)) : Pending
          Pending.new(bold, italic, color == want ? RichText::ColorOp::Clear : want)
        end
      end

      # `[from, to)` cut into the runs that actually cover it, gaps
      # included as `nil`.
      #
      # **The gaps are the point.** `RichText`'s spans are sparse -- text
      # with no styling has no run at all, because `#normalize` drops
      # anything `plain?` -- so a fold that only visited the spans would
      # read "every run in this selection is bold" off a selection that is
      # half unstyled. Every character in the range is covered here
      # exactly once, which is what makes agreement below a statement
      # about characters rather than about runs.
      def self.runs(spans : Array(RichText::Span), from : Int32, to : Int32) : Array({Int32, Int32, RichText::Span?})
        # `pieces`, not `out`: `out` is a Crystal keyword (the `out`
        # parameter of a C binding). `rich_text.cr` says so at `#hide`,
        # and `#normalize` next door gets away with the name only because
        # it never puts it in an argument position -- `return out if ...`
        # is the shape that fails, and it fails naming the token AFTER it.
        pieces = [] of {Int32, Int32, RichText::Span?}
        return pieces if to <= from

        cursor = from
        RichText.normalize(spans).each do |s|
          next if s.to <= from
          break if s.from >= to
          lo = {s.from, from}.max
          hi = {s.to, to}.min
          next if hi <= lo
          pieces << {cursor, lo, nil} if cursor < lo
          pieces << {lo, hi, s}
          cursor = hi
        end
        pieces << {cursor, to, nil} if cursor < to
        pieces
      end

      # Whether every character of `[from, to)` agrees about one
      # attribute, given a reader for it.
      #
      # An empty range is `Off` rather than `Mixed`: nothing disagrees
      # with nothing. Callers with no selection do not come here at all --
      # they ask `#at_caret` -- so this is the answer for a zero-width
      # *selection*, which the editor can produce by dragging back to the
      # anchor.
      def self.agreement(spans : Array(RichText::Span), from : Int32, to : Int32,
                         & : RichText::Span? -> Bool) : Tri
        pieces = runs(spans, from, to)
        return Tri::Off if pieces.empty?

        first = yield pieces.first[2]
        pieces.each do |(_, _, span)|
          return Tri::Mixed if (yield span) != first
        end
        first ? Tri::On : Tri::Off
      end

      def self.bold(spans : Array(RichText::Span), from : Int32, to : Int32) : Tri
        agreement(spans, from, to) { |s| s ? s.bold : false }
      end

      def self.italic(spans : Array(RichText::Span), from : Int32, to : Int32) : Tri
        agreement(spans, from, to) { |s| s ? s.italic : false }
      end

      # One swatch's state, not "the colour of the selection". The
      # toolbar has a button per colour, and each answers a yes/no about
      # itself, so a selection that is half red and half blue reports
      # `Mixed` on both rather than needing a type that can hold two
      # colours at once.
      def self.color(spans : Array(RichText::Span), from : Int32, to : Int32,
                     want : Tuple(UInt8, UInt8, UInt8)) : Tri
        agreement(spans, from, to) { |s| (s ? s.color : nil) == want }
      end

      # The run a caret at `offset` sits in, which decides what typing
      # there inherits.
      #
      # **The character before the caret, not the one after it**, so that
      # typing at the end of a bold word continues it -- the behaviour
      # every editor has and the reason a pending style is needed only
      # when there is nothing to inherit from. At offset 0 there is no
      # character before, so the one after is used instead; a caret at the
      # very start of a bold note reports bold rather than reporting
      # nothing and then producing bold text on the first keypress.
      #
      # A run boundary therefore resolves to the run that ENDS there, not
      # the one that starts. That is a decision, not an accident: `to` is
      # exclusive, so a span covering `[0, 4)` is the run the caret at 4
      # has just been typing in.
      def self.at_caret(spans : Array(RichText::Span), offset : Int32) : RichText::Span?
        return nil if offset < 0
        probe = offset > 0 ? offset - 1 : 0
        RichText.normalize(spans).find { |s| s.from <= probe && probe < s.to }
      end
    end
  end
end

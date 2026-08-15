module Burl
  # `[[Target]]` extraction: the pure half of D7 (ticket #1).
  #
  # Deliberately a module of plain functions over a `String`, knowing
  # nothing about SQLite, note ids or resolution. `Notes#sync_links!`
  # turns what this finds into `links` rows; the UI uses the *same*
  # results to colour the source it is drawing and to work out which
  # link the caret is inside. One scanner, three consumers -- because a
  # highlighter that disagreed with the extractor about where a link
  # ends would draw a link over text that never became one.
  #
  # ## What counts as a link
  #
  #     [[Storage engine]]           -> target "Storage engine"
  #     [[Storage engine|the notes]] -> target "Storage engine", label "the notes"
  #
  # Whitespace around either part is trimmed, so `[[ Storage engine ]]`
  # and `[[Storage engine]]` are the same link. An empty target
  # (`[[]]`, `[[|label]]`, `[[   ]]`) is not a link at all.
  #
  # A link never spans a newline. That is a real decision, not an
  # oversight: an unclosed `[[` is a normal thing to have in a document
  # being typed, and a scanner that let it run to the next `]]` anywhere
  # below would swallow paragraphs of prose into one enormous "target"
  # and light them up as a link while the user was still typing the
  # opening brackets.
  #
  # There is no escape syntax and no code-fence awareness in v1: a
  # `[[like this]]` inside a fenced code block *is* extracted. Both are
  # deliberate omissions rather than forgotten ones -- an escape only
  # matters once someone wants literal `[[` in prose, and skipping code
  # fences means this module would have to know a note's `format` and
  # parse it, which is exactly the coupling keeping it a plain string
  # scanner avoids.
  module WikiLinks
    OPEN  = "[["
    CLOSE = "]]"

    # One `[[...]]` occurrence. `start`/`size` are in *characters*, not
    # bytes, and cover the brackets as well as the text between them --
    # they are what a caret position or a click gets compared against,
    # and both of those are character offsets in `TextEditor`.
    record Ref, target : String, label : String?, start : Int32, size : Int32 do
      # What a reader should see: the label when there is one, the
      # target otherwise.
      def display : String
        label || target
      end

      # Character index one past the closing bracket -- the half-open
      # end of `start...end_index`, so `#contains?` and every caller
      # doing range arithmetic agree on the boundary.
      def end_index : Int32
        start + size
      end

      # Is character offset `pos` inside this link?
      #
      # Inclusive of both ends, unlike the half-open range above, and on
      # purpose: this answers "would Ctrl+Enter follow this link", and a
      # caret sitting immediately after the final `]` is still visually
      # on the link -- the same latitude every editor gives the caret at
      # the end of a word.
      def contains?(pos : Int32) : Bool
        pos >= start && pos <= end_index
      end

      # Is character offset `pos` *on* this link -- half-open, so the
      # offset one past the final `]` is not.
      #
      # The click-shaped question, where `#contains?` is the
      # caret-shaped one, and the difference is not pedantry. A caret
      # sits *between* characters and deserves the latitude
      # `#contains?` gives it; a click names a glyph, and the pixel ->
      # character step it arrives through
      # (`App#visual_column_for_pixel`) clamps every pixel past the end
      # of a line to that line's last column. So a line ending in a
      # link would answer "yes, this link" for a click anywhere in the
      # empty half of the pane beside it -- text the user can see is
      # blank. Following a link from a blank space is worse than not
      # following it at all, which is why the two questions get two
      # methods rather than one with an opinion.
      def covers?(pos : Int32) : Bool
        pos >= start && pos < end_index
      end
    end

    # Every link in `body`, in the order they appear.
    #
    # Duplicates are kept: two `[[Storage engine]]`s in one note are two
    # occurrences, because the UI has to colour both. Callers that want
    # the *set* of targets (`Notes#sync_links!` does) reduce it
    # themselves.
    def self.extract(body : String) : Array(Ref)
      refs = [] of Ref
      chars = body.chars
      i = 0
      while i < chars.size - 1
        unless chars[i] == '[' && chars[i + 1] == '['
          i += 1
          next
        end
        # Scan for the closing pair, stopping at the end of the line --
        # see the class comment on why an unclosed `[[` must not run on.
        j = i + 2
        close = nil.as(Int32?)
        while j < chars.size - 1
          break if chars[j] == '\n'
          if chars[j] == ']' && chars[j + 1] == ']'
            close = j
            break
          end
          j += 1
        end
        unless close
          i += 2
          next
        end
        if ref = parse(chars[(i + 2)...close].join, i, close + 2 - i)
          refs << ref
        end
        # Past the closing brackets, so `[[a]]` cannot be re-entered
        # from inside itself and `]]` is never read as the start of
        # anything.
        i = close + 2
      end
      refs
    end

    # Just the distinct targets, in first-appearance order -- what a
    # reconciler wants, and ordered rather than a `Set` so that anything
    # built from it (an error message, a test) is deterministic.
    def self.targets(body : String) : Array(String)
      seen = Set(String).new
      extract(body).compact_map do |ref|
        next if seen.includes?(ref.target)
        seen << ref.target
        ref.target
      end
    end

    # The link containing character offset `pos`, or nil -- "what would
    # Ctrl+Enter follow from here".
    def self.at(body : String, pos : Int32) : Ref?
      extract(body).find(&.contains?(pos))
    end

    # The link *on* character offset `pos`, or nil -- "what did this
    # click land on" (ticket #17). The half-open counterpart of `.at`;
    # see `Ref#covers?` for why a click and a caret are not asking the
    # same question.
    def self.on(body : String, pos : Int32) : Ref?
      extract(body).find(&.covers?(pos))
    end

    private def self.parse(inner : String, start : Int32, size : Int32) : Ref?
      target, _, label = inner.partition('|')
      target = target.strip
      return nil if target.empty?
      label = label.strip
      Ref.new(target, label.empty? ? nil : label, start, size)
    end
  end
end

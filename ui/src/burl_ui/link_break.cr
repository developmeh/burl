module Burl
  module UI
    # Where a link wider than a row breaks (note 200, option B, Paul,
    # 2026-09-26: "break after / ? # = - . and character-break only
    # inside a segment wider than the column").
    #
    # `App#wrap_rows` lays out every other word whole and lets one wider
    # than the row overflow; an address wide enough to do that was
    # clipped at the column's edge with nothing to say there was more.
    # This is the one exception, and it is raylib-free -- the width comes
    # from the caller's block -- so the rule is specified here against a
    # stand-in font and the render corpus holds it against the real one.
    module LinkBreak
      # A row may end just after one of these.
      BREAK_AFTER = {'/', '?', '#', '=', '-', '.'}

      # The rows `token` is laid out on at `max_width`, as `{from, count}`
      # character ranges, every one of them non-empty and together
      # covering the token in order.
      #
      # The token is cut into segments, each ending just after a
      # `BREAK_AFTER` character, and the segments fill rows greedily. A
      # segment that does not fit on a row of its own either -- the
      # 32-hex id of a `burl://note/` address -- starts a fresh row and
      # is broken there by character, at the last character that fits
      # and never fewer than one. So a character break never fills out a
      # row a punctuation break had already ended: `burl://note/` keeps
      # its row and the id goes below it.
      #
      # `measure` is asked for a whole row's text, from its own first
      # character, rather than summed over segments: `App#measure_text`
      # rounds, and a sum of rounded segments is not the width the row
      # is drawn at once `App#coalesce` has merged it back into one span.
      def self.rows(token : String, max_width : Int32, & : String -> Int32) : Array({Int32, Int32})
        rows = [] of {Int32, Int32}
        row_from = 0
        row_count = 0
        seg_from = 0
        token.each_char_with_index do |char, index|
          next unless BREAK_AFTER.includes?(char) || index == token.size - 1
          seg_count = index + 1 - seg_from
          if (yield token[row_from, row_count + seg_count]) <= max_width
            row_count += seg_count
          else
            rows << {row_from, row_count} if row_count > 0
            row_from = seg_from
            row_count = seg_count
            while row_count > 1 && (yield token[row_from, row_count]) > max_width
              cut = 1
              while cut < row_count && (yield token[row_from, cut + 1]) <= max_width
                cut += 1
              end
              rows << {row_from, cut}
              row_from += cut
              row_count -= cut
            end
          end
          seg_from = index + 1
        end
        rows << {row_from, row_count} if row_count > 0
        rows
      end
    end
  end
end

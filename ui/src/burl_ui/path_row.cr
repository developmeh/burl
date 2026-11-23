module Burl
  module UI
    # The row above the open note that names its whole path, root first and
    # the note itself last (DESK-TREENAV, plan 285, note 1675; Paul,
    # 2026-11-22: "Every note, as ticked"). Each ancestor is a link that
    # selects that note; the note itself is not.
    #
    # No raylib here: `App` hands in the pieces and a text measurer, and gets
    # back where each one sits, so `path_row_spec.cr` covers the fit and the
    # click under plain `crystal spec`.
    module PathRow
      # ASCII, as the tree's markers and the File menu spell it.
      SEPARATOR = " > "
      ELLIPSIS  = "..."

      record Part, id : Int64, title : String

      # `link` is false for the note itself and for the "..." that stands for
      # dropped ancestors.
      record Seg, id : Int64, text : String, x : Int32, w : Int32, link : Bool

      # The pieces that fit `max_w`, left to right. When the whole path is too
      # wide the leading ancestors give way to "...", as many as it takes and
      # no more, and the note always stays. When the note alone is too wide
      # its title is cut with "..." at the end.
      def self.layout(parts : Array(Part), max_w : Int32, measure : Proc(String, Int32)) : Array(Seg)
        return [] of Seg if parts.empty?
        sep_w = measure.call(SEPARATOR)
        dots_w = measure.call(ELLIPSIS)
        last = parts.size - 1
        (0..last).each do |dropped|
          kept = parts[dropped..]
          widths = kept.map { |p| measure.call(p.title) }
          total = widths.sum + (kept.size - 1) * sep_w
          total += dots_w + sep_w if dropped > 0
          next if total > max_w && dropped < last
          return build(parts, dropped, widths, sep_w, dots_w, last, max_w, measure)
        end
        [] of Seg # unreachable: the last pass always returns
      end

      # Which ancestor the click at `x` (relative to the row's left edge) is
      # on, or nil for the note itself, the "...", a separator or past the end.
      def self.hit(segs : Array(Seg), x : Int32) : Int64?
        segs.each do |s|
          return s.link ? s.id : nil if x >= s.x && x < s.x + s.w
        end
        nil
      end

      private def self.build(parts : Array(Part), dropped : Int32, widths : Array(Int32),
                             sep_w : Int32, dots_w : Int32, last : Int32, max_w : Int32,
                             measure : Proc(String, Int32)) : Array(Seg)
        segs = [] of Seg
        x = 0
        if dropped > 0
          segs << Seg.new(parts[dropped].id, ELLIPSIS, 0, dots_w, false)
          x = dots_w + sep_w
        end
        parts[dropped..].each_with_index do |p, i|
          index = dropped + i
          text = p.title
          w = widths[i]
          if index == last && x + w > max_w
            text = cut(text, {max_w - x, 0}.max, measure)
            w = measure.call(text)
          end
          segs << Seg.new(p.id, text, x, w, index != last)
          x += w + sep_w
        end
        segs
      end

      # `text` shortened so it and "..." fit `room`, dropping characters from
      # the end. At worst just "...".
      private def self.cut(text : String, room : Int32, measure : Proc(String, Int32)) : String
        n = text.size
        while n > 0
          candidate = text[0, n] + ELLIPSIS
          return candidate if measure.call(candidate) <= room
          n -= 1
        end
        ELLIPSIS
      end
    end
  end
end

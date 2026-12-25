require "./footer"

module Burl
  module UI
    # The import window's rows in drawing order and how many of them the
    # box holds (plan 280, PREVIEWGAPS; Paul on DESIGN 2625: "Outside rows
    # first under their heading, and the count line wraps to a second
    # line"). Nothing here draws, so a spec can hold the order, the wrap
    # and the count without a window.
    module MergePreviewFit
      # A row that is not a change: the heading over a fork's rows outside
      # it, and the blank row between those and the fork's own.
      enum Mark
        Heading
        Gap
      end

      # A change as kind and text, or a mark.
      alias Row = {String, String} | Mark

      # The kind of a row that names a person or agent whose trust level
      # changes (REVIEW 3054).
      TRUST = "trust"

      # The lines the count line may take.
      COUNT_LINES = 2

      # The rows in drawing order. A fork's rows outside it come first,
      # under their heading, notes then lines; then a blank row; then the
      # rows inside: notes, lines, a link half each (`f4-fork-new-link`,
      # mark 2), a key revocation each (`f4b-p1`, `f4b-p2`) and a half set
      # aside because its key is ended (`f4b-p3`). A trust row each comes
      # first among the rows inside (REVIEW 3054). With no row outside
      # there is no heading and no blank row, and with none inside there
      # is no blank row. The block gives a line's text after its kind.
      def self.rows(report : Burl::Import::Report, & : Burl::Import::BlockChange -> String) : Array(Row)
        notes, notes_outside = report.notes.partition { |change| !change.outside }
        blocks, blocks_outside = report.blocks.partition { |change| !change.outside }
        inside = [] of Row
        report.identity_trust.each { |change| inside << {TRUST, change.row_text} }
        notes.each { |change| inside << {change.kind, change.title} }
        blocks.each { |change| inside << {change.kind, yield change} }
        report.identity_links.each { |link| inside << {"link", "#{link.name}: #{link.row_text}"} }
        report.identity_revocations.each { |revocation| inside << {"revoked", revocation.row_text} }
        report.identity_kept.each { |kept| inside << {"kept", kept.row_text} }
        return inside if notes_outside.empty? && blocks_outside.empty?
        rows = [Mark::Heading] of Row
        notes_outside.each { |change| rows << {change.kind, change.title} }
        blocks_outside.each { |change| rows << {change.kind, yield change} }
        rows << Mark::Gap unless inside.empty?
        rows.concat(inside)
      end

      # The rows to draw in `fit` lines, and how many changes are hidden.
      # When every row fits they all draw. When not, the last line that
      # fits is left for "... and N more", N being the changes not drawn;
      # a blank row that would sit directly over that line is not drawn.
      #
      # A trust row is never one of the hidden ones while a line is left
      # for it (REVIEW 3054): the trust rows are kept first, and the other
      # rows share the lines left, in their order. Rows outside a fork are
      # then drawn only when their heading, one of them and the blank row
      # under them all fit.
      def self.shown(rows : Array(Row), fit : Int32) : {Array(Row), Int32}
        return {rows, 0} if rows.size <= fit
        budget = {fit - 1, 0}.max
        trust = rows.count { |row| trust?(row) }
        if trust.zero?
          kept = rows.first(budget)
          kept.pop if kept.last? == Mark::Gap
        elsif trust >= budget
          kept = rows.select { |row| trust?(row) }.first(budget)
        else
          kept = kept_with_trust(rows, budget - trust)
        end
        {kept, rows.count(&.is_a?(Tuple)) - kept.count(&.is_a?(Tuple))}
      end

      # Every trust row of `rows`, and `spare` lines of the others.
      private def self.kept_with_trust(rows : Array(Row), spare : Int32) : Array(Row)
        kept = [] of Row
        inside = rows
        if gap = rows.index(Mark::Gap)
          inside = rows.skip(gap + 1)
          if spare >= 3
            kept.concat(rows.first({gap, spare - 1}.min))
            kept << Mark::Gap
            spare -= kept.size
          end
        end
        inside.each do |row|
          if trust?(row)
            kept << row
          elsif spare > 0
            kept << row
            spare -= 1
          end
        end
        kept
      end

      def self.trust?(row : Row) : Bool
        row.is_a?(Tuple) && row[0] == TRUST
      end

      # The line under the rows shown: `... and 4 more`, and when trust
      # rows are among the hidden ones `... and 4 more, 2 of them trust
      # changes`.
      def self.more_line(rows : Array(Row), shown : Array(Row), hidden : Int32) : String
        trust = rows.count { |row| trust?(row) } - shown.count { |row| trust?(row) }
        trust.zero? ? "... and #{hidden} more" : "... and #{hidden} more, #{trust} of them trust changes"
      end

      # The line under the rows when one of them adds or raises a person
      # to trusted: what trusted gives, in fewer words than the People row
      # has, which do not fit this box. Nil when no row does.
      def self.trusted_line(report : Burl::Import::Report, shaders : Bool) : String?
        return nil unless report.identity_trust.any?(&.gains_trusted?)
        shaders ? "trusted: their guidance counts, and their shaders run" : "trusted: their guidance counts"
      end

      # A fork's count line as drawn: whole on one line when it fits
      # `width`, else broken after a comma onto a second line, so a number
      # never parts from its noun; the second line is cut with ".." only
      # if two lines cannot hold the text. When one part between commas is
      # itself wider than `width` the break falls at a space instead.
      def self.count_lines(text : String, width : Int32, & : String -> Int32) : Array(String)
        return [text] if yield(text) <= width
        parts = text.split(", ")
        parts = parts.map_with_index { |part, index| index < parts.size - 1 ? "#{part}," : part }
        if parts.any? { |part| yield(part) > width }
          return Footer.wrap(text, width, COUNT_LINES) { |s| yield s }
        end
        taken = 1
        while taken < parts.size && yield(parts.first(taken + 1).join(' ')) <= width
          taken += 1
        end
        [parts.first(taken).join(' '), Footer.truncate(parts.skip(taken).join(' '), width) { |s| yield s }]
      end

      # How many rows fit in `space` pixels over the buttons: what is left
      # after the half line over the tail and the tail itself, which is
      # the count line's lines, the linked line when there is one, the base
      # line, and the line of what trusted gives when there is one.
      def self.fit(space : Int32, line_h : Int32, count_lines : Int32, linked : Bool, gives : Bool = false) : Int32
        tail = count_lines + (linked ? 1 : 0) + 1 + (gives ? 1 : 0)
        (space - line_h // 2 - tail * line_h) // line_h
      end
    end
  end
end

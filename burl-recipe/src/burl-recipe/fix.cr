module BurlRecipe
  # Fixes for the marks that have one right answer, applied as go fmt
  # rewrites a file (Paul, 2026-12-03; plan 430, RECIPEFIX; REVIEW 2151).
  # A fix indents a line to its block's depth, moves a meta line up above
  # the first step, takes the space off before a header, or pushes a table
  # or text block under the step whose `:` it belongs to. Those change no
  # word and never add or drop a line. One fix adds lines: the clause for
  # an empty list a verb that goes on with the rest needs (`EmptyClause`;
  # Paul, REVIEW 2468 item 2). It drops none.
  #
  # A mark with more than one answer has no fix, and neither does any
  # other mark on its line: indenting `Scenario: Morning` would hide that
  # it is a misspelled header. A tab-indented line has none either, since
  # how deep a tab is depends on who is reading.
  module Fix
    # Enough for a table under a flat step, the deepest cascade: the step
    # is indented, then its rows; a third pass finds nothing.
    MAX_PASSES = 8

    # A text as its lines, each with the 0-based line of the text a fix
    # started from that it came from, or nil for a line a fix added. An
    # editor writes a fix from it as one change: the lines it keeps keep
    # their ids, and the added ones are new.
    alias Shape = Array({Int32?, String})

    # `text` with `edits` applied (`#shape`).
    def self.apply(text : String, edits : Enumerable(Edit)) : String
      lines(shape(text, edits))
    end

    # `text` with `edits` applied, as a shape. The edits that rewrite lines
    # go first, each to the lines it names; one that touches a line an
    # earlier one touched is left out, as is one past the end, and the
    # next pass, if any, reads it again. The inserts go last, from the
    # bottom of the note up, so each lands after the line it names however
    # many lines another insert adds above it.
    def self.shape(text : String, edits : Enumerable(Edit)) : Shape
      apply_shape(origin(text), edits)
    end

    # A shape of `text` that no fix has touched.
    def self.origin(text : String) : Shape
      text.split('\n').map_with_index { |line, i| {i.as(Int32?), line} }
    end

    # The text a shape holds.
    def self.lines(shape : Shape) : String
      shape.map(&.[1]).join('\n')
    end

    private def self.apply_shape(shape : Shape, edits : Enumerable(Edit)) : Shape
      lines = shape.dup
      taken = Set(Int32).new
      edits.each do |edit|
        next if edit.insert
        rows = (edit.line - 1)...(edit.line - 1 + edit.lines.size)
        next if rows.begin < 0 || rows.end > lines.size || rows.any? { |r| taken.includes?(r) }
        rows.each_with_index { |r, k| lines[r] = {lines[r][0], edit.lines[k]} }
        rows.each { |r| taken << r }
      end
      edits.select(&.insert).sort_by! { |edit| -edit.line }.each do |edit|
        next if edit.line < 0 || edit.line > lines.size
        lines[edit.line, 0] = edit.lines.map { |line| {nil.as(Int32?), line} }
      end
      lines
    end

    # A recipe note's body with every fix applied, until none is left.
    def self.note(text : String) : String
      lines(note_shape(text))
    end

    # `#note`, as a shape.
    def self.note_shape(text : String) : Shape
      settle(text) { |t| Parser.note(t).problems }
    end

    # A markdown body with every ```recipe fence fixed in place; the
    # prose is left as it is.
    def self.markdown(body : String) : String
      lines(markdown_shape(body))
    end

    # `#markdown`, as a shape.
    def self.markdown_shape(body : String) : Shape
      settle(body) do |t|
        Fences.of(t).flat_map { |f| Parser.fence(f.lines, f.first).problems }
      end
    end

    private def self.settle(text : String, & : String -> Array(Problem)) : Shape
      shape = origin(text)
      MAX_PASSES.times do
        before = lines(shape)
        edits = (yield before).compact_map(&.fix)
        break if edits.empty?
        after = apply_shape(shape, edits)
        break if lines(after) == before
        shape = after
      end
      shape
    end

    # Whether `raw`'s indentation holds a tab.
    def self.tab?(raw : String) : Bool
      raw[0, raw.size - raw.lstrip.size].includes?('\t')
    end

    # `problems` with the fix taken off every mark on a line that also
    # has a mark with none, and off every mark on a line another mark's
    # fix moves as part of a table or text block, whose own fix is the
    # right one. An insert moves no line, so it carries none.
    def self.settle_marks(problems : Array(Problem)) : Array(Problem)
      stuck = problems.reject { |p| p.info || p.fix }.map(&.line).to_set
      carried = Set(Int32).new
      problems.each do |p|
        edit = p.fix || next
        next if edit.insert
        span = edit.line...(edit.line + edit.lines.size)
        span.each { |l| carried << l } unless span.includes?(p.line)
      end
      problems.map do |p|
        next p unless p.fix
        lost = stuck.includes?(p.line) || carried.includes?(p.line)
        lost ? p.copy_with(fix: nil) : p
      end
    end
  end
end

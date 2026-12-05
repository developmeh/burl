module BurlRecipe
  # Fixes for the shape marks that have one right answer, applied as go
  # fmt rewrites a file (Paul, 2026-12-03; plan 430, RECIPEFIX; REVIEW
  # 2151). A fix indents a line to its block's depth, moves a meta line up
  # above the first step, takes the space off before a header, or pushes
  # a table or text block under the step whose `:` it belongs to. It
  # changes no word and never adds or drops a line.
  #
  # A mark with more than one answer has no fix, and neither does any
  # other mark on its line: indenting `Scenario: Morning` would hide that
  # it is a misspelled header. A tab-indented line has none either, since
  # how deep a tab is depends on who is reading.
  module Fix
    # Enough for a table under a flat step, the deepest cascade: the step
    # is indented, then its rows; a third pass finds nothing.
    MAX_PASSES = 8

    # `text` with `edits` applied, each to the lines it names. An edit that
    # touches a line an earlier one in `edits` touched is left out, as is
    # one past the end; the next pass, if any, reads it again.
    def self.apply(text : String, edits : Enumerable(Edit)) : String
      lines = text.split('\n')
      taken = Set(Int32).new
      edits.each do |edit|
        rows = (edit.line - 1)...(edit.line - 1 + edit.lines.size)
        next if rows.begin < 0 || rows.end > lines.size || rows.any? { |r| taken.includes?(r) }
        rows.each_with_index { |r, k| lines[r] = edit.lines[k] }
        rows.each { |r| taken << r }
      end
      lines.join('\n')
    end

    # A recipe note's body with every fix applied, until none is left.
    def self.note(text : String) : String
      settle(text) { |t| Parser.note(t).problems }
    end

    # A markdown body with every ```recipe fence fixed in place; the
    # prose is left as it is.
    def self.markdown(body : String) : String
      settle(body) do |t|
        Fences.of(t).flat_map { |f| Parser.fence(f.lines, f.first).problems }
      end
    end

    private def self.settle(text : String, & : String -> Array(Problem)) : String
      MAX_PASSES.times do
        edits = (yield text).compact_map(&.fix)
        break if edits.empty?
        after = apply(text, edits)
        break if after == text
        text = after
      end
      text
    end

    # Whether `raw`'s indentation holds a tab.
    def self.tab?(raw : String) : Bool
      raw[0, raw.size - raw.lstrip.size].includes?('\t')
    end

    # `problems` with the fix taken off every mark on a line that also
    # has a mark with none, and off every mark on a line another mark's
    # fix moves as part of a table or text block, whose own fix is the
    # right one.
    def self.settle_marks(problems : Array(Problem)) : Array(Problem)
      stuck = problems.reject { |p| p.info || p.fix }.map(&.line).to_set
      carried = Set(Int32).new
      problems.each do |p|
        edit = p.fix || next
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

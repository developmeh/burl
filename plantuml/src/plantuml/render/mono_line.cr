module PlantUML::Render
  # A monospace run `""…""` in a place that otherwise draws its text as
  # written and refuses creole by its own check: a group's tab and second
  # label, an else label, a divider, the title, header, footer and caption,
  # and a legend's lines (plan 1355's Backlog, lane-pumlmono2, 2026-11-18).
  #
  # Measured on 1.2026.10 (a00eddaf): each place draws a run as the shared
  # reader does in a message label (11 S24): its own text in the
  # monospace family, the place's weight kept, measured in Hack, its
  # bottom on the line's; text around it is a run of its own. A line of
  # monospace alone is as tall as Hack's line, so a group's tab and a
  # title block are shorter (`group ""mono""`: 2.573 at 13 pt).
  #
  # A place reads the run and nothing else: its check judges the line with
  # each closed run unwrapped (`unwrapped`), so `""**b**""` and a lone
  # `""` stay refused by that place's name. A line with no run is drawn
  # exactly as before, by the place's own code: `lines` is nil for it.
  module MonoLine
    # The line with each closed run replaced by its text.
    def self.unwrapped(text : String) : String
      text.gsub(Creole::MONOSPACED, "\\1")
    end

    # Every line of a block as pieces, when any of them holds a run; nil
    # when none does, and the place draws the block as it always has.
    def self.lines(texts : Array(String), size : Float64, bold : Bool, place : String, at : Int32, m : TextMeasure) : Array(Heads::Line)?
      return nil unless texts.any?(&.matches?(Creole::MONOSPACED))
      texts.map { |t| Heads::Line.name(Creole.pieces(t, size, place, at, bold: bold), m) }
    end

    def self.line(text : String, size : Float64, bold : Bool, place : String, at : Int32, m : TextMeasure) : Heads::Line?
      lines([text], size, bold, place, at, m).try(&.first)
    end

    # One line's runs from `x`, its top at `top` (its baseline its own
    # ascent below that).
    def self.runs(line : Heads::Line, x : Float64, top : Float64, m : TextMeasure) : Array(TextRun)
      Creole.runs(line.pieces, x, top + line.ascent(m), line.descent(m), m)
    end

    # A block's lines from `top`, each baseline the last line's descent
    # plus this line's ascent below it (11 S5), each line the block's
    # `slack` for it right of `left`: the title's and the legend's.
    def self.stacked(rows : Array(Heads::Line), left : Float64, top : Float64, m : TextMeasure, & : Heads::Line -> Float64) : Array(TextRun)
      baseline, below = top, 0.0
      rows.flat_map do |row|
        baseline += below + row.ascent(m)
        below = row.descent(m)
        Creole.runs(row.pieces, left + yield(row), baseline, below, m)
      end
    end
  end
end

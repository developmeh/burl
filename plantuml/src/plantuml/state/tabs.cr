module PlantUML::State
  class Parser < PlantUML::Parser
    # A description line for `name`, or false with its refusal recorded:
    # `\n` breaks it and `\t` tabs it (S11), and any other escape or an
    # empty text is refused by name. Other creole is the creole reader's to
    # read or refuse, where the page is drawn.
    private def field(name, text, raw, number) : Bool
      text = text.rstrip
      if text.empty?
        gap(number, raw, "an empty description line")
        return false
      end
      if SURROGATE.matches?(text)
        gap(number, raw, "a surrogate code point in a state's description")
        return false
      end
      if text.gsub("\\n", "").gsub("\\t", "").includes?('\\')
        gap(number, raw, "an escape other than \\n in a state's description")
        return false
      end
      # `**` opened on one line and closed on the next: 1.2026.8 draws it,
      # its rule across the break is unread. Named, where the creole reader
      # would call the second line's `**` a bullet (burl-support's break pass
      # on 1b0df13e, 2026-11-17: `A : **bold\nstill**`).
      if text.split("\\n").any? { |l| l.scan("**").size.odd? }
        gap(number, raw, "bold (**) left open across a line break in a state's description")
        return false
      end
      (@fields[name] ||= [] of {String, Int32}) << {text, number}
      true
    end
  end
end

module PlantUML::State
  # Tabs in a state's description (plan 1355 S11; state_monoline 01,
  # measured against 1.2026.10): a tab, written `\t` or as itself, sends
  # what follows to the next stop, every 8 spaces from the line's start,
  # each run its own text. `skinparam tabSize` moves nothing (1, 2, 4 and
  # unset draw alike).
  module Draw
    TAB_SPACES = 8

    # A description line split at its tabs: the first run's pieces, and
    # each later run's.
    private def self.body_line(line : String, at : Int32, m : Render::TextMeasure) : BodyLine
      runs = line.gsub("\\t", "\t").split('\t').map do |t|
        t.empty? ? [] of Render::Creole::Piece : Render::Creole.pieces(t, name_size, "state's description", at, bold: skin.bold, unicode: true, escape: BODY_ESCAPE)
      end
      all = runs.flatten
      ascent = all.empty? ? m.ascent(name_size) : Render::Creole.ascent(m, all)
      descent = all.empty? ? m.descent(name_size) : Render::Creole.descent(m, all)
      BodyLine.new(runs.first, ascent, descent, runs[1..])
    end

    # Where each run starts, from the line's start: the first at 0, each
    # later one at the first stop past the run before it.
    private def self.tab_starts(l : BodyLine, m : Render::TextMeasure) : Array(Float64)
      stop = TAB_SPACES * m.width(" ", name_size, bold: skin.bold)
      starts = [0.0]
      at = l.pieces.sum { |p| Render::Creole.width(m, p) }
      l.tabs.each do |run|
        x = ((at / stop).floor + 1) * stop
        starts << x
        at = x + run.sum { |p| Render::Creole.width(m, p) }
      end
      starts
    end

    def self.line_width(l : BodyLine, m : Render::TextMeasure) : Float64
      starts = tab_starts(l, m)
      last = l.tabs.last? || l.pieces
      starts.last + last.sum { |p| Render::Creole.width(m, p) }
    end

    # One description line at `x`: a blank line is a no-break space, as
    # 1.2026.8 writes it (state_monoline 02: `<text …>&#160;</text>`, no
    # textLength); each run at its stop.
    private def self.draw_body_line(items : Array(Render::DL::Prim), l : BodyLine, x : Float64, baseline : Float64,
                                    below : Float64, m : Render::TextMeasure, ink : String) : Nil
      if l.pieces.empty? && l.tabs.empty?
        items << Render::DL::Text.new("\u00A0", x, baseline, name_size, nil, family: skin.family || "sans-serif", fill: ink)
        return
      end
      tab_starts(l, m).zip([l.pieces] + l.tabs).each do |(dx, run)|
        next if run.empty?
        Render::Creole.runs(run, x + dx, baseline, below, m).each { |t| Render::Draw.text(items, t, fill: ink, family: skin.family) }
      end
    end
  end
end

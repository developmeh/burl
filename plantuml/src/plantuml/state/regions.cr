module PlantUML::State
  # Concurrent regions (plan 1355 S8): a composite split by `--` or `||`
  # into a part laid out by its own dot run per region, as 1.2026.8 lays
  # them out (`GroupMakerState`, `ConcurrentStates`, read at 149874a;
  # measured on w09 and w10).
  module Draw
    # The separator (`ConcurrentStates.Separator.drawSeparator`): dashed 8
    # on and 10 off, 1.5 wide, in the border colour, 8 longer than the
    # parts are wide (`--`) or tall (`||`).
    SEPARATOR_WIDTH = 1.5
    SEPARATOR_DASH  = [8.0, 10.0]
    SEPARATOR_OVER  = 8.0

    # The parts laid one after another with no gap, stacked for `-` and
    # side by side for `|`: as wide as the widest and as tall as all
    # together, or the other way about; a separator after each but the
    # last, from the parts' origin.
    def self.concurrent(parts : Array(Laid), sep : Char) : Laid
      side = sep == '|'
      w = side ? parts.sum(&.w) : parts.max_of(&.w)
      h = side ? parts.max_of(&.h) : parts.sum(&.h)
      stroke = Render::DL::Stroke.new(BORDER, SEPARATOR_WIDTH, SEPARATOR_DASH)
      draw = ->(items : Array(Render::DL::Prim), ox : Float64, oy : Float64) do
        x, y = ox, oy
        parts.each_with_index do |p, i|
          p.draw(items, x, y)
          side ? (x += p.w) : (y += p.h)
          next if i == parts.size - 1
          paint = Render::DL::Paint.new(stroke: stroke)
          items << (side ? Render::DL::Line.new(x, oy, x, oy + h + SEPARATOR_OVER, paint) : Render::DL::Line.new(ox, y, ox + w + SEPARATOR_OVER, y, paint))
        end
        nil
      end
      Laid.new(w, h, draw)
    end

    # What 1.2026.8 draws and this subset does not, refused by name: a
    # transition across regions, regions in a composite laid out as a
    # cluster or beside one (the jar numbers each region and more besides,
    # so a cluster's point name is unknown there), and an empty region.
    private def self.check_regions(g : Graph, tree : Tree) : Nil
      return if g.regions.empty?
      g.regions.each do |c, rs|
        line = g.entities.find(&.alias.==(c)).try(&.line_number)
        raise Render::Refused.new("concurrent regions in a composite state laid out as a cluster", line) if tree.clusters.includes?(c)
        rs.each do |r|
          raise Render::Refused.new("a transition across concurrent regions", line) if tree.clusters.includes?(r)
          raise Render::Refused.new("an empty concurrent region", line) unless tree.runs.includes?(r)
        end
      end
      raise Render::Refused.new("concurrent regions beside a composite state laid out as a cluster") unless tree.clusters.empty?
    end
  end

  class Parser
    private def region?(name : String) : Bool
      @regions.values.any?(&.includes?(name))
    end

    # `--` or `||` in a composite (S8; w09, w10): what was written in the
    # composite so far is its first part, and each separator opens a new
    # region, closing the open one (`StateDiagram.concurrentState`, read at
    # 149874a: a `CONC` group per separator). Refused by name, unmeasured:
    # a separator outside a composite, `--` and `||` in one composite, and
    # a composite with nothing before its first separator.
    private def region(sep : Char, raw, number)
      @open.pop if (r = @open.last?) && region?(r)
      c = @open.last? || return gap(number, raw, "a concurrent region (#{sep}#{sep}) outside a composite state")
      if (was = @separators[c]?) && was != sep
        return gap(number, raw, "concurrent regions written with both -- and ||")
      end
      unless @regions.has_key?(c) || @declared.any?(&.parent.==(c)) || @link_parents.includes?(c)
        return gap(number, raw, "a concurrent region with nothing before the first separator")
      end
      @separators[c] = sep
      name = "|CONC#{@conc += 1}"
      (@regions[c] ||= [] of String) << name
      @declared << Entity.new(name, "", Kind::State, number, c)
      @composites << name
      @open << name
    end
  end
end

module PlantUML::State
  class Parser < PlantUML::Parser
    private def region?(name : String) : Bool
      @regions.values.any?(&.includes?(name))
    end

    # `--` or `||` in a composite (S8; w09, w10): what was written in the
    # composite so far is its first part, and each separator opens a new
    # region, closing the open one (`StateDiagram.concurrentState`, read at
    # 149874a: a `CONC` group per separator). Refused by name, unmeasured:
    # a separator outside a composite, `--` and `||` in one composite, and
    # a composite with nothing before its first separator.
    private def region(sep : Char, raw, number)
      @open.pop if (r = @open.last?) && region?(r)
      c = @open.last? || return gap(number, raw, "a concurrent region (#{sep}#{sep}) outside a composite state")
      if (was = @separators[c]?) && was != sep
        return gap(number, raw, "concurrent regions written with both -- and ||")
      end
      unless @regions.has_key?(c) || @declared.any?(&.parent.==(c)) || @link_parents.includes?(c)
        return gap(number, raw, "a concurrent region with nothing before the first separator")
      end
      @separators[c] = sep
      name = "|CONC#{@conc += 1}"
      (@regions[c] ||= [] of String) << name
      @declared << Entity.new(name, "", Kind::State, number, c)
      @composites << name
      @open << name
    end
  end
end

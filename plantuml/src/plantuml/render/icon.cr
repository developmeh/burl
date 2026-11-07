module PlantUML::Render
  # An OpenIconic icon, `<&name>`, as 1.2026.8 draws it in a label or a
  # note (formal-spec 11 S13): its path filled in the run's font colour,
  # scaled by `factor`, in a box `width` wide with 1 of margin each side
  # (`AtomOpenIconic.java`, `OpenIconic.java` at `149874a`). The paths are
  # the jar's own, generated into `PATHS` (render/openiconic.cr).
  module OpenIconic
    # `Splitter.openiconPattern`: an optional `#colour`, the name, then an
    # optional scale or colour. `\w` is ASCII there, as Java's is.
    PATTERN = /<(#[A-Za-z0-9_]+)?&([-A-Za-z0-9_]+)((?:[{,]?(?:(?:scale=|\*)[0-9.]+)?(?:,?color[= :](?:#[0-9a-fA-F]{1,8}|[A-Za-z0-9_]+))?\}?)?)>/

    # Every icon's segments, parsed once.
    @@icons : Hash(String, Array(DL::Segment))? = nil

    def self.icons : Hash(String, Array(DL::Segment))
      @@icons ||= PATHS.lines.to_h do |line|
        name, _, path = line.strip.partition(' ')
        segs = path.scan(/([MLCAZ])([^MLCAZ]*)/).map do |m|
          DL::Segment.new(m[1][0], m[2].split.map(&.to_f))
        end
        {name, segs}
      end
    end

    # Whether `text` names an icon, in any form. Only a label and a note
    # draw one; every other place refuses it by this name until a
    # population needs it (no pop25013 source has one there).
    def self.in?(text : String) : Bool
      text.matches?(PATTERN)
    end

    def self.known?(name : String) : Bool
      icons.has_key?(name)
    end

    # How much bigger than its 8 x 8 box an icon draws in text of `size`.
    def self.factor(size : Float64) : Float64
      size / 12.0
    end

    # Its width in a line, margins included.
    def self.width(size : Float64) : Float64
      8.0 * factor(size) + 2.0
    end

    # How far it reaches above the line's zero (the bottom every text run
    # sits on), and how far its own bottom stays above that zero:
    # `Sea.doAlign` puts an atom's top at its starting altitude less its
    # height, and an icon's altitude is -3 times its factor. At 13 points
    # the icon's top is 8.108 above the baseline and its bottom 0.559
    # below it (T13).
    def self.top(size : Float64) : Float64
      11.0 * factor(size)
    end

    def self.lift(size : Float64) : Float64
      3.0 * factor(size)
    end

    # The icon drawn in a box whose left is `x` and whose top is `top`.
    # Its `Z`s are dropped, as the jar's SVG writer drops them
    # (`SvgGraphics.svgPath`); a fill closes each subpath anyway.
    def self.prim(name : String, x : Float64, top : Float64, size : Float64, fill : DL::Colour | String) : DL::Icon
      f = factor(size)
      segs = icons[name].reject(&.op.==('Z')).map do |s|
        # An arc's radii scale, its rotation and flags do not, and its end
        # is a point like any other.
        args = if s.op == 'A'
                 [s.args[0] * f, s.args[1] * f, s.args[2], s.args[3], s.args[4],
                  s.args[5] * f + x + 1.0, s.args[6] * f + top]
               else
                 s.args.map_with_index { |v, i| v * f + (i.even? ? x + 1.0 : top) }
               end
        DL::Segment.new(s.op, args)
      end
      DL::Icon.new(name, segs, DL::Paint.new(fill))
    end
  end
end

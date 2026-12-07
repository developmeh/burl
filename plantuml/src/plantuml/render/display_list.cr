module PlantUML::Render
  # The display list (plan 318, slice DL; Paul, 2026-10-11: the display
  # list goes first): what a page draws, as backend-neutral primitives in
  # the order the oracle draws them. Tiles and the cross-tile drawers
  # append to it; `Svg` serialises it, and `PDF` and `PNG` paint it, so
  # nothing reads SVG back and burl can paint the same list live.
  #
  # Values are as drawn: body coordinates already mapped to the canvas,
  # colours as the oracle's hex, text as `Text.as_drawn` gives it.
  module DL
    NONE = "none"

    # A value as the oracle prints it: four decimals, trailing zeros and a
    # bare point dropped. The SVG writes every number this way, and the
    # PDF rounds to it so that it draws exactly what the SVG says.
    def self.num(v : Float64) : String
      s = "%.4f" % v
      s = s.rstrip('0').rstrip('.') if s.includes?('.')
      s == "-0" ? "0" : s
    end

    # A colour the list will draw: six uppercase hex digits after `#`, or
    # `NONE`. Every colour reaches the list through here, so nothing but
    # those reaches a writer: since slice 8 a colour can come from the
    # diagram's source (`skinparam ArrowColor`, `++ #red`), and a writer
    # interpolating an unchecked one would write whatever the source said
    # (burl-ff, 2026-10-11: a fill of `#FF0000"/><rect …` serialised to an
    # element). It takes the forms `Render::Colour.parse?` reads -- the
    # ones measured on the oracle: a name of `Colour::NAMES` in any case,
    # 3- or 6-digit hex with or without `#`, `transparent`, `background`,
    # `none` -- and refuses anything else by name.
    struct Colour
      getter value : String

      def initialize(written : String)
        @value = Render::Colour.parse?(written) || raise Refused.new("a colour #{written.inspect}")
      end

      def none? : Bool
        @value == NONE
      end

      def ==(other : String) : Bool
        @value == other
      end

      def to_s(io : IO) : Nil
        @value.to_s(io)
      end

      def self.from(c : Colour | String) : Colour
        c.is_a?(Colour) ? c : new(c)
      end

      # A fill by a gradient the page defines, `url(#id)` (a state
      # diagram's, plan 1355 S10).
      def self.gradient(id : String) : Colour
        new(id, gradient: true)
      end

      private def initialize(id : String, *, gradient : Bool)
        @value = "url(##{id})"
      end
    end

    # A two-colour linear gradient the page defines in its `<defs>`
    # (`SvgGraphics.createSvgGradient`): its id, its colours, and its
    # direction: `|` across, `-` down, `\` and `/` corner to corner.
    record Gradient, id : String, from : String, to : String, policy : Char

    # A stroke: its colour (or `NONE`, which the oracle writes as
    # `stroke:none` and is not the same as no stroke), width, and dash
    # pattern, on and off lengths from offset 0. A `widthless` one is
    # written with its colour alone, `stroke:none;`, as 1.2026.8 writes a
    # creole table's row fills (11 T18).
    struct Stroke
      getter colour : Colour
      getter width : Float64
      getter dash : Array(Float64)?
      getter? widthless : Bool

      def initialize(colour : Colour | String, @width : Float64, @dash : Array(Float64)? = nil, @widthless : Bool = false)
        @colour = Colour.from(colour)
      end

      def scaled(f : Float64) : Stroke
        Stroke.new(@colour, @width * f, @dash.try(&.map(&.*(f))), widthless?)
      end
    end

    # What a shape is painted with. `fill` is a colour, `NONE`, or nil
    # for no fill attribute at all; `fill_opacity` is set only where the
    # oracle writes one (the lifelines' invisible hit boxes, 0).
    struct Paint
      getter fill : Colour?
      getter stroke : Stroke?
      getter fill_opacity : Float64?

      def initialize(fill : Colour | String | Nil = nil, @stroke : Stroke? = nil, @fill_opacity : Float64? = nil)
        @fill = fill.try { |c| Colour.from(c) }
      end

      def scaled(f : Float64) : Paint
        Paint.new(@fill, @stroke.try(&.scaled(f)), @fill_opacity)
      end
    end

    alias Point = {Float64, Float64}

    abstract class Prim
      # This primitive drawn `f` times larger about the origin: every
      # length, stroke width and dash, font size and `textLength` times `f`
      # (`scale` and `dpi`; see `OutputScale`).
      def scaled(f : Float64) : Prim
        c = dup
        c.scale!(f)
        c
      end

      protected abstract def scale!(f : Float64) : Nil
    end

    class Rect < Prim
      getter x : Float64, y : Float64, w : Float64, h : Float64
      getter rx : Float64?, ry : Float64?
      getter paint : Paint

      def initialize(@x, @y, @w, @h, @paint, @rx = nil, @ry = nil)
      end

      protected def scale!(f : Float64) : Nil
        @x, @y, @w, @h, @paint = @x * f, @y * f, @w * f, @h * f, @paint.scaled(f)
        @rx = @rx.try(&.*(f))
        @ry = @ry.try(&.*(f))
      end
    end

    class Line < Prim
      getter x1 : Float64, y1 : Float64, x2 : Float64, y2 : Float64
      getter paint : Paint

      def initialize(@x1, @y1, @x2, @y2, @paint)
      end

      protected def scale!(f : Float64) : Nil
        @x1, @y1, @x2, @y2, @paint = @x1 * f, @y1 * f, @x2 * f, @y2 * f, @paint.scaled(f)
      end
    end

    # A polygon (closed) or polyline (open).
    class Poly < Prim
      getter points : Array(Point)
      getter? closed : Bool
      getter paint : Paint

      def initialize(@points, @paint, @closed = true)
      end

      protected def scale!(f : Float64) : Nil
        @points = @points.map { |(x, y)| {x * f, y * f} }
        @paint = @paint.scaled(f)
      end
    end

    class Ellipse < Prim
      getter cx : Float64, cy : Float64, rx : Float64, ry : Float64
      getter paint : Paint

      def initialize(@cx, @cy, @rx, @ry, @paint)
      end

      protected def scale!(f : Float64) : Nil
        @cx, @cy, @rx, @ry, @paint = @cx * f, @cy * f, @rx * f, @ry * f, @paint.scaled(f)
      end
    end

    # One path command, absolute: `M` and `L` take x y, `C` x1 y1 x2 y2 x
    # y, `Q` x1 y1 x y, `A` rx ry rotation large-arc sweep x y, `Z`
    # nothing. Only a class diagram's spot letter writes `Q` (formal-spec
    # 14 S3); the PNG and PDF backends refuse it by name.
    record Segment, op : Char, args : Array(Float64)

    class Path < Prim
      getter segments : Array(Segment)
      getter paint : Paint

      def initialize(@segments, @paint)
      end

      # An arc's rotation and its two flags are not lengths.
      protected def scale!(f : Float64) : Nil
        @segments = @segments.map do |s|
          Segment.new(s.op, s.args.map_with_index { |v, i| s.op == 'A' && 2 <= i <= 4 ? v : v * f })
        end
        @paint = @paint.scaled(f)
      end
    end

    # An OpenIconic icon's path (`OpenIconic.prim`), drawn as any path is.
    # PNG and PDF do not draw an arc, so they refuse an icon with one by
    # its name: 21 of the jar's 223 icons.
    class Icon < Path
      getter name : String

      def initialize(@name, segments : Array(Segment), paint : Paint)
        super(segments, paint)
      end

      def arc? : Bool
        segments.any?(&.op.==('A'))
      end

      def refusal : String
        "the OpenIconic icon <&#{name}>, whose path has an arc"
      end
    end

    # A raster image whose left is `x` and top `y`, `w` by `h` pixels,
    # each `0xAARRGGBB` (a C4 sprite, `Sprite.prim`). The SVG writes it as
    # a PNG; PNG and PDF do not draw one, and neither does a page drawn
    # larger (`scale`, `dpi`), whose resampling is unmeasured.
    class Image < Prim
      getter name : String
      getter x : Float64, y : Float64
      getter w : Int32, h : Int32
      getter pixels : Array(UInt32)

      def initialize(@name, @x, @y, @w, @h, @pixels)
      end

      def refusal : String
        "the C4 sprite <$#{name}>"
      end

      protected def scale!(f : Float64) : Nil
        raise Refused.new("#{refusal} on a page drawn larger") unless f == 1.0
      end
    end

    # A run of text at `x` and its baseline `y`, spread to `width` (SVG's
    # `textLength` with `lengthAdjust="spacing"`), or at its natural width
    # when `width` is nil (the refusal picture's). `weight` and `style`
    # are nil where the oracle writes neither (regular, upright).
    class Text < Prim
      getter text : String
      getter x : Float64, y : Float64
      getter size : Float64
      getter width : Float64?
      getter family : String
      getter weight : Int32?
      getter style : String?
      getter decoration : String?
      getter fill : Colour
      # The link the text is drawn inside, its target and its tooltip
      # (11 T22). An SVG writes it as an `<a>`; a PNG and a PDF draw the
      # text alone.
      getter link : {String, String}?

      def initialize(text : String, @x, @y, @size, @width, @family = "sans-serif", @weight = nil,
                     @style = nil, @decoration = nil, fill : Colour | String = "#000000", @link = nil)
        @text = PlantUML::Render::Text.as_drawn(text)
        @fill = Colour.from(fill)
      end

      def bold? : Bool
        (w = @weight) ? w >= 600 : false
      end

      protected def scale!(f : Float64) : Nil
        @x, @y, @size = @x * f, @y * f, @size * f
        @width = @width.try(&.*(f))
      end
    end

    # Primitives the oracle groups: a lifeline piece titled with its
    # participant's name (`title`, written as the oracle mangles it), an
    # activation bar with an empty title (`""`), the legend (`klass`
    # "legend" and its source line). OracleGeometry reads the grouping.
    class Group < Prim
      getter children : Array(Prim)
      getter title : String?
      getter klass : String?
      getter source_line : Int32?

      def initialize(@children, @title = nil, @klass = nil, @source_line = nil)
      end

      protected def scale!(f : Float64) : Nil
        @children = @children.map(&.scaled(f))
      end
    end

    # A page: its canvas, its background, what kind of picture it is
    # (`SEQUENCE`, or `REFUSED` for the refusal picture), and its
    # primitives in order. `width` and `height` are whole pixels;
    # `exact_width` and `exact_height` are what the SVG's own `width` and
    # `height` attributes say, the same unless the page is scaled.
    class Document
      getter width : Int32
      getter height : Int32
      getter exact_width : Float64
      getter exact_height : Float64
      getter kind : String
      getter background : Colour?
      getter items : Array(Prim)
      # The gradients its fills name, in the order they were first drawn.
      getter gradients : Array(Gradient)

      def initialize(@width, @height, @items, @kind = "SEQUENCE", background : Colour | String | Nil = "#FFFFFF",
                     exact_width : Float64? = nil, exact_height : Float64? = nil, @gradients = [] of Gradient)
        @background = background.try { |c| Colour.from(c) }
        @exact_width = exact_width || @width.to_f
        @exact_height = exact_height || @height.to_f
      end

      # This page drawn `f` times larger, as `scale` and `dpi` draw it
      # (measured 2026-10-11, plan 318 lane-puml-geom6, 1.2026.3 and
      # 1.2026.8 alike): every primitive scaled, and the canvas's whole
      # pixels scaled too, its attributes exactly and its `viewBox`
      # truncated (205 at 0.5 is `width="102.5px"`, `viewBox="0 0 102 …"`).
      def scaled(f : Float64) : Document
        return self if f == 1.0
        w, h = @width * f, @height * f
        Document.new(w.floor.to_i, h.floor.to_i, @items.map(&.scaled(f)), @kind, @background, w, h, @gradients)
      end

      # Every primitive, groups opened, in drawing order.
      def each_shape(& : Prim ->) : Nil
        stack = @items.reverse
        until stack.empty?
          p = stack.pop
          if p.is_a?(Group)
            p.children.reverse_each { |c| stack << c }
          else
            yield p
          end
        end
      end
    end

    # Where a tile draws, in the order the oracle draws: after a column's
    # lifeline group, or in the body after every head and footbox.
    class Sink
      getter body = [] of Prim
      # Drawn after the boxes and the group bodies, before the first
      # lifeline: 1.2026.8 draws a note's connector there as well as in
      # the body (A13b).
      getter before_lifelines = [] of Prim
      @after_lifeline = {} of Int32 => Array(Prim)

      def after_lifeline(column : Int32) : Array(Prim)
        @after_lifeline[column] ||= [] of Prim
      end

      def after_lifeline?(column : Int32) : Array(Prim)?
        @after_lifeline[column]?
      end

      # Every primitive drawn so far, replaced by what the block returns
      # for it, and dropped where that is nil (a page's clip, `Pages.prim`).
      def clip!(& : Prim -> Prim?) : Nil
        ([@body, @before_lifelines] + @after_lifeline.values).each do |prims|
          prims.replace(prims.compact_map { |prim| yield prim })
        end
      end
    end
  end
end

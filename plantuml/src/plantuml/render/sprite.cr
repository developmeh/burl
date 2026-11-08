module PlantUML::Render
  # A C4 sprite, `<$person>`, as 1.2026.8 draws it in a participant's name
  # (formal-spec 11 S15, T15): an `<image>` of a PNG, the sprite's 16 grey
  # levels coloured from the head's fill to its name's font colour, then
  # scaled by the name's size over 13 (`StdlibSprite`, `SpriteMonochrome`,
  # `CommandCreoleSprite` at `149874a`). The greys are the jar's own,
  # generated into `C4Sprites::GREYS` (render/c4_sprites.cr); the scale is
  # Java2D's bilinear, ported in `Bilinear`.
  module Sprite
    # `Splitter.spritePattern`: an optional `#colour`, the name, then an
    # optional scale or colour (`scaleOrColor`). Only the bare `<$name>` is
    # drawn, and in a legend table's cell `<$name,scale=N>` (11 S20).
    PATTERN = /<(#[A-Za-z0-9_]+)?\$([-\p{L}0-9_\/]+)((?:[{,]?(?:(?:scale=|\*)[0-9.]+)?(?:,?color[= :](?:#[0-9a-fA-F]{1,8}|[A-Za-z0-9_]+))?\}?)?)>/

    record Greys, width : Int32, height : Int32, levels : Array(UInt8)

    @@greys : Hash(String, Greys)? = nil

    # Each sprite C4 declares, by its stdlib name (`person`, `robot2`).
    def self.greys : Hash(String, Greys)
      @@greys ||= begin
        h = {} of String => Greys
        C4Sprites::GREYS.lines.map(&.strip).chunk_while { |_, b| !b.starts_with?('$') }.each do |(head, *rows)|
          m = head.match(/\A\$(\S+) (\d+)x(\d+)\z/) || raise ArgumentError.new("a sprite header #{head.inspect}")
          raise ArgumentError.new("#{m[1]}: #{rows.size} rows") unless rows.size == m[3].to_i && rows.all?(&.size.==(m[2].to_i))
          h[m[1]] = Greys.new(m[2].to_i, rows.size, rows.join.chars.map(&.to_i(16).to_u8))
        end
        h
      end
    end

    # Each `$name` the diagram declares, to the stdlib sprite it names. The
    # jar reads a use when it draws, after every line is parsed, so a
    # declaration counts wherever it is written, and the last of one name
    # wins (`TitledDiagram.addSprite`).
    def self.declared(d : Diagram) : Hash(String, String)
      d.elements.each_with_object({} of String => String) do |e, h|
        h[e.name] = e.sprite if e.is_a?(SpriteDecl)
      end
    end

    # `CommandCreoleSprite`: the sprite's scale in a run of `size` points,
    # times its own `,scale=N` (11 S20; 1 for a bare `<$name>`).
    def self.factor(size : Float64, scale : Float64 = 1.0) : Float64
      scale * (size / 13.0)
    end

    # How much room a sprite takes in a run of `size` points: its pixels
    # times its factor, unrounded (`SpriteMonochrome.calculateDimension`).
    def self.room(sprite : String, size : Float64, scale : Float64 = 1.0) : {Float64, Float64}
      g = greys[sprite]
      {g.width * factor(size, scale), g.height * factor(size, scale)}
    end

    # `SpriteMonochrome.toUImage`, then the scale: each pixel's colour is
    # the gradient from `back` to `fore` at its level over 15, its alpha
    # 255 above a quarter of the sprite's brightest level and ramped
    # below it. A `back` of `none` is white, as the jar reads a
    # transparent one. Pixels are `0xAARRGGBB`.
    def self.pixels(sprite : String, size : Float64, back : DL::Colour, fore : DL::Colour, scale : Float64 = 1.0) : {Array(UInt32), Int32, Int32}
      g = greys[sprite]
      b = back.none? ? {255, 255, 255} : rgb(back)
      f = rgb(fore)
      max = g.levels.max_of { |v| 1.0 * v / 15 }
      argb = g.levels.map do |v|
        coef = 1.0 * v / 15
        alpha = if coef > max / 4
                  255
                elsif max == 0
                  0
                else
                  (255 * (coef * 4 / max)).to_i
                end
        c = (0...3).map { |k| b[k] + (coef * (f[k] - b[k])).to_i }
        (alpha.to_u32 << 24) | (c[0].to_u32 << 16) | (c[1].to_u32 << 8) | c[2].to_u32
      end
      Bilinear.scale(argb, g.width, g.height, factor(size, scale))
    end

    private def self.rgb(c : DL::Colour) : {Int32, Int32, Int32}
      h = c.value
      {h[1, 2].to_i(16), h[3, 2].to_i(16), h[5, 2].to_i(16)}
    end

    # The sprite as drawn at `x` and its top `y`, behind a head of fill
    # `back` with its name in `fore`. A name whose colour is `none` is
    # unmeasured with a sprite in it.
    def self.prim(sprite : String, x : Float64, y : Float64, size : Float64, back : DL::Colour?, fore : DL::Colour, scale : Float64 = 1.0) : DL::Image
      raise Refused.new("a C4 sprite in a name whose font colour is none") if fore.none?
      px, w, h = pixels(sprite, size, back || DL::Colour.new("none"), fore, scale)
      DL::Image.new(sprite, x, y, w, h, px)
    end
  end
end

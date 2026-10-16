require "./pdf"
require "./png/writer"
require "./png/raster"
require "./png/stroke"
require "./png/glyph"
require "./png/from_list"

module PlantUML
  # PNG output (plan 318, slice 10; Paul, 2026-10-04, ruling L:
  # "Pure-Crystal rasteriser", stored deflate, no C zlib). A page is drawn
  # from its display list, as the SVG and the PDF are (slice DL), so the
  # three agree by construction; glyphs come from the Noto Sans outlines
  # committed for the PDF (`pdf/fonts/`). No library: the pixels and the
  # file are made here.
  module PNG
    # A construct the PNG does not draw: a family other than sans-serif and
    # monospace, styled monospace, a character its font lacks, a colour the
    # list should not carry, a path command beyond M, L, C and Z, or a
    # dashed shape other than a line.
    class NotDrawn < Exception
      getter construct : String

      def initialize(@construct : String)
        super("not drawn in PNG yet: #{@construct}")
      end
    end

    # One page's display list as a PNG, with `source` in its `iTXt
    # plantuml` chunk.
    def self.from_list(doc : Render::DL::Document, source : String? = nil, scale : Float64 = 1.0) : Bytes
      c = FromList.new(doc, scale).canvas
      Writer.encode(c.width, c.height, c.bytes, source)
    end
  end
end

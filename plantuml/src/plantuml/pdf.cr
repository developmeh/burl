require "./pdf/ttf"
require "./pdf/document"
require "./pdf/from_svg"

module PlantUML
  # PDF output (plan 318, slice 9; Paul, 2026-10-04, ruling M: "Own
  # layout, Noto embedded"). A page is drawn from the SVG the shard draws
  # for it, primitive by primitive, so the PDF matches that SVG by
  # construction; Noto Sans is embedded, the subset of glyphs the page
  # uses, from the pruned copy committed under `pdf/fonts/`
  # (`tools/font_outlines.cr`). No library: the file is written here.
  module PDF
    NOTO_SANS = TTF.new({{ read_file("#{__DIR__}/pdf/fonts/NotoSans.pruned.ttf") }}.to_slice)
    # The SVG's italic text, in the face a renderer with it uses (Paul,
    # 2026-10-05: "Embed real italic"; measured 0.016% of pixels from
    # rsvg-convert on oracle-stereotypes, 0.398% for a 12-degree oblique).
    NOTO_SANS_ITALIC = TTF.new({{ read_file("#{__DIR__}/pdf/fonts/NotoSans-Italic.pruned.ttf") }}.to_slice)

    # A construct the PDF does not draw yet (slice 9a draws regular sans
    # text; bold, italic and monospace are 9b's).
    class NotDrawn < Exception
      getter construct : String

      def initialize(@construct : String)
        super("not drawn in PDF yet: #{@construct}")
      end
    end

    # One SVG page as a one-page PDF.
    def self.from_svg(svg : String) : Bytes
      FromSvg.new(svg).pdf
    end
  end
end

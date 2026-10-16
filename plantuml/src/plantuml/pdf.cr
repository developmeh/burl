require "./pdf/ttf"
require "./pdf/shape"
require "./pdf/document"
# The display list, not the renderer: the PDF paints a list and needs no
# layout and no SVG writer (slice DL; `spec/no_svg/renderer.cr` builds it
# without svg.cr).
require "./render/metrics"
require "./render/display_list"
require "./pdf/from_list"

module PlantUML
  # PDF output (plan 318, slice 9; Paul, 2026-10-04, ruling M: "Own
  # layout, Noto embedded"). A page is drawn from the display list the
  # shard draws its SVG from, primitive by primitive, so the PDF matches
  # that SVG by construction; Noto Sans is embedded, the subset of glyphs
  # the page uses, from the pruned copy committed under `pdf/fonts/`
  # (`tools/font_outlines.cr`). No library: the file is written here.
  module PDF
    NOTO_SANS = TTF.new({{ read_file("#{__DIR__}/pdf/fonts/NotoSans.pruned.ttf") }}.to_slice)
    # The SVG's italic text, in the face a renderer with it uses (Paul,
    # 2026-10-05: "Embed real italic"; measured 0.016% of pixels from
    # rsvg-convert on oracle-stereotypes, 0.398% for a 12-degree oblique).
    NOTO_SANS_ITALIC = TTF.new({{ read_file("#{__DIR__}/pdf/fonts/NotoSans-Italic.pruned.ttf") }}.to_slice)
    # The SVG's `monospace` text (the warnings banner, 07 T138), in the
    # Hack the oracle's fonts.conf resolves it to and the width tables
    # were generated from.
    HACK = TTF.new({{ read_file("#{__DIR__}/pdf/fonts/Hack-Regular.pruned.ttf") }}.to_slice)

    # A construct the PDF does not draw yet (slice 9a drew regular sans
    # text; bold and italic came with 9b, and regular monospace with the
    # warnings banner, 07 T138).
    class NotDrawn < Exception
      getter construct : String

      def initialize(@construct : String)
        super("not drawn in PDF yet: #{@construct}")
      end
    end

    # One page's display list as a one-page PDF.
    def self.from_list(doc : Render::DL::Document) : Bytes
      FromList.new(doc).pdf
    end
  end
end

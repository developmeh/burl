# Writes `<name>.pdf` beside each `<name>.svg` given, through the shard's
# own PDF writer (plan 318 slice 9), from the display list the SVG reads
# back to (`svg_list.cr`; slice DL), or `<name>.refused` holding the
# reason when it refuses one. Used by `pdf-raster-check.sh`.
#
#     crystal run tools/svg_to_pdf.cr -- a.svg b.svg ...
require "./svg_list"
require "../src/plantuml/pdf"

ARGV.each do |svg|
  base = svg.rchop(".svg")
  begin
    File.write("#{base}.pdf", PlantUML::PDF.from_list(SvgList.read(File.read(svg))))
  rescue e : PlantUML::PDF::NotDrawn
    File.write("#{base}.refused", e.message)
  end
end

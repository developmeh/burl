# Writes `<name>.pdf` beside each `<name>.svg` given, through the shard's
# own PDF writer (plan 318 slice 9), or `<name>.refused` holding the
# reason when it refuses one. Used by `pdf-raster-check.sh`.
#
#     crystal run tools/svg_to_pdf.cr -- a.svg b.svg ...
require "../src/plantuml/render"
require "../src/plantuml/pdf"

ARGV.each do |svg|
  base = svg.rchop(".svg")
  begin
    File.write("#{base}.pdf", PlantUML::PDF.from_svg(File.read(svg)))
  rescue e : PlantUML::PDF::NotDrawn
    File.write("#{base}.refused", e.message)
  end
end

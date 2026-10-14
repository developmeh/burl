# The raster checks' inputs (plan 318, slices 9 and 10). For each
# `<name>.puml`, the page the CLI ships: its display list from
# `Page.build(Layout.compute(...))`, written as `<name>.svg` (the
# reference rasterisers read that), as `<name>.pdf`, and for png as
# `<name>.png` at SCALE too. For each `<name>.svg`, an oracle SVG (a fixture the shard
# did not draw), the list `svg_list.cr` reads back from it. A refusal is
# written to `<name>.refused`.
#
#     crystal build tools/raster_inputs.cr -o raster_inputs
#     raster_inputs png|pdf SCALE a.puml b.svg ...
require "./svg_list"
require "../src/plantuml/pdf"
require "../src/plantuml/png"

kind = ARGV.shift
scale = ARGV.shift.to_f
ARGV.each do |input|
  base = input.rchop(File.extname(input))
  begin
    doc = if input.ends_with?(".puml")
            d = PlantUML::Render::Page.build(PlantUML::Render::Layout.compute(PlantUML.parse(File.read(input))))
            File.write("#{base}.svg", PlantUML::Render::Svg.serialise(d))
            d
          else
            SvgList.read(File.read(input))
          end
    # png writes the PDF too: the PNG check's self-check compares the two.
    File.write("#{base}.png", PlantUML::PNG.from_list(doc, scale: scale)) if kind == "png"
    File.write("#{base}.pdf", PlantUML::PDF.from_list(doc))
  rescue e : PlantUML::PNG::NotDrawn | PlantUML::PDF::NotDrawn | PlantUML::Render::Refused
    File.write("#{base}.refused", e.message)
  end
end

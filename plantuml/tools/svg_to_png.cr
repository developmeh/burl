# Writes `<name>.png` beside each `<name>.svg` given, through the shard's
# own PNG rasteriser (plan 318 slice 10), from the display list the SVG
# reads back to (`svg_list.cr`), at SCALE pixels to the SVG
# unit, or `<name>.refused` holding the reason when it refuses one. Used
# by `png-raster-check.sh`.
#
#     crystal run tools/svg_to_png.cr -- SCALE a.svg b.svg ...
require "./svg_list"
require "../src/plantuml/png"

scale = ARGV.shift.to_f
ARGV.each do |svg|
  base = svg.rchop(".svg")
  begin
    File.write("#{base}.png", PlantUML::PNG.from_list(SvgList.read(File.read(svg)), scale: scale))
  rescue e : PlantUML::PNG::NotDrawn
    File.write("#{base}.refused", e.message)
  end
end

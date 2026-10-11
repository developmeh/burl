# The renderer and the PDF writer as one program WITHOUT `render/svg.cr`
# (plan 318 slice DL, AC (d)): `spec/display_list_spec.cr` compiles this
# with `crystal build --no-codegen`, so any reference to the SVG writer
# from a tile, a head, a drawer or the PDF fails to compile, whatever it
# is spelled as (an alias, a macro, a full name), because the constant
# does not exist here.
#
# Crystal types a method only where it is called, so the calls below are
# the point of the file: `Page.build` calls `draw` on `Tile`, a virtual
# call, which types every tile class's `draw`; it runs every drawer in
# `Page::DRAWERS`, whose bodies are typed where they are defined; and the
# PDF paints the list. The requires are `render.cr`'s, in its order, less
# `./render/svg` -- the spec holds the two lists equal.
require "../../src/plantuml"
require "../../src/plantuml/render/metrics"
require "../../src/plantuml/render/font_tables"
require "../../src/plantuml/render/font_tables_italic"
require "../../src/plantuml/render/colour"
require "../../src/plantuml/render/display_list"
require "../../src/plantuml/render/layout"
require "../../src/plantuml/render/page"
require "../../src/plantuml/render/label"
require "../../src/plantuml/render/frame"
require "../../src/plantuml/render/heads"
require "../../src/plantuml/render/skin"
require "../../src/plantuml/render/paints"
require "../../src/plantuml/pdf"

doc = PlantUML::Render::Page.build(PlantUML::Render::Layout.compute(PlantUML.parse(ARGV.first? || "")))
PlantUML::PDF.from_list(doc)

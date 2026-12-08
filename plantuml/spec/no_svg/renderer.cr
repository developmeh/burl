# The renderer, the PDF writer and the PNG rasteriser as one program
# WITHOUT `render/svg.cr` (plan 318 slice DL, AC (d)):
# `spec/display_list_spec.cr` compiles this with `crystal build
# --no-codegen`, so any reference to the SVG writer from a tile, a head,
# a drawer, the PDF or the PNG fails to compile, whatever it
# is spelled as (an alias, a macro, a full name), because the constant
# does not exist here.
#
# Crystal types a method only where it is called, so the calls below are
# the point of the file: `Page.build` calls `draw` on `Tile`, a virtual
# call, which types every tile class's `draw`; it runs every drawer in
# `Page::DRAWERS`, whose bodies are typed where they are defined; and the
# PDF and the PNG paint the list. The requires are `render.cr`'s, in its
# order, less `./render/svg`, then pdf and png -- the spec holds the
# lists equal.
require "../../src/plantuml"
require "../../src/plantuml/render/metrics"
require "../../src/plantuml/render/font_tables"
require "../../src/plantuml/render/font_tables_italic"
require "../../src/plantuml/render/font_tables_fallback"
require "../../src/plantuml/render/colour"
require "../../src/plantuml/render/display_list"
require "../../src/plantuml/render/openiconic"
require "../../src/plantuml/render/icon"
require "../../src/plantuml/render/c4_sprites"
require "../../src/plantuml/render/bilinear"
require "../../src/plantuml/render/sprite"
require "../../src/plantuml/render/layout"
require "../../src/plantuml/render/seq_style"
require "../../src/plantuml/render/diagram_checks"
require "../../src/plantuml/render/page"
require "../../src/plantuml/render/creole"
require "../../src/plantuml/render/block_creole"
require "../../src/plantuml/render/box_title"
require "../../src/plantuml/render/label_table"
require "../../src/plantuml/render/label"
require "../../src/plantuml/render/frame"
require "../../src/plantuml/render/amp_note_loop"
require "../../src/plantuml/render/legend_table"
require "../../src/plantuml/render/shadowing"
require "../../src/plantuml/render/pages"
require "../../src/plantuml/render/chrome"
require "../../src/plantuml/render/text_padding"
require "../../src/plantuml/render/heads"
require "../../src/plantuml/render/mono_line"
require "../../src/plantuml/render/skin"
require "../../src/plantuml/render/skin_position"
require "../../src/plantuml/render/paints"
require "../../src/plantuml/render/interface_circle"
require "../../src/plantuml/render/usymbol"
require "../../src/plantuml/pdf"
require "../../src/plantuml/png"

doc = PlantUML::Render::Page.build(PlantUML::Render::Layout.compute(PlantUML.parse(ARGV.first? || "")))
PlantUML::PDF.from_list(doc)
PlantUML::PNG.from_list(doc)

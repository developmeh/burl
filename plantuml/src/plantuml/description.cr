require "../plantuml"
require "./render"
require "./pdf"
# The filter shared with the class path (12 S34, P2b).
require "./element_filter"
require "./links"
require "./description/parser"
require "./description/parser_usecase"
require "./description/parser_note"
require "./description/link_style"
require "./description/measure"
require "./description/dot"
require "./description/frontier"
require "./description/entity"
require "./description/boundary"
require "./description/shapes"
require "./description/style"
require "./description/draw"
require "./description/plain"
require "./description/ports"
require "./description/frames"
require "./description/shaped"
require "./description/java_random"
require "./description/cloud"
require "./description/usecase"
require "./description/element_color"
require "./description/leaves"
require "./description/notes"

# PlantUML's description diagrams (plan 1277; formal-spec
# `12-description-diagrams.md`): the subset C4's `C4_Context` writes, laid
# out by the pinned Graphviz `dot` as 1.2026.8's Svek lays it out, and drawn
# into the same display list a sequence page is.
module PlantUML::Description
end

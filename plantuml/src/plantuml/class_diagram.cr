require "digest/md5"
require "./description"
require "./state"
require "./element_filter"
require "./class_diagram/skin"
require "./class_diagram/class_style"
require "./class_diagram/theme"
require "./class_diagram/parser"
require "./class_diagram/package_parser"
require "./class_diagram/note_parser"
require "./class_diagram/shapes_parser"
require "./class_diagram/hides"
require "./class_diagram/pages"
require "./class_diagram/colors"
require "./class_diagram/spots"
require "./class_diagram/smalls"
require "./class_diagram/inherit"
require "./class_diagram/box"
require "./class_diagram/ends"
require "./class_diagram/packages"
require "./class_diagram/notes"
require "./class_diagram/draw"

# PlantUML's class diagrams (plan 2216): laid out by the pinned Graphviz `dot` as
# 1.2026.10's Svek lays them out, through the description subset's bridge, and drawn
# into the same display list a sequence page is. A page of one class or none is drawn
# without dot (formal-spec 14 T3).
module PlantUML::ClassDiagram
end

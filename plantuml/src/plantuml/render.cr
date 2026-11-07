# The renderer: the layout model of `formal-spec/08-layout.md` as a pure
# pass, the display list it draws (`DL`), and that list as SVG (plan
# 318). `require "plantuml/render"` for it; the parser alone does not
# load it.
require "../plantuml"
require "./render/metrics"
require "./render/font_tables"
require "./render/font_tables_italic"
require "./render/font_tables_fallback"
require "./render/colour"
require "./render/display_list"
require "./render/layout"
require "./render/diagram_checks"
require "./render/page"
require "./render/svg"
require "./render/creole"
require "./render/box_title"
require "./render/label"
require "./render/frame"
require "./render/chrome"
require "./render/text_padding"
require "./render/heads"
require "./render/skin"
require "./render/paints"

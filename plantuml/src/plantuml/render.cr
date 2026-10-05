# The renderer: the layout model of `formal-spec/08-layout.md` as a pure
# pass, and an SVG drawn from it (plan 318). `require "plantuml/render"`
# for it; the parser alone does not load it.
require "../plantuml"
require "./render/metrics"
require "./render/font_tables"
require "./render/layout"
require "./render/svg"
require "./render/label"
require "./render/frame"
require "./render/heads"

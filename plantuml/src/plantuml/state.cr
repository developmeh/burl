require "./description"
require "./state/parser"
require "./state/json"
require "./state/frames"
require "./state/style_block"
require "./state/draw"
require "./state/edges"
require "./state/pseudo"
require "./state/notes"
require "./state/regions"
require "./state/tree"
require "./state/ports"
require "./state/colours"
require "./state/styled"
require "./state/tabs"
require "./state/skin"
require "./state/node_labels"

# PlantUML's state diagrams (plan 1355): laid out by the pinned Graphviz
# `dot` as 1.2026.8's Svek lays them out, through the description subset's
# bridge, and drawn into the same display list a sequence page is.
module PlantUML::State
end

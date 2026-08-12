require "spec"
require "../src/raylib-widgets/tree_view"
require "../src/raylib-widgets/text_editor"
require "../src/raylib-widgets/clipboard"
require "../src/raylib-widgets/syntax_highlighter"

# `TreeView(T)` needs `T` to have `id`, `parent_id`, `sort_key` -- nothing
# else -- so the fixture for its specs is deliberately minimal rather than
# reusing a real application's richer row type. A generic library's own
# specs pinned to one consumer's data shape would quietly retest that
# consumer instead of the contract.
record TestItem, id : Int64, parent_id : Int64?, sort_key : Float64, label : String

def item(id : Int64, parent_id : Int64?, sort_key : Float64, label : String) : TestItem
  TestItem.new(id, parent_id, sort_key, label)
end

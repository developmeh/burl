require "spec"
require "file_utils"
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

# `FileBrowser` reads a real directory (it is a *file* browser -- stubbing
# the filesystem out would leave the only interesting part untested), so
# its specs need a real one. Make the fixture, hand it to the block,
# delete it in an `ensure` so a failing expectation still cleans up after
# itself.
def with_test_dir(&)
  path = File.tempname("raylib-widgets-spec-dir")
  Dir.mkdir_p(path)
  begin
    yield path
  ensure
    FileUtils.rm_rf(path) if Dir.exists?(path)
  end
end

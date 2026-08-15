# The frame-loop half of ticket #35's claim, answered by running it
# rather than by reading the code -- the same instruction
# `backend/db/save_perf_bench.cr` gives for `Database#save`.
#
#   cd raylib-widgets && crystal run bench/tree_view_bench.cr --release
#
# #35's profile said ~6% of all cycles on a *six-note* demo tree were
# spent collecting garbage the draw path had just made, because
# `#visible_rows` allocated a fresh array and re-walked the whole tree on
# every call, and a single frame calls it several times over.
#
# What is timed here is therefore a *frame*, not one call: the seven
# call sites the ticket enumerates collapse to the handful a real frame
# actually hits, and the point of the memo is that only the first of them
# does any work. `frame` below is deliberately the read-only shape --
# scroll/draw/hit-test/footer -- with no expand or collapse in it, because
# that is what 60 of every 60 frames look like while somebody reads.
#
# The second measurement is the pessimistic one and matters just as much:
# a frame that *does* toggle a row invalidates the memo, so the cache must
# not make the mutating case worse than the version it replaces. It
# toggles a *childless* row on purpose -- expanding a node with children
# changes how many rows are visible, and then the two numbers would be
# measuring different trees rather than the cost of the invalidation.

require "../src/raylib-widgets/tree_view"

record BenchNote, id : Int64, parent_id : Int64?, sort_key : Float64

# Two sizes, because the ticket's own claim is that the cost "scales with
# node count": the six-note demo file the profile was taken on, and a
# knowledge base somebody has actually been keeping for a while.
SIZES = [6, 500, 5_000]

FRAMES = 2_000

def build_tree(count : Int32) : Array(BenchNote)
  # Seeded, so two runs of this file compare against each other and not
  # against two different trees.
  rng = Random.new(1234)
  notes = [] of BenchNote
  ids = [] of Int64
  count.times do |i|
    id = (i + 1).to_i64
    # A realistic outline rather than a list or a chain: every node after
    # the first hangs off one of the last few already placed, which gives
    # a few levels of depth without degenerating into a 5000-deep spine
    # (`build_rows` recurses, and a spine would measure stack depth
    # instead of the thing under test).
    parent = i.zero? ? nil : ids[{0, ids.size - 8}.max + rng.rand({ids.size, 8}.min)]
    notes << BenchNote.new(id: id, parent_id: parent, sort_key: i.to_f)
    ids << id
  end
  notes
end

# One frame's worth of reads, in the shape `app_draw.cr`/`app.cr`/
# `app_footer.cr` actually perform them.
def frame(tree : RaylibWidgets::TreeView(BenchNote), i : Int32) : Int32
  acc = 0
  rows = tree.visible_rows                                             # app_draw.cr:144  -- the row loop
  acc &+= rows.size                                                    # app_draw.cr:158  -- scrollbar extent
  acc &+= tree.visible_rows.size                                       # app.cr:1970      -- drop-gap clamp
  tree.selected_row.try { |r| acc &+= r.depth }                        # selection-dependent panes
  acc &+= tree.visible_rows[i % {rows.size, 1}.max]?.try(&.depth) || 0 # app.cr:1958 hit-test
  acc &+= tree.visible_rows.size                                       # app_footer.cr:180 -- breadcrumb
  acc
end

SIZES.each do |size|
  items = build_tree(size)
  tree = RaylibWidgets::TreeView(BenchNote).new(items)
  items.each { |n| tree.expand(n.id) }

  parents = items.compact_map(&.parent_id).to_set
  leaves = items.reject { |n| parents.includes?(n.id) }

  # Warm: this measures steady state, not the first traversal.
  sink = 0
  10.times { |i| sink &+= frame(tree, i) }
  rows = tree.visible_rows.size

  start = Time.instant
  FRAMES.times { |i| sink &+= frame(tree, i) }
  read_only = Time.instant - start

  # Same frame, but each one toggles a childless row -- the memo is
  # invalidated every time and the visible set is unchanged, so this is
  # the case a cache can only ever lose on.
  start = Time.instant
  FRAMES.times do |i|
    tree.toggle_expand(leaves[i % leaves.size].id)
    sink &+= frame(tree, i)
  end
  mutating = Time.instant - start

  puts "#{size} notes (#{rows} visible rows):"
  puts "  read-only frame: #{(read_only.total_microseconds / FRAMES).round(2)} us/frame"
  puts "  toggling frame:  #{(mutating.total_microseconds / FRAMES).round(2)} us/frame"
  puts "  (checksum #{sink})"
end

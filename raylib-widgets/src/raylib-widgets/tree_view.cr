module RaylibWidgets
  # A read-only, virtualised, keyboard-navigable outline tree. raygui has
  # no tree widget at all, so this is the algorithmic core (flattening a
  # tree into visible rows respecting expand/collapse state, and moving a
  # selection through it) -- kept independent of raylib so it can be
  # tested without a GPU (see `spec/tree_view_spec.cr`).
  #
  # Generic over `T`, any type with `id : Int64`, `parent_id : Int64?`,
  # and a `sort_key` that is comparable -- burl's is a `String` since
  # ticket #44 made it a fractional index, and was a `Float64` before
  # that. Nothing here needed changing when it moved: `sort_by!` and the
  # tuple compares work on either, which is structural typing earning
  # its keep rather than a coincidence.
  # Crystal checks this structurally at the
  # point `TreeView(T)` is actually instantiated, not declared here as a
  # formal interface. Originally hardcoded to a specific application's
  # note type; genericized once it became clear nothing in this class
  # actually needed to know what `T` was beyond those three fields.
  #
  # "Virtualised" is the caller's job, not this class's: `visible_rows`
  # returns every currently-expanded row, and the draw loop is expected
  # to slice it to the viewport (scroll_offset .. scroll_offset +
  # rows_on_screen) rather than drawing all of it every frame. At
  # single-user-desktop scale (thousands of rows, not millions),
  # recomputing the flattened list on every expand/collapse/selection
  # change -- not every frame -- is not worth optimising further until it
  # demonstrably needs to be.
  #
  # "On every expand/collapse, not every frame" is what `@rows` makes
  # true; it was not, before. `#visible_rows` built a fresh array and
  # re-walked the whole tree on every call, and one frame calls it from
  # several places (the row loop, the scrollbar's extent, a hit test, the
  # footer's breadcrumb), so the flattening ran several times per frame
  # and every copy but one was thrown away immediately. That showed up in
  # a profile not as traversal time but as garbage *collections triggered
  # from inside the draw path* -- ~6% of all cycles on a six-note tree.
  # `bench/tree_view_bench.cr` has the numbers on trees people actually
  # have.
  class TreeView(T)
    record Row(T), item : T, depth : Int32, has_children : Bool, expanded : Bool

    getter selected : Int32

    # Bumped by every re-projection (`#replace_items`, and `#replace_item`
    # when it answers true), so a caller that caches something derived from
    # the items' titles or parents can tell when to drop it. Expanding,
    # collapsing and selecting leave it alone.
    getter revision : Int32 = 0

    def initialize(all_items : Array(T))
      @children = Hash(Int64?, Array(T)).new { |h, k| h[k] = [] of T }
      @expanded = Set(Int64).new
      @selected = 0
      # `nil` means "not built yet" and is what every invalidation resets
      # this to. An empty tree memoises an *empty array*, which is a
      # warm cache, not a cold one -- otherwise the one shape with
      # nothing to gain would re-walk every frame forever.
      @rows = nil.as(Array(Row(T))?)
      @filter = nil.as(Set(Int64)?)
      @filter_matches = Set(Int64).new
      @hide_while_empty = nil.as(Proc(T, Bool)?)
      @descendant_counts = {} of Int64 => Int32
      replace_items(all_items)
    end

    # Re-projects the tree from a fresh read after a mutation elsewhere
    # (create/rename/move/delete) -- this class is only ever a read-only
    # view over whatever was passed in most recently, never the source of
    # truth. Deliberately keeps `@expanded` and clamps rather than resets
    # `@selected`: an edit like a rename shouldn't collapse the tree or
    # knock the selection back to row 0 out from under the person who
    # just made it.
    def replace_items(all_items : Array(T)) : Nil
      @children.clear
      all_items.each { |item| @children[item.parent_id] << item }
      @children.each_value { |list| list.sort_by!(&.sort_key) }
      @descendant_counts.clear
      @revision += 1
      invalidate_rows!
      count = visible_rows.size
      @selected = @selected.clamp(0, {count - 1, 0}.max)
    end

    # Swaps in a fresh copy of one item in place of the copy held, and
    # answers whether it could. The caller has re-read only that item, and
    # leaves the rest as they were. It answers false, changing nothing,
    # when the item is not held under the same parent with the same
    # `sort_key`, because its place could then differ from where
    # `#replace_items` would put it. A caller that gets false re-reads
    # everything.
    #
    # When it answers true, the tree is the one `#replace_items` would
    # build from the same items with this one replaced: same sibling
    # lists in the same order, same rows, same selection. The only
    # difference is the hash's key order, which `#items` already leaves
    # unspecified.
    def replace_item(item : T) : Bool
      list = @children[item.parent_id]? || return false
      index = list.index { |held| held.id == item.id } || return false
      return false unless list[index].sort_key == item.sort_key
      list[index] = item
      @revision += 1
      invalidate_rows!
      count = visible_rows.size
      @selected = @selected.clamp(0, {count - 1, 0}.max)
      true
    end

    # Every item currently projected, collapsed rows included, in no
    # particular order.
    #
    # `#visible_rows` is the view; this is the whole set behind it, for a
    # caller that needs to compare what it is showing against a fresh
    # read of the source of truth and decide whether anything actually
    # moved. Order is unspecified because `@children` is a hash of
    # sibling lists and flattening it in tree order would imply this is a
    # traversal, which `#visible_rows` already is.
    def items : Array(T)
      all = [] of T
      @children.each_value { |list| all.concat(list) }
      all
    end

    # How many items sit directly under `parent_id` -- one level, not a
    # subtree walk.
    #
    # Here rather than in the caller because `@children` is this class's
    # own index and is rebuilt on every `#replace_items`; a caller
    # counting `#items` by `parent_id` would be walking every item in the
    # tree to re-derive a sibling list that already exists, and would go
    # stale in a different way than this one does.
    #
    # `[]?` rather than `[]`, deliberately: the hash has a default block
    # that *inserts*, so asking about a childless parent through `[]`
    # would create an empty list for it and quietly change what
    # `#items` and `#each_child_list` iterate.
    def child_count(parent_id : Int64?) : Int32
      @children[parent_id]?.try(&.size) || 0
    end

    # How many items sit anywhere under `parent_id`, at every depth, not
    # counting `parent_id` itself.
    #
    # Remembered per parent until the items change, because the draw loop
    # asks on every frame and a section can hold thousands of notes. The
    # walk keeps a set of the ids it has counted, so a parent cycle in the
    # items ends the walk instead of hanging the frame.
    def descendant_count(parent_id : Int64) : Int32
      @descendant_counts[parent_id] ||= begin
        seen = Set{parent_id}
        stack = [parent_id]
        while id = stack.pop?
          @children[id]?.try &.each { |kid| stack << kid.id if seen.add?(kid.id) }
        end
        seen.size - 1
      end
    end

    # Leaves out of `#visible_rows` every row `block` answers true for,
    # while that row has no children; it comes back when one arrives. The
    # item itself is still held, so `#items` and `#child_count` see it.
    # Burl sets it once, for the Deleted section, whose note outlives its
    # last deleted note.
    def hide_while_empty(&block : T -> Bool) : Nil
      @hide_while_empty = block
      invalidate_rows!
    end

    # Moves the selection to `item_id`'s row, if it is currently visible
    # (i.e. every ancestor is expanded) -- a no-op otherwise, so callers
    # that want a freshly-created or -moved item selected must `expand`
    # its new parent first.
    def select_item(item_id : Int64) : Nil
      if idx = visible_rows.index { |r| r.item.id == item_id }
        @selected = idx
      end
    end

    # Expands every ancestor of `item_id` and then selects it -- the
    # "I know the id and I do not care where it is buried" form of
    # `select_item`, which is a deliberate no-op on a row hidden inside a
    # collapsed parent.
    #
    # That gap is named in `select_item`'s own comment ("callers that
    # want a freshly-created or -moved item selected must `expand` its
    # new parent first"), and every caller that has needed it so far knew
    # the parent it had just created the item under. A search result does
    # not: it arrives as a bare id from a query that never looked at the
    # outline, and may be three collapsed levels down. Walking the chain
    # belongs here rather than in that caller because `@children` -- the
    # only structure that knows an item's parent without re-reading the
    # data source -- is this class's own.
    #
    # A no-op for an id that is not in the tree at all, matching
    # `select_item`.
    def reveal(item_id : Int64) : Nil
      # Guarded against a parent cycle rather than trusting the data:
      # this walks a hash built from whatever array it was handed, and an
      # infinite loop here would hang the frame rather than raise.
      seen = Set(Int64).new
      current = item_id
      ancestors = [] of Int64
      while (parent = parent_of(current)) && !seen.includes?(parent)
        seen << parent
        ancestors << parent
        current = parent
      end
      ancestors.each { |id| expand(id) }
      select_item(item_id)
    end

    # Selects by visible-row index directly, clamped into range -- what a
    # mouse click maps a hit-tested row to, as distinct from
    # `select_item`'s "I know the id, find its row" (a click only ever
    # knows "the row at this pixel," not which item lives there until
    # after this resolves it).
    def select_index(i : Int32) : Nil
      count = visible_rows.size
      return if count.zero?
      @selected = i.clamp(0, count - 1)
    end

    # The flattened, currently-visible rows.
    #
    # Memoised, and the returned array is the memo itself rather than a
    # copy: every caller in this class and in burl reads it (slices it,
    # indexes it, `#index`es it) and none of them mutates it, and handing
    # back a `dup` would put the per-frame allocation this exists to
    # remove straight back. Treat it as read-only; if a caller ever needs
    # to reorder or filter it, it should `dup` at that call site rather
    # than make every frame pay.
    def visible_rows : Array(Row(T))
      rows = @rows
      return rows if rows
      rows = [] of Row(T)
      build_rows(nil, 0, rows)
      @rows = rows
    end

    # --- the filter (DESK-TREENAV, plan 285; REVIEW 1751, ruled 2026-11-24) ---
    #
    # While a filter is set, `#visible_rows` is the items the block chose,
    # each under its ancestors, every ancestor open so the match shows. The
    # ids the user opened and closed (`@expanded`) are not touched, which is
    # what lets `#clear_filter` put the tree back exactly as it was.

    # Whether a filter is set.
    def filtering? : Bool
      !@filter.nil?
    end

    # Narrows the tree to the items `block` is true for, with their
    # ancestors, and selects the first of those items. Returns how many
    # items matched; 0 leaves no rows at all.
    def filter_by(& : T -> Bool) : Int32
      parents = Hash(Int64, Int64?).new
      @children.each { |parent_id, list| list.each { |item| parents[item.id] = parent_id } }
      shown = Set(Int64).new
      @filter_matches = Set(Int64).new
      items.each do |item|
        next unless yield item
        @filter_matches << item.id
        current : Int64? = item.id
        # Guarded against a parent cycle, as `#reveal` is.
        while current && shown.add?(current)
          current = parents[current]?
        end
      end
      @filter = shown
      invalidate_rows!
      first = visible_rows.index { |row| @filter_matches.includes?(row.item.id) }
      @selected = first || 0
      @filter_matches.size
    end

    # Puts the tree back as `#filter_by` found it. The selection is left
    # where it is (an index into rows that have just changed), so the
    # caller re-selects by id.
    def clear_filter : Nil
      return unless @filter
      @filter = nil
      @filter_matches = Set(Int64).new
      invalidate_rows!
      @selected = @selected.clamp(0, {visible_rows.size - 1, 0}.max)
    end

    def expanded?(item_id : Int64) : Bool
      @expanded.includes?(item_id)
    end

    # `#add?`/`#delete` rather than `#add`, so re-expanding an already
    # expanded row is genuinely free instead of quietly throwing the memo
    # away. `App#update_tree` calls `expand` from a keypress and
    # `#reveal` calls it once per ancestor, and neither knows or cares
    # whether the row was already open.
    def expand(item_id : Int64) : Nil
      invalidate_rows! if @expanded.add?(item_id)
    end

    def collapse(item_id : Int64) : Nil
      invalidate_rows! if @expanded.delete(item_id)
    end

    def toggle_expand(item_id : Int64) : Nil
      expanded?(item_id) ? collapse(item_id) : expand(item_id)
    end

    # Folds every open row except the selected item's ancestors, so the
    # selected item stays visible and everything else is closed (DESK-TREENAV,
    # plan 285). The selected item's own children fold too. With nothing
    # selected, nothing is kept open. The selection stays on the same item:
    # folding moves rows, so it is found again by id, not kept by index.
    def collapse_all_but_path : Nil
      keep_id = selected_row.try(&.item.id)
      keep = Set(Int64).new
      if keep_id
        current = keep_id
        # Guarded against a parent cycle, as `#reveal` is.
        while (parent = parent_of(current)) && !keep.includes?(parent)
          keep << parent
          current = parent
        end
      end
      doomed = @expanded.reject { |id| keep.includes?(id) }
      return if doomed.empty?
      doomed.each { |id| @expanded.delete(id) }
      invalidate_rows!
      select_item(keep_id) if keep_id
    end

    def move_selection(delta : Int32) : Nil
      count = visible_rows.size
      return if count.zero?
      @selected = (@selected + delta).clamp(0, count - 1)
    end

    def selected_row : Row(T)?
      visible_rows[@selected]?
    end

    # Right arrow: expand a collapsed row with children; on an already-
    # expanded row, descend to its first child (the usual outline-view
    # convention).
    def move_right : Nil
      row = selected_row
      return unless row
      return unless row.has_children
      if row.expanded
        move_selection(1)
      else
        expand(row.item.id)
      end
    end

    # Left arrow: collapse an expanded row; on a collapsed or childless
    # row, jump selection to its parent.
    def move_left : Nil
      row = selected_row
      return unless row
      if row.expanded
        collapse(row.item.id)
        return
      end
      parent_id = row.item.parent_id
      return unless parent_id
      rows = visible_rows
      if idx = rows.index { |r| r.item.id == parent_id }
        @selected = idx
      end
    end

    # What dropping `dragging_id` at flattened-row position `raw_index` (a
    # gap between `visible_rows[raw_index - 1]` and `visible_rows[raw_index]`,
    # 0..`visible_rows.size`) wanting `desired_depth` would actually mean:
    # which item becomes the new parent, which existing items become the
    # immediate previous/next sibling, and the depth actually used --
    # `desired_depth` (read from the pointer's horizontal position by the
    # caller) clamped to what's structurally possible at that gap. Nothing
    # here is pixel-aware; that's `Burl::UI::App`'s job.
    #
    # The dragged item's own row and its whole subtree are excluded from
    # candidacy first -- they're still a visible row mid-drag (the caller
    # renders it dashed in place, per docs/design/mockups.html frame 3),
    # but a row can never become its own parent or its own descendant's
    # child, so this has to be true unconditionally rather than trusting
    # `Notes#would_cycle?` to catch it after the fact. A `raw_index` that
    # falls inside the excluded span collapses to "insert right before the
    # dragged item's own old position" -- not a special case, just what
    # falls out of not counting excluded rows toward the insertion index.
    #
    # `line_row_index` is in `visible_rows`' own index space (not the
    # filtered candidate list's), so the caller can draw the insertion
    # line without re-deriving where the excluded subtree pushed things --
    # `visible_rows.size` means "at the very end."
    #
    # Returns `nil` if `dragging_id` isn't currently a visible row
    # (shouldn't happen while a drag it started is still in progress).
    record DropTarget(T),
      parent_id : Int64?,
      prev_sibling : T?,
      next_sibling : T?,
      depth : Int32,
      line_row_index : Int32

    def drop_target(dragging_id : Int64, raw_index : Int32, desired_depth : Int32) : DropTarget(T)?
      rows = visible_rows
      drag_idx = rows.index { |r| r.item.id == dragging_id }
      return nil unless drag_idx
      drag_depth = rows[drag_idx].depth
      excluded_end = drag_idx + 1
      while excluded_end < rows.size && rows[excluded_end].depth > drag_depth
        excluded_end += 1
      end

      raw_index = raw_index.clamp(0, rows.size)
      candidates = [] of {Row(T), Int32}
      ins = 0
      rows.each_with_index do |r, i|
        next if i >= drag_idx && i < excluded_end
        ins += 1 if i < raw_index
        candidates << {r, i}
      end

      max_depth = ins > 0 ? candidates[ins - 1][0].depth + 1 : 0
      depth = desired_depth.clamp(0, max_depth)

      # A depth stack built by scanning the candidates before the gap:
      # the most recently seen row at each depth is that depth's current
      # "open" ancestor/sibling, and a shallower-or-equal row closes every
      # deeper entry the same way a real tree traversal would.
      last_at_depth = {} of Int32 => T
      candidates[0...ins].each do |(r, _)|
        last_at_depth.reject! { |d, _| d > r.depth }
        last_at_depth[r.depth] = r.item
      end
      parent_id = depth.zero? ? nil : last_at_depth[depth - 1]?.try(&.id)
      prev_sibling = last_at_depth[depth]?

      next_sibling = nil
      candidates[ins...].each do |(r, _)|
        break if r.depth < depth
        if r.depth == depth
          next_sibling = r.item
          break
        end
      end

      line_row_index = ins < candidates.size ? candidates[ins][1] : rows.size
      DropTarget(T).new(parent_id, prev_sibling, next_sibling, depth, line_row_index)
    end

    # `item_id`'s parent, from the same projection `visible_rows` is
    # built from -- a scan rather than a second `id -> parent` index,
    # because `@children` is rebuilt on every `replace_items` and a
    # cached index would be one more thing to keep in step with it for a
    # lookup that happens on a keypress, not per frame.
    private def parent_of(item_id : Int64) : Int64?
      @children.each do |parent_id, items|
        return parent_id if items.any? { |i| i.id == item_id }
      end
      nil
    end

    # The whole invalidation surface, and it is deliberately this small:
    # the only two things `#visible_rows` reads are `@children` (rebuilt
    # solely by `#replace_items`) and `@expanded` (mutated solely by
    # `#expand`/`#collapse`, which `#toggle_expand` and `#reveal` both go
    # through), plus the filter and `#hide_while_empty`'s block, whose
    # setters call this too. `@selected` is not one of them -- the selection moves
    # through the rows without changing them.
    private def invalidate_rows! : Nil
      @rows = nil
    end

    private def build_rows(parent_id : Int64?, depth : Int32, rows : Array(Row(T))) : Nil
      shown = @filter
      hide = @hide_while_empty
      (@children[parent_id]? || [] of T).each do |item|
        next if shown && !shown.includes?(item.id)
        kids = @children[item.id]?
        next if hide && (kids.nil? || kids.empty?) && hide.call(item)
        # Under a filter a row has the children the filter kept, and
        # shows them open: that is how a match is seen under its ancestors.
        kids = kids.select { |kid| shown.includes?(kid.id) } if kids && shown
        has_children = !kids.nil? && !kids.empty?
        row_expanded = shown ? has_children : expanded?(item.id)
        rows << Row(T).new(item, depth, has_children, row_expanded)
        build_rows(item.id, depth + 1, rows) if row_expanded
      end
    end
  end
end

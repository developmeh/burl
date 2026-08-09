module RaylibWidgets
  # A read-only, virtualised, keyboard-navigable outline tree. raygui has
  # no tree widget at all, so this is the algorithmic core (flattening a
  # tree into visible rows respecting expand/collapse state, and moving a
  # selection through it) -- kept independent of raylib so it can be
  # tested without a GPU (see `spec/tree_view_spec.cr`).
  #
  # Generic over `T`, any type with `id : Int64`, `parent_id : Int64?`,
  # and `sort_key : Float64` -- Crystal checks this structurally at the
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
  class TreeView(T)
    record Row(T), item : T, depth : Int32, has_children : Bool, expanded : Bool

    getter selected : Int32

    def initialize(all_items : Array(T))
      @children = Hash(Int64?, Array(T)).new { |h, k| h[k] = [] of T }
      @expanded = Set(Int64).new
      @selected = 0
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
      count = visible_rows.size
      @selected = @selected.clamp(0, {count - 1, 0}.max)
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

    def visible_rows : Array(Row(T))
      rows = [] of Row(T)
      build_rows(nil, 0, rows)
      rows
    end

    def expanded?(item_id : Int64) : Bool
      @expanded.includes?(item_id)
    end

    def expand(item_id : Int64) : Nil
      @expanded.add(item_id)
    end

    def collapse(item_id : Int64) : Nil
      @expanded.delete(item_id)
    end

    def toggle_expand(item_id : Int64) : Nil
      expanded?(item_id) ? collapse(item_id) : expand(item_id)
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

    private def build_rows(parent_id : Int64?, depth : Int32, rows : Array(Row(T))) : Nil
      (@children[parent_id]? || [] of T).each do |item|
        kids = @children[item.id]?
        has_children = !kids.nil? && !kids.empty?
        row_expanded = expanded?(item.id)
        rows << Row(T).new(item, depth, has_children, row_expanded)
        build_rows(item.id, depth + 1, rows) if row_expanded
      end
    end
  end
end

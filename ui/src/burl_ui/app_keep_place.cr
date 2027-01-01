require "./tree_keep_place"

module Burl
  module UI
    @[Part("window")]
    class App
      # --- keeping the nav tree's place under another writer (plan 285,
      # BUG TREEJUMP, REVIEW notes 1505 and 1514) ------------------------
      #
      # Measured on 396a7161 (note 1505): a write from outside, rows added
      # or removed above the selection, snapped a view the person had
      # scrolled away with the wheel back to the selection (19 rows on an
      # add, 21 on a delete), because `TreeView#replace_items` keeps the
      # selection as a row index and `Scrollbar#follow` re-arms on a moved
      # index; a move of the selected note under a collapsed parent opened
      # the parent; a delete of the selected note moved the selection to the
      # note after it, silently.
      #
      # Paul's answers: *"make it a setting"* (a Settings checkbox, "Keep my
      # place", default on), and with it on: keep the same notes on screen,
      # open the ancestors of a moved selected note without scrolling and say
      # so in the footer, and select the nearest surviving note when the
      # selected one is deleted, say so, and scroll to it only if it was on
      # screen. With it off the tree does what it did.
      record KeepPlace, anchor_id : Int64?, following : Bool, selected_visible : Bool,
        before : Array(Note)

      # Taken before the rows are replaced; nil when the setting is off.
      private def keep_place_capture(before : Array(Note)) : KeepPlace?
        return nil unless @settings.keep_place
        offset = @tree_scroll.offset
        selected = @tree.selected
        KeepPlace.new(@tree.visible_rows[offset]?.try(&.item.id), @tree_scroll.following?,
          selected >= offset && selected < offset + @tree_scroll.visible, before)
      end

      # The rows replaced and the selected note found again. With the setting
      # off this is exactly the old two calls.
      private def keep_place_replace!(keep : KeepPlace?, items : Array(Note), selected_id : Int64?) : Nil
        @tree.replace_items(items)
        unless keep
          @tree.reveal(selected_id) if selected_id
          return
        end
        gone = nil.as(Int64?)
        survivor = nil.as(Int64?)
        if selected_id && items.none? { |note| note.id == selected_id }
          gone = selected_id
          survivor = TreeKeepPlace.nearest_survivor(keep.before, items, selected_id)
        end
        target = survivor || selected_id
        opened = target ? keep_place_collapsed_ancestors(items, target) : [] of Note
        @tree.reveal(target) if target
        rows = @tree.visible_rows
        @tree_scroll.update(rows.size, @visible_rows)
        if survivor && keep.selected_visible
          # It was on screen: bring the new selection into view as a key would.
          @tree_scroll.follow!
        elsif !keep.following || survivor
          # The person had scrolled away: the same notes stay where they were,
          # and the moved index must not re-arm following (`Scrollbar#follow`).
          if anchor = keep.anchor_id
            if index = rows.index { |row| row.item.id == anchor }
              @tree_scroll.scroll_to(index)
            end
          end
          @tree_scroll.hold_follow_at(@tree.selected)
        end
        keep_place_say(keep, items, gone, survivor, opened)
      end

      # The ancestors of `id` that are collapsed now, nearest first: what
      # `TreeView#reveal` is about to open.
      private def keep_place_collapsed_ancestors(items : Array(Note), id : Int64) : Array(Note)
        by_id = items.to_h { |note| {note.id, note} }
        found = [] of Note
        seen = Set(Int64).new
        current = by_id[id]?.try(&.parent_id)
        while current && seen.add?(current) && (ancestor = by_id[current]?)
          found << ancestor unless @tree.expanded?(ancestor.id)
          current = ancestor.parent_id
        end
        found
      end

      private def keep_place_say(keep : KeepPlace, items : Array(Note), gone : Int64?,
                                 survivor : Int64?, opened : Array(Note)) : Nil
        # A refusal already on the footer says something that matters more: a
        # note archived by another program while the person had typed into it
        # (BUG REFUSEDKEEP) is "not saved ... your text is on the clipboard",
        # and "was moved there elsewhere" must not overwrite it.
        return if @link_status_refusal && @link_status == @link_status_refusal
        if gone
          title = keep.before.find { |note| note.id == gone }.try(&.title) || ""
          now = survivor.try { |id| items.find { |note| note.id == id }.try(&.title) }
          say_status!(Footer.tree_selection_deleted(title, now))
        elsif parent = opened.first?
          moved = @tree.selected_row.try(&.item.title) || ""
          say_status!(Footer.tree_opened_for_move(parent.title, moved))
        end
      end
    end
  end
end

require "burl-backend/burl"

module Burl
  module UI
    # A read-only, virtualised, keyboard-navigable outline tree over
    # `Burl::Note` data. Flagged in docs/design/0001-ui-overview.md SS6 as
    # raygui's real widget risk -- it has no tree widget at all -- so this
    # is D2's spike: the algorithmic core (flattening a tree into visible
    # rows respecting expand/collapse state, and moving a selection
    # through it) kept independent of raylib specifically so it can be
    # tested without a GPU -- see `ui/spec/tree_view_spec.cr`.
    #
    # That separation is still worth keeping, but it is no longer the
    # *only* verification: the raylib draw loop in `ui.cr` that consumes
    # this class is now checked too, by rendering it under llvmpipe and
    # asserting on the screenshot (`checks.burl-ui-render`, ADR-0013).
    # An earlier comment here said the surrounding sandbox had no
    # `/dev/dri` access and so the draw loop could never be seen running;
    # that turned out to be a nix libglvnd packaging problem rather than a
    # missing GPU, and it has been fixed.
    #
    # "Virtualised" is the caller's job, not this class's: `visible_rows`
    # returns every currently-expanded row, and the raylib draw loop is
    # expected to slice it to the viewport (scroll_offset ..
    # scroll_offset + rows_on_screen) rather than drawing all of it every
    # frame. At single-user-desktop-knowledgebase scale (thousands of
    # notes, not millions), recomputing the flattened list on every
    # expand/collapse/selection change -- not every frame -- is not worth
    # optimising further until it demonstrably needs to be.
    class TreeView
      record Row, note : Note, depth : Int32, has_children : Bool, expanded : Bool

      getter selected : Int32

      def initialize(all_notes : Array(Note))
        @children = Hash(Int64?, Array(Note)).new { |h, k| h[k] = [] of Note }
        @expanded = Set(Int64).new
        @selected = 0
        replace_notes(all_notes)
      end

      # Re-projects the tree from a fresh `Notes.all` read after a
      # mutation (create/rename/move/delete) -- `Notes` on disk is the
      # source of truth, this class is only ever a read-only view over
      # whatever was passed in most recently. Deliberately keeps
      # `@expanded` and clamps rather than resets `@selected`: an edit
      # like a rename shouldn't collapse the tree or knock the selection
      # back to row 0 out from under the person who just made it.
      def replace_notes(all_notes : Array(Note)) : Nil
        @children.clear
        all_notes.each { |n| @children[n.parent_id] << n }
        @children.each_value { |list| list.sort_by!(&.sort_key) }
        count = visible_rows.size
        @selected = @selected.clamp(0, {count - 1, 0}.max)
      end

      # Moves the selection to `note_id`'s row, if it is currently
      # visible (i.e. every ancestor is expanded) -- a no-op otherwise,
      # so callers that want a freshly-created or -moved note selected
      # must `expand` its new parent first.
      def select_note(note_id : Int64) : Nil
        if idx = visible_rows.index { |r| r.note.id == note_id }
          @selected = idx
        end
      end

      def visible_rows : Array(Row)
        rows = [] of Row
        build_rows(nil, 0, rows)
        rows
      end

      def expanded?(note_id : Int64) : Bool
        @expanded.includes?(note_id)
      end

      def expand(note_id : Int64) : Nil
        @expanded.add(note_id)
      end

      def collapse(note_id : Int64) : Nil
        @expanded.delete(note_id)
      end

      def toggle_expand(note_id : Int64) : Nil
        expanded?(note_id) ? collapse(note_id) : expand(note_id)
      end

      def move_selection(delta : Int32) : Nil
        count = visible_rows.size
        return if count.zero?
        @selected = (@selected + delta).clamp(0, count - 1)
      end

      def selected_row : Row?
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
          expand(row.note.id)
        end
      end

      # Left arrow: collapse an expanded row; on a collapsed or childless
      # row, jump selection to its parent.
      def move_left : Nil
        row = selected_row
        return unless row
        if row.expanded
          collapse(row.note.id)
          return
        end
        parent_id = row.note.parent_id
        return unless parent_id
        rows = visible_rows
        if idx = rows.index { |r| r.note.id == parent_id }
          @selected = idx
        end
      end

      private def build_rows(parent_id : Int64?, depth : Int32, rows : Array(Row)) : Nil
        (@children[parent_id]? || [] of Note).each do |note|
          kids = @children[note.id]?
          has_children = !kids.nil? && !kids.empty?
          row_expanded = expanded?(note.id)
          rows << Row.new(note, depth, has_children, row_expanded)
          build_rows(note.id, depth + 1, rows) if row_expanded
        end
      end
    end
  end
end

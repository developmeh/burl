module Burl
  module UI
    @[Part("window")]
    class App
      # Plan 285, BUG UNDOCLEAR: an outside write used to throw away the
      # whole undo stack, so with agents writing every few seconds Ctrl+Z
      # after a delete brought back nothing (burl-history, 2026-12-02).
      # Now it takes only the steps naming a note it changed.
      #
      # Why that is enough. Each step's `touches` names every note its
      # undo or its redo writes back: the note, its subtree, the parent it
      # goes back under, and the notes a rename or a create bound
      # (`EditController`, read site by site for this). A step that names
      # nothing, a recipe run's, goes on any outside write. So a step left
      # standing writes back only rows the other program did not touch.
      #
      # The parents are what make a move, an add or a remove safe: a note
      # added under P is not P's row, but an undo that puts a note back
      # under P meets it, and a note that took a deleted note's id (ids
      # are reused) is the added row itself.
      #
      # The body editor's own Ctrl+Z needs nothing here. An outside write
      # to the open note builds a new buffer (`#reload_body_preserving_caret!`,
      # or a flush that diverged), and a new buffer starts with no undo; a
      # write to another note leaves the buffer, and its undo, alone. Where
      # the buffer is kept as typed (signing paused, an open spell menu),
      # it never took the other program's text, and the next flush merges
      # against its base, so an undo there cannot put that text back.
      private def drop_undo_for_outside_write!(notes_moved : Bool, views_before : Array(Note)) : Nil
        views = Burl::UI::App.undo_scope(views_before, @view_notes, moved_note_ids(views_before, @view_notes))
        return if !notes_moved && views.empty?
        scope = notes_moved ? @undo_scope : Set(Int64).new
        return @ctl.clear_history! unless scope
        @ctl.drop_history_touching!(scope + views)
      end

      # The notes whose undo steps a write that moved `moved` drops: those
      # notes and their parents, as they were and as they are.
      def self.undo_scope(before : Array(Note), fresh : Array(Note), moved : Set(Int64)) : Set(Int64)
        scope = moved.dup
        {before, fresh}.each do |rows|
          rows.each { |note| note.parent_id.try { |p| scope << p } if moved.includes?(note.id) }
        end
        scope
      end
    end
  end
end

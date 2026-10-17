require "./app"
require "./recovered"

module Burl
  module UI
    # **A notebook replaced on disk while it is open: read-only until a
    # reopen, and any text not yet written kept in a plain file** (plan
    # 285, A1; Paul's rulings on plan 285's replaced-notebook footer
    # review, 2026-10-17).
    #
    # The refusal is the backend's: `Database#replaced?` and
    # `Burl::ReplacedRefused`, on every connection. This is the half a
    # person sees, and it follows the held file's pattern
    # (`app_held_open.cr`): the `read-only` chip, the editor's doors shut
    # by `#editor_refused?`, and a refused gesture ignored silently, with
    # the footer as the whole explanation.
    class App
      # **Every write to these ivars is in this file** (`checks.burl-seams`).
      #
      # Whether this app has seen its notebook replaced and acted on it.
      # Sticky, as `Database#replaced?` is, until `#reset_to!` swaps in
      # another database.
      @replaced_on_disk = false
      # The file the unwritten text went to, or nil when there was none.
      @recovered_path : String? = nil
      # The frame the replacement was seen, so the footer repaints then.
      @replaced_frame = -1_000_000

      def replaced_on_disk? : Bool
        @replaced_on_disk
      end

      def recovered_path : String?
        @recovered_path
      end

      # From `#reset_to!`: these describe the file being closed.
      private def reset_replaced_state! : Nil
        @replaced_on_disk = false
        @recovered_path = nil
        @replaced_frame = -1_000_000
      end

      # Once a frame, from `#update`, before anything in the frame reads
      # or writes, so the whole frame agrees. One `stat` of the path a
      # frame until another file is found there.
      private def poll_replaced_on_disk! : Nil
        return if @replaced_on_disk
        return unless @db.replaced?
        @replaced_on_disk = true
        @replaced_frame = @frame
        @recovered_path = keep_unwritten_edits!
      end

      # The text no write has reached yet: the four edits
      # `#keep_edits_for_quit` writes at quit (a title being typed, a
      # guidance edit, a table cell, the body). Written to a file in
      # `Recovered.dir`, then dropped from the window, so nothing retries
      # a write that would be refused; `#update_in_frame` closes the editor
      # in the same frame. Nil when nothing was unwritten or the file
      # could not be written.
      private def keep_unwritten_edits! : String?
        entries = [] of Recovered::Entry
        selected = @tree.selected_row.try(&.item)
        case @mode
        when Mode::Rename
          title = rename_text
          if selected && title.strip != selected.title
            entries << Recovered::Entry.new(%(The new title being typed for "#{selected.title}"), title)
          end
        when Mode::EditGuidance
          if selected && guidance_differs?(selected.id)
            entries << Recovered::Entry.new(%(The guidance being edited on "#{selected.title}"), @guidance_editor.text)
          end
        end
        commit_table_cell! if table_cell_focused?
        if @body_autosaver.dirty? && (id = @body_note_id)
          title = selected.try { |note| note.id == id ? note.title : nil } || "note #{id}"
          entries << Recovered::Entry.new(%(The text of "#{title}"), @body_editor.text)
        end

        @body_autosaver.saved
        reload_body_from_tree!
        entries.empty? ? nil : Recovered.write!(@db.path, entries)
      end

      # Is the guidance in the editor different from what is stored? A
      # read, and a read is safe on a replaced notebook. A read that fails
      # counts as different: keeping text nobody needed costs a file, and
      # dropping text somebody typed costs the text.
      private def guidance_differs?(note_id : Int64) : Bool
        lines = @guidance_editor.text.split('\n')
        while lines.last?.try(&.blank?)
          lines.pop
        end
        Burl::Guidance.new(@db.db).of(note_id).map(&.text) != lines
      rescue SQLite3::Exception
        true
      end

      # The save zone's line while replaced, ahead of everything else
      # there (`#footer_save_state`).
      private def replaced_save_text : String
        @recovered_path ? Footer.replaced_kept(Recovered.dir_for_footer) : Footer::REPLACED_ON_DISK
      end

      # For `#repaint_hint?`: the frame the replacement was seen is not
      # input, so without this a composited idle window would show the
      # footer up to `Composite::FLOOR_SECONDS` late.
      private def replaced_repaint_hint? : Bool
        @frame - @replaced_frame < 2
      end
    end
  end
end

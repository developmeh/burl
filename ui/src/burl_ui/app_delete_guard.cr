require "./app"

module Burl
  module UI
    # The delete guard: a delete that would take more than the note
    # itself asks first, on the row, and only Enter answers yes (plan 285
    # DELETEGUARD; Paul's answer on REVIEW 2060, "when the delete has
    # children or attachments"). A note with neither deletes at once, as
    # before.
    #
    # The question is the archive gesture's armed row
    # (`app_archive_gesture.cr` says why a row and not a dialog), with one
    # difference: the second press is not the same key. Pressing Delete
    # twice is the accident the guard exists for, so any key but Enter
    # keeps the note, Delete included.
    #
    # All three ways burl-ui deletes reach it: the tree's Delete and
    # Backspace rows, the context menu's Delete row, and a saved view's
    # `x`. `"delete"` arms and `"delete-confirm"` answers, and
    # `"delete-confirm"` does nothing unless a question is up, so no script
    # can delete through it without the question having been drawn.
    class App
      # The note the question is about, or nil. An id rather than a row,
      # for `@armed_archive`'s reason: a row index re-points when anything
      # above it changes.
      @armed_delete : Int64? = nil
      # Whether the armed note is a saved view, whose row is in the views
      # band rather than the tree.
      @armed_delete_view = false
      @armed_delete_title = ""
      # Notes under it and files on it, counted when it armed.
      @armed_delete_under = 0
      @armed_delete_files = 0
      # The input that asked for the delete (`app_action_input.cr`). The
      # span written when Enter answers names Enter as its input, and this
      # as `burl.ui.armed_by`.
      @armed_delete_input = "other"

      def disarm_delete! : Nil
        @armed_delete = nil
      end

      # Both questions a tree row can ask, the archive gesture's and this
      # guard's, dropped unanswered: Escape's share (`"escape"`).
      def disarm_tree_questions! : Nil
        disarm_archive!
        disarm_delete!
      end

      # The manifest's two tree-question fields, by the armed note's title
      # or the empty string (`app_manifest_pickers.cr` says why a title).
      private def manifest_tree_questions(j : JSON::Builder) : Nil
        j.field "archive_armed", armed_archive_title
        j.field "delete_armed", armed_delete_title
      end

      def armed_delete?(id : Int64) : Bool
        @armed_delete == id
      end

      # The question a tree row draws in place of its title, the archive
      # gesture's or this guard's, or nil. `app_draw.cr` asks it twice, to
      # paint the row and to record what was painted, so the two cannot
      # differ (`#armed_archive_budget`'s reason).
      def armed_row_label(row) : String?
        if armed_archive?(row.item)
          armed_archive_label(row.item.title, armed_archive_budget(row))
        elsif armed_delete?(row.item.id)
          armed_delete_label(row.item.title, armed_archive_budget(row))
        end
      end

      # An armed row's `rendered_as` in the manifest, or nil.
      def armed_row_kind(note : Note) : String?
        if armed_archive?(note)
          "archive_armed"
        elsif armed_delete?(note.id)
          "delete_armed"
        end
      end

      # The armed note's title for the manifest, or the empty string.
      def armed_delete_title : String
        @armed_delete ? @armed_delete_title : ""
      end

      # The tree's selected note, through the guard.
      private def delete_selected_guarded! : Nil
        row = @tree.selected_row || return
        delete_guarded!(row.item, view: false)
      end

      # Deletes `note` at once when it takes nothing else with it, and
      # otherwise arms the question. Delete pressed on a note already
      # armed leaves it armed: only Enter answers.
      private def delete_guarded!(note : Note, view : Bool) : Nil
        under = @notes.subtree(note.id, EditController::UNBOUNDED_DEPTH).size
        files = @notes.attachments.list(note.id).size
        if under == 0 && files == 0
          delete_now!(note, view)
          return
        end
        @armed_delete = note.id
        @armed_delete_view = view
        @armed_delete_title = note.title
        @armed_delete_under = under
        @armed_delete_files = files
        @armed_delete_input = @action_input || "other"
      end

      # `"delete-confirm"`: deletes the armed note. Looked up again by id,
      # so a note an outside write removed while the question was up is
      # not deleted twice.
      private def confirm_delete! : Nil
        id = @armed_delete || return
        view = @armed_delete_view
        armed_by = @armed_delete_input
        disarm_delete!
        note = view ? @view_notes.find { |v| v.id == id } : @tree.items.find { |n| n.id == id }
        return unless note
        delete_now!(note, view, armed_by)
      end

      private def delete_now!(note : Note, view : Bool, armed_by : String? = nil) : Nil
        if view
          delete_view_now!(note, armed_by)
        else
          refusing("delete the note") do
            action_span("delete", armed_by) { @ctl.delete_note!(note) }
            @tail_autosaver.edited
          end
        end
      end

      # The keyboard's answer, while a question is up. Called first in
      # `#update_tree`, and true when it took the frame's keys: Enter or
      # keypad Enter deletes, and any other key keeps the note and does
      # nothing else, so a stray Escape, arrow or second Delete cannot act
      # on top of the answer. Typed characters are drained too, or the
      # tree filter would read them next frame.
      #
      # Every key is swept with `key_pressed?` for `#tree_tooltip_dismissed?`'s
      # reason. A mouse press keeps the note and is not swallowed.
      private def answer_armed_delete_keys! : Bool
        return false unless @armed_delete
        press_armed_delete!(Raylib::MouseButton::Left.pressed? || Raylib::MouseButton::Right.pressed?)
        return false unless @armed_delete
        key = (1..Composite::KEY_MAX).find { |k| Raylib.key_pressed?(Raylib::KeyboardKey.new(k)) }
        return false unless key
        while Raylib.get_char_pressed != 0
        end
        answer_armed_delete!(Keys::Key.new(key))
        true
      end

      # A mouse press this frame keeps the note. The press goes on to
      # whatever it landed on. Apart from the raylib read above, and from
      # `#answer_armed_delete!` below, so a spec can drive each with no
      # window.
      def press_armed_delete!(pressed : Bool) : Nil
        disarm_delete! if pressed
      end

      # A tree row's question goes when the selection leaves the row, by
      # any gesture: a red question on a row nothing has selected is one
      # no key answers. Called every frame from `#update_in_frame`, beside
      # the archive question's sweep. A view's question is not about the
      # selection, so it stays until a key or a press answers it.
      def disarm_delete_off_selection! : Nil
        armed = @armed_delete || return
        return if @armed_delete_view
        disarm_delete! if @tree.selected_row.try(&.item.id) != armed
      end

      # One key's answer, apart from the raylib read for the same reason.
      def answer_armed_delete!(key : Keys::Key) : Nil
        if key.enter? || key.kp_enter?
          with_action_input("key:#{key}") { @actions["delete-confirm"].call }
        else
          disarm_delete!
        end
      end

      # The question, for the tree row and the views band row alike. It
      # says what goes with the note and which key deletes. In the 380 px
      # tree pane the whole sentence did not fit "Examples" (measured
      # 2026-12-02, scenario delete-armed), so it sheds words in this
      # order: "deletes", then the count, then the title's end. Which note
      # is asked about matters most, then how much goes with it --
      # `#armed_archive_label`'s order.
      def armed_delete_label(title : String, max_w : Int32) : String
        font = @settings.font_size
        cost = armed_delete_cost
        sentences = [%(Delete "#{title}" and #{cost}? Enter deletes),
                     %(Delete "#{title}" and #{cost}? Enter),
                     %(Delete "#{title}"? Enter)]
        sentences.each do |sentence|
          return sentence if measure_text(sentence, font) <= max_w
        end
        Footer.truncate_keeping(%(Delete "), title, %("? Enter), max_w) { |s| measure_text(s, font) }
      end

      private def armed_delete_cost : String
        parts = [] of String
        parts << "#{@armed_delete_under} under it" if @armed_delete_under > 0
        parts << (@armed_delete_files == 1 ? "1 file" : "#{@armed_delete_files} files") if @armed_delete_files > 0
        parts.join(" and ")
      end
    end
  end
end

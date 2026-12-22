require "./app"
require "./app_merge_preview"

module Burl
  module UI
    class App
      # **Import from a copy waits behind the edits before it** (plan 2623
      # slice 5b, ADR-0074 section 4, Paul's Q3). Applied while changes wait
      # or another process holds the lock, it is an `action` entry, and the
      # copy is merged, as Apply would have, once those edits have landed. A
      # pulled copy's Apply is the same preview, so it waits the same way.

      QUEUE_IMPORT_ACTION = "import-copy"

      # The previewed copy as the queue keeps it: its file, where a pulled
      # one came from, and whether its record is rebuilt.
      struct QueuedImport
        include JSON::Serializable

        getter action : String = QUEUE_IMPORT_ACTION
        getter path : String
        getter origin : String?
        getter rebuild : Bool

        def initialize(@path, @origin, @rebuild)
        end
      end

      # What each waiting import's preview showed, by its queue's id and its
      # entry, for the footer's comparison with what the merge did.
      @import_previews = {} of {String, Int64} => Burl::Import::Report

      # Keeps the import in the queue when a write would have to wait, and
      # answers true; false, and Apply merges at once, otherwise.
      private def queue_import!(request : QueuedImport, previewed : Burl::Import::Report?) : Bool
        queue_named_action_ran!(QUEUE_ACTION_NAMES[QUEUE_IMPORT_ACTION])
        queue = @write_queue || return false
        return false unless action_must_wait?(queue)
        append_import!(queue, request, previewed)
        true
      end

      private def append_import!(queue : Burl::WriteQueue, request : QueuedImport, previewed : Burl::Import::Report?) : Nil
        seq = queue.append!("action", "", nil, request.to_json)
        previewed.try { |report| @import_previews[{queue.queue_id, seq}] = report }
        queue_wait_started!
      end

      # Whether `action` is an import that cannot start this frame: a merge
      # rebuilds the window, so it waits for a panel or a rename to be done
      # with. The typing on screen is saved first, behind it in the queue.
      private def import_not_yet?(action : Burl::WriteQueue::Line) : Bool
        return false unless QueuedKind.from_json(action.change).action == QUEUE_IMPORT_ACTION
        return true unless @mode.tree? || @mode.edit_body?
        flush_body! if @body_autosaver.dirty?
        false
      rescue JSON::ParseException | TypeCastError
        false
      end

      # Merges the copy the queue handed back, its mark already past it.
      private def run_queued_import!(queue : Burl::WriteQueue, action : Burl::WriteQueue::Line) : Nil
        request = QueuedImport.from_json(action.change)
        previewed = @import_previews.delete({queue.queue_id, action.seq})
        remember_note_view!
        place = merge_place
        caret = @mode.edit_body? ? @body_editor.cursor : nil
        begin
          result = queue.acting { merge_copy!(request) }
        rescue Burl::WriteRefused | Burl::Database::CheckpointBusy
          # The lock again, before the merge wrote: it waits once more,
          # behind what was changed since.
          return append_import!(queue, request, previewed)
        rescue ex
          # Outside the action rescue, so said here, as a pull's is.
          return say_refusal!(could_not_use_text(request.path, ex))
        end
        copy_merged!(request.path, previewed, result, place) do
          queue_goes_on!
          # What was typed since the click, before the note is shown again.
          land_waiting!
        end
        import_editor_again!(place, caret) if caret
      end
    end
  end
end

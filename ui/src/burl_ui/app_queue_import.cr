require "./app"
require "./app_merge_preview"

module Burl
  module UI
    @[Part("window")]
    class App
      # **Import from a copy waits behind the edits before it** (plan 2623
      # slice 5b, ADR-0074 section 4, Paul's Q3). Applied while changes wait
      # or another process holds the lock, it is an `action` entry, and the
      # copy is merged, as Apply would have, once those edits have landed. A
      # pulled copy's Apply is the same preview, so it waits the same way.

      QUEUE_IMPORT_ACTION = "import-copy"

      # The previewed copy as the queue keeps it: its file, where a pulled
      # one came from, whether its record is rebuilt, and the preview's title,
      # which is what the not-run line calls it.
      struct QueuedImport
        include JSON::Serializable

        getter action : String = QUEUE_IMPORT_ACTION
        getter path : String
        getter origin : String?
        getter rebuild : Bool
        getter title : String

        def initialize(@path, @origin, @rebuild, @title)
        end
      end

      # What each waiting import's preview showed, by its entry's change, for the
      # footer's comparison with what the merge did.
      @import_previews = {} of String => Burl::Import::Report

      # Keeps the import in the queue when a write would have to wait, and
      # answers true; false, and Apply merges at once, otherwise.
      private def queue_import!(request : QueuedImport, previewed : Burl::Import::Report?) : Bool
        queue_named_action_ran!(request.title)
        queue = @write_queue || return false
        return false unless action_must_wait?(queue)
        queue.append!("action", "", nil, request.to_json)
        previewed.try { |report| @import_previews[request.to_json] = report }
        queue_wait_started!
        true
      end

      # Merges the copy the queue handed back, its mark already past it.
      private def run_queued_import!(queue : Burl::WriteQueue, action : Burl::WriteQueue::Line) : Nil
        request = QueuedImport.from_json(action.change)
        previewed = @import_previews.delete(action.change)
        remember_note_view!
        place = merge_place
        caret = @mode.edit_body? ? @body_editor.cursor : nil
        begin
          result = queue.acting { merge_copy!(request) }
        rescue Burl::WriteRefused | Burl::Database::CheckpointBusy
          # The lock again, before the merge wrote: it steps aside, and is
          # taken up once more in its place.
          previewed.try { |report| @import_previews[action.change] = report }
          return queue.set_aside_action!(action)
        rescue ex
          # Outside the action rescue, so said here, as a pull's is.
          said = could_not_use_text(request.path, ex)
          return if sync_not_merged?(request.path, said)
          return say_refusal!(said)
        end
        copy_merged!(request.path, previewed, result, place) do
          queue_goes_on!
          # What was typed since the click, before the note is shown again.
          land_waiting!
        end
        import_editor_again!(place, caret) if caret
        sync_merged!(request.path, result)
      end
    end
  end
end

require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # **An export waits behind the edits before it** (plan 2623 slice 5a,
      # ADR-0074 section 4, frame q2-4). Clicked while changes wait in the
      # window's queue, it is an `action` entry there, and runs, as its
      # click would, once the edits before it have landed; the edits made
      # after it wait until it has run. A close leaves it not run: the next
      # open names it in the save zone (section 5, REVIEW 2685).

      # Each action as the File menu names it, without the "...": the
      # not-run line's words (Paul, REVIEW 2685 item 1). The stripped
      # export's row is "Without attachments..." (decided in the lane).
      QUEUE_ACTION_NAMES = {
        "export-sql"      => "Export SQL",
        "export-markdown" => "Export Markdown",
        "export-html"     => "Publish HTML",
        "export-stripped" => "Without attachments",
      }

      # An export's request, as the queue keeps it.
      struct QueuedExport
        include JSON::Serializable

        getter action : String
        getter path : String
        getter absolute : Bool
        getter base_url : String?
        getter was_bytes : Int64?

        def initialize(@action, @path, @absolute, @base_url, @was_bytes)
        end
      end

      # An action the queue handed back runs; the queue lands nothing more
      # until it has.
      @queue_action_running = false
      # The names on the save zone's not-run line, so running one of them
      # again takes it away.
      @queue_not_run = [] of String

      # Keeps `request` in the queue when changes wait there, and answers
      # true; false, and the export runs at once, when nothing waits.
      private def queue_export!(request : ExportRequest) : Bool
        queue = @write_queue || return false
        return false unless queue.waiting? || queue.aside?
        export = QueuedExport.new(queue_action_verb(request.purpose), request.path, request.absolute,
          request.base_url, request.was_bytes)
        queue.append!("action", "", nil, export.to_json)
        queue_wait_started!
        true
      end

      # Whether a run or an import clicked now would have to wait: changes do, an
      # action is set aside, or another process holds the lock, asked of the file
      # so one taken since the last probe counts.
      private def action_must_wait?(queue : Burl::WriteQueue) : Bool
        queue.waiting? || queue.aside? || held_elsewhere? || !Burl::Database.write_lock_free?(@db.path)
      end

      private def queue_action_running? : Bool
        @queue_action_running
      end

      # The action the last landing stopped before.
      @queue_action_due : Burl::WriteQueue::Line? = nil

      private def queue_action_due!(action : Burl::WriteQueue::Line?) : Nil
        @queue_action_due = action
      end

      # From `#drain_queue!`, before the landing: what was set aside waits
      # again once no panel is open and the edits made meanwhile have landed.
      private def resume_set_aside! : Nil
        queue = @write_queue || return
        return if !queue.aside? || queue.waiting? || queue_action_running? || !queue_action_free?
        queue.resume_aside!
        queue_wait_started!
      end

      # Whether a merge may rebuild the window now: no panel or rename is
      # open, and the window is not closing.
      private def queue_action_free? : Bool
        (@mode.tree? || @mode.edit_body?) && !(@quit_requested || @window_closed) && @queue_close_since.nil?
      end

      # Whether `action` steps aside at its turn: an import that is not free
      # to run, and whatever was clicked after one set aside.
      private def steps_aside?(queue : Burl::WriteQueue, action : Burl::WriteQueue::Line) : Bool
        queue.aside? || (!queue_action_free? && queue_kind(action) == QUEUE_IMPORT_ACTION)
      end

      private def queue_kind(action : Burl::WriteQueue::Line) : String?
        QueuedKind.from_json(action.change).action
      rescue JSON::ParseException | TypeCastError
        nil
      end

      # From `#drain_queue!`, once the window shows what landed.
      private def run_queue_action_due! : Nil
        action = @queue_action_due || return
        @queue_action_due = nil
        queue = @write_queue || return
        return queue.set_aside_action!(action) if steps_aside?(queue, action)
        # What is on screen first, behind the import in the queue: it reads
        # the notebook again.
        flush_body! if @body_autosaver.dirty? && queue_kind(action) == QUEUE_IMPORT_ACTION
        run_queue_action!(queue, action)
      rescue Burl::WriteRefused | Burl::Database::CheckpointBusy
        # The lock again, before its mark moved: the next landing answers
        # it again.
      end

      # An entry's action, whichever kind it is.
      struct QueuedKind
        include JSON::Serializable

        getter action : String
      end

      # The action a landing stopped before: its mark first, so it runs at
      # most once, then the export, as its click would have run it.
      private def run_queue_action!(queue : Burl::WriteQueue, action : Burl::WriteQueue::Line) : Nil
        queue.start_action!(@notes, action)
        case queue_kind(action)
        when QUEUE_RECIPE_ACTION then return run_queued_recipe!(queue, action)
        when QUEUE_IMPORT_ACTION then return run_queued_import!(queue, action)
        end
        export = QueuedExport.from_json(action.change)
        purpose = queue_action_purpose(export.action) || return
        @queue_action_running = true
        run_export!(ExportRequest.new(purpose, export.path, @db.path, export.absolute, export.base_url, export.was_bytes))
      rescue JSON::ParseException | TypeCastError
        # An action this build cannot read runs nothing; the mark is past it.
      end

      # From `#export_landed!`: the queue lands on once no export it started
      # is still running.
      private def queue_action_landed! : Nil
        @queue_action_running = false unless exports_pending?
      end

      # The File menu's name of a kept action, or nil for one this build
      # does not know.
      private def queue_action_name(line : Burl::WriteQueue::Line) : String?
        kind = QueuedKind.from_json(line.change).action
        return queue_recipe_name(QueuedRecipe.from_json(line.change).title) if kind == QUEUE_RECIPE_ACTION
        return QueuedImport.from_json(line.change).title if kind == QUEUE_IMPORT_ACTION
        QUEUE_ACTION_NAMES[kind]?
      rescue JSON::ParseException | TypeCastError
        nil
      end

      private def queue_not_run!(names : Array(String)) : Nil
        @queue_not_run = names
      end

      private def queue_action_verb(purpose : BrowsePurpose) : String
        case purpose
        when .export_sql?      then "export-sql"
        when .export_markdown? then "export-markdown"
        when .export_html?     then "export-html"
        else                        "export-stripped"
        end
      end

      private def queue_action_purpose(verb : String) : BrowsePurpose?
        case verb
        when "export-sql"      then BrowsePurpose::ExportSql
        when "export-markdown" then BrowsePurpose::ExportMarkdown
        when "export-html"     then BrowsePurpose::ExportHtml
        when "export-stripped" then BrowsePurpose::ExportStripped
        end
      end
    end
  end
end

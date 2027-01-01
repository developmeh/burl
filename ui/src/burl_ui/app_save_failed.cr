require "./app"
require "./crash_report"

module Burl
  module UI
    # **A save that fails keeps the window and the text** (plan SAVEKEEPS,
    # Paul, 2026-12-24): the autosave, Ctrl+S, a rename by Enter, leaving a
    # note, the queue of waiting changes and Quit.
    #
    # An error there no longer ends the window. The editor stays dirty, the
    # unsaved text is also written to the recovered folder, the footer says
    # so until a save lands, and stderr and the crash folder record the
    # failure once per kind. It is tried again at the next change once the
    # typing pauses, on Ctrl+S, and every 30 seconds; after a disk failure
    # only Ctrl+S tries. A damaged file takes the window read-only, as a
    # read that goes on failing does (`app_damaged.cr`).
    #
    # A held lock and burl's own refusals are not failures: they keep the
    # answers they have (`#save_refusal?`). An error while a notebook switch
    # is half done still ends the process, because the text on screen may
    # belong to the other notebook.
    @[Part("window")]
    class App
      enum SaveFailure
        Full
        Disk
        Other
      end

      SAVE_RETRY_SECONDS = 30.0

      @save_failure : SaveFailure? = nil
      @save_retry_at = 0.0
      @save_failed_edits = 0_i64
      @save_failed_attempts = 0
      @save_failures_reported = Set(String).new

      # What the `save-fails:<kind>` script step armed. Unlike
      # `action-fails:`, it stays until `save-works`.
      @save_fault : String? = nil

      # Whether a quit has been refused for the failure in hand.
      @quit_save_refused = false

      # What `save-fails:error` raises: a class no rescue names.
      class SaveFault < Exception
      end

      private class SaveFaultSqlite < SQLite3::Exception
        def initialize(code : Int32)
          @message = "injected by the save-fails: script step, code #{code}"
          @code = code
        end
      end

      # Test hook: `full`, `disk`, `tail` (the rewrite of the file's end),
      # `damaged`, `busy`, `queue-ahead`,
      # `from-home` or `error`, raised by every autosave, Ctrl+S,
      # rename and leave
      # until `nil`. A script step, so no person can arm it.
      def arm_save_fault!(kind : String?) : Nil
        @save_fault = kind
      end

      private def raise_armed_save_fault! : Nil
        case @save_fault
        when "full"        then raise SaveFaultSqlite.new(13)
        when "disk"        then raise SaveFaultSqlite.new(10)
        when "damaged"     then raise SaveFaultSqlite.new(11)
        when "busy"        then raise SaveFaultSqlite.new(5)
        when "queue-ahead" then raise Burl::QueueAhead.new
        when "from-home"   then raise Burl::ReadOnly::FromHomeRefused.new(1_i64, "Typed")
        when "tail"        then raise Burl::MainFile::Error.new(@db.path, "write_at", 10)
        when "error"       then raise SaveFault.new("injected by the save-fails:error script step")
        end
      end

      # Errors the save path already answers: burl's refusals, and another
      # process's lock.
      private def save_refusal?(ex : Exception) : Bool
        return true if loop_refusal?(ex)
        return true if ex.is_a?(Burl::QueueAhead) || ex.is_a?(Burl::ReadOnly::FromHomeRefused)
        ex.is_a?(SQLite3::Exception) && NOT_DAMAGE_CODES.includes?(ex.code & 0xff)
      end

      # Whether the autosave waits, after a failure. `body_due` is the body's
      # own debounce, restarted at the failure, so a change is tried once the
      # typing pauses rather than at each key.
      private def save_retry_held?(body_due : Bool) : Bool
        kind = @save_failure || return false
        return true if kind.disk?
        return false if saving? || @elapsed >= @save_retry_at
        !(body_due && @body_autosaver.edits != @save_failed_edits)
      end

      # Whether the queue waits to be landed, on the retry's own terms.
      private def queue_retry_held? : Bool
        kind = @save_failure || return false
        kind.disk? || @elapsed < @save_retry_at
      end

      # A quit that cannot save: refused the first time, with the footer
      # saying so, and let go the second (the text is in the recovered folder).
      private def keep_failed_at_quit!(ex : Exception) : Bool
        save_failed!(ex)
        return true if @quit_save_refused
        @quit_save_refused = true
        withdraw_quit_request!
        withdraw_window_close!
        say_refusal!(away_copy_current? ? quit_kept_text : Footer::QUIT_NOT_KEPT)
        false
      end

      private def save_failed!(ex : Exception) : Nil
        stop_saving!
        keep_away_edits!(Recovered::Why::Failed)
        if ex.is_a?(SQLite3::Exception) && DAMAGED_READ_CODES.includes?(ex.code & 0xff)
          report_save_failure(ex)
          latch_damage!(ex) unless damaged?
        else
          report_save_failure(ex, crash_report: true)
          @save_failure = save_failure_kind(ex)
          @save_failed_attempts += 1
          @save_failed_edits = @body_autosaver.edits
          @save_retry_at = @elapsed + SAVE_RETRY_SECONDS
          @body_autosaver.wait_again
          @tail_autosaver.wait_again
        end
        async_changed!
      end

      private def save_failure_kind(ex : Exception) : SaveFailure
        code = case ex
               when SQLite3::Exception    then ex.code & 0xff
               when Burl::MainFile::Error then ex.code & 0xff
               end
        return SaveFailure::Full if code == 13
        return SaveFailure::Full if ex.is_a?(IO::Error) && ex.os_error == Errno::ENOSPC
        return SaveFailure::Disk if code == 10 || ex.is_a?(Burl::MainFile::Error)
        SaveFailure::Other
      end

      # Another notebook (`#end_notebook_swap!`): the failure was the last one's.
      private def forget_save_failure! : Nil
        @save_failure = nil
      end

      # A save landed, so the failure is over.
      private def save_landed! : Nil
        @quit_save_refused = false
        return unless @save_failure
        @save_failure = nil
        settle_kept_asks!
        async_changed!
      end

      private def report_save_failure(ex : Exception, crash_report : Bool = false) : Nil
        kind = "#{ex.class} #{ex.is_a?(SQLite3::Exception) ? ex.code : ""}"
        return unless @save_failures_reported.add?(kind)
        begin
          io = @action_failure_io
          io.puts "burl: could not save and kept running: #{ex.message} (#{ex.class})"
          ex.backtrace?.try &.each { |frame| io.puts "  from #{frame}" }
          io.flush
        rescue IO::Error
        end
        return unless crash_report
        context = begin
          crash_context
        rescue
          nil
        end
        CrashReport.write!(ex, context)
      end

      private def quit_kept_text : String
        Footer.quit_kept(Recovered.dir_for_footer)
      end

      # The footer's left line while a save has failed.
      private def save_failed_text : String?
        kind = @save_failure || return nil
        # A refused quit's own line comes first, for as long as it lasts.
        return if live_refusal_text.in?(quit_kept_text, Footer::QUIT_NOT_KEPT)
        redraw_by(@save_retry_at) unless kind.disk?
        Footer.save_failed(full: kind.full?)
      end
    end
  end
end

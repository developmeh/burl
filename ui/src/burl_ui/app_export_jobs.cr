require "./app"
require "./app_jobs"
require "./footer"

module Burl
  module UI
    # File > Export off the frame (plan 196 S3 (c)), to the frames Paul
    # ruled on note 196: the panel closes at once and the footer's save
    # zone narrates (S3-1, S3-2); a failure is said there in the error
    # role (S3-3); a second export queues behind the first (S3-6) and
    # still runs if the first fails, with that failure kept in front of it
    # until it lands (S3-7); quitting waits for every export (S3-5).
    class App
      # What an export needs, copied at submit so the work off the frame
      # touches nothing the frame owns (ADR-0051's one hazard).
      record ExportRequest, purpose : BrowsePurpose, path : String, db_path : String,
        absolute : Bool, base_url : String?, was_bytes : Int64?

      # What comes back: a failure sentence, or nil, and for the stripped
      # export the narration its file zone has always said (#336).
      record ExportOutcome, name : String, failure : String?, narration : String?

      EXPORT_JOB = "export"

      @export_running : ExportRequest? = nil
      @export_queue = [] of ExportRequest
      # The failure of an export that ended while another is queued or
      # running: kept in front of the running one (S3-7).
      @export_failed : String? = nil
      # The last export's own sentence ("exported x" or the failure), and
      # the save it was said after: it lasts until the zone's next message,
      # which is the next save or the notebook going dirty (S3-2).
      @export_note : String? = nil
      @export_note_error = false
      @export_note_after : Time? = nil

      # Called where `confirm_browse_destination` used to export on the
      # frame. An in-memory notebook has no file for a second handle to
      # open, so it exports on the frame exactly as before -- the named
      # exception to AC 1 on note 196.
      private def start_export!(purpose : BrowsePurpose, path : String) : Nil
        # Running a named action again takes away the next open's line
        # naming it (REVIEW 2685 item 2).
        queue_action_ran!(purpose)
        if @db.in_memory?
          export_on_frame!(purpose, path)
          return
        end
        request = ExportRequest.new(purpose, path, @db.path, @export_links_absolute,
          @export_base_field.text.strip.presence,
          purpose.export_stripped? ? (refresh_db_file_size; @db_file_size) : nil)
        # While changes wait in the window's queue, it waits behind them
        # (plan 2623 slice 5a, app_queue_actions.cr).
        return if queue_export!(request)
        run_export!(request)
      end

      # Runs `request` now, or after the export already running.
      private def run_export!(request : ExportRequest) : Nil
        if @export_running
          @export_queue << request
        else
          launch_export!(request)
        end
      end

      # Today's arms, unchanged, for the in-memory session.
      private def export_on_frame!(purpose : BrowsePurpose, path : String) : Nil
        case purpose
        when .export_sql?      then @db.export_sql(path)
        when .export_markdown? then @db.export_markdown(path)
        when .export_html?     then export_html_with_links!(path)
        when .export_stripped? then export_stripped!(path)
        end
      end

      private def launch_export!(request : ExportRequest) : Nil
        @export_running = request
        @export_note = nil
        @jobs.submit(EXPORT_JOB) do
          outcome = App.export_off_frame(request)
          -> { export_landed!(outcome) }
        end
      end

      # The stripped export runs `VACUUM INTO`, which `query_only`
      # refuses; every other export reads through a `query_only` one.
      # So the stripped one is opened `read_only` instead: SQLite refuses
      # every write on that handle and still runs `VACUUM INTO`, which
      # writes only the new file (plan 285, EXPORTRO; measured on SQLite
      # 3.53.3). Before, it was the one handle off the frame that could
      # write the notebook the frame is editing.
      def self.open_export_reader(request : ExportRequest) : Burl::Database
        stripped = request.purpose.export_stripped?
        Burl::Database.open_reader(request.db_path, query_only: !stripped, read_only: stripped)
      end

      # The work, off the frame: a read-only second handle on the notebook
      # (`Database.open_reader`), one snapshot for the three exports that
      # read many times (AC 3), and the stripped one's single `VACUUM INTO`.
      # A class method so it cannot reach an `App` ivar by accident.
      def self.export_off_frame(request : ExportRequest) : ExportOutcome
        name = File.basename(request.path)
        reader = nil
        begin
          reader = open_export_reader(request)
          narration = nil
          case request.purpose
          when .export_sql?      then reader.snapshot { reader.export_sql(request.path) }
          when .export_markdown? then reader.snapshot { reader.export_markdown(request.path) }
          when .export_html?
            reader.snapshot do
              reader.export_html(request.path, absolute: request.absolute, base_url: request.base_url)
            end
          when .export_stripped?
            report = reader.publish_stripped_snapshot_to(request.path)
            narration = Footer.stripped_export(name, attachments: report.attachments,
              named_bytes: report.raw_bytes, collapsed: report.collapsed, renamed: report.renamed,
              was_bytes: request.was_bytes, now_bytes: File.size(request.path))
          end
          ExportOutcome.new(name, nil, narration)
        rescue ex
          ExportOutcome.new(name, Footer.export_failed(name, ex.message), nil)
        ensure
          reader.try(&.close)
        end
      end

      # A write that ran on the frame, said in the save zone the way a
      # landed export is, and cleared by the same next save. Fork (plan
      # 412) is the caller: it writes a file like an export does, but
      # never queues, so it has no `ExportOutcome` to land.
      private def note_written!(note : String) : Nil
        @export_note = note
        @export_note_error = false
        @export_note_after = @tail_autosaver.last_saved_at
      end

      # On the frame, at the apply point.
      private def export_landed!(outcome : ExportOutcome) : Nil
        @export_running = nil
        if failure = outcome.failure
          @export_failed = failure
          @export_note = failure
          @export_note_error = true
        else
          @export_failed = nil
          @export_note = Footer.exported(outcome.name)
          @export_note_error = false
        end
        if narration = outcome.narration
          say_status!(narration)
        end
        @export_note_after = @tail_autosaver.last_saved_at
        if following = @export_queue.shift?
          launch_export!(following)
        else
          @export_failed = nil
          switch_after_exports!
        end
        # An export the queue started lets it land on (slice 5a).
        queue_action_landed!
      end

      # A notebook switch asked for while exports run, waiting for the
      # whole queue as a quit does (Paul, 2026-10-14). The last request
      # wins the switch. `#open_database!` and `#new_database!` ask
      # `#switch_waits_for_exports?` first, and `#save_as!` asks
      # `#save_as_waits_for_exports?`.
      record PendingSwitch, path : String, run : Proc(Nil)

      @switch_after_exports : PendingSwitch? = nil

      # Save As copies asked for while exports run. Kept apart from the
      # switch because a copy is a write the person asked for: it is
      # always written once the exports land, and only its switch can be
      # taken by a later Open or a quit (burl-3a's W3, the coordinator's
      # ruling). In the order asked.
      @copies_after_exports = [] of String

      # A switch held behind a refused guidance leave (GUIDEHELDSWITCH) is
      # waited for too: an Open asked once the box is left, before the
      # frame that resumes the hold, takes the held switch's place (the last
      # request wins) rather than switching at once, which wrote the held
      # Save As copy from the notebook it switched to.
      private def switch_waits_for_exports?(path : String, &run : -> Nil) : Bool
        return false unless exports_pending? || held_after_exports?
        @switch_after_exports = PendingSwitch.new(path, run)
        true
      end

      # Whether `path` is a Save As copy still waiting for exports to land.
      def queued_copy?(path : String) : Bool
        target = File.expand_path(path)
        @copies_after_exports.any? { |queued| File.expand_path(queued) == target }
      end

      private def save_as_waits_for_exports?(path : String) : Bool
        return false unless exports_pending? || held_after_exports?
        # The same path asked for twice in one wait is one request (W4):
        # queued again, its second write would fail "already exists" and
        # veto the switch to a copy that is there.
        @copies_after_exports << path unless queued_copy?(path)
        @switch_after_exports = PendingSwitch.new(path, -> { open_database!(path, outgoing_save_optional: true) })
        true
      end

      # Once the last export has landed: every waiting Save As copy is
      # written, then the waiting switch runs. A quit asked for meanwhile
      # takes the switch (the window is leaving), never a copy. A copy
      # whose switch went to something else says so in the footer, after
      # the switch, so the window it lands in carries it. A copy that
      # failed is a refusal, worded as the write it was, and its own
      # switch does not run: there is no file to open.
      #
      # The guidance box is left (or, at quit, written) BEFORE the copies,
      # so a copy carries guidance typed while it waited (plan 285,
      # GUIDEHIDESTRAND residual L2). The switch's own `#open_database!`
      # used to do that leave after the copies were taken, writing the text
      # into the file the window was about to leave. Only when a switch or
      # a copy is waiting: this runs whenever the export queue drains, and
      # an export alone must not close a box being typed in (burl-support
      # L2a). Under `waiting_for_lock`, as the copies are, so a lock held
      # for a moment is waited out by both rather than refusing one.
      #
      # **A leave still refused holds them** (plan 285, GUIDEHELDSWITCH;
      # burl-coordinator, the keep-until-left half). The copies are not
      # written and the switch does not run; both wait, as they were, until
      # the box is left, when `#resume_held_switch!` runs this again. Before,
      # the copies were written without the typed text and the switch met
      # the same refusal and was dropped. Saying in the footer that they
      # wait is GUIDEARRIVAL's, Paul's words, and is not here. At a quit the
      # box is written, never left, so nothing is held then.
      private def switch_after_exports! : Nil
        pending = @switch_after_exports
        @switch_after_exports = nil
        leaving = @quit_requested || @window_closed
        if @mode == Mode::EditGuidance && (pending || !@copies_after_exports.empty?)
          waiting_for_lock do
            leaving ? write_guidance!(at_quit: true) : guidance_editor_left?(arrival: true)
          end
          if !leaving && @mode == Mode::EditGuidance
            @switch_after_exports = pending
            return
          end
        end
        written = [] of String
        failed = [] of {String, String}
        while path = @copies_after_exports.shift?
          begin
            waiting_for_lock { write_copy_as!(path) }
            written << path
          rescue ex
            STDERR.puts "burl: could not save a copy as #{path}: #{ex.class}: #{ex.message}"
            failed << {path, ex.message || ex.class.name}
          end
        end
        switched_to = nil
        if pending && !leaving && failed.none? { |(copy, _)| copy == pending.path }
          switched_to = pending.path if switch_now!(pending)
        end
        written.each do |copy|
          say_status!(Footer.copy_saved(File.basename(copy))) unless copy == switched_to
        end
        failed.each { |(copy, message)| say_refusal!(Footer.copy_failed(File.basename(copy), message)) }
      end

      # Whether a switch or a copy is held behind a refused guidance leave:
      # waiting with no export left to land. A quit waits for it too
      # (`#leave_frame_loop?`), so a held copy is written, never dropped.
      def held_after_exports? : Bool
        return false if exports_pending?
        !@switch_after_exports.nil? || !@copies_after_exports.empty?
      end

      # Once a frame: what `#switch_after_exports!` held goes on when the box
      # has been left, or at a quit, which writes the box and the copies.
      private def resume_held_switch! : Nil
        return unless held_after_exports?
        return if @mode == Mode::EditGuidance && !(@quit_requested || @window_closed)
        switch_after_exports!
      end

      # The waiting switch itself; whether it happened.
      private def switch_now!(pending : PendingSwitch) : Bool
        pending.run.call
        # A failed export's note survives the switch it waited for (W2,
        # coordinator's ruling: Paul's P4 principle, a failure stays
        # visible until something replaces it). The switch's `#reset_to!`
        # moves `last_saved_at`, which `#export_save_text` reads as the
        # zone's next message; re-stamping it to the new file's keeps the
        # failure up until that file's own next save. A success's
        # "exported" is not carried.
        @export_note_after = @tail_autosaver.last_saved_at if @export_note_error
        true
      rescue ex
        STDERR.puts "burl: could not open #{pending.path}: #{ex.class}: #{ex.message}"
        say_refusal!(open_failure_text(pending.path, ex))
        false
      end

      # Whether an export is running or queued: `leave_frame_loop?` waits
      # on it (P3b).
      def exports_pending? : Bool
        !@export_running.nil? || !@export_queue.empty?
      end

      # The save zone's export text and whether it is drawn in the error
      # role, or nil to fall through to today's states. A running save's
      # "writing ..." is checked before this (S3-1's caption). The role is
      # the text's own, so a save that outranks a failure is never drawn
      # in the failure's ink.
      private def export_save_text : {String, Bool}?
        if running = @export_running
          name = File.basename(running.path)
          if @quit_requested || @window_closed
            return {Footer.export_finishing(name, @export_queue.size), false}
          end
          if @switch_after_exports
            return {Footer.export_finishing(name, @export_queue.size, then: "switching"), false}
          end
          return {Footer.exporting(name, @export_queue.size, @export_failed), !@export_failed.nil?}
        end
        note = @export_note || return nil
        # What the queue just landed is no new change (`#drain_queue!`): an
        # export that waited behind it still says how it ended (frame q2-4).
        if @body_autosaver.dirty? || (@tail_autosaver.dirty? && !@queue_armed_tail) ||
           @tail_autosaver.last_saved_at != @export_note_after
          @export_note = nil
          return nil
        end
        {note, @export_note_error}
      end
    end
  end
end

require "./app"
require "./crash_report"

module Burl
  module UI
    # **A notebook whose reads fail, kept open read only** (REVIEW 2026
    # item 2, L2; Paul's answer B, 2026-12-01).
    #
    # A `SQLite3::Exception` raised by a read -- a damaged page, or a
    # crafted file from elsewhere -- used to reach `at_exit`, which wrote
    # the crash report and ended the process: started from a launcher, the
    # window just vanished. Now a read that goes on failing marks the
    # notebook damaged (`Database#damage!`), the crash report is written
    # once as the record, and the window stays, showing what still reads.
    # The frame is l2-b-read-only.svg on the review, and its caption is
    # the spec:
    #
    # - the save zone reads `damaged - read only: <SQLite's message>`, in
    #   the error ink (`Footer.damaged`, `#footer_save_state`);
    # - the notebook is read only "as a held file is": an edit is ignored
    #   silently, because the backend refuses every write with a
    #   `DamagedRefused`, which is a `HeldElsewhereRefused`;
    # - each further read that fails says the same in the save zone: the
    #   first message is kept;
    # - a note that cannot be read shows an empty body
    #   (`#readable_body_blocks`).
    #
    # ## A failed read is a suspect first, because a healthy file can fail one
    #
    # Another writer's save truncates and appends the file behind SQLite's
    # back (ADR-0011), and a read inside that window raises `database disk
    # image is malformed` from a file that is fine a frame later. Paul's
    # notebook has MCP writers on it all day, so latching on the first
    # error would make his window read only for the rest of the session
    # (burl-coordinator, 2026-12-01). So the first failure only makes the
    # notebook a suspect, and it is latched on the torn-read path's own
    # rule (`App::TORN_READ_SECONDS_BEFORE_NOTICE`, #311): failures with no
    # clean frame between them, for two seconds of `#elapsed`. "A real save
    # costs a frame or two and must stay invisible."
    #
    # While suspect, every frame repaints and reads again, each read in a
    # fresh read transaction, so a clean frame is seen when it comes: the
    # pane that failed draws whole again, a body that could not be read is
    # loaded again (`#retry_unread_body!`), and the suspicion is dropped
    # by the next failure's check on the frame count.
    #
    # ## The error came from reading, so it comes again
    #
    # That was the review's caveat, and it is the design. Nothing here
    # tries to stop the reads: a pane that reads the broken part of the
    # file raises on every frame it is drawn. So the rescue is placed
    # where each pane is drawn (`#draw_kit_surface`), not around the whole
    # draw: the pane that raised is cut short, its draw modes are ended,
    # and the panes after it -- the footer that explains it among them --
    # draw as usual. Each frame is the same as the last, so the window
    # neither ends nor flickers. After the latch a raise only ends the
    # pane, with no second report.
    #
    # ## What is not damage
    #
    # burl's own refusals (`#loop_refusal?`) are answered where they always
    # were. SQLite's BUSY (5) and LOCKED (6) mean another process holds a
    # lock, not that the file is damaged, so "damaged" would be untrue
    # (burl-coordinator, 2026-12-01). The pane that could not read is cut
    # short as for damage and reads again next frame, and the save zone
    # counts `waiting N s` as it does for a held lock (plan 1967, L2
    # residual (a)). INTERRUPT (9) reaches the crash report. A read waits
    # out the connection's busy timeout before it is refused, so the window
    # is slow while this lasts.
    # `#detect_external_change!` keeps its own rescue, which retries the
    # reload every frame, and counts each failure that found the file
    # damaged (`DAMAGED_READ_CODES`) here too, so a reload that goes on
    # failing latches as any read does (Paul, REVIEW 2791 item 1).
    # Any frame with no failed read starts the two seconds again (item 2,
    # "A: Any clean frame, as today").
    @[Part("window")]
    class App
      NOT_DAMAGE_CODES = {5, 6, 9}

      # The codes that say another program holds the notebook: BUSY, LOCKED and
      # PROTOCOL, which SQLite's own retry inside a read ends in.
      BUSY_CODES = {5, 6, 15}

      # The codes that say a read found the file damaged: CORRUPT and NOTADB.
      # `#detect_external_change!`'s rescue counts only these, because it
      # covers writes too -- the write log's replay and the flush before
      # adopting -- and a disk that is full, read only or refusing (13, 8, 3,
      # 10, 14, 19) is not a damaged file (security-coordinator's review of
      # REVIEW 2791 item 1).
      DAMAGED_READ_CODES = {11, 26}

      # Is this notebook marked damaged? Read off the pool, so opening
      # another file leaves it behind (`Database#damaged`).
      def damaged? : Bool
        !@db.damaged.nil?
      end

      # When the current run of failed reads began, on `#elapsed`, and the
      # frame of the last one. A run is broken by a frame with none.
      @damage_suspect_since : Float64? = nil
      @damage_failed_frame = -1_000_000

      # Is a run of failed reads under way that has not yet been latched?
      def damage_suspect? : Bool
        !damaged? && !@damage_suspect_since.nil? && @damage_failed_frame >= @frame - 1
      end

      # When the current run of busy reads began, on `#elapsed`, and the
      # frame of the last one, as the damage run's pair above.
      @busy_read_since : Float64? = nil
      @busy_read_frame = -1_000_000

      # Was a read refused as busy this frame or the one before?
      def read_busy? : Bool
        !@busy_read_since.nil? && @busy_read_frame >= @frame - 1
      end

      def busy_read_seconds : Int32
        @busy_read_since.try { |since| (@elapsed - since).to_i } || 0
      end

      private def note_busy_read! : Nil
        @busy_read_since = @elapsed unless read_busy?
        @busy_read_frame = @frame
      end

      # Counts `ex` as a failed read and returns true, so the caller goes on
      # without it, or returns false for an error the caller re-raises. A
      # run of damaged reads that has lasted
      # `TORN_READ_SECONDS_BEFORE_NOTICE` latches; a busy one never does.
      def survive_damage?(ex : SQLite3::Exception) : Bool
        return false if loop_refusal?(ex)
        code = ex.code & 0xff
        if BUSY_CODES.includes?(code)
          note_busy_read!
          return true
        end
        return false if NOT_DAMAGE_CODES.includes?(code)
        return true if damaged?
        since = @damage_suspect_since
        since = @damage_suspect_since = @elapsed if since.nil? || @damage_failed_frame < @frame - 1
        @damage_failed_frame = @frame
        latch_damage!(ex) if @elapsed - since >= TORN_READ_SECONDS_BEFORE_NOTICE
        true
      end

      private def latch_damage!(ex : SQLite3::Exception) : Nil
        @db.damage!(ex.message || "SQLite error #{ex.code}")
        @damaged_frame = @frame
        context = begin
          crash_context
        rescue
          nil
        end
        CrashReport.write!(ex, context)
        @damage_reports += 1
      end

      # Crash reports written for damage, which is one per notebook. Counted
      # here because the reports cannot count themselves: a folder is named
      # to the second (`CrashReport.stamp`), so a report a frame would
      # overwrite one folder and still look like one.
      @damage_reports = 0
      getter damage_reports : Int32

      # The frame the notebook was marked damaged, so the next frame draws
      # the footer's new line rather than staying quiet. And
      # every frame while suspect, so an idle window still reads again.
      @damaged_frame = -1_000_000

      # Two frames past a busy read, so the frame that reads again draws and
      # so does the one whose footer no longer says it is waiting.
      private def damaged_repaint_hint? : Bool
        @frame - @damaged_frame < 2 || @frame - @busy_read_frame < 3 || damage_suspect?
      end

      # `#update`, for the frame loop: a read that fails is survived, and
      # one that goes on failing marks the notebook damaged, instead of
      # ending the window.
      def update_guarded : Nil
        recipe_start_shown_list!
        update
        retry_unread_body!
      rescue ex : SQLite3::Exception
        raise ex unless survive_damage?(ex)
      end

      # `#run_script`, for `ui.cr`'s scripted run, on `#update_guarded`'s
      # reason.
      def run_script_guarded(script : String) : Nil
        run_script(script)
      rescue ex : SQLite3::Exception
        raise ex unless survive_damage?(ex)
      end

      # Runs one pane's draw. A read inside it that fails ends that pane
      # only: its scissor and shader modes are ended, as `#draw_guarded`
      # does for a replaced file, and the frame goes on.
      private def survive_damaged_read(&) : Nil
        yield
      rescue ex : SQLite3::Exception
        raise ex unless survive_damage?(ex)
        reset_draw_modes!
      end

      # Set when the open note's text could not be read and the notebook
      # is not (yet) damaged, so the next frame reads it again.
      @body_unread = false

      # Text put into the empty stand-in for a text that could not be read.
      # Writing it would replace the note's text, and skipping it in silence
      # would report it saved, so the save fails and the text is kept as any
      # failed save keeps it. No gesture reaches this (`#editor_refused?`).
      class UnreadBodyTyped < Exception
        def initialize
          super("the note's text has not been read, so typed text is not written over it")
        end
      end

      # A note's text, or an empty body when the read fails (the frame's
      # caption: "a note that cannot be read shows an empty body"). A buffer
      # with unsaved text on the same note is kept instead, so the stand-in
      # never takes its place.
      private def readable_body_blocks(row, same_note : Bool) : {RaylibWidgets::TextEditor, Array(Burl::Blocks::Block)}
        @body_unread = false
        BodyBlocks.load(@notes, @body_note_id, row.try(&.item.body) || "")
      rescue ex : SQLite3::Exception
        raise ex unless survive_damage?(ex)
        return {@body_editor, @body_base} if same_note && @body_autosaver.dirty?
        @body_unread = !damaged?
        BodyBlocks.load(@notes, nil, "")
      end

      # Reads a body that failed again, once a frame, until it reads or
      # the notebook is latched. A torn read's note comes back whole.
      #
      # The flag is left to `#readable_body_blocks`, which clears it when the
      # text reads and sets it again when it does not, so a reload cut short
      # before it reaches the text is tried again on the next frame. Nothing
      # in `#reload_body_from_tree!` reads the notebook before the text
      # today; this keeps the retry from depending on that.
      private def retry_unread_body! : Nil
        return unless @body_unread
        return if @body_autosaver.dirty? && !@body_editor.text.empty?
        if damaged?
          @body_unread = false
        else
          reload_body_from_tree!
        end
      end
    end
  end
end

require "./app"
require "./footer"

module Burl
  module UI
    # **Closing with changes waiting, and the next open** (plan 2623 slice
    # 4; REVIEW 2684 item 2, frames q4-1 to q4-3, approved as drawn).
    #
    # Ctrl+Q, or the window's X, with changes waiting for the lock keeps
    # the window up while the drain runs, and the save zone says so at
    # once (q4-1). If they land, the window closes then. If the lock is
    # still held after `QUEUE_CLOSE_WAIT_SECONDS`, the zone says they are
    # kept for the next open (q4-2) for `QUEUE_CLOSE_KEPT_SECONDS`, then
    # the window closes, leaving them in the queue file. Ctrl+Q or X again
    # closes at once. The next open adds them on its first frame, before
    # that frame is drawn, and the file zone says so (q4-3); with the lock
    # held then too, it says so whenever they land.
    #
    # Every wait runs on `#elapsed`, the frame's clock.
    @[Part("window")]
    class App
      QUEUE_CLOSE_WAIT_SECONDS = 5.0
      QUEUE_CLOSE_KEPT_SECONDS = 2.0

      # **Every write to these ivars is in this file** (`checks.burl-seams`).
      #
      # When the close began to wait, on `#elapsed`'s clock, or nil.
      @queue_close_since : Float64? = nil
      # When the kept line went up, or nil.
      @queue_close_kept_since : Float64? = nil
      # How many changes the kept line names: those the next open adds.
      @queue_close_kept_count = 0
      # Ctrl+Q or X again: close now.
      @queue_close_now = false
      # Changes a close left for this open: how many, and the last entry's
      # `seq`, so the line goes up once they have all landed.
      @queue_last_time : {Int32, Int64}? = nil
      # The line saying they landed: how many, and the frame it went up.
      @queue_last_time_shown : {Int32, Int32}? = nil
      # The first landing after an open is not paced: nothing has been
      # drawn yet, so the whole queue lands before the first frame is.
      @queue_open_landing = false

      # From `#leave_frame_loop?`, once the rest of the quit is ready: may
      # the window leave, as far as the queue goes?
      private def queue_lets_close?(close_pressed : Bool) : Bool
        queue = @write_queue
        since = @queue_close_since
        unless queue && queue.waiting?
          queue_close_traced!(landed: true) if since
          return true
        end
        unless since
          @queue_close_since = elapsed
          look_up_queue_holder_now!
          return false
        end
        @queue_close_now = true if close_pressed
        return queue_close_traced!(landed: false) if @queue_close_now
        if kept = @queue_close_kept_since
          return false if elapsed - kept < QUEUE_CLOSE_KEPT_SECONDS
          return queue_close_traced!(landed: false)
        end
        if elapsed - since >= QUEUE_CLOSE_WAIT_SECONDS
          # Only actions wait: none will be added, and the next open names them.
          return queue_close_traced!(landed: false) if queue.edits_waiting == 0
          @queue_close_kept_since = elapsed
          @queue_close_kept_count = queue.edits_waiting
        end
        false
      end

      # From the "quit" action: Ctrl+Q again, while the close waits.
      private def queue_quit_again! : Nil
        @queue_close_now = true if @queue_close_since
      end

      # The wait, reported once, as the window leaves (Work guidance: the
      # 5 s and the 2 s are hand-set). Answers true: the window leaves.
      private def queue_close_traced!(landed : Bool) : Bool
        since = @queue_close_since || return true
        Burl::Trace.tracer.span("burl.ui.queue_close") do |span|
          span.attributes["burl.queue.close.waited_ms"] = (elapsed - since) * 1000.0
          span.attributes["burl.queue.close.landed"] = landed
          span.attributes["burl.queue.close.kept"] = landed ? 0 : (@write_queue.try(&.changes_waiting) || 0)
          span.attributes["burl.queue.close.second_key"] = @queue_close_now
        end
        true
      end

      # The save zone while the close waits (q4-1, q4-2), or nil.
      private def queue_close_line : String?
        return nil unless @queue_close_since
        if @queue_close_kept_since
          return Footer.queue_kept(@queue_close_kept_count, File.basename(Burl::WriteQueue.path_for(@db.path)), File.basename(@db.path))
        end
        count = @write_queue.try(&.changes_waiting) || 0
        return nil if count == 0
        Footer.queue_closing(count, @queue_holder)
      end

      # From `#attach_queue!`: what a close, a crash or a kill left.
      private def queue_opened!(queue : Burl::WriteQueue?) : Nil
        @queue_last_time = nil
        @queue_last_time_shown = nil
        @queue_open_landing = false
        return unless queue && queue.waiting?
        @queue_last_time = {queue.edits_waiting, queue.last_seq}
        @queue_open_landing = true
      end

      # The last entry a close left, until they have all landed: an action up
      # to it does not run, however many tries the lock refuses, and one
      # clicked since does. 0 for none.
      private def queue_left_through : Int64
        @queue_last_time.try(&.[1]) || 0_i64
      end

      # From `#run_queued_import!`, whose rebuild attached the same queue
      # again: what waits there is from now, not from last time, so its
      # actions run and no line says it was left.
      private def queue_goes_on! : Nil
        queue_opened!(nil)
      end

      # One landing's budget: the frame's, but unpaced for the first after
      # an open. Asked once per landing, so it counts that one.
      private def queue_landing_budget : Time::Span
        return @queue_frame_budget unless @queue_open_landing
        @queue_open_landing = false
        1.hour
      end

      # From `#drain_queue!`, after a landing: once the changes from last
      # time have all landed, the file zone says so. Actions were not added,
      # and the save zone names them.
      private def queue_last_time_landed!(queue : Burl::WriteQueue) : Nil
        last = @queue_last_time || return
        return if queue.waiting? && queue.mark < last[1]
        @queue_last_time = nil
        @queue_last_time_shown = {last[0], @frame} if last[0] > 0
      end

      # The file zone's line (q4-3), for as long as the zone's other
      # passing lines last.
      private def queue_last_time_text : String?
        shown = @queue_last_time_shown || return nil
        return nil if @frame - shown[1] >= LINK_STATUS_FRAMES
        Footer.queue_from_last_time(File.basename(@db.path), shown[0])
      end

      # For `#repaint_hint?`: the close's lines change on the clock, not
      # on input, and so does the line after an open.
      private def queue_close_repaint_hint? : Bool
        !@queue_close_since.nil? || !queue_last_time_text.nil?
      end
    end
  end
end

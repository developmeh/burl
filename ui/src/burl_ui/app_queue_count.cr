require "./app"
require "./footer"

module Burl
  module UI
    # **The footer's count while changes wait for the lock, and who holds
    # it** (plan 2623 slice 3; REVIEW 2684 item 1, frames q2-1 to q2-4,
    # approved as drawn on 2026-12-19).
    #
    # For 2 s after the first change starts waiting, the save zone reads as
    # for any edit (q2-1): most waits end inside that. From then it reads
    # "2 changes waiting for burl-mcp" (q2-2), or "another program" when
    # burl cannot name the holder (q2-3), and the line goes when the last
    # change lands (q2-4). The count is of changes, not queue entries
    # (`Burl::WriteQueue#changes_waiting`), and the name is read from the
    # lock list on the probe's cadence, not every frame
    # (`Burl::LockHolder`).
    @[Part("window")]
    class App
      # How long changes wait before the footer counts them (frame q2-1).
      QUEUE_COUNT_AFTER_SECONDS = 2.0

      # **Every write to these ivars is in this file** (`checks.burl-seams`).
      #
      # When the changes waiting now started to, on `#elapsed`'s clock, or
      # nil while nothing waits.
      @queue_waiting_since : Float64? = nil
      # Who held the lock at the last look, nil for another program.
      @queue_holder : String? = nil
      # When to look again.
      @queue_holder_at : Float64 = 0.0
      # How the window asks who holds the lock: `Burl::LockHolder.name_of`,
      # but for a spec, whose holder is a connection in its own process.
      @queue_holder_lookup : Proc(String, String?) = ->(path : String) { Burl::LockHolder.name_of(path) }
      # One frame's landing budget: `QUEUE_FRAME_BUDGET`, but for a spec
      # that asks what a landing does rather than how it is paced, which
      # must not depend on how loaded the machine running it is.
      @queue_frame_budget : Time::Span = QUEUE_FRAME_BUDGET

      # From `#drain_queue!`, every frame, before anything it may skip:
      # starts and stops the wait's clock, and past 2 s looks up the
      # holder once a probe.
      private def watch_queue_wait!(queue : Burl::WriteQueue?) : Nil
        unless queue.try(&.waiting?)
          @queue_waiting_since = nil
          @queue_holder = nil
          return
        end
        since = @queue_waiting_since ||= elapsed
        return if elapsed - since < QUEUE_COUNT_AFTER_SECONDS || elapsed < @queue_holder_at
        @queue_holder_at = elapsed + HELD_PROBE_SECONDS
        @queue_holder = @queue_holder_lookup.call(@db.path)
      end

      # From `#queue_lets_close?`: the close names the holder at once, not
      # after 2 s (frame q4-1).
      private def look_up_queue_holder_now! : Nil
        @queue_holder_at = elapsed + HELD_PROBE_SECONDS
        @queue_holder = @queue_holder_lookup.call(@db.path)
      end

      # From `#attach_queue!`: the count describes the notebook being closed.
      private def reset_queue_wait! : Nil
        @queue_waiting_since = nil
        @queue_holder = nil
        @queue_holder_at = 0.0
      end

      # A change went to the queue: the wait's clock starts now, if it is
      # not running already.
      private def queue_wait_started! : Nil
        @queue_waiting_since ||= elapsed
      end

      # One landing, under the drain's decision span (Work guidance: a tool
      # that decides reports its decisions). The 2 s before the count, the
      # 8 ms budget and the 0.25 s probe are hand-set, so each drain says
      # what they were set against: how much waited and for how long,
      # whether the count was showing, who held the lock at the last look,
      # how many changes landed, how many were set aside, how many moves
      # were not made (REVIEW 2768), and how long
      # the landing took. A drain the lock still refuses ends the span with
      # `WriteRefused` as its error.
      private def queue_land_traced!(queue : Burl::WriteQueue, keep : Burl::WriteQueue::Keeper) : Burl::WriteQueue::Landed
        Burl::Trace.tracer.span("burl.ui.queue_drain") do |span|
          waited = @queue_waiting_since.try { |since| elapsed - since } || 0.0
          span.attributes["burl.queue.entries"] = queue.waiting_entries
          before = queue.changes_waiting
          span.attributes["burl.queue.changes"] = before
          span.attributes["burl.queue.waited_s"] = waited
          span.attributes["burl.queue.count_shown"] = waited >= QUEUE_COUNT_AFTER_SECONDS
          span.attributes["burl.queue.holder"] = @queue_holder || "another program"
          span.attributes["burl.queue.count_after_s"] = QUEUE_COUNT_AFTER_SECONDS
          # The first landing after an open is unpaced (slice 4): said, so a
          # large queue from last time reads as that, not as a slow start.
          unpaced = @queue_open_landing
          budget = queue_landing_budget
          span.attributes["burl.queue.unpaced"] = unpaced
          span.attributes["burl.queue.budget_ms"] = budget.total_milliseconds
          span.attributes["burl.queue.probe_s"] = HELD_PROBE_SECONDS
          started = Time.instant
          result = Burl::WriteTransaction.with_busy_timeout(0) do
            # No action a close left runs (slice 5a).
            queue.land!(@notes, keep, started + budget, skip_through: queue_left_through)
          end
          # Changes, as the footer counts them: those that left the queue,
          # less those set aside and the moves not made. `Landed#landed` is entries applied, which
          # undercounts a note's typing over several saves.
          aside = result.set_aside.compact_map { |line| Burl::WriteQueue.change_key(line) }.uniq!.size
          not_moved = result.not_moved.size
          span.attributes["burl.queue.landed"] = Math.max(before - queue.changes_waiting - aside - not_moved, 0)
          span.attributes["burl.queue.set_aside"] = aside
          span.attributes["burl.queue.not_moved"] = not_moved
          span.attributes["burl.queue.entries_landed"] = result.landed
          span.attributes["burl.queue.emptied"] = result.emptied
          span.attributes["burl.queue.land_ms"] = (Time.instant - started).total_milliseconds
          result
        end
      end

      # The save zone's count, or nil before 2 s and once nothing waits.
      def queue_count_line : String?
        since = @queue_waiting_since || return
        count = @write_queue.try(&.changes_waiting) || 0
        return if count == 0
        return Footer.waiting_for_recipe(count) if @write_queue.try(&.held?)
        return if elapsed - since < QUEUE_COUNT_AFTER_SECONDS
        Footer.changes_waiting(count, @queue_holder)
      end
    end
  end
end

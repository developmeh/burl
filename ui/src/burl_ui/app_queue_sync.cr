require "./app"
require "./jobs"

module Burl
  module UI
    # **The window syncs its queue file to disk off the frame** (ADR-0074,
    # "Written append-only, and synced off the frame"; plan 2623).
    #
    # Once a frame, a queue with something appended since the last sync
    # hands over a file of its own (`Burl::WriteQueue#take_sync`), and a
    # job runs the `fsync` on a context of its own, where no long job is
    # ahead of it (`Jobs::SYNC_CONTEXT`), so a crash of the machine
    # loses at most the last frame or so of changes. One sync at a time:
    # while one runs, appends wait for the next. Letting go of the queue
    # syncs once more: on a job when the window goes on to another
    # notebook, and at once when it closes, with nothing more to draw.
    @[Part("window")]
    class App
      QUEUE_SYNC_JOB = Jobs::SYNC

      # **Every write to this ivar is in this file** (`checks.burl-seams`).
      #
      # How a sync runs: `Burl::WriteQueue.fsync!`, but for a spec that
      # counts them.
      @queue_fsync : Proc(IO::FileDescriptor, Nil) = ->(file : IO::FileDescriptor) { Burl::WriteQueue.fsync!(file) }

      # From `#drain_queue!`, every frame, before anything it may skip:
      # the lock does not stop a sync, which touches only the queue file.
      private def sync_queue_off_frame!(queue : Burl::WriteQueue) : Nil
        return if @jobs.busy?(QUEUE_SYNC_JOB)
        queue.take_sync.try { |file| submit_queue_sync(file) }
      end

      # From `#detach_queue!`: anything appended since the last sync, or
      # everything while a job may still be syncing an earlier take.
      private def sync_queue_on_detach!(queue : Burl::WriteQueue, now : Bool) : Nil
        file = queue.take_sync(force: @jobs.busy?(QUEUE_SYNC_JOB)) || return
        now ? @queue_fsync.call(file) : submit_queue_sync(file)
      end

      private def submit_queue_sync(file : File) : Nil
        fsync = @queue_fsync
        @jobs.submit(QUEUE_SYNC_JOB) do
          fsync.call(file)
          -> { }
        end
      end
    end
  end
end

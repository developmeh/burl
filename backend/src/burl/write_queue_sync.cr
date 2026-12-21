module Burl
  class WriteQueue
    # **The queue file is synced to disk off the frame** (ADR-0074,
    # "Written append-only, and synced off the frame").
    #
    # An append is one `write(2)` into the page cache: a crash of burl
    # alone loses nothing, a crash of the machine can. The `fsync` that
    # closes that gap costs milliseconds, so it does not run on the frame.
    # The window asks `#take_sync` once a frame, and hands what it gets to
    # a job that calls `.fsync!`; at close, with nothing more to draw, it
    # runs it at once.
    #
    # What crosses to the job is a file of its own, opened on the queue
    # file's path, never the queue's handle: the window may let go of that
    # handle (`#release`) before the job runs, and an `fsync` on any open
    # file of an inode flushes that inode.

    # Something was appended since the last `#take_sync`.
    @unsynced = false

    # A file to sync, opened on the queue file, when something was
    # appended since the last one was handed out, or always with `force`
    # (at close); nil when there is nothing to sync, or no file. The
    # caller owns it: `.fsync!` syncs and closes it.
    def take_sync(force : Bool = false) : File?
      return nil unless @unsynced || force
      return nil unless @file
      @unsynced = false
      File.open(@path, "r")
    rescue File::NotFoundError
      # Emptied and deleted since: nothing left to sync.
      nil
    end

    # Syncs `file` to disk and closes it. Off the frame, on a job.
    def self.fsync!(file : IO::FileDescriptor) : Nil
      file.fsync
    ensure
      file.close
    end
  end
end

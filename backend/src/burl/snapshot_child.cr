module Burl
  # Takes a snapshot of a notebook in another process, so the process that
  # asked keeps drawing while it runs (plan 411, SENDSNAPSHOT).
  #
  # burl-ui's Send ran `Database#publish_snapshot_to` in a fiber on the
  # frame's one thread, and `VACUUM INTO` is one C call with no yield in
  # it, so the window stopped for all of it. Measured 2026-12-08: on a
  # 393 MB copy of this repo's burl.burl the frame stopped 715.8 ms in
  # process and 16.0 ms (one tick) with a child; on the desk's 331 MB
  # synthetic notebook, medians of 3, 1663 ms against 21 ms. The child
  # costs about half a second more in wall time, all of it off the frame.
  #
  # The child is `burl-backend snapshot SRC DST`, as `Fork::Child` runs
  # `burl-backend fork`: `Process.run` waits through the scheduler. It
  # opens the notebook read-only and sees every committed write, the
  # uncheckpointed ones included (measured 2026-11-24), so Send commits
  # what is on screen first (Paul, REVIEW 1797) and the child takes it.
  module SnapshotChild
    # The child could not be started. The caller snapshots in its own
    # process instead, so a missing `burl-backend` costs the freeze and
    # not the send.
    class Unavailable < Exception
    end

    # The child ran and said no, with its own sentence.
    class Refused < Exception
    end

    # Writes the snapshot of `path` to `destination` in a child process.
    def self.write!(exe : String, path : String, destination : String) : Nil
      error = IO::Memory.new
      status = begin
        Process.run(exe, ["snapshot", path, destination], output: Process::Redirect::Close, error: error)
      rescue ex : File::Error | IO::Error
        raise Unavailable.new("#{exe} could not be started: #{ex.message}")
      end
      return if status.success?
      raise Refused.new(Fork::Child.sentence(error.to_s) || "the snapshot could not be written")
    end
  end
end

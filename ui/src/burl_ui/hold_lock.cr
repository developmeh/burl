require "burl-backend/burl"

module Burl
  module UI
    # Hold the file's write lock from outside the app, for a render
    # scenario (Open 360, note 257's R1c and R2).
    #
    # ## Why this has to exist
    #
    # The state R1c draws only happens while *another* connection holds
    # the lock, and the render harness has no second process to hold one:
    # it launches one binary and photographs it. So this is that second
    # party, in the same process -- a raw SQLite connection that takes
    # `BEGIN IMMEDIATE` before the app opens the file and gives it back at
    # a named frame. SQLite enforces its locks between connections in one
    # process exactly as between two, so what the app meets is the real
    # lock, not a flag: `Database.open_or_hold` and the probe behind
    # `#upgrade_if_free!` see `SQLITE_BUSY` from SQLite itself.
    #
    # It is modelled on `ExternalWrite` (#543): an environment variable,
    # a `frame:<n>` grammar, and a tick in `ui.cr`'s loop before
    # `app.update`, so the frame it names is the frame it acts on.
    #
    #   BURL_UI_HOLD_LOCK=frame:3   held from before the open until frame 3
    #   BURL_UI_HOLD_LOCK=never     held until the process exits
    #
    # **A malformed value raises** rather than being ignored the way
    # `ExternalWrite` ignores one. A lock hook that quietly did nothing
    # would photograph an ordinary writable window under a scenario named
    # for a held one, and its rules are the only thing that could notice.
    class HoldLock
      ENV_VAR = "BURL_UI_HOLD_LOCK"

      getter release_frame : Int32?
      @handle : LibSQLite3::SQLite3? = nil

      def self.from_env : HoldLock?
        spec = ENV[ENV_VAR]?.presence
        return nil unless spec
        return new(nil) if spec == "never"
        point, _, at = spec.partition(':')
        frame = at.to_i? if point == "frame"
        raise ArgumentError.new("#{ENV_VAR} is #{spec.inspect}: expected frame:<n> or never") unless frame
        new(frame)
      end

      def initialize(@release_frame : Int32?)
      end

      # Takes the lock on `path`. Raises if it cannot: a hook that failed to
      # hold would photograph the wrong state, for the reason above.
      def hold!(path : String) : Nil
        rc = LibSQLite3.open_v2(path, out handle, SQLite3::Flag::READWRITE, nil)
        raise SQLite3::Exception.new(handle) unless rc == 0
        @handle = handle
        rc = LibSQLite3.exec(handle, "BEGIN IMMEDIATE", nil, nil, nil)
        raise SQLite3::Exception.new(handle) unless rc == 0
      end

      # From the frame loop: give the lock back once `frame` reaches the
      # named one.
      def tick(frame : Int32) : Nil
        return unless (at = @release_frame) && frame >= at
        release!
      end

      # Idempotent, and called on the way out as well, so a `never` hold
      # is let go before the app's own close.
      def release! : Nil
        return unless handle = @handle
        @handle = nil
        LibSQLite3.exec(handle, "ROLLBACK", nil, nil, nil)
        LibSQLite3.close_v2(handle)
      end
    end
  end
end

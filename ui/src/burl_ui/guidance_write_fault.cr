require "burl-backend/burl"

module Burl
  module UI
    # A test hook for note 203's failure state: what `Guidance#set` raises
    # when the file is busy, on demand. Armed only by the `BURL_UI_SCRIPT`
    # step `guidance-write-fails` (a render scenario, never a person), and
    # injected the way `backend/spec/guidance_touch_window_spec.cr` does --
    # a `Merkle` whose rehash raises -- so the write rolls back inside
    # `Guidance`'s one window exactly as a real busy lock would.
    #
    # A `SQLite3::Exception` with SQLite's BUSY code, because that is the
    # type `App#write_guidance!` rescues by name, and by name on purpose:
    # a bare `rescue` there would also swallow a bug.
    class GuidanceWriteFault < SQLite3::Exception
      BUSY = 5

      def initialize
        @message = "database is locked (injected by the guidance-write-fails script step)"
        @code = BUSY
      end
    end

    class GuidanceWriteFaultMerkle < Burl::Merkle
      def touch!(note_id : Int64?) : String
        raise GuidanceWriteFault.new
      end
    end
  end
end

require "json"

module Burl
  module Router
    # The shapes the control socket answers with that a client reads (plan 1629,
    # ROUTER-3 and ROUTER-5). Here, apart from `service.cr`, because the router
    # window and `router/accept.cr` read them and may not require the service
    # (ADR-0058, `router_require_spec.cr`): the service writes these shapes and
    # a client reads them, and the two share this one definition.
    # A pair request waiting in a notebook, and what a caller needs to
    # answer it: `notebook_id` and `asker` are what home's half signs, and
    # `home` is the root the service reads for that file, so the caller
    # can tell it holds the right key before it signs. `home` is nil when
    # the service reads no identity for the file.
    struct Pending
      include JSON::Serializable

      getter notebook : String
      getter path : String
      getter notebook_id : String?
      getter id : String
      getter asker : String
      getter asker_name : String
      getter address : String
      getter home : String?
      getter seconds_left : Int32

      def initialize(@notebook : String, @path : String, @notebook_id : String?, @id : String, @asker : String,
                     @asker_name : String, @address : String, @home : String?, @seconds_left : Int32)
      end
    end

    # One key linked in a notebook, as the window's page lists it (`links`):
    # its fingerprint and name, whether the notebook's Stop list stops it, and
    # when this service last saw it sign in (Unix seconds), nil if it has not
    # since it started.
    struct LinkRow
      include JSON::Serializable

      getter fingerprint : String
      getter name : String
      getter stopped : Bool
      @[JSON::Field(emit_null: true)]
      getter last_synced : Int64?

      def initialize(@fingerprint : String, @name : String, @stopped : Bool, @last_synced : Int64? = nil)
      end
    end

    # What the window's Receiving section reads about one notebook (plan 1702): whether a phone's changes
    # come back into it, how many changes wait in it for the person to decide in burl, and how many forks
    # it holds for a phone.
    struct Receiving
      include JSON::Serializable

      getter receive : Bool
      getter waiting : Int32
      getter forks : Int32

      def initialize(@receive : Bool, @waiting : Int32, @forks : Int32)
      end
    end

    # One fork a notebook holds for a phone, as the Held forks page lists it: which note it was of (quoted, as
    # `Fork.note_of` says it), when it was served, when it drained back (nil: not yet), and what forgetting it
    # frees.
    struct HeldFork
      include JSON::Serializable

      getter copy_id : String
      getter note : String?
      getter created_at : String
      @[JSON::Field(emit_null: true)]
      getter consumed_at : String?
      getter bytes : Int64

      def initialize(@copy_id : String, @note : String?, @created_at : String, @consumed_at : String?, @bytes : Int64)
      end
    end
  end
end

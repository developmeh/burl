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

    # Whether one notebook's code is showing (plan 2583, PF1), as `code-state`,
    # `show-code` and `hide-code` answer: the code, the seconds until it
    # changes and the seconds it goes on showing, all nil when none shows,
    # and the root the service reads as home for the file, whose words a
    # window shows beside the code (nil when it reads none).
    struct CodeState
      include JSON::Serializable

      getter showing : Bool
      @[JSON::Field(emit_null: true)]
      getter code : String?
      @[JSON::Field(emit_null: true)]
      getter seconds_left : Int32?
      @[JSON::Field(emit_null: true)]
      getter showing_left : Int32?
      @[JSON::Field(emit_null: true)]
      getter home : String?
      # Which phone asked for the code that shows, and when, as one sentence.
      getter asked : String?

      def initialize(@showing : Bool, @code : String?, @seconds_left : Int32?, @showing_left : Int32?, @home : String?,
                     @asked : String? = nil)
      end
    end

    # What a caller needs to sign home's root's statement for this
    # computer's host key for one notebook (plan 2622, HK5), as
    # `statement-ask` answers: the root the service reads for the file (nil
    # when it reads none), the v2 fingerprint of the key pair it serves
    # with, whether that notebook already serves a statement by that root
    # for that key, and when the one stored for that root was made (nil when
    # none is stored), which a new one must be later than.
    struct StatementAsk
      include JSON::Serializable

      @[JSON::Field(emit_null: true)]
      getter root : String?
      getter host : String
      getter held : Bool
      @[JSON::Field(emit_null: true)]
      getter after : Int64?

      def initialize(@root : String?, @host : String, @held : Bool, @after : Int64?)
      end
    end

    # A browser's sign-in waiting for Allow in one notebook (plan 2583, PF4),
    # as `sign-in-requests` lists it: the words its page shows, where it
    # came from, and the seconds before it expires.
    struct SignInRequest
      include JSON::Serializable

      getter notebook : String
      getter id : String
      getter address : String
      getter words : String
      getter seconds_left : Int32

      def initialize(@notebook : String, @id : String, @address : String, @words : String, @seconds_left : Int32)
      end
    end

    # One line of what was done with a notebook's code (`code-uses`): what, by
    # its name in `Serve::CodeUses::Kind`, from which address, how often, and
    # when last (Unix seconds). `id` and `count` say which line a person
    # answered.
    struct CodeUseRow
      include JSON::Serializable

      getter id : Int64
      getter kind : String
      getter address : String
      getter count : Int32
      getter at : Int64

      def initialize(@id : Int64, @kind : String, @address : String, @count : Int32, @at : Int64)
      end
    end

    # What `code-uses` answers: the lines to draw, how many are left out and
    # how many of those fetched or sent something, and what End access would
    # end now: a code that shows, and this many browsers' sign-ins, links not
    # fetched yet, requests still being answered and pairing requests that wait
    # for Allow. `links` and `sending` are nil from a service that does not say.
    struct CodeUseList
      include JSON::Serializable

      getter lines : Array(CodeUseRow)
      getter more : Int32
      getter more_moved : Int32
      getter showing : Bool
      getter browsers : Int32
      getter links : Int32?
      getter sending : Int32?
      getter requests : Int32 = 0

      def initialize(@lines : Array(CodeUseRow) = [] of CodeUseRow, @more : Int32 = 0, @more_moved : Int32 = 0,
                     @showing : Bool = false, @browsers : Int32 = 0, @links : Int32? = nil, @sending : Int32? = nil,
                     @requests : Int32 = 0)
      end
    end

    # A browser signed in to one notebook, as `sign-ins` lists it: when it
    # was allowed and when it last read (Unix seconds; nil if it has not).
    struct SignInRow
      include JSON::Serializable

      getter id : String
      getter address : String
      getter allowed_at : Int64
      @[JSON::Field(emit_null: true)]
      getter seen_at : Int64?

      def initialize(@id : String, @address : String, @allowed_at : Int64, @seen_at : Int64?)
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
      # When its phone last asked for a code, if this service has seen it ask.
      getter asked_code : Int64?

      def initialize(@fingerprint : String, @name : String, @stopped : Bool, @last_synced : Int64? = nil, @asked_code : Int64? = nil)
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
    # frees (nil: asked for without the sizes, which take long on a large notebook).
    struct HeldFork
      include JSON::Serializable

      getter copy_id : String
      getter note : String?
      getter created_at : String
      @[JSON::Field(emit_null: true)]
      getter consumed_at : String?
      @[JSON::Field(emit_null: true)]
      getter bytes : Int64?

      def initialize(@copy_id : String, @note : String?, @created_at : String, @consumed_at : String?, @bytes : Int64?)
      end
    end
  end
end

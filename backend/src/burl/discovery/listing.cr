module Burl
  module Discovery
    # What the Serve panel's "On this network" list draws, and nothing it
    # has to work out for itself (plan 411, slice D1-1; frames: D1a
    # Revision 1). It holds no socket and requires nothing, so a golden can
    # draw any state from a `FakeListing` and the UI never needs a network
    # to be tested. `Lister` is the live implementation.
    module Listing
      # One look lasts this long. The frame's "Looking..." bar runs for it,
      # and "Look again" is greyed until it ends (frame 03a).
      LOOK = 3.seconds

      # The panel re-asks this often while it stays open (frame 03a).
      REASK = 15.seconds

      # A row is "not answering" after this many looks in a row with no
      # answer (frame 06).
      MISSES_BEFORE_QUIET = 2

      # Where a row was found. A host found both ways is one row with both
      # tags (frame 05).
      @[Flags]
      enum Sources
        Lan
        Recent
      end

      # What the LAN half of the last look concluded. The empty reasons are
      # checked in this order and only one shows: no route, then filtered,
      # then nothing serving (frame 03b). Rows from recent hosts can sit
      # under any of them, which is how frame 05 lists hosts over WiFiman
      # beneath "no multicast route".
      enum State
        # The first look has not ended. Rows may already be listed.
        Looking
        # This machine has no route to 224.0.0.251, so no question was
        # sent (frame 03c, left).
        NoRoute
        # The question was sent and this machine did not hear its own
        # copy, so inbound mDNS is filtered here: usually a firewall
        # dropping UDP 5353 (frame 03b). It says the effect, not the cause.
        Filtered
        # This machine heard its own question and nobody answered it, and
        # no recent host answered either (frame 03c, right).
        Nothing
        # This machine heard its own question and at least one row is
        # listed.
        Listed
      end

      struct Row
        # The advertised name for a LAN row; for a recent-only row, the
        # name the host had at the last pull from it (frame 05).
        getter name : String
        # The machine's hostname, as it advertised it or as it was pulled
        # from. Not used to connect: `address` is.
        getter host : String
        getter address : String
        getter port : UInt16
        getter sources : Sources
        # `SHA256:` and 43 characters, or nil when the advert carried none
        # and nothing is pinned for the host.
        getter fingerprint : String?
        # The host's new key, `v2:` and 43 characters: the one its advert
        # carried, or the one kept for a recent host. Nil for a host known
        # only by its old key.
        getter new_fingerprint : String?
        # When this host last answered a look; nil if it never has during
        # this listing's life.
        getter last_answered : Time?
        # Looks in a row it has not answered.
        getter misses : Int32
        # For a row whose name came from `recent_hosts`, when that name was
        # recorded ("name from last pull, 2 days ago", frame 05); nil for a
        # name heard live on the LAN.
        getter name_recorded_at : Time?
        # Where on the port the notebook answers, `/n/recipes/` for one a
        # router serves (plan 1629), "" for a host that owns the port.
        getter path : String
        # Whether the advert says it is showing a code to add a person
        # (`Advert#pairing?`): the person picker marks it "code on".
        getter? pairing : Bool
        # The `address:port` the row was at before it moved here, or nil
        # for a row that has not moved while the panel was open. A row moves
        # only once its old address has stopped answering (REVIEW 2582).
        getter moved_from : String?
        # For a computer this notebook syncs with, when it was last paired or synced
        # (plan 411, SLICE SERVELAST). Its row is listed before anything
        # answers.
        getter synced_at : Time?
        # True for such a row until it answers or the first look ends.
        getter? asking : Bool
        # The whole address the row's click fills, when it is the one
        # recorded for that computer; nil builds it from the row's parts.
        getter url : String?

        def initialize(@name : String, @host : String, @address : String,
                       @port : UInt16, @sources : Sources,
                       @fingerprint : String? = nil,
                       @last_answered : Time? = nil, @misses : Int32 = 0,
                       @name_recorded_at : Time? = nil, @path : String = "", @pairing : Bool = false,
                       @moved_from : String? = nil,
                       @new_fingerprint : String? = nil, @synced_at : Time? = nil,
                       @asking : Bool = false, @url : String? = nil)
        end

        # The fingerprint this row shows and a click on it expects: the
        # new key's when the row has one, else the old key's.
        def shown_fingerprint : String?
          @new_fingerprint || @fingerprint
        end

        # What the Pull field is filled with when the row is clicked.
        def base_url : String
          @url || "http://#{@address}:#{@port}#{@path}"
        end

        # The `(ab12)` after the name: the first four characters after
        # the prefix of the fingerprint the row shows, which is also the
        # start of the fingerprint Pull later shows as pinned (frame 04).
        def suffix : String?
          Listing.suffix(shown_fingerprint)
        end

        def answering? : Bool
          @misses < MISSES_BEFORE_QUIET
        end

        # Whether the list says "not answering". A remembered computer that
        # has never answered says so after one look, though its row moves no
        # sooner than any other (`#answering?`).
        def silent? : Bool
          return true unless answering?
          !@synced_at.nil? && !@asking && @last_answered.nil? && @misses > 0
        end
      end

      # Everything one frame of the list needs, taken at one moment. A
      # snapshot never changes; the listing hands out a new one.
      struct Snapshot
        getter state : State
        getter rows : Array(Row)
        # How many recent hosts the last look tried by address (frame 03b:
        # "2 recent hosts tried").
        getter recent_tried : Int32
        # How far through the current look, 0.0 to 1.0, or nil when no
        # look is running. Drives the bar and greys "Look again".
        getter look_progress : Float64?
        # When the last look ended; nil until the first one has ("looked
        # 3 s ago", frames 03b-08).
        getter looked_at : Time?
        # When this snapshot was built. Every relative time the list draws
        # is computed against it rather than against the clock, so a golden
        # drawn from a fake reads the same on every run. It has no default,
        # so a snapshot that forgets it does not compile.
        getter taken_at : Time

        def initialize(@state : State, @rows : Array(Row) = [] of Row,
                       @recent_tried : Int32 = 0,
                       @look_progress : Float64? = nil,
                       @looked_at : Time? = nil,
                       *, @taken_at : Time)
        end

        def looking? : Bool
          !@look_progress.nil?
        end
      end

      def self.suffix(fingerprint : String?) : String?
        return nil unless fingerprint
        body = fingerprint.starts_with?("v2:") ? fingerprint.lchop("v2:") : fingerprint.lchop("SHA256:")
        body.size >= 4 ? body[0, 4] : nil
      end

      # What the panel holds. The panel calls `#snapshot` every frame,
      # `#look_again` only when "Look again" is pressed, and `#close` when
      # it closes: a LAN row leaves then, and the sockets with it (frame
      # 06). The source re-asks every `REASK` on its own while it is open,
      # so the panel keeps no timer.
      abstract class Source
        abstract def snapshot : Snapshot
        abstract def look_again : Nil
        abstract def close : Nil
      end
    end

    # A listing that shows whatever it is told to, for goldens and for UI
    # specs. `#looks` counts the presses of "Look again", so a spec can
    # assert the button reached the listing.
    class FakeListing < Listing::Source
      property current : Listing::Snapshot
      getter looks : Int32 = 0
      getter? closed : Bool = false

      def initialize(@current : Listing::Snapshot)
      end

      def snapshot : Listing::Snapshot
        @current
      end

      def look_again : Nil
        @looks += 1
      end

      def close : Nil
        @closed = true
      end
    end
  end
end

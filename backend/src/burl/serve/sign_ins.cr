require "mutex"
require "base64"
require "random/secure"
require "../identity_words"
require "./gate"
require "./pair_requests"

module Burl
  module Serve
    # A browser's sign-ins on a router notebook (plan 2583, PF4; Paul,
    # REVIEW 2558 item 3): a code typed in a browser makes a sign-in that
    # waits for someone at the router to allow it, and reads nothing
    # before then. Once allowed it is listed, and Sign out ends it at
    # once. burl-ui's own Serve has none of this; a code signs in there
    # at once, and the sign-in ends when the code stops showing.
    #
    # Keyed by the session cookie's nonce, which the gate's MAC already
    # proves; this keeps only what the router decides about it. In memory,
    # as the gate's sessions are, so a restart ends every one.
    class SignIns
      # A waiting sign-in is dropped after this, as a pair request is
      # (`PairRequests::LIFETIME`).
      LIFETIME = PairRequests::LIFETIME
      # At most this many wait at once, as with pair requests.
      CAP = PairRequests::CAP
      # Two words, as the router card and the browser page draw them.
      WORDS = 2

      enum State
        Waiting
        Allowed
        Rejected
        Expired
        SignedOut
      end

      class Entry
        getter id : String
        getter address : String
        getter words : String
        getter asked : Time
        property state : State = State::Waiting
        property allowed_at : Time? = nil
        property seen_at : Time? = nil
        # When it stopped waiting or being allowed, for forgetting it later.
        property ended_at : Time? = nil

        def initialize(@id : String, @address : String, @words : String, @asked : Time)
        end
      end

      def initialize(@clock : Proc(Time) = -> { Time.utc }, @keep : Time::Span = Gate::SESSION_IDLE)
        @entries = {} of String => Entry
        @mutex = Mutex.new
      end

      # A new sign-in for the cookie `nonce`, waiting; nil when `CAP` are
      # already waiting.
      def wait!(nonce : String, address : String) : Entry?
        now = @clock.call
        @mutex.synchronize do
          sweep(now)
          return nil if @entries.count { |_, entry| entry.state.waiting? } >= CAP
          entry = Entry.new(Random::Secure.hex(8), address, words, now)
          @entries[nonce] = entry
          entry
        end
      end

      # The state of the sign-in for `nonce`, nil for one this never made.
      def state(nonce : String) : State?
        now = @clock.call
        @mutex.synchronize do
          sweep(now)
          @entries[nonce]?.try(&.state)
        end
      end

      # Whether the cookie `nonce` may read. Counts as a visit when it may.
      def allowed?(nonce : String) : Bool
        now = @clock.call
        @mutex.synchronize do
          entry = @entries[nonce]?
          return false unless entry && entry.state.allowed?
          entry.seen_at = now
          true
        end
      end

      def waiting : Array(Entry)
        list(State::Waiting)
      end

      def signed_in : Array(Entry)
        list(State::Allowed)
      end

      # Allow, reject or sign out the sign-in with `id`; false when there is
      # no such sign-in in the state the act needs.
      def allow!(id : String) : Bool
        move(id, State::Waiting, State::Allowed)
      end

      def reject!(id : String) : Bool
        move(id, State::Waiting, State::Rejected)
      end

      def sign_out!(id : String) : Bool
        move(id, State::Allowed, State::SignedOut)
      end

      # Ends every sign-in that waits or was allowed.
      def end_all! : Nil
        now = @clock.call
        @mutex.synchronize do
          @entries.each_value do |entry|
            next unless entry.state.waiting? || entry.state.allowed?
            entry.state = State::SignedOut
            entry.ended_at = now
          end
        end
      end

      def entry_for(nonce : String) : Entry?
        @mutex.synchronize { @entries[nonce]? }
      end

      def has?(id : String) : Bool
        @mutex.synchronize { @entries.any? { |_, entry| entry.id == id } }
      end

      # The seconds a waiting sign-in has left.
      def seconds_left(entry : Entry) : Int32
        (LIFETIME - (@clock.call - entry.asked)).total_seconds.to_i.clamp(0, Int32::MAX)
      end

      private def list(state : State) : Array(Entry)
        now = @clock.call
        @mutex.synchronize do
          sweep(now)
          @entries.values.select { |entry| entry.state == state }
        end
      end

      private def move(id : String, from : State, to : State) : Bool
        now = @clock.call
        @mutex.synchronize do
          sweep(now)
          entry = @entries.values.find { |each| each.id == id && each.state == from } || return false
          entry.state = to
          to.allowed? ? (entry.allowed_at = now) : (entry.ended_at = now)
          true
        end
      end

      # Expires waiting sign-ins past `LIFETIME`, and forgets ended ones
      # after `@keep`, by which time their cookie has lapsed at the gate too.
      # Called under the lock.
      private def sweep(now : Time) : Nil
        @entries.each_value do |entry|
          next unless entry.state.waiting? && now - entry.asked >= LIFETIME
          entry.state = State::Expired
          entry.ended_at = entry.asked + LIFETIME
        end
        @entries.reject! { |_, entry| (ended = entry.ended_at) && now - ended > @keep }
      end

      # Two words from a fresh random digest, read as a fingerprint's are.
      private def words : String
        fingerprint = "SHA256:#{Base64.strict_encode(Random::Secure.random_bytes(32)).rstrip('=')}"
        Identity::Words.for(fingerprint, WORDS) || ""
      end
    end
  end
end

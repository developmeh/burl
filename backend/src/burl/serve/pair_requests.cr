require "openssl/hmac"
require "random/secure"

module Burl
  module Serve
    # Pair requests waiting on home's screen (plan 411, SLICE ID1-PAIR,
    # design sections 1 and 2 on note 1556).
    #
    # A machine that typed today's code asks to be linked: its root and its
    # half, already verified by `Host`. The request waits here until the
    # person at home presses Accept or Refuse (Paul on REVIEW 1557: home
    # signs only after Accept on home), and the asker polls for the answer
    # with a secret it was handed, so a poll needs no new code once the
    # 90 s window has passed.
    #
    # In memory, like `ImportToken` and `Nonces`, and gone with the serve.
    # Bounded, because a code admits a request: `CAP` waiting at once and
    # `LIFETIME` each. An answered request stays until it expires so the
    # asker can read the answer.
    class PairRequests
      # Two minutes, as the approved frame pair-host-request says ("A
      # request not answered in 2 minutes is dropped"; REVIEW 1557 item 3).
      LIFETIME = 2.minutes
      CAP      = 8

      enum Status
        Waiting
        Accepted
        Refused
      end

      # What a request asks for (plan 411, PAIR-PERSON): a link with this
      # machine, or to be added as a person. A person request carries no
      # link half, only a proof that the asker holds its key, and no
      # answer to it ever writes a link half.
      enum Kind
        Machine
        Person
      end

      class Request
        getter id : String
        getter root : Identity::Root
        getter half : Bytes
        getter address : String
        # When it was asked, and again when it was answered, so an answer
        # stays to be read for a whole `LIFETIME`.
        property at : Time
        property status : Status = Status::Waiting
        # Home's half and home's root, once accepted.
        property home_half : Bytes? = nil
        property home_root : Identity::Root? = nil
        getter kind : Kind = Kind::Machine
        # A person request: the asker pressed Allow on its side (P4), which
        # the card on this side reports (P2 mark 7).
        property? asker_allowed : Bool = false

        # When it was asked, which an answer never moves: what the card says
        # ("It typed the code at 14:31").
        getter asked : Time

        def initialize(@id, @root, @half, @address, @at, @kind = Kind::Machine)
          @asked = @at
        end
      end

      def initialize(@secret : Bytes)
        @requests = {} of String => Request
        @mutex = Mutex.new
      end

      # Holds a verified request; its id and poll secret, or nil when
      # `CAP` are already held. A second request from the same root
      # replaces the first, so one machine cannot fill the box by asking
      # again. `asking` runs under the lock that `#end_waiting!` takes, and
      # raises to hold nothing: a request that came in before End access is
      # then never held, or is removed by it.
      def add(root : Identity::Root, half : Bytes, address : String, at : Time = Time.utc, kind : Kind = Kind::Machine,
              asking : Proc(Nil)? = nil) : {String, String}?
        @mutex.synchronize do
          asking.try(&.call)
          prune(at)
          @requests.reject! { |_, request| request.root.fingerprint == root.fingerprint }
          return nil if @requests.size >= CAP
          id = Random::Secure.hex(16)
          @requests[id] = Request.new(id, root, half.dup, address, at, kind)
          {id, poll_secret(id)}
        end
      end

      # The poll secret for `id`: an HMAC of it under the gate's secret,
      # so it is never stored and cannot be made without that secret.
      def poll_secret(id : String) : String
        OpenSSL::HMAC.hexdigest(:sha256, @secret, "burl pair poll v1\n#{id}")
      end

      # The request `id` when `secret` is its poll secret and it is
      # unexpired; nil otherwise.
      def poll(id : String, secret : String?, at : Time = Time.utc) : Request?
        return nil unless secret && Crypto::Subtle.constant_time_compare(secret, poll_secret(id))
        @mutex.synchronize do
          prune(at)
          @requests[id]?
        end
      end

      # Waiting requests, oldest first, for home's panel.
      def waiting(at : Time = Time.utc) : Array(Request)
        @mutex.synchronize do
          prune(at)
          @requests.values.select { |request| request.status.waiting? && request.kind.machine? }.sort_by!(&.at)
        end
      end

      # End access: the machines' requests that still wait go, and their
      # askers read it as an expiry. A person's request came in with a code
      # of its own, and an answered one is still to be read by its asker.
      def end_waiting! : Nil
        @mutex.synchronize do
          @requests.reject! { |_, request| request.kind.machine? && request.status.waiting? } # rule:endwaiting
        end
      end

      # The waiting request `id`, or nil when it is gone or answered.
      def waiting_request(id : String, at : Time = Time.utc) : Request?
        @mutex.synchronize do
          prune(at)
          @requests[id]?.try { |request| request.status.waiting? ? request : nil }
        end
      end

      # Person requests for the Show a code card (P2), oldest first: those
      # still waiting and those this side allowed, which stay on the card
      # to say whether the asker has allowed too. A refused one is gone.
      def people(at : Time = Time.utc) : Array(Request)
        @mutex.synchronize do
          prune(at)
          @requests.values.select { |request| request.kind.person? && !request.status.refused? }.sort_by!(&.at)
        end
      end

      # The asker's answer to its own person request, sent with its poll
      # secret (`Host#serve_pair_answer`): it allowed (P4's Allow), or it
      # withdrew (P4's Cancel), which takes the card away here. False for
      # an unknown, expired or machine request.
      def asker_answer!(id : String, allowed : Bool, at : Time = Time.utc) : Bool
        @mutex.synchronize do
          prune(at)
          request = @requests[id]?
          return false unless request && request.kind.person?
          if allowed
            request.asker_allowed = true
          else
            @requests.delete(id)
          end
          true
        end
      end

      # This side allowed a person request (P2's Allow): its trust record
      # is written, and the asker's poll reads `accepted`. It stays on the
      # card, which now says whether the asker has allowed too.
      def person_allowed!(id : String) : Nil
        @mutex.synchronize do
          @requests[id]?.try do |request|
            request.status = Status::Accepted
            request.at = Time.utc
          end
        end
      end

      def refuse!(id : String) : Nil
        @mutex.synchronize do
          @requests[id]?.try do |request|
            request.status = Status::Refused
            request.at = Time.utc
          end
        end
      end

      def accepted!(id : String, home_root : Identity::Root, home_half : Bytes) : Nil
        @mutex.synchronize do
          @requests[id]?.try do |request|
            request.home_root = home_root
            request.home_half = home_half
            request.status = Status::Accepted
            request.at = Time.utc
          end
        end
      end

      # Called with the mutex held.
      private def prune(at : Time) : Nil
        @requests.reject! { |_, request| at - request.at >= LIFETIME }
      end
    end
  end
end

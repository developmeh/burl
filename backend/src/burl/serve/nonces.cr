require "random/secure"

module Burl
  module Serve
    # Single-use challenges home issues for signed requests (plan 411,
    # SLICE ID1-PAIR, design section 3 on note 1556).
    #
    # A signed request names a nonce home issued, and home spends it
    # before it checks anything else, so a captured request can't be
    # replayed: the second try finds its nonce gone. Not the
    # `X-Burl-Nonce` the client chooses for `/host` (`Host::NONCE_HEADER`),
    # which is a challenge to home and is stored nowhere.
    #
    # In memory, like `ImportToken`'s outstanding ids, and gone with the
    # serve. Issuing is unauthenticated, because a nonce grants nothing on
    # its own, so the store is bounded: past `CAP` outstanding, `issue`
    # answers nil and the route says 429, rather than letting anyone on
    # the network grow it without limit.
    class Nonces
      LIFETIME = 60.seconds
      CAP      = 64

      def initialize
        # Nonce => when it was issued.
        @outstanding = {} of String => Time
        @mutex = Mutex.new
      end

      # A fresh nonce, recorded as outstanding; nil when `CAP` are already
      # out and unexpired.
      def issue(at : Time = Time.utc) : String?
        @mutex.synchronize do
          prune(at)
          return nil if @outstanding.size >= CAP
          nonce = Random::Secure.hex(16)
          @outstanding[nonce] = at
          nonce
        end
      end

      # Whether `nonce` was issued here, is unexpired and unspent -- and if
      # it was, it is spent now. The check and the removal are one step
      # under the mutex, so two requests racing with one nonce can't both
      # pass.
      def spend?(nonce : String?, at : Time = Time.utc) : Bool
        return false unless nonce
        @mutex.synchronize do
          prune(at)
          !!@outstanding.delete(nonce)
        end
      end

      # Whether `nonce` was issued here and is unexpired and unspent,
      # without spending it: `Host`'s check before it spools a signed
      # body. Two requests can both pass this; only one can then `spend?`.
      def outstanding?(nonce : String?, at : Time = Time.utc) : Bool
        return false unless nonce
        @mutex.synchronize do
          prune(at)
          @outstanding.has_key?(nonce)
        end
      end

      def outstanding(at : Time = Time.utc) : Int32
        @mutex.synchronize do
          prune(at)
          @outstanding.size
        end
      end

      # Called with the mutex held.
      private def prune(at : Time) : Nil
        @outstanding.reject! { |_, issued| at - issued >= LIFETIME }
      end
    end
  end
end

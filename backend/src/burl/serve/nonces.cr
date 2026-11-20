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
    # its own, so the store is bounded twice: `PER_PEER` outstanding for
    # any one address, and `CAP` in all. Past either, `issue` answers nil
    # and the route says 429. Without the first, one machine on the LAN
    # asking about once a second kept all of them out, and every linked
    # machine's signed sync with them (burl-support2's Medium 3 on
    # 46cc5394).
    class Nonces
      LIFETIME = 60.seconds
      PER_PEER = 8
      # About 100 bytes each, so 4096 is some 400 KB: filling it takes a
      # flood from many addresses, not a trickle (burl-support2 on 13fb386b).
      CAP = 4096

      # `clock` is what "now" is when a caller passes no time; a spec
      # passes its own to cross `LIFETIME` without waiting a minute.
      def initialize(@clock : Proc(Time) = -> { Time.utc })
        # Nonce => the peer it was issued to, and when.
        @outstanding = {} of String => {String, Time}
        @mutex = Mutex.new
      end

      # The peer a nonce is counted against: its address, one spelling per
      # address -- an IPv6 address expanded and without its zone, an
      # IPv4-mapped one as IPv4. Not by /64: a home LAN is one /64, and
      # counting it as one peer let any host there take every IPv6 peer's
      # share with eight requests (burl-support2, retracting their own Low 1
      # on 13fb386b). The residual: an IPv6 host can still fill `CAP` by
      # taking more addresses from its /64; only stateless nonces (an HMAC
      # of the gate secret, the time and random bits, with a spent set
      # bounded by `LIFETIME`) remove that, and this slice stops at the cap.
      def self.bucket(address : String) : String
        return address unless address.includes?(':')
        bare = address.lchop('[').rchop(']').split('%').first
        # An IPv4 address carried in IPv6 is that IPv4 address.
        if (mapped = bare.split(':').last) && mapped.includes?('.')
          return mapped
        end
        head, gap, tail = bare.partition("::")
        left = head.empty? ? [] of String : head.split(':')
        right = tail.empty? ? [] of String : tail.split(':')
        groups = gap.empty? ? left : left + Array.new(8 - left.size - right.size, "0") + right
        return address unless groups.size == 8
        groups.map { |g| g.to_i(16).to_s(16) }.join(':')
      rescue ArgumentError
        address
      end

      def now : Time
        @clock.call
      end

      # A fresh nonce for `peer` (its address), recorded as outstanding;
      # nil when `peer` already holds `PER_PEER` or `CAP` are out.
      def issue(peer : String = "", at : Time = now) : String?
        @mutex.synchronize do
          prune(at)
          return nil if @outstanding.size >= CAP
          return nil if @outstanding.count { |_, (holder, _)| holder == peer } >= PER_PEER
          nonce = Random::Secure.hex(16)
          @outstanding[nonce] = {peer, at}
          nonce
        end
      end

      # Whether `nonce` was issued here, is unexpired and unspent -- and if
      # it was, it is spent now. The check and the removal are one step
      # under the mutex, so two requests racing with one nonce can't both
      # pass.
      def spend?(nonce : String?, at : Time = now) : Bool
        return false unless nonce
        @mutex.synchronize do
          prune(at)
          !!@outstanding.delete(nonce)
        end
      end

      def outstanding(at : Time = now) : Int32
        @mutex.synchronize do
          prune(at)
          @outstanding.size
        end
      end

      # Called with the mutex held.
      private def prune(at : Time) : Nil
        @outstanding.reject! { |_, (_, issued)| at - issued >= LIFETIME }
      end
    end
  end
end

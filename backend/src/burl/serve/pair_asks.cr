require "mutex"
require "random/secure"

module Burl
  module Serve
    # What `GET /pair` hands an asker to send its request with (plan 2583,
    # PF8). The asker stops between the two calls for a person to type one
    # of home's words, which can take longer than a code lives, so the
    # request rides on a token good for `PairRequests::LIFETIME` and not on
    # the code. A code holds one machine's request: once one is held for
    # it, another machine with the same code is told to type the code
    # showing now. The same machine may ask again, as `PairRequests#add`
    # lets it.
    class PairAsks
      # Tokens held at once. Each costs a right code, so they arrive at a
      # person's pace; past this the oldest is dropped.
      CAP = 32

      # How long a code that held a request is remembered: a code is
      # admitted for three steps, and a token made on its last second
      # lives `PairRequests::LIFETIME` more.
      USED_FOR = PairRequests::LIFETIME + 2.minutes

      def initialize
        # token => {the code it was made for, when, the gate's showing then}
        @asks = {} of String => {String, Time, Int32?}
        # A code a request was held for => {the asker's root, when}.
        @used = {} of String => {String, Time}
        @mutex = Mutex.new
      end

      # A token for an asker that `code` admitted, in the gate's showing
      # `showing` (`Gate#showing_now`; 0 for a gate that is not on demand).
      def mint(code : String, at : Time = Time.utc, showing : Int32? = 0) : String
        @mutex.synchronize do
          prune(at)
          @asks.shift if @asks.size >= CAP
          token = Random::Secure.hex(16)
          @asks[token] = {code, at, showing}
          token
        end
      end

      # The code `token` was made for, when it is this store's and
      # unexpired; nil otherwise. Asking spends nothing.
      def code_of(token : String?, at : Time = Time.utc) : String?
        ask_of(token, at).try(&.[0])
      end

      # The code `token` was made for and the showing it was made in, when it
      # is this store's and unexpired; nil otherwise. Asking spends nothing.
      def ask_of(token : String?, at : Time = Time.utc) : {String, Int32?}?
        return nil unless token
        @mutex.synchronize do
          prune(at)
          @asks[token]?.try { |held| {held[0], held[2]} }
        end
      end

      # Whether a request is already held for `code` from a machine other
      # than `asker`.
      def used?(code : String, asker : String, at : Time = Time.utc) : Bool
        @mutex.synchronize do
          prune(at)
          @used[code]?.try { |held| held[0] != asker } || false
        end
      end

      # A request from `asker` was held for `code`.
      def used!(code : String, asker : String, at : Time = Time.utc) : Nil
        @mutex.synchronize { @used[code] = {asker, at} }
      end

      # Called with the mutex held.
      private def prune(at : Time) : Nil
        @asks.reject! { |_, held| at - held[1] >= PairRequests::LIFETIME }
        @used.reject! { |_, held| at - held[1] >= USED_FOR }
      end
    end
  end
end

require "openssl/hmac"
require "crypto/subtle"
require "random/secure"

module Burl
  # RFC 6238 time-based one-time passwords, over the stdlib and nothing
  # else (ADR-0034 §7). `OpenSSL::HMAC` is already linked into every
  # binary here, so this costs **zero shards** -- the same bar
  # `raylib-widgets`, `todotxt` and the hand-written MCP server were held
  # to.
  #
  # ## What this actually is, because the name oversells it
  #
  # burl mints a secret per **serve session**, keeps it in memory, and
  # shows only the six-digit *code* on the host's screen. The client
  # types the code; it never receives the seed and cannot generate the
  # next one. So this is a **rotating six-digit passcode, not a second
  # factor**, and saying so is the whole reason `Serve` has a rate limit:
  # a 10^6 space with a 30-90 second window is minutes of guessing on a
  # LAN, and it is the limit rather than the digit count that makes it
  # decades. ADR-0034 §7 states that as a bounded claim; `Serve::Gate`
  # holds it and `serve_spec.cr` asserts it.
  #
  # ## The algorithm, and where each constant comes from
  #
  # HMAC-SHA1 over the counter `T = floor((now - T0) / X)`, big-endian in
  # eight bytes, then RFC 4226 §5.3's dynamic truncation: the low nibble
  # of the last byte is an offset, four bytes are read there with the top
  # bit masked off, and the result is taken modulo `10 ** digits`.
  # SHA-1 rather than SHA-256 because RFC 6238's own test vectors are the
  # thing worth being checkable against, and every authenticator in the
  # field defaults to it -- this is interoperability, not a security
  # judgement about the hash.
  module Totp
    # RFC 6238 §4's defaults, named rather than inlined so a spec can
    # feed the RFC's own eight-digit vectors through the same code the
    # server runs.
    STEP_SECONDS = 30
    DIGITS       =  6
    SECRET_BYTES = 20

    # How many steps either side of the current one are accepted. One,
    # which is RFC 6238 §5.2's recommendation: it forgives up to 30
    # seconds of clock skew and up to 30 seconds of a person reading a
    # code off a screen and typing it, and it widens the window a guess
    # has to land in by exactly three, not by more.
    SKEW_STEPS = 1

    # A fresh secret. `Random::Secure`, 20 bytes, which is the SHA-1
    # block-size-matched length RFC 4226 §4 R6 asks for.
    #
    # It is deliberately not derived from anything in the `.burl`: a
    # secret a file carries is a secret every copy of that file carries,
    # which is #224's lesson about identity applied to a credential.
    def self.secret : Bytes
      Random::Secure.random_bytes(SECRET_BYTES)
    end

    # The code for one counter value. Exposed because the RFC's vectors
    # are given as counters, and a spec that had to fake a clock to reach
    # them would be testing the fake.
    def self.at_counter(secret : Bytes, counter : Int64, digits : Int32 = DIGITS) : String
      raise ArgumentError.new("digits must be 1..9, got #{digits}") unless (1..9).includes?(digits)

      message = Bytes.new(8)
      8.times { |i| message[7 - i] = ((counter >> (i * 8)) & 0xff).to_u8 }

      mac = OpenSSL::HMAC.digest(:sha1, secret, message)

      # RFC 4226 §5.3 dynamic truncation. The mask on the first byte
      # drops the sign bit, which is what makes the result the same on a
      # signed and an unsigned reading -- the classic way to get this
      # wrong is to skip it and produce a negative modulus on half the
      # counters.
      offset = (mac[mac.size - 1] & 0x0f).to_i
      binary = ((mac[offset] & 0x7f).to_u32 << 24) |
               (mac[offset + 1].to_u32 << 16) |
               (mac[offset + 2].to_u32 << 8) |
               mac[offset + 3].to_u32

      modulus = 10_u32 ** digits
      (binary % modulus).to_s.rjust(digits, '0')
    end

    # The counter for a moment. Separate from `#now` so every caller that
    # needs "which step is this" agrees, including the rate limiter,
    # which keys its attempt count on exactly this number.
    def self.counter_at(time : Time, step : Int32 = STEP_SECONDS) : Int64
      time.to_unix // step
    end

    # The code a host would show right now.
    def self.now(secret : Bytes, at : Time = Time.utc,
                 digits : Int32 = DIGITS, step : Int32 = STEP_SECONDS) : String
      at_counter(secret, counter_at(at, step), digits)
    end

    # Does `code` match, within `SKEW_STEPS` either side?
    #
    # **Every candidate is compared, and the loop does not stop early.**
    # `Crypto::Subtle.constant_time_compare` keeps one comparison from
    # leaking how much of a code was right; returning as soon as one
    # matches would leak *which step* matched through timing, which is a
    # smaller leak of the same kind and free to avoid. The `|` is not a
    # typo for `||`.
    def self.valid?(secret : Bytes, code : String, at : Time = Time.utc,
                    digits : Int32 = DIGITS, step : Int32 = STEP_SECONDS,
                    skew : Int32 = SKEW_STEPS) : Bool
      return false unless code.size == digits

      centre = counter_at(at, step)
      matched = false
      (-skew..skew).each do |delta|
        candidate = at_counter(secret, centre + delta, digits)
        matched |= Crypto::Subtle.constant_time_compare(candidate, code)
      end
      matched
    end
  end
end

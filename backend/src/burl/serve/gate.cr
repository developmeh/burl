require "mutex"
require "openssl/hmac"
require "crypto/subtle"
require "random/secure"
require "../totp"
require "../trace"

module Burl
  module Serve
    # The code on the host's screen, and the reason guessing it does not
    # work (ADR-0034 §7).
    #
    # ## The rate limit is the security, not the six digits
    #
    # `Totp` names what this really is: because the seed never leaves the
    # host, what the client types is a rotating six-digit **passcode**,
    # not a second factor. Six digits is a 10^6 space and the acceptance
    # window is three 30-second steps wide, so an unlimited guesser on a
    # LAN — where a request costs well under a millisecond — walks the
    # whole space in minutes.
    #
    # So a code is admitted only while somebody at home has it showing
    # (`gate_show.cr`), and `MAX_ATTEMPTS` failures in a step burn the
    # step. Both are load-bearing in exactly the way ADR-0015's
    # `wal_autocheckpoint=0` is: with one honest client, removing either
    # changes nothing anybody can observe, and the specs assert them for
    # that reason rather than trusting the comment.
    #
    # ## Failures only, and keyed on the step
    #
    # A success costs nothing, because a client that has the code is the
    # client this exists for and phase 2 will fetch repeatedly. Failures
    # are counted against `Totp.counter_at`'s step — the same number the
    # code itself is derived from — so the counter resets when the code
    # does, which is the only reset rule that cannot be gamed by waiting
    # a different amount of time.
    class Gate
      # Three, which is enough for a mistyped code and a re-read off the
      # screen and not enough to be a search.
      MAX_ATTEMPTS = 3

      enum Verdict
        # The code is right for a step inside the window.
        Admitted
        # The code is absent or wrong, and attempts remain.
        Denied
        # This step is spent. Right or wrong, the answer is no until the
        # code rotates.
        Throttled
        # An on-demand gate is showing no code, so a code is refused and
        # not counted as a guess.
        NotShowing
      end

      # How long a sign-in lasts with no visit (Paul, 2026-12-05, note 2197:
      # 8 hours, and each visit pushes it out again). The host's cookie
      # carries the same span as its Max-Age, so a browser drops the
      # cookie when this gate stops honoring it.
      SESSION_IDLE = 8.hours

      # The showing of a sign-in made as its code stopped showing: none, so
      # it is never honored.
      NO_SHOWING = -1

      getter secret : Bytes
      getter max_attempts : Int32
      getter session_idle : Time::Span
      # Which server this gate answers for, "serve" or "router", on each
      # sign-in span. Never the notebook it serves: a name is content
      # (ADR-0044 §3).
      getter who : String

      # `clock` is read for session times, for how long a code shows, and for
      # which code is the current one where an `at` below is not given. A spec
      # passes a clock it can move.
      #
      # `on_demand` is a router notebook's gate: its code is admitted only
      # while it shows (`#show!`), never just because the process runs.
      def initialize(@secret : Bytes = Totp.secret, @max_attempts : Int32 = MAX_ATTEMPTS,
                     @session_idle : Time::Span = SESSION_IDLE, @clock : Proc(Time) = -> { Time.utc },
                     @on_demand : Bool = false, @show_for : Time::Span = SHOW_FOR,
                     @who : String = "serve")
        # While a code shows: since when, until when, and how many requests
        # it admitted. `@last_ended` is when the last showing ended.
        @showing_since = nil.as(Time?)
        @showing_until = nil.as(Time?)
        @showing_admitted = 0
        @last_ended = nil.as(Time?)
        @ended_why = nil.as(String?)
        # The key whose phone started the showing, the digits each phone was
        # handed, and when phones started showings (`gate_phone.cr`).
        @starter = nil.as(String?)
        @handed = {} of String => Array(Handed)
        @phone_starts = [] of Time
        # A live session's nonce => when it was made.
        @session_made = {} of String => Time
        @failures = Hash(Int64, Int32).new(0)
        # A live session's nonce => when it was last seen.
        @session_seen = {} of String => Time
        # The nonces of live sessions minted as passing ones (`#mint_session`).
        @session_passing = Set(String).new
        # A live session's nonce => the address it was made from.
        @session_from = {} of String => String
        # A live session's nonce => the showing it ends with, for one that
        # does (`#mint_session`).
        @session_showing = {} of String => Int32
        # A code a browser signed in with => the step it was typed in.
        @used = {} of String => Int64
        # `HTTP::Server` runs each connection in its own fiber, and in any
        # execution context with more than one scheduler those are not
        # serialised for us. Today they run in the default context, which
        # has one (`Burl::Runtime` asserts it), but this is where that would
        # stop being enough, so the lock stays. A mutex around a
        # hash of counters costs nothing next to a database read and stops
        # the limit being a suggestion.
        @mutex = Mutex.new
      end

      # What the host prints.
      def code(at : Time = @clock.call) : String
        Totp.now(@secret, at: at)
      end

      # Seconds until the code changes -- what a display counts down.
      def seconds_remaining(at : Time = @clock.call) : Int32
        Totp::STEP_SECONDS - (at.to_unix % Totp::STEP_SECONDS).to_i
      end

      # `use_up` is the browser's sign-in form's: the code it signs in with is
      # not taken again, by the form or by anything else, while it would
      # still be right (Paul, REVIEW 2858 item 2). It crossed the network
      # unencrypted, so somebody else may have read it. A burl sends one code
      # with each request of a pull, so what it sends does not use it up.
      #
      # `shows_a_code` is asked about a code this gate admits: true when the
      # caller turns it away as the one Show a code shows, which the span
      # then says.
      #
      # `quiet` is for a caller that turns the request away whatever the
      # answer and reports that itself: the code is judged, counted and used
      # up the same, with no span here.
      def admit(code : String?, at : Time = @clock.call, use_up : Bool = false,
                shows_a_code : Proc(Bool)? = nil, quiet : Bool = false) : Verdict
        step = Totp.counter_at(at)
        if @on_demand && code && !showing?
          verdict = not_showing!
          report("code_not_showing", {} of String => Int64) unless quiet
          return verdict
        end
        verdict, name, failures = decide(code, step, use_up, at)
        name = "code_for_show_a_code" if verdict.admitted? && shows_a_code.try(&.call)
        report(name, {"burl.signin.failures" => failures.to_i64}) unless quiet
        verdict
      end

      # `#admit`'s answer, the span's name for it, and the step's failures
      # after it.
      private def decide(code : String?, step : Int64, use_up : Bool, at : Time) : {Verdict, String, Int32}
        @mutex.synchronize do
          forget_steps_before(step - Totp::SKEW_STEPS - 1)
          # A code typed `SKEW_STEPS` before its own step is right until as
          # many after it, so it is kept that long and no longer.
          @used.reject! { |_, typed| typed + 2 * Totp::SKEW_STEPS < step }
          return {Verdict::Throttled, "code_throttled", @failures[step]} if @failures[step] >= @max_attempts

          # A request that carries no code is not a guess: it can never be
          # admitted, so counting it defends nothing, and it would let any
          # stranger spend the step's attempts and lock the right code out
          # (security pass 1, S1). burl's own Serve panel sends such a
          # request to every recent host on each look.
          return {Verdict::Denied, "code_missing", @failures[step]} unless code

          if Totp.valid?(@secret, code, at: at)
            # Used before: the answer a wrong code gets, and not counted,
            # because it is not a guess.
            return {Verdict::Denied, "code_reused", @failures[step]} if @used.has_key?(code) # rule:codeonce
            @used[code] = step if use_up
            @showing_admitted += 1
            {Verdict::Admitted, "code_admitted", @failures[step]}
          else
            @failures[step] += 1
            {Verdict::Denied, "code_denied", @failures[step]}
          end
        end
      end

      # How many failures this step has spent. For the spec, and for a
      # future host display that wants to say somebody is guessing.
      def failures(at : Time = @clock.call) : Int32
        @mutex.synchronize { @failures[Totp.counter_at(at)] }
      end

      # Domain-separates a session token's HMAC from anything else this
      # secret is ever asked to produce. `Totp`'s own HMAC input is a
      # counter, never a string, so there is no real collision today --
      # the label is what keeps that true if this secret is ever asked
      # to sign a second thing.
      SESSION_LABEL = "burl-serve-session-v1"

      # A browser credential traded for a code (#437, ADR-0034's
      # 2026-09-07 amendment), minted from this gate's own secret rather
      # than a second one the process would have to keep straight and
      # zero somewhere on shutdown.
      #
      # **That is also what makes it die on its own.** The secret lives
      # in memory only -- `Gate.new`'s default is `Totp.secret`, minted
      # fresh per serve session and never written anywhere -- so a
      # process restart is a new secret and every token minted against
      # the old one stops verifying. ADR-0034 SS7's "starting the server
      # *is* the pairing; a new session is a new pairing" applies to
      # this cookie exactly as it applies to the code.
      #
      # A token also ends after `@session_idle` with no visit. The MAC
      # proves this gate minted it; the time it was last seen is kept
      # here, by nonce, because a router runs for days and a sign-in
      # that lasted as long as the process lasted as long as that
      # (note 2197). Each sign-in costs a correct code, so entries arrive
      # at a person's pace, and each new one drops every entry already
      # past the limit.
      #
      # A `passing` sign-in is one minted while something temporary was
      # open on the host, Show a code today. It is honored like any other
      # until `#end_passing_sessions!`, which the host calls when that
      # closes, so the sign-in does not outlast what it was made under.
      #
      # `from` is the address it was made from, and it is honored only for a
      # request from there (`#valid_session?`), so a copy of the cookie read
      # off the network does nothing at another address.
      #
      # A sign-in ends when the code it was made with stops showing (Paul,
      # 2026-12-24): hidden, or its 5 minutes over. Showing the code
      # again while it shows is the same showing, so the sign-in goes on.
      # `outlasts` is for a router's, which reads nothing until somebody
      # allows it, and then has only the idle limit. A gate that is not on
      # demand never stops showing.
      #
      # `let_in` is the `#access_number` its code was let in under. Access
      # ended since, it is not kept, so it is never honored.
      def mint_session(passing : Bool = false, from : String = "", outlasts : Bool = false,
                       let_in : Int32 = @access_number) : String
        nonce = Random::Secure.hex(16)
        now = @clock.call
        showing = outlasts ? nil : showing_now || NO_SHOWING
        count = @mutex.synchronize do
          next if let_in != @access_number # rule:endmint
          @session_seen.reject! { |_, seen| now - seen > @session_idle }
          @session_passing.select! { |held| @session_seen.has_key?(held) }
          @session_from.select! { |held, _| @session_seen.has_key?(held) }
          @session_made.select! { |held, _| @session_seen.has_key?(held) }
          @session_showing.select! { |held, _| @session_seen.has_key?(held) }
          @session_made[nonce] = now
          @session_seen[nonce] = now
          @session_from[nonce] = from
          @session_passing << nonce if passing
          @session_showing[nonce] = showing if showing
          @session_seen.size
        end
        if count
          report("session_started", {"burl.signin.sessions_held" => count.to_i64,
                                     "burl.signin.idle_limit_s"  => @session_idle.total_seconds.to_i64})
        else
          report("session_access_ended", {} of String => Int64)
        end
        "#{nonce}.#{session_mac(nonce)}"
      end

      # Ends every sign-in minted as a passing one. Their cookies stop
      # being honored at once; every other sign-in is untouched.
      def end_passing_sessions! : Nil
        @mutex.synchronize do
          @session_passing.each { |nonce| @session_seen.delete(nonce) }
          @session_passing.clear
        end
      end

      # Whether `token` (a cookie's raw value, or nil for no cookie) was
      # minted by this gate's own `#mint_session`, not altered in transit,
      # used from the address it was made from, made in the showing that is on
      # now where it ends with one, and seen within `@session_idle`. A yes
      # counts as a visit and starts the idle span over. A token past either
      # limit is forgotten, so setting the clock back cannot revive it. From another address the answer is no and nothing
      # changes: the browser it was made for stays signed in.
      #
      # Deliberately not routed through `#admit`: a session check costs
      # no attempt and burns no step, on the same reasoning `Totp.valid?`
      # already applies to a *correct* code -- the client that holds a
      # cookie already paid for it once, at the code prompt.
      #
      # `allowed` is false for a router's sign-in that nobody allowed: the
      # answer is no, and the visit does not count. `quiet` is a second look
      # at a cookie whose decision is already reported.
      def valid_session?(token : String?, from : String = "", allowed : Bool = true, quiet : Bool = false) : Bool
        name, idle = session_verdict(token, from, allowed)
        name = "session_not_allowed" if name == "session_held" && !allowed
        numbers = {"burl.signin.idle_limit_s" => @session_idle.total_seconds.to_i64}
        # How idle the session was, when the gate knew it: the number the
        # limit decided on.
        numbers["burl.signin.idle_s"] = idle.total_seconds.to_i64 if idle # rule:signinidle
        report(name, numbers) unless quiet
        name == "session_held"
      end

      # `#valid_session?`'s verdict, as its span names it, and how long
      # the session had been idle when the gate knew it.
      private def session_verdict(token : String?, from : String, visit : Bool) : {String, Time::Span?}
        return {"session_missing", nil} unless token
        nonce, sep, mac = token.partition('.')
        return {"session_forged", nil} if sep.empty? || nonce.empty? || mac.empty?
        return {"session_forged", nil} unless Crypto::Subtle.constant_time_compare(mac, session_mac(nonce))
        now = @clock.call
        # Asked here and not under the lock, which it takes itself. A showing
        # whose time is up ends when somebody asks, so this is what ends it.
        showing = showing_now
        @mutex.synchronize do
          seen = @session_seen[nonce]?
          return {"session_unknown", nil} unless seen
          return {"session_elsewhere", nil} unless @session_from[nonce]? == from # rule:sessionaddress
          held = @session_showing[nonce]?
          if now - seen > @session_idle || (held && held != showing) # rule:sessionshowing
            @session_seen.delete(nonce)
            return {now - seen > @session_idle ? "session_expired" : "session_showing_ended", now - seen}
          end
          @session_seen[nonce] = now if visit
          {"session_held", now - seen}
        end
      end

      # How many sign-ins this gate is keeping a last-seen time for. For
      # the spec that checks idle ones are dropped.
      def sessions_held : Int32
        @mutex.synchronize { @session_seen.size }
      end

      # A decision a host takes around this gate, as the same span. Never
      # call it holding a lock.
      def decided(verdict : String) : Nil
        report(verdict, {} of String => Int64)
      end

      # One sign-in decision as a `burl.serve.signin` span (SIGNINSPANS,
      # plan 411): its verdict, this gate's `who`, and the numbers that
      # decided it. Never the code, the token or the secret (ADR-0044 §3).
      private def report(verdict : String, numbers : Hash(String, Int64)) : Nil
        attributes = Burl::OTel::Attributes{
          "burl.signin.verdict" => verdict,
          "burl.signin.who"     => @who,
        }
        numbers.each { |key, value| attributes[key] = value }
        Trace.tracer.span("burl.serve.signin", attributes) { }
      end

      private def session_mac(nonce : String) : String
        OpenSSL::HMAC.hexdigest(:sha256, @secret, "#{SESSION_LABEL}:#{nonce}")
      end

      # The map is bounded by hand rather than by a sweep on a timer: a
      # step older than the acceptance window can never be consulted
      # again, so keeping its count is a leak and nothing else. Without
      # this a long-lived host accumulates one entry per 30 seconds
      # forever, which is small and is still unbounded.
      private def forget_steps_before(oldest : Int64) : Nil
        return if @failures.size <= 8
        @failures.reject! { |step, _| step < oldest }
      end
    end
  end
end

require "./gate_show"
require "./gate_phone"
require "./gate_end"

require "base64"
require "json"
require "mutex"
require "openssl/hmac"
require "crypto/subtle"
require "random/secure"

module Burl
  module Serve
    # The single-use token behind the serve page's import link (#520).
    #
    # Paul's specification, 2026-09-14, and every clause of it is a
    # requirement rather than a sketch: *"it needs the host to mint a jwt
    # and pass it along as a bearer token that has the sessions identity.
    # it should be single use, minted on request and deleted on
    # consumption"*, and on the serving side *"it knows what tokens are
    # out and only accepts a single pull from each then its deleted. Its
    # also purged on close or when the serve stops."* He confirmed a
    # literal JWT, HS256, on 2026-09-23.
    #
    # ## The first server-side state this serve has
    #
    # A `Gate#mint_session` cookie is verified by recomputing an HMAC;
    # the gate keeps only when each one was last seen, for its 8-hour
    # idle limit. That shape cannot be single-use: a token that
    # verifies by recomputation answers the same way every time it is
    # presented. So this class holds a set of outstanding token ids, and
    # a token is good exactly while its id is in the set. `#spend?`
    # removes it; nothing ever adds it back. The set lives in the serve
    # process and nowhere else, so a serve that stops has purged every
    # link it handed out, which is the behaviour Paul specified rather
    # than a gap. His answer to the cost of the state: *"we will never
    # hold enough of these to merit any concern"* -- one id per click.
    #
    # ## What the token says, and what it does not
    #
    # `sid` names the SERVING burl's session (Paul, 2026-09-14: the serving
    # burl's identity, not the browser's cookie). It is an HMAC of the
    # gate secret under its own label, so it identifies this serve session
    # without revealing anything that verifies a code or a cookie.
    #
    # ## An unspent token expires (Paul, 2026-09-25)
    #
    # A fourth rule, added to the three above and replacing none of them:
    # a token nobody has fetched is good for `UNSPENT_LIFETIME` after it
    # was minted. The mint happens at the click on `/import-link`, and
    # that is BEFORE the browser's own "open burl?" prompt. So a Cancel
    # there used to leave a live token in the set until the serve stopped.
    # Expired ids are pruned now, and a late link is told it expired.
    #
    # The age comes from the token's own signed `iat`, not from the set.
    # That lets a late link be answered "expired" -- a different sentence
    # from "used" -- after its id has been pruned. There is still no `exp`
    # claim. The lifetime is this serve's rule, and a second copy of it
    # inside the token could only ever disagree with the first.
    #
    # Two consequences, accepted (the seat's review of the first cut,
    # 2026-09-25), with no behaviour written against them:
    #
    # - **After `UNSPENT_LIFETIME`, a SPENT link is answered "expired",
    #   not "used".** `#expired?` never consults the set, and a spent id
    #   is deleted from it per Paul's 2026-09-14 rule, so nothing can tell
    #   spent-then-aged from pruned-unspent. Both sentences send the person
    #   to the same place: the serve page for a new link.
    # - **A backward step of the wall clock (NTP, a resume from suspend)
    #   lengthens an unspent token's life by the size of the step.** That
    #   is inherent to judging age from the signed `iat`. What it exposes
    #   is a stale link for a little longer, not a durable credential: the
    #   token is still single use and still dies with the serve.
    #
    # ## It ends with the code (Paul, 2026-12-24)
    #
    # The sign-in that asks for a link ends when its code stops showing
    # (`Gate#mint_session`), and so does the link: `showing` says which
    # showing is on, and a token is good only in the one it was minted in.
    # Its id stays in the set until it is as old as `UNSPENT_LIFETIME`, so
    # until then it is told it expired, as after. A download under way
    # goes on, because the token was spent when it began.
    #
    # ## Hand-rolled, and why that is not a crypto library written here
    #
    # HS256 is HMAC-SHA256 over `base64url(header) . base64url(payload)`,
    # which is the primitive `Gate` already uses; no shard is added for
    # it. The one JWT trap that matters is `alg`: a verifier that
    # believes the header can be handed `"none"`. This one never reads
    # `alg` to choose anything -- it requires the exact header it mints,
    # byte for byte, and computes HS256 regardless.
    class ImportToken
      # The only header this class mints or accepts, as encoded bytes.
      HEADER = Base64.urlsafe_encode(%({"alg":"HS256","typ":"JWT"}), padding: false)

      # Domain separation from `Gate`'s session MAC, which signs with the
      # same secret: a cookie can never verify as a token or the reverse.
      SIGNING_LABEL = "burl-import-token-v1"
      SID_LABEL     = "burl-serve-sid-v1"

      # How long a minted, unspent token stays good (Paul, 2026-09-25:
      # "about 2 minutes"). The one place the number lives; `Host` words
      # its refusal from it.
      UNSPENT_LIFETIME = 2.minutes

      # `UNSPENT_LIFETIME` in words, with the right unit and plural, for
      # sentences a person reads ("2 minutes", "90 seconds", "1 minute").
      def self.lifetime_words(span : Time::Span = UNSPENT_LIFETIME) : String
        seconds = span.total_seconds.to_i
        count, unit = seconds % 60 == 0 ? {seconds // 60, "minute"} : {seconds, "second"}
        "#{count} #{unit}#{count == 1 ? "" : "s"}"
      end

      # `showing` is the gate's `#showing_now`. Left out, one showing never
      # ends, as with a gate that is not on demand.
      def initialize(secret : Bytes, @showing : Proc(Int32?) = -> : Int32? { 0 })
        @key = OpenSSL::HMAC.digest(:sha256, secret, SIGNING_LABEL)
        @sid = OpenSSL::HMAC.hexdigest(:sha256, secret, SID_LABEL)[0, 16]
        # Token id => when it was minted, as its `iat` says (whole seconds),
        # and in which showing, nil for one minted as the code stopped.
        @outstanding = {} of String => {Time, Int32?}
        @mutex = Mutex.new
      end

      # This serve session's identity, as the token carries it.
      getter sid : String

      # How many links are out, unspent and unexpired. For specs and the
      # log line; nothing decides anything on it.
      def outstanding(at : Time = Time.utc) : Int32
        showing = @showing.call
        @mutex.synchronize do
          prune(at)
          @outstanding.count { |_, held| good_in?(held[1], showing) }
        end
      end

      # A fresh token, recorded as outstanding.
      def mint(at : Time = Time.utc) : String
        jti = Random::Secure.hex(16)
        iat = at.to_unix
        payload = {"sid" => @sid, "jti" => jti, "iat" => iat}.to_json
        body = "#{HEADER}.#{Base64.urlsafe_encode(payload, padding: false)}"
        showing = @showing.call
        @mutex.synchronize do
          prune(at)
          @outstanding[jti] = {Time.unix(iat), showing}
        end
        "#{body}.#{sign(body)}"
      end

      # Whether `token` is a valid, outstanding, unexpired token of this
      # session -- and if it is, it is no longer. The check and the
      # removal are one step under the mutex, so two pulls racing with one
      # token cannot both be admitted.
      def spend?(token : String?, at : Time = Time.utc) : Bool
        admits?(token, at, spend: true)
      end

      # Whether `token` is valid, outstanding and unexpired, WITHOUT
      # spending it -- what lets the same link also ask the host who it is
      # before the one pull (Paul's fork B, 2026-09-23).
      def outstanding?(token : String?, at : Time = Time.utc) : Bool
        admits?(token, at, spend: false)
      end

      # Ends every link not fetched yet. Its id stays until it is as old as
      # `UNSPENT_LIFETIME`, so it is told it expired.
      def end_all! : Nil
        @mutex.synchronize { @outstanding.transform_values! { |held| {held[0], nil.as(Int32?)} } }
      end

      # Whether `token` is genuinely this session's and older than
      # `UNSPENT_LIFETIME`, whether or not it was ever spent, or was not
      # spent before the code it was minted under stopped showing. A forged,
      # foreign or unreadable token is not "expired" -- it is refused, and
      # this answers false for it.
      def expired?(token : String?, at : Time = Time.utc) : Bool
        claims = verified_claims(token)
        return false unless claims
        return true if expired_at?(claims[1], at)
        showing = @showing.call
        @mutex.synchronize { @outstanding[claims[0]]?.try { |held| !good_in?(held[1], showing) } || false }
      end

      private def admits?(token : String?, at : Time, spend : Bool) : Bool
        claims = verified_claims(token)
        return false unless claims
        jti, minted = claims
        return false if expired_at?(minted, at)
        showing = @showing.call
        @mutex.synchronize do
          prune(at)
          held = @outstanding[jti]? || return false
          return false unless good_in?(held[1], showing) # rule:linkshowing
          @outstanding.delete(jti) if spend
          true
        end
      end

      private def expired_at?(minted : Time, at : Time) : Bool
        at - minted >= UNSPENT_LIFETIME
      end

      private def good_in?(minted_in : Int32?, showing : Int32?) : Bool
        !minted_in.nil? && minted_in == showing
      end

      # Called with the mutex held.
      private def prune(at : Time) : Nil
        @outstanding.reject! { |_, held| expired_at?(held[0], at) }
      end

      # The token's id and mint time if its signature, header and session
      # all check out; nil for anything else. Never raises on hostile
      # input.
      private def verified_claims(token : String?) : {String, Time}?
        return nil unless token
        parts = token.split('.')
        return nil unless parts.size == 3
        header, payload, signature = parts
        return nil unless header == HEADER
        return nil unless Crypto::Subtle.constant_time_compare(signature, sign("#{header}.#{payload}"))
        claims = JSON.parse(String.new(Base64.decode(payload))).as_h?
        return nil unless claims
        return nil unless claims["sid"]?.try(&.as_s?) == @sid
        jti = claims["jti"]?.try(&.as_s?)
        iat = claims["iat"]?.try(&.as_i64?)
        return nil unless jti && iat
        {jti, Time.unix(iat)}
      rescue Base64::Error | JSON::ParseException
        nil
      end

      private def sign(body : String) : String
        Base64.urlsafe_encode(OpenSSL::HMAC.digest(:sha256, @key, body), padding: false)
      end
    end
  end
end

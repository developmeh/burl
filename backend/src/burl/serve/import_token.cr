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
    # `Gate#mint_session` is stateless on purpose -- its cookie is
    # verified by recomputing an HMAC, so there is nothing stored to
    # leak or clean up. That shape cannot be single-use: a token that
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
    # There is no `exp`, deliberately. Paul specified a lifecycle, not a
    # TTL -- minted on request, deleted on consumption, purged when the
    # serve stops -- and a clock would be a fourth rule nobody asked for.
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

      def initialize(secret : Bytes)
        @key = OpenSSL::HMAC.digest(:sha256, secret, SIGNING_LABEL)
        @sid = OpenSSL::HMAC.hexdigest(:sha256, secret, SID_LABEL)[0, 16]
        @outstanding = Set(String).new
        @mutex = Mutex.new
      end

      # This serve session's identity, as the token carries it.
      getter sid : String

      # How many links are out and unspent. For specs and the log line;
      # nothing decides anything on it.
      def outstanding : Int32
        @mutex.synchronize { @outstanding.size }
      end

      # A fresh token, recorded as outstanding.
      def mint(at : Time = Time.utc) : String
        jti = Random::Secure.hex(16)
        payload = {"sid" => @sid, "jti" => jti, "iat" => at.to_unix}.to_json
        body = "#{HEADER}.#{Base64.urlsafe_encode(payload, padding: false)}"
        @mutex.synchronize { @outstanding << jti }
        "#{body}.#{sign(body)}"
      end

      # Whether `token` is a valid, outstanding token of this session --
      # and if it is, it is no longer. The check and the removal are one
      # step under the mutex, so two pulls racing with one token cannot
      # both be admitted.
      def spend?(token : String?) : Bool
        jti = verified_jti(token)
        return false unless jti
        @mutex.synchronize { !!@outstanding.delete(jti) }
      end

      # Whether `token` is valid and still outstanding, WITHOUT spending
      # it -- what lets the same link also ask the host who it is before
      # the one pull (Paul's fork B, 2026-09-23).
      def outstanding?(token : String?) : Bool
        jti = verified_jti(token)
        return false unless jti
        @mutex.synchronize { @outstanding.includes?(jti) }
      end

      # The token's id if its signature, header and session all check
      # out; nil for anything else. Never raises on hostile input.
      private def verified_jti(token : String?) : String?
        return nil unless token
        parts = token.split('.')
        return nil unless parts.size == 3
        header, payload, signature = parts
        return nil unless header == HEADER
        return nil unless Crypto::Subtle.constant_time_compare(signature, sign("#{header}.#{payload}"))
        claims = JSON.parse(String.new(Base64.decode(payload))).as_h?
        return nil unless claims
        return nil unless claims["sid"]?.try(&.as_s?) == @sid
        claims["jti"]?.try(&.as_s?)
      rescue Base64::Error | JSON::ParseException
        nil
      end

      private def sign(body : String) : String
        Base64.urlsafe_encode(OpenSSL::HMAC.digest(:sha256, @key, body), padding: false)
      end
    end
  end
end

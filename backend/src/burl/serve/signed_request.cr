require "openssl"
require "base64"

module Burl
  module Serve
    # A request a linked machine signs instead of typing today's code
    # (plan 411, SLICE ID1-PAIR, design section 3 on note 1556).
    #
    # The statement covers everything that would let a captured signature
    # be reused: the method, the path, the body's SHA-256, home's host-key
    # fingerprint (as the client pinned it), and a nonce home issued and
    # spends once (`Nonces`). It starts with `TAG`, so it can never be read
    # as an attribution or a link half, though all three share Identity's
    # one SSHSIG namespace.
    module SignedRequest
      TAG = "burl request v1"

      # The tags of a request asked at an `https://` address, which a web
      # server passes on to home unencrypted: who reads it there cannot use
      # it on the channel, nor the other way round. Home picks the tag by
      # how the request reached it, never by what a header says.
      WEB_SERVER_TAG      = "burl request through a web server v1"
      WEB_SERVER_HEAD_TAG = "burl request head through a web server v1"

      SIGNER_HEADER    = "X-Burl-Signer"
      SIGNATURE_HEADER = "X-Burl-Signature"
      NONCE_HEADER     = "X-Burl-Signed-Nonce"

      # The SHA-256 of an empty body, which every GET signs.
      EMPTY_BODY = OpenSSL::Digest.new("SHA256").final.hexstring

      def self.body_sha256(body : Bytes | String) : String
        digest = OpenSSL::Digest.new("SHA256")
        digest << body
        digest.final.hexstring
      end

      def self.statement(method : String, path : String, body_sha256 : String,
                         host_fingerprint : String, nonce : String, *, web_server : Bool = false) : Bytes
        SshAgent::Writer.build do |w|
          w.string(web_server ? WEB_SERVER_TAG : TAG) # rule:road
          w.string(method.upcase)
          w.string(path)
          w.string(body_sha256)
          w.string(host_fingerprint)
          w.string(nonce)
        end
      end

      # A signed push's second signature (burl-support2's Mediums 1 and 2
      # on 46cc5394). `statement` covers the body's hash, which home knows
      # only after reading the body, so home could not refuse a stranger
      # before spooling up to a gigabyte for them. This one covers what
      # home can check from the headers alone -- the method, the path, the
      # declared length, home's host-key fingerprint and the nonce -- so
      # home spends the nonce and checks it, the link and the Stop list
      # before it reads a byte; `statement`'s signature over the same nonce
      # is checked once the body is in. Its own tag keeps it from ever
      # reading as a request, a link half or an attribution.
      HEAD_TAG              = "burl request head v1"
      HEAD_SIGNATURE_HEADER = "X-Burl-Head-Signature"

      def self.head_statement(method : String, path : String, content_length : Int64,
                              host_fingerprint : String, nonce : String, *, web_server : Bool = false) : Bytes
        SshAgent::Writer.build do |w|
          w.string(web_server ? WEB_SERVER_HEAD_TAG : HEAD_TAG) # rule:headroad
          w.string(method.upcase)
          w.string(path)
          w.string(content_length.to_s)
          w.string(host_fingerprint)
          w.string(nonce)
        end
      end

      # The three headers a signed request carries.
      def self.headers(signer : String, signature : Bytes, nonce : String) : HTTP::Headers
        HTTP::Headers{
          SIGNER_HEADER    => signer,
          SIGNATURE_HEADER => Base64.strict_encode(signature),
          NONCE_HEADER     => nonce,
        }
      end

      # The signer's fingerprint if `signature` verifies over the statement
      # against a key this file holds for it, else nil. Says nothing about
      # whether the signer is linked or stopped; `Host` asks those next.
      def self.verified_signer(db : DB::Database | DB::Connection, signer : String?,
                               signature_b64 : String?, statement : Bytes) : String?
        return nil unless signer && signature_b64
        signature = begin
          Base64.decode(signature_b64)
        rescue Base64::Error
          return nil
        end
        keys = Identity.keys_for(db, signer)
        keys.any? { |key| Identity.verify?(key, statement, signature) } ? signer : nil
      end
    end
  end
end

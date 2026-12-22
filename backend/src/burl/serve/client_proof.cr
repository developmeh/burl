require "base64"
require "http/client"
require "json"
require "./host_key"
require "./host_key_pair"
require "digest/sha256"

module Burl
  module Serve
    # How `Client` checks that a reply came from the host it identified:
    # the host key's proof, and the key pair's signature when `/host`
    # offered its public half (plan 2622, HK1). Kept beside `client.cr` so
    # that file stays under the 500-line shape limit.
    module Client
      # The old host key in `/host`'s answer, or nil when it sends none. One
      # that is there and is not a key stops, whatever else is sent.
      private def self.offered_key(base_url : String, parsed : JSON::Any) : Bytes?
        sent = parsed["key"]? || return nil
        return nil if sent.raw.nil?
        HostKey.key_from_hex(sent.as_s? || "")
      rescue ArgumentError
        raise Unverified.new("#{base_url} answered /host with something that is not a host key")
      end

      # The key pair's public half `/host` offered, or nil when it offered
      # none. One that is offered and is not 32 bytes of base64 is refused.
      private def self.offered_public_key(base_url : String, parsed : JSON::Any) : Bytes?
        text = parsed["host_public_key"]?.try(&.as_s?) || return nil
        bytes = begin
          Base64.decode(text)
        rescue Base64::Error
          nil
        end
        return bytes if bytes && bytes.size == HostKeyPair::PUBLIC_KEY_BYTES
        raise Unverified.new("#{base_url} answered /host with something that is not a host key")
      end

      # A missing proof and a wrong proof get **different sentences**, and
      # the difference is worth the extra line: a host that sent nothing
      # is probably an older burl or something that is not burl at all,
      # and a host that sent the wrong thing is a machine holding a
      # different key. The first is a version problem and the second is
      # the attack this exists for.
      #
      # With `public_key`, the reply must also carry the key pair's
      # signature over `GET`, `resource` (the path and query as sent, a
      # mount included), the reply's status and `nonce`, and the same two
      # sentences name that header.
      # What a person reads when a reply from a home whose host key was
      # proved does not carry home's signature for that request (plan 2622,
      # HK3). `<home>` is home's name, or its address when it gives none.
      UNPROVED_REPLY = "<home> did not answer as itself. Nothing was sent or fetched."

      # A reply was not signed by the host key `/host` proved for it.
      class ReplyNotProved < Unverified; end

      def self.reply_not_proved(home : String) : String
        UNPROVED_REPLY.sub("<home>", home)
      end

      private def self.home_name(base_url : String, proved : Identity) : String
        proved.name.presence || URI.parse(base_url).host || base_url
      end

      # Asks for a signed reply when `proved` holds home's host key: a nonce
      # in `headers`, which is answered. Nil, and nothing added, otherwise.
      def self.ask_proof(headers : HTTP::Headers, proved : Identity?) : String?
        return nil unless proved.try(&.public_key)
        nonce = Random::Secure.hex(16)
        headers[Host::NONCE_HEADER] = nonce
        nonce
      end

      # A 2xx reply from a home whose host key `proved` holds is acted on
      # only when it carries home's signature for `nonce`, this `method` and
      # `resource`, the status and the digest it declares; a `body` read
      # whole must be the bytes that digest names. Raises `ReplyNotProved`
      # otherwise. A reply that is not a 2xx is the caller's to handle as
      # before, and an asker with no proved key checks nothing.
      def self.check_reply!(base_url : String, proved : Identity?, nonce : String?, method : String,
                            resource : String, status : Int32, headers : HTTP::Headers,
                            body : String? = nil) : Nil
        public_key = proved.try(&.public_key) || return
        return unless (200..299).includes?(status)
        signature = headers[Host::HOST_SIGNATURE_HEADER]?
        digest = headers[Host::DIGEST_HEADER]? || ""
        signed = nonce && HostKeyPair.reply_signed?(public_key, method, resource, status, nonce, signature, digest)
        whole = body.nil? || (!digest.empty? && Digest::SHA256.hexdigest(body) == digest)
        return if signed && whole
        raise ReplyNotProved.new(reply_not_proved(home_name(base_url, proved.not_nil!)))
      end

      private def self.verify_proof!(base_url : String, response : HTTP::Client::Response,
                                     key : Bytes?, nonce : String, public_key : Bytes?, resource : String) : Nil
        headers = response.headers
        if key
          offered = headers[Host::PROOF_HEADER]?
          raise unproved(base_url, Host::PROOF_HEADER) unless offered
          expected = HostKey.proof_with(key, nonce)
          # Constant time for the same reason `Totp.valid?` is: the value
          # being compared is derived from a secret, and there is no reason
          # to leak how much of it was right.
          raise mismatched(base_url) unless Crypto::Subtle.constant_time_compare(expected, offered)
        elsif public_key.nil?
          raise unproved(base_url, Host::HOST_SIGNATURE_HEADER)
        end
        return unless public_key
        signature = headers[Host::HOST_SIGNATURE_HEADER]?
        digest = headers[Host::DIGEST_HEADER]? || ""
        return if signature && HostKeyPair.reply_signed?(public_key, "GET", resource, response.status_code, nonce, signature, digest)
        raise ReplyNotProved.new(reply_not_proved(URI.parse(base_url).host || base_url))
      end

      private def self.unproved(base_url : String, header : String) : Unverified
        Unverified.new("#{base_url} sent no #{header}, so it did not prove which machine it is")
      end

      private def self.mismatched(base_url : String) : Unverified
        Unverified.new(
          "#{base_url} answered with a host proof that does not match its key; " \
          "something between you and it is answering")
      end
    end
  end
end

require "base64"
require "http/client"
require "json"
require "./host_key"
require "./host_key_pair"

module Burl
  module Serve
    # How `Client` checks that a reply came from the host it identified:
    # the host key's proof, and the key pair's signature when `/host`
    # offered its public half (plan 2622, HK1). Kept beside `client.cr` so
    # that file stays under the 500-line shape limit.
    module Client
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
      private def self.verify_proof!(base_url : String, response : HTTP::Client::Response,
                                     key : Bytes, nonce : String, public_key : Bytes?, resource : String) : Nil
        headers = response.headers
        offered = headers[Host::PROOF_HEADER]?
        raise unproved(base_url, Host::PROOF_HEADER) unless offered
        expected = HostKey.proof_with(key, nonce)
        # Constant time for the same reason `Totp.valid?` is: the value
        # being compared is derived from a secret, and there is no reason
        # to leak how much of it was right.
        raise mismatched(base_url) unless Crypto::Subtle.constant_time_compare(expected, offered)
        return unless public_key
        signature = headers[Host::HOST_SIGNATURE_HEADER]?
        raise unproved(base_url, Host::HOST_SIGNATURE_HEADER) unless signature
        return if HostKeyPair.reply_signed?(public_key, "GET", resource, response.status_code, nonce, signature)
        raise mismatched(base_url)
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

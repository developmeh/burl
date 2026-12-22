require "http/server"
require "openssl"
require "openssl_ext/pkey/ed25519"

# What `openssl` and `openssl_ext` leave out for a certificate made in
# memory. Each name is this file's own, so neither library's is redefined.
lib LibCrypto
  fun channel_x509_not_before = X509_getm_notBefore(x : X509) : ASN1_TIME
  fun channel_x509_not_after = X509_getm_notAfter(x : X509) : ASN1_TIME
end

lib LibSSL
  fun channel_use_certificate = SSL_CTX_use_certificate(ctx : SSLContext, x : LibCrypto::X509) : Int
  fun channel_use_key = SSL_CTX_use_PrivateKey(ctx : SSLContext, key : LibCrypto::EvpPKey*) : Int
  fun channel_set_num_tickets = SSL_CTX_set_num_tickets(ctx : SSLContext, count : LibC::SizeT) : Int
end

module Burl
  module Serve
    # The channel: TLS 1.3 under this computer's host key (`HostKeyPair`).
    #
    # The certificate is made in memory around that key and signed by it.
    # There is no authority, name or date to check in it: an asker compares
    # the key in it with the one it holds for this computer, and the
    # handshake proves that whoever answers holds the secret half.
    module HomeChannel
      # The first byte a TLS connection opens with (a handshake record). No
      # HTTP method starts with it, so one port answers both.
      OPENS_WITH = 0x16_u8

      # SSL_CTRL_SET_MIN_PROTO_VERSION, which Crystal has no name for.
      MIN_PROTO =        123
      TLS13     = 0x0304_u64

      # An Ed25519 signature takes no digest.
      NO_DIGEST = Pointer(Void).null.as(LibCrypto::EVP_MD)

      BACKDATED = 1.day
      LASTS     = 3650.days

      # What a listener needs to answer on the channel under `key`.
      def self.server_context(key : OpenSSL::PKey::Ed25519) : OpenSSL::SSL::Context::Server
        certificate = certificate_for(key)
        context = OpenSSL::SSL::Context::Server.insecure
        done!(LibSSL.ssl_ctx_ctrl(context.to_unsafe, MIN_PROTO, TLS13, nil), "SSL_CTX_set_min_proto_version")
        done!(LibSSL.channel_use_certificate(context.to_unsafe, certificate.to_unsafe), "SSL_CTX_use_certificate")
        done!(LibSSL.channel_use_key(context.to_unsafe, key), "SSL_CTX_use_PrivateKey")
        # Every connection proves the key itself: none is resumed.
        done!(LibSSL.channel_set_num_tickets(context.to_unsafe, 0), "SSL_CTX_set_num_tickets") # rule:channeltickets
        context
      end

      # What an asker needs to open the channel. Its certificate is checked
      # by no authority: the asker compares the key in it (`.key_of`), and
      # TLS 1.3 has whoever answers prove that it holds the secret half.
      def self.client_context : OpenSSL::SSL::Context::Client
        context = OpenSSL::SSL::Context::Client.insecure
        done!(LibSSL.ssl_ctx_ctrl(context.to_unsafe, MIN_PROTO, TLS13, nil), "SSL_CTX_set_min_proto_version")
        context.verify_mode = OpenSSL::SSL::VerifyMode::NONE
        context
      end

      # The public key `socket` was answered under, or nil when it is no key
      # a burl serves with.
      def self.key_of(socket : OpenSSL::SSL::Socket::Client) : Bytes?
        key = LibCrypto.x509_get_public_key(socket.peer_certificate.to_unsafe)
        return nil if key.null?
        OpenSSL::PKey::Ed25519.new(key, true).raw_public_key
      rescue OpenSSL::Error
        nil
      end

      # Whether `context`'s request came over the channel. Read off the
      # connection itself, so no header a caller sends can say so.
      def self.carries?(context : HTTP::Server::Context) : Bool
        context.response.burl_raw_io.is_a?(OpenSSL::SSL::Socket::Server)
      end

      private def self.certificate_for(key : OpenSSL::PKey::Ed25519) : OpenSSL::X509::Certificate
        certificate = OpenSSL::X509::Certificate.new
        x = certificate.to_unsafe
        done!(LibCrypto.x509_set_version(x, 2), "X509_set_version")
        done!(LibCrypto.x509_set_public_key(x, key), "X509_set_pubkey")
        # Nobody reads these dates, so one that could not be set costs nothing.
        LibCrypto.x509_gmtime_adj(LibCrypto.channel_x509_not_before(x), -BACKDATED.total_seconds.to_i64)
        LibCrypto.x509_gmtime_adj(LibCrypto.channel_x509_not_after(x), LASTS.total_seconds.to_i64)
        raise OpenSSL::Error.new("X509_sign") unless LibCrypto.x509_sign(x, key, NO_DIGEST) > 0
        certificate
      end

      private def self.done!(answer : Int, call : String) : Nil
        raise OpenSSL::Error.new(call) unless answer == 1
      end
    end
  end
end

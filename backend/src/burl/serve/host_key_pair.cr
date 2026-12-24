require "base64"
require "digest/sha256"
require "openssl_ext/pkey/ed25519"
require "../identity"
require "../key_mode"
require "../paths"
require "./home_channel"
require "./host_key_file"

module Burl
  module Serve
    # This machine's host key as an Ed25519 pair (plan 2622, HK1). Home
    # keeps the secret half in `serve_host_key_ed25519`, beside the
    # 32-byte `HostKey` and for the same reasons, sends only the public
    # half in `GET /host`, and signs each reply to a request that carries
    # a nonce (`ReplySignature`). An asker checks that signature with the
    # public half alone.
    #
    # The file holds the 32-byte seed in base64, as an alias key's does
    # (`Identity::Alias`), and is read only at 0600.
    class HostKeyPair
      SEED_BYTES       = 32
      PUBLIC_KEY_BYTES = 32
      SIGNATURE_BYTES  = 64

      # Hashed with the public key to make the v2 fingerprint, so it can
      # never equal `HostKey`'s fingerprint of the same 32 bytes.
      FINGERPRINT_DOMAIN = "burl-host-key-v2\n"

      # The v2 fingerprint's prefix. `HostKey`'s fingerprints start with
      # "SHA256:", so no reader of those can take one of these for one.
      FINGERPRINT_PREFIX = "v2:"

      # What `GET /host` says this key is, beside the key itself.
      VERSION = 2

      # The first string of every reply statement. Burl's other signed
      # statements (`SignedRequest`, `Identity::RootSign`, link halves,
      # attributions) each start with a tag of their own, so a reply's
      # signature can never be read as one of them.
      REPLY_TAG = "burl host reply v2"

      getter public_key : Bytes

      def initialize(@seed : Bytes)
        raise ArgumentError.new("a host key pair's seed is #{SEED_BYTES} bytes") unless @seed.size == SEED_BYTES
        @public_key = OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).raw_public_key
      end

      def self.from_seed(seed : Bytes) : HostKeyPair
        new(seed)
      end

      def self.generate : HostKeyPair
        new(OpenSSL::PKey::Ed25519.generate.raw_private_key)
      end

      # What a listener needs to answer on the channel under this key
      # (`HomeChannel`). The secret half stays in here.
      def channel_context : OpenSSL::SSL::Context::Server
        HomeChannel.server_context(OpenSSL::PKey::Ed25519.from_raw_private_key(@seed))
      end

      def fingerprint : String
        self.class.fingerprint_of(@public_key)
      end

      def self.fingerprint_of(public_key : Bytes) : String
        digest = Digest::SHA256.digest(FINGERPRINT_DOMAIN.to_slice + public_key)
        "#{FINGERPRINT_PREFIX}#{Base64.strict_encode(digest).rstrip('=')}"
      end

      # What a reply's signature covers: the tag, the request's method,
      # its path and query as home received them (a router's mount
      # included), the status sent, the asker's nonce, and the SHA-256 the
      # reply declares in `Host::DIGEST_HEADER` (empty when it declares
      # none), as SSH strings. A streamed body is covered by that digest,
      # which the asker checks the body against.
      def self.reply_statement(method : String, resource : String, status : Int32, nonce : String,
                               digest : String = "") : Bytes
        SshAgent::Writer.build do |w|
          w.string(REPLY_TAG)
          w.string(method.upcase)
          w.string(resource)
          w.string(status.to_s)
          w.string(nonce)
          w.string(digest)
        end
      end

      # The reply's signature, in base64, as `Host::HOST_SIGNATURE_HEADER`
      # carries it. In SSHSIG form under Identity's namespace, as every
      # statement burl signs is.
      def sign_reply(method : String, resource : String, status : Int32, nonce : String,
                     digest : String = "") : String
        statement = self.class.reply_statement(method, resource, status, nonce, digest)
        signature = OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Identity.signed_data(statement))
        Base64.strict_encode(signature)
      end

      # Whether `signature` (base64, as the header carries it) is
      # `public_key`'s over this reply. False for a missing or unreadable
      # one.
      def self.reply_signed?(public_key : Bytes, method : String, resource : String, status : Int32,
                             nonce : String, signature : String?, digest : String = "") : Bool
        return false unless signature
        bytes = begin
          Base64.decode(signature)
        rescue Base64::Error
          return false
        end
        Identity.verify?(public_key, reply_statement(method, resource, status, nonce, digest), bytes)
      end

      # `${XDG_CONFIG_HOME:-~/.config}/burl/serve_host_key_ed25519`.
      def self.path : String
        File.join(Burl::Paths.config_dir, "serve_host_key_ed25519")
      end

      # Reads the pair at `path`, minting one when there is none. A file
      # others can read, or one that holds no seed, is refused and left as
      # it is, for `HostKey.load`'s reason: a key that changed, or that
      # someone else holds, is what an impostor looks like.
      #
      # A minted pair is created by `HostKeyFile`, and the pair returned is
      # always the one read back from `path`, so a process that lost a
      # race to create it serves the winner's. `before_link` is
      # `HostKeyFile.create`'s.
      def self.load(path : String = self.path, before_link : Proc(String, Nil)? = nil) : HostKeyPair
        unless File.exists?(path)
          seed = OpenSSL::PKey::Ed25519.generate.raw_private_key
          HostKeyFile.create(path, Base64.strict_encode(seed) + "\n", before_link)
        end
        read(path)
      rescue ex : File::Error | IO::Error | OpenSSL::Error
        raise HostKey::Error.new("cannot read or create the host key at #{path}: #{ex.message}")
      end

      # The fingerprint of the pair at `path`, or nil when there is none
      # yet. Never mints one, as `HostKey.fingerprint_at` never does.
      def self.fingerprint_at(path : String = self.path) : String?
        return nil unless File.exists?(path)
        read(path).fingerprint
      rescue ex : File::Error | IO::Error | OpenSSL::Error
        raise HostKey::Error.new("cannot read the host key at #{path}: #{ex.message}")
      end

      # The pair at `path`, or nil when there is no file there. Makes
      # nothing, so a program that only checks a signature writes no key.
      # Raises `HostKey::Error` for a file it will not use.
      #
      # The last pair read is kept with the file's text, since working a
      # public key out of a seed costs as much as a verification. Each call
      # still reads the file, so a replaced key is seen at once.
      def self.existing(path : String = self.path) : HostKeyPair?
        return nil unless File.exists?(path)
        text = text_at(path)
        @@existing_lock.synchronize do
          kept = @@existing
          next kept[2] if kept && kept[0] == path && kept[1] == text
          pair = parse(path, text)
          @@existing = {path, text, pair}
          pair
        end
      rescue ex : File::Error | IO::Error | OpenSSL::Error
        raise HostKey::Error.new("cannot read the host key at #{path}: #{ex.message}")
      end

      @@existing : {String, String, HostKeyPair}?
      @@existing_lock = Mutex.new

      # Signs `statement` as every signature of this key is made
      # (`Identity.signed_data`), for `Identity.verify?` with the public
      # half. The statement's first string is its own tag.
      def sign(statement : Bytes) : Bytes
        OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Identity.signed_data(statement))
      end

      private def self.read(path : String) : HostKeyPair
        parse(path, text_at(path))
      end

      # The file's text, read only when nobody else can read the file.
      private def self.text_at(path : String) : String
        mode = KeyMode.of(path)
        raise HostKey::Error.new(KeyMode.sentence("the host key", path, mode)) if KeyMode.wide?(mode)
        File.read(path)
      end

      private def self.parse(path : String, text : String) : HostKeyPair
        seed = begin
          Base64.decode(text.strip)
        rescue Base64::Error
          raise HostKey::Error.new("the host key #{path} is not a #{SEED_BYTES}-byte Ed25519 seed")
        end
        raise HostKey::Error.new("the host key #{path} is not a #{SEED_BYTES}-byte Ed25519 seed") unless seed.size == SEED_BYTES
        new(seed)
      end
    end
  end
end

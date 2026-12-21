require "openssl/hmac"
require "digest/sha256"
require "random/secure"
require "base64"
require "../key_mode"
require "./host_key_pair"

module Burl
  module Serve
    # This machine's identity as a *host*, and the fingerprint a client
    # pins (ADR-0034's security section, ticket #323).
    #
    # ## The gap this closes, and the gap it does not
    #
    # ADR-0034 stated the limit as a bounded claim rather than leaving it
    # to be found: "the code authenticates the client to the host, and
    # not the host to the client. Nothing stops another machine on the
    # LAN answering on an address you typed, or (once discovery exists)
    # advertising itself as your burl. The natural fix is the SSH model
    # -- a host key whose fingerprint is shown beside the code, pinned on
    # first use."
    #
    # This is that, with **one honest substitution**, and the substitution
    # is the whole reason this comment is long. SSH's host key is
    # asymmetric: the client holds only a public half, the server proves
    # possession by signing, and a client that has never connected before
    # can still verify a fingerprint it was told out of band without ever
    # learning anything secret. **That is not reachable here.** Measured
    # on Crystal 1.19.1 rather than assumed: the stdlib's `openssl/`
    # directory is `algorithm, bio, cipher, digest, error, hmac,
    # lib_crypto, lib_ssl, md5, pkcs5, sha1, ssl, x509` -- there is no
    # `EVP_PKEY` binding anywhere in it, no signing primitive, and no
    # Ed25519. ADR-0034 §5's "zero new dependencies" and ADR-0015's bar
    # for taking one both apply, and hand-writing FFI to a signing API is
    # not a thing to do in passing.
    #
    # Ed25519 has been reachable since plan 420 took `openssl_ext`, and
    # the host now also holds a real pair, `HostKeyPair` (plan 2622, HK1):
    # `/host` sends its public half, and it signs every reply to a request
    # that carries a nonce. This key, its fingerprint and its proof are
    # unchanged beside it.
    #
    # So the key here is 32 secret bytes, the fingerprint is its SHA-256,
    # and the host proves possession by **handing the key over behind the
    # gate**. What that buys and what it costs:
    #
    # - **It defeats the impostor ADR-0034 named.** A machine that is not
    #   this one cannot produce bytes hashing to this fingerprint, so an
    #   address typed one digit wrong, or a future `_burl._tcp` name
    #   somebody squats, is caught before a byte of database moves.
    # - **It gives TOFU its teeth across sessions**, which is the part the
    #   TOTP seed could never do: that seed is minted per serve session,
    #   so under it every connection is a first connection and a pin
    #   would mean nothing. This key persists, so "the host you fetched
    #   from last week" is a checkable claim.
    # - **It does not survive an eavesdropper.** Anybody who reads one
    #   honest exchange off the cleartext LAN learns the key and can
    #   impersonate afterwards. That is not a regression -- the same
    #   eavesdropper already has the whole `.burl` -- but it is the
    #   reason ADR-0034 says TLS "becomes worth having at the same moment
    #   host authentication does, and should arrive with it". It still
    #   should.
    # - **It does not survive a live relay.** An attacker in the path can
    #   forward the code to the real host and echo its key back. Beating
    #   that needs channel binding, which needs TLS. Same sentence.
    # - **The code reaches the host before the host is verified**, because
    #   `/host` is behind the gate and something has to speak first.
    #   Deliberate, and it costs nothing that was not already spent: the
    #   channel is cleartext, so the code is on the wire in either
    #   ordering. The alternative -- an ungated `/host` -- would hand the
    #   key to every stranger on the network and make the fingerprint
    #   prove nothing at all, which is a worse trade by a wide margin.
    #
    # ## Why it is not in the `.burl`
    #
    # `DeviceId`'s reason, and #224's. A secret a file carries is a secret
    # every copy of that file carries, and "two byte-identical `.burl`
    # files are the same file, and `cp` makes two of them". A host key
    # inside the database would identify a *lineage of files* rather than
    # a machine, which is precisely the failure ADR-0034 §2 exists to
    # stop. So it lives beside `device_id` in system config, where the
    # answer is allowed to be different on every machine that opens the
    # same `.burl`.
    class HostKey
      # 32 bytes: the HMAC-SHA256 block-matched length, and enough that
      # the fingerprint is a second-preimage problem rather than a search.
      KEY_BYTES = 32

      # Domain separation, so the fingerprint of a key can never collide
      # with a proof computed over one. Versioned because a rotation to a
      # real signature scheme -- the day one is reachable without a shard
      # -- should be a fingerprint a client can tell apart from this one
      # rather than silently the same shape.
      FINGERPRINT_DOMAIN = "burl-host-key-v1\n"
      PROOF_DOMAIN       = "burl-host-proof-v1\n"

      getter key : Bytes

      # The Ed25519 pair home serves with beside this key (plan 2622,
      # HK1): `GET /host` sends its public half, and each reply to a
      # request with a nonce is signed with it. Every caller names it:
      # `load` reads the one on disk, and `generate` makes one held only
      # in memory, so one host never answers with two.
      getter pair : HostKeyPair

      def initialize(@key : Bytes, @pair : HostKeyPair)
        raise ArgumentError.new("a host key is #{KEY_BYTES} bytes") unless @key.size == KEY_BYTES
      end

      # OpenSSH's own spelling -- `SHA256:` and unpadded base64 -- rather
      # than a format burl invents. Somebody comparing two of these on two
      # screens has done it before, and a convention that needs no
      # explaining is worth more here than four saved characters.
      def fingerprint : String
        self.class.fingerprint_of(@key)
      end

      def self.fingerprint_of(key : Bytes) : String
        digest = Digest::SHA256.digest(FINGERPRINT_DOMAIN.to_slice + key)
        "SHA256:#{Base64.strict_encode(digest).rstrip('=')}"
      end

      # The fingerprint this machine shows for itself: its key pair's
      # (plan 2622, HK6d). A pin and a paired credential still compare
      # `fingerprint`.
      def shown_fingerprint : String
        @pair.fingerprint
      end

      # What the host answers when a client asks it to prove that the key
      # it just handed over is being held by the machine answering *this*
      # request.
      #
      # Bound to a nonce the client chose, so a proof recorded off one
      # exchange cannot be replayed into another -- which stops a splice
      # where somebody relays `/host` to the real host and answers `/burl`
      # themselves. It does not stop somebody who has the key, and nothing
      # symmetric can.
      def proof(nonce : String) : String
        OpenSSL::HMAC.hexdigest(:sha256, @key, PROOF_DOMAIN + nonce)
      end

      def self.proof_with(key : Bytes, nonce : String) : String
        OpenSSL::HMAC.hexdigest(:sha256, key, PROOF_DOMAIN + nonce)
      end

      def hex : String
        @key.hexstring
      end

      # The key's bytes from its 64 lowercase hex characters, as the file
      # and `/host` spell it. Bytes, not a `HostKey`: an asker holds the
      # key it was sent and no pair.
      def self.key_from_hex(hex : String) : Bytes
        legible = hex.size == KEY_BYTES * 2 &&
                  hex.each_char.all? { |c| c.ascii_number? || ('a'..'f').includes?(c) }
        raise ArgumentError.new("a host key is #{KEY_BYTES * 2} hex characters") unless legible
        hex.hexbytes
      end

      # A key and a pair held only in memory, never written: `Serve::Host`'s
      # default, so building a server touches nothing on the machine.
      def self.generate : HostKey
        new(Random::Secure.random_bytes(KEY_BYTES), HostKeyPair.generate)
      end

      # `${XDG_CONFIG_HOME:-~/.config}/burl/serve_host_key`, beside
      # `device_id` and `settings.json`, for `DeviceId.path`'s reasons --
      # and through `Burl::Paths` since #94, so "beside" is a fact about
      # one function rather than three that happened to agree.
      def self.path : String
        File.join(Burl::Paths.config_dir, "serve_host_key")
      end

      # Read the key at `path`, minting one if there is none.
      #
      # **A failure here is a refusal, not a fallback.** `DeviceId` shrugs
      # at an unwritable config directory and carries on with a
      # process-local id, because the cost of that is sort keys that
      # order fine and merely stop converging. The cost here would be a
      # host key that changes every time the server starts, which makes
      # every client's pin fail and teaches the person at the other screen
      # that a changed fingerprint is normal -- which is the one lesson
      # that must never be taught, since it is also what an impostor looks
      # like.
      #
      # A key file others can read is refused too, for the same reason: a
      # host key someone else holds is a host key an impostor can answer
      # with.
      #
      # The pair at `pair_path` is read, or minted, the same way, and is
      # refused on the same terms (`HostKeyPair.load`). Both files are
      # created by `HostKeyFile`, and both are always read back from disk,
      # so a process that lost a race to create one serves the winner's.
      # `before_link` is `HostKeyFile.create`'s, for both.
      def self.load(path : String = self.path, pair_path : String = HostKeyPair.path,
                    before_link : Proc(String, Nil)? = nil) : HostKey
        new(load_key(path, before_link), HostKeyPair.load(pair_path, before_link))
      end

      private def self.load_key(path : String, before_link : Proc(String, Nil)?) : Bytes
        unless File.exists?(path)
          HostKeyFile.create(path, Random::Secure.random_bytes(KEY_BYTES).hexstring + "\n", before_link)
        end
        mode = KeyMode.of(path)
        raise Error.new(KeyMode.sentence("the host key", path, mode)) if KeyMode.wide?(mode)
        existing = File.read(path).strip
        return key_from_hex(existing) unless existing.empty?
        # An empty key file gets a new key written into it in place.
        minted = Random::Secure.random_bytes(KEY_BYTES)
        File.open(path, "w", perm: File::Permissions.new(0o600)) do |file|
          file.puts(minted.hexstring)
        end
        minted
      rescue ex : ArgumentError
        raise ex
      rescue ex : File::Error | IO::Error
        raise Error.new("cannot read or create the host key at #{path}: #{ex.message}")
      end

      # The fingerprint of the key at `path`, or nil when there is none
      # yet. Never mints a key or a pair: for a reader that only needs to
      # recognise this machine's own server (the Serve panel's list, plan
      # 411 D1-2), and must not create the key a later server would be
      # pinned by.
      def self.fingerprint_at(path : String = self.path) : String?
        return nil unless File.exists?(path)
        existing = File.read(path).strip
        existing.empty? ? nil : fingerprint_of(key_from_hex(existing))
      rescue ex : File::Error | IO::Error
        raise Error.new("cannot read the host key at #{path}: #{ex.message}")
      end

      class Error < Exception; end
    end
  end
end

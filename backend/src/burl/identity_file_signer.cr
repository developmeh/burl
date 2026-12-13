require "base64"
require "./identity"
require "./identity_device_signer"
require "./key_mode"

module Burl
  module Identity
    # Signing from the key file itself, for a key with no passphrase (plan
    # 411; Paul, REVIEW 1686 Q5, 2026-11-23: "YES AS A FALLBACK": use the
    # agent when it holds the key, else sign from the file if the key has no
    # passphrase).
    #
    # burl has read only a key's public half until now. This reads the
    # private half of one kind of file: an unencrypted OpenSSH `ed25519` key
    # (`cipher none`, PROTOCOL.key). A key with a passphrase is never read:
    # only the agent, which holds it unlocked, can sign for it.
    module KeyFile
      MAGIC = "openssh-key-v1\0"

      # The seed and public key of the key at `path`, or why they cannot be
      # read: a sentence for a person, never a stack trace.
      record Read, seed : Bytes?, public_key : Bytes?, why : String?

      # A key file others can read is not read at all, as OpenSSH refuses
      # one, and as an alias key wider than 0600 is refused.
      def self.read(path : String) : Read
        mode = KeyMode.of(path)
        return fail(KeyMode.sentence("the key", path, mode)) if KeyMode.wide?(mode)
        text = File.read(path)
        body = text.lines.reject(&.starts_with?("-----")).join
        data = Base64.decode(body)
        reader = Reader.new(data)
        return fail("#{File.basename(path)} is not an OpenSSH private key") unless reader.magic?(MAGIC)
        cipher = reader.string_text
        kdf = reader.string_text
        reader.string # kdf options
        return fail("#{File.basename(path)} has a passphrase: only ssh-agent can sign for it") unless cipher == "none" && kdf == "none"
        return fail("#{File.basename(path)} holds more than one key") unless reader.uint32 == 1
        reader.string # the public key blob
        private_section = Reader.new(reader.string)
        return fail("#{File.basename(path)} could not be read") unless private_section.uint32 == private_section.uint32
        return fail("#{File.basename(path)} is not an Ed25519 key: burl signs with Ed25519 only") unless private_section.string_text == "ssh-ed25519"
        public_key = private_section.string
        pair = private_section.string
        return fail("#{File.basename(path)} is not a 64-byte Ed25519 key") unless public_key.size == 32 && pair.size == 64
        Read.new(pair[0, 32], public_key, nil)
      rescue ex : File::Error | Base64::Error | IndexError | ArgumentError
        fail("#{File.basename(path)} could not be read: #{ex.message}")
      end

      private def self.fail(why : String) : Read
        Read.new(nil, nil, why)
      end

      # A big-endian reader over the key's binary form.
      class Reader
        def initialize(@data : Bytes)
          @at = 0
        end

        def magic?(text : String) : Bool
          return false if @data.size < text.bytesize
          ok = @data[0, text.bytesize] == text.to_slice
          @at = text.bytesize if ok
          ok
        end

        def uint32 : UInt32
          raise IndexError.new("short key") if @at + 4 > @data.size
          value = IO::ByteFormat::BigEndian.decode(UInt32, @data[@at, 4])
          @at += 4
          value
        end

        def string : Bytes
          size = uint32.to_i
          raise IndexError.new("short key") if size < 0 || @at + size > @data.size
          chunk = @data[@at, size]
          @at += size
          chunk
        end

        def string_text : String
          String.new(string)
        end
      end
    end

    # Why a save that has to sign could not: nothing, or the one reason.
    class KeyFileUnusable < SignRefused
    end

    # Signs with the private key in `root`'s own file.
    class FileSigner
      include Signs

      getter root : Root

      # `read` is how the key file is read: a spec hands in a wrapper to
      # watch what becomes of the seed.
      def initialize(@root : Root, @read : Proc(String, KeyFile::Read) = ->KeyFile.read(String))
      end

      # The key file's reason it cannot sign, or nil when it can.
      def unusable : String?
        read = @read.call(@root.key_path)
        return read.why if read.why
        return "#{File.basename(@root.key_path)} is not the key #{@root.fingerprint} names" unless read.public_key == @root.public_key
        nil
      end

      def sign(statement : Bytes) : Bytes
        read = @read.call(@root.key_path)
        seed = read.seed
        begin
          if why = read.why
            raise KeyFileUnusable.new(why)
          end
          raise KeyFileUnusable.new("#{File.basename(@root.key_path)} is not the key #{@root.fingerprint} names") unless read.public_key == @root.public_key
          signature = OpenSSL::PKey::Ed25519.from_raw_private_key(seed.not_nil!).sign(Identity.signed_data(statement))
          unless Identity.verify?(@root.public_key, statement, signature)
            raise BadSignature.new("the key file's signature does not verify against #{@root.fingerprint}; nothing was written")
          end
          signature
        ensure
          # The seed stays in this one slice, and is zeroed with the
          # signing done, as `SshAgent::Client#add_ed25519` zeroes its
          # buffer (security pass 2, N2).
          seed.try(&.fill(0_u8))
        end
      end
    end

    # The agent first, and the key file only when the agent does not hold the
    # key (no agent, or one without it) and the file can sign. An agent that
    # does not answer is not a reason to fall back: it may be waiting for a
    # confirmation the person set on purpose.
    class AgentOrFileSigner
      include Signs

      getter root : Root

      def initialize(@agent : Signer, @file : FileSigner)
        @root = @agent.root
      end

      def sign(statement : Bytes) : Bytes
        @agent.sign(statement)
      rescue ex : NoAgent | KeyNotInAgent
        raise ex unless @file.unusable.nil?
        @file.sign(statement)
      end
    end
  end
end

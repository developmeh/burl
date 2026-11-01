require "socket"
require "base64"
require "digest/sha256"

module Burl
  # A client for ssh-agent, over the socket `SSH_AUTH_SOCK` names (plan 411,
  # ID1-ROOT, note 1105). It lists the agent's keys, asks it to sign, and
  # adds a key to it. The private half of a machine's root stays in the
  # agent: burl never reads it, so nothing here signs and nothing here
  # needs OpenSSL. Whoever holds a signature verifies it with openssl_ext's
  # `OpenSSL::PKey::Ed25519.from_raw_public_key` and `Identity#public_key`.
  #
  # The wire format is draft-miller-ssh-agent: every message is a uint32
  # length, a type byte and its contents, with integers big-endian and a
  # "string" a uint32 length followed by that many bytes. Only Ed25519 is
  # signed with or added, because Paul ruled the root is an SSH Ed25519 key
  # (REVIEW 1097, item 1). Other keys are still listed, so the walkthrough
  # can say why it does not offer them.
  module SshAgent
    ENV_VAR = "SSH_AUTH_SOCK"

    ED25519 = "ssh-ed25519"

    # OpenSSH refuses a message longer than this (`AGENT_MAX_LEN` in its
    # `authfd.c`), so a longer answer is not a message from an agent.
    MAX_MESSAGE = 256 * 1024

    # An agent may ask a person before it signs (`ssh-add -c`), so this is
    # long enough for someone to answer and short enough that a hung agent
    # does not hang a write for good.
    TIMEOUT = 60.seconds

    FAILURE          =  5u8
    SUCCESS          =  6u8
    REQUEST_IDS      = 11u8
    IDENTITIES       = 12u8
    SIGN_REQUEST     = 13u8
    SIGN_RESPONSE    = 14u8
    ADD_IDENTITY     = 17u8
    EXTENDED_FAILURE = 30u8

    class Error < Exception
    end

    # No agent to talk to: `SSH_AUTH_SOCK` is unset, or nothing answers on
    # the socket it names.
    class NoAgent < Error
    end

    # The agent answered, and said no. OpenSSH's agent gives the same
    # answer when it is locked and when it does not hold the key, so the
    # message names both and the fix for each.
    class Refused < Error
    end

    # A key that is not Ed25519, refused before anything is sent.
    class NotEd25519 < Error
    end

    # The agent sent something this client cannot read.
    class ProtocolError < Error
    end

    # One key the agent holds: its public blob in SSH wire form, which
    # starts with the key type, and the comment it was added with.
    struct Identity
      getter blob : Bytes
      getter comment : String
      getter key_type : String

      def initialize(@blob : Bytes, @comment : String)
        @key_type = Reader.new(@blob).string_utf8
      end

      def ed25519? : Bool
        @key_type == ED25519
      end

      # The 32 raw bytes of an Ed25519 public key, which is what
      # `OpenSSL::PKey::Ed25519.from_raw_public_key` takes.
      def public_key : Bytes
        raise NotEd25519.new("#{label} is a #{@key_type} key; burl signs with Ed25519 keys only") unless ed25519?
        reader = Reader.new(@blob)
        reader.string
        key = reader.string
        raise ProtocolError.new("#{label}: an Ed25519 public key is 32 bytes, this one is #{key.size}") unless key.size == 32
        key
      end

      # The fingerprint `ssh-keygen -l` and `ssh-add -l` print for this key.
      def fingerprint : String
        "SHA256:" + Base64.strict_encode(Digest::SHA256.digest(@blob)).rstrip('=')
      end

      def label : String
        @comment.empty? ? fingerprint : "#{fingerprint} (#{@comment})"
      end

      # The blob for a raw Ed25519 public key, so a key held only as its 32
      # bytes can be looked up and signed with.
      def self.ed25519(public_key : Bytes, comment = "") : Identity
        new(Writer.build { |w| w.string(ED25519); w.string(public_key) }, comment)
      end
    end

    # A connection to one agent. Each request waits for its answer before
    # the next is sent, so one client must not be shared between fibers.
    class Client
      # Connects to the agent `SSH_AUTH_SOCK` names, or to `path` when one
      # is given. Specs always pass a path, so they never reach the agent
      # of the person running them.
      def self.connect(path : String? = ENV[ENV_VAR]?) : Client
        if path.nil? || path.empty?
          raise NoAgent.new("#{ENV_VAR} is not set, so there is no ssh-agent to ask. Start one with `eval $(ssh-agent)`, then run ssh-add.")
        end
        begin
          socket = UNIXSocket.new(path)
        rescue ex : Socket::Error | IO::Error | ArgumentError
          # ArgumentError: a path longer than a socket address holds (107
          # bytes on Linux), which no agent can be listening on.
          raise NoAgent.new("No ssh-agent answers on #{path} (#{ENV_VAR}): #{ex.message}")
        end
        socket.read_timeout = TIMEOUT
        socket.write_timeout = TIMEOUT
        new(socket)
      end

      def self.open(path : String? = ENV[ENV_VAR]?, &)
        client = connect(path)
        begin
          yield client
        ensure
          client.close
        end
      end

      def initialize(@io : IO)
      end

      def close : Nil
        @io.close
      end

      # Every key the agent holds, Ed25519 or not. A locked agent answers
      # with none.
      def identities : Array(Identity)
        type, reader = request(Writer.build { |w| w.byte(REQUEST_IDS) })
        raise refused("would not list its keys") if refusal?(type)
        expect(type, IDENTITIES, "a list of keys")
        Array(Identity).new(reader.uint32) do
          blob = reader.string
          Identity.new(blob, reader.string_utf8)
        end
      end

      def ed25519_identities : Array(Identity)
        identities.select(&.ed25519?)
      end

      # The agent's 64-byte Ed25519 signature over `data`. Verify it before
      # trusting it: this client checks its shape, not its truth.
      def sign(identity : Identity, data : Bytes | String) : Bytes
        identity.public_key # refuses a key that is not Ed25519 before asking
        type, reader = request(Writer.build do |w|
          w.byte(SIGN_REQUEST)
          w.string(identity.blob)
          w.string(data.to_slice)
          w.uint32(0)
        end)
        if refusal?(type)
          raise Refused.new("ssh-agent would not sign with #{identity.label}: " \
                            "the key is not loaded, or the agent is locked. " \
                            "Run ssh-add to load it, or ssh-add -X to unlock the agent.")
        end
        expect(type, SIGN_RESPONSE, "a signature")
        signature = Reader.new(reader.string)
        algorithm = signature.string_utf8
        raise ProtocolError.new("ssh-agent signed with #{algorithm}, not #{ED25519}") unless algorithm == ED25519
        bytes = signature.string
        raise ProtocolError.new("an Ed25519 signature is 64 bytes, ssh-agent sent #{bytes.size}") unless bytes.size == 64
        bytes
      end

      # Adds an Ed25519 key to the agent. `seed` is the 32-byte private key
      # (openssl_ext's `raw_private_key`); SSH's wire form wants the seed
      # followed by the public key.
      def add_ed25519(seed : Bytes, public_key : Bytes, comment : String) : Nil
        raise ArgumentError.new("an Ed25519 private key is 32 bytes, not #{seed.size}") unless seed.size == 32
        raise ArgumentError.new("an Ed25519 public key is 32 bytes, not #{public_key.size}") unless public_key.size == 32
        secret = Bytes.new(64)
        seed.copy_to(secret)
        public_key.copy_to(secret + 32)
        type, _ = request(Writer.build do |w|
          w.byte(ADD_IDENTITY)
          w.string(ED25519)
          w.string(public_key)
          w.string(secret)
          w.string(comment)
        end)
        secret.fill(0)
        raise refused("would not add #{Identity.ed25519(public_key, comment).label}") if refusal?(type)
        expect(type, SUCCESS, "success")
      end

      private def refusal?(type : UInt8) : Bool
        type == FAILURE || type == EXTENDED_FAILURE
      end

      private def refused(what : String) : Refused
        Refused.new("ssh-agent #{what}: is the agent locked? Run ssh-add -X to unlock it.")
      end

      private def expect(type : UInt8, want : UInt8, what : String) : Nil
        raise ProtocolError.new("ssh-agent answered message type #{type} where #{what} (type #{want}) was expected") unless type == want
      end

      private def request(message : Bytes) : {UInt8, Reader}
        @io.write_bytes(message.size.to_u32, IO::ByteFormat::BigEndian)
        @io.write(message)
        @io.flush
        size = @io.read_bytes(UInt32, IO::ByteFormat::BigEndian)
        raise ProtocolError.new("ssh-agent sent an empty message") if size == 0
        raise ProtocolError.new("ssh-agent sent a #{size}-byte message, over the #{MAX_MESSAGE}-byte limit") if size > MAX_MESSAGE
        answer = Bytes.new(size)
        @io.read_fully(answer)
        {answer[0], Reader.new(answer + 1)}
      rescue IO::EOFError
        raise ProtocolError.new("ssh-agent closed the connection mid-answer")
      rescue IO::TimeoutError
        raise Refused.new("ssh-agent did not answer within #{TIMEOUT.total_seconds.to_i} s; is it waiting for a confirmation?")
      end
    end

    # Reads SSH wire types out of a message, refusing one that ends early.
    struct Reader
      def initialize(@bytes : Bytes)
        @at = 0
      end

      def uint32 : UInt32
        IO::ByteFormat::BigEndian.decode(UInt32, take(4i64))
      end

      def string : Bytes
        take(uint32.to_i64)
      end

      def string_utf8 : String
        String.new(string)
      end

      private def take(count : Int64) : Bytes
        if @at + count > @bytes.size
          raise ProtocolError.new("ssh-agent's message ends #{@at + count - @bytes.size} bytes early")
        end
        slice = @bytes[@at, count.to_i]
        @at += count.to_i
        slice
      end
    end

    struct Writer
      def self.build(&) : Bytes
        io = IO::Memory.new
        yield new(io)
        io.to_slice
      end

      def initialize(@io : IO::Memory)
      end

      def byte(value : UInt8) : Nil
        @io.write_byte(value)
      end

      def uint32(value : Int) : Nil
        @io.write_bytes(value.to_u32, IO::ByteFormat::BigEndian)
      end

      def string(value : Bytes | String) : Nil
        bytes = value.to_slice
        uint32(bytes.size)
        @io.write(bytes)
      end
    end
  end
end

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

    # One request's whole deadline, from the first byte sent to the last
    # byte read. An agent may ask a person before it signs (`ssh-add -c`),
    # so this is long enough for someone to answer and short enough that a
    # hung agent does not hang a write for good.
    TIMEOUT = 60.seconds

    # A request goes out in pieces this size, so the deadline is checked
    # between them rather than once for the whole write.
    WRITE_CHUNK = 4096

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

    # The agent did not answer within the deadline. A `Refused`, so every
    # caller that already handles a refusal handles this, and one that
    # can say more (burl-ui: a prompt may be waiting) rescues it first.
    class Timeout < Refused
      # What the request that ran out was given: the client's `timeout`
      # when it was sent. A caller with one deadline over several requests
      # gives each only what is left, and this is how a spec sees that it
      # did (plan 281 LOADBOUNDS-3).
      getter budget : Time::Span

      def initialize(message : String, @budget : Time::Span)
        super(message)
      end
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
    #
    # A request that fails partway (a timeout, a short read, an answer the
    # client cannot read) leaves the connection out of step: the agent may
    # still send the answer, and the next request would read it as its own.
    # So that connection is closed and never used again. A client made by
    # `connect` opens a new one for its next request; one made from an IO
    # refuses.
    class Client
      # Connects to the agent `SSH_AUTH_SOCK` names, or to `path` when one
      # is given. Specs always pass a path, so they never reach the agent
      # of the person running them.
      def self.connect(path : String? = ENV[ENV_VAR]?, timeout : Time::Span = TIMEOUT) : Client
        if path.nil? || path.empty?
          raise NoAgent.new("#{ENV_VAR} is not set, so there is no ssh-agent to ask. Start one with `eval $(ssh-agent)`, then run ssh-add.")
        end
        new(socket(path), timeout, path)
      end

      def self.open(path : String? = ENV[ENV_VAR]?, timeout : Time::Span = TIMEOUT, &)
        client = connect(path, timeout)
        begin
          yield client
        ensure
          client.close
        end
      end

      protected def self.socket(path : String) : UNIXSocket
        socket = UNIXSocket.new(path)
        # Unbuffered writes, so the request holding a private key is not
        # copied into a write buffer that `add_ed25519` cannot zero.
        socket.sync = true
        socket
      rescue ex : Socket::Error | IO::Error | ArgumentError
        # ArgumentError: a path longer than a socket address holds (107
        # bytes on Linux), which no agent can be listening on.
        raise NoAgent.new("No ssh-agent answers on #{path} (#{ENV_VAR}): #{ex.message}")
      end

      CUT_SHORT = "The connection to ssh-agent was closed after a request failed partway; connect again."
      UNUSABLE  = "The connection to ssh-agent was closed after it sent an answer this client could not use; connect again."

      @io : IO?
      @closed = false
      # Why the last connection was closed, said to a client that cannot
      # open another.
      @poisoned_by = CUT_SHORT

      # Each request's whole deadline; a caller with one deadline over
      # several requests narrows it between them.
      property timeout : Time::Span

      def initialize(io : IO, @timeout : Time::Span = TIMEOUT, @path : String? = nil)
        @io = io
      end

      def close : Nil
        @closed = true
        @io.try &.close
        @io = nil
      end

      # Every key the agent holds, Ed25519 or not. A locked agent answers
      # with none.
      def identities : Array(Identity)
        poisoning do
          type, reader = request(Writer.frame { |w| w.byte(REQUEST_IDS) })
          raise refused("would not list its keys") if refusal?(type)
          expect(type, IDENTITIES, "a list of keys")
          count = reader.uint32
          # Each key is at least two empty strings, so a count the rest of
          # the answer cannot hold is refused before anything is allocated.
          if count > reader.remaining // 8
            raise ProtocolError.new("ssh-agent lists #{count} keys with #{reader.remaining} bytes left to hold them")
          end
          Array(Identity).new(count.to_i) do
            blob = reader.string
            Identity.new(blob, reader.string_utf8)
          end
        end
      end

      def ed25519_identities : Array(Identity)
        identities.select(&.ed25519?)
      end

      # The agent's 64-byte Ed25519 signature over `data`. Verify it before
      # trusting it: this client checks its shape, not its truth.
      def sign(identity : Identity, data : Bytes | String) : Bytes
        identity.public_key # refuses a key that is not Ed25519 before asking
        poisoning do
          type, reader = request(Writer.frame do |w|
            w.byte(SIGN_REQUEST)
            w.string(identity.blob)
            w.string(data.to_slice)
            w.uint32(0)
          end)
          if refusal?(type)
            raise Refused.new("ssh-agent would not sign with #{identity.label}. " \
                              "The key is not loaded (run ssh-add), the agent is locked (run ssh-add -X), " \
                              "or the key asks for a confirmation that was declined or could not be shown " \
                              "(a key added with ssh-add -c needs an askpass program).")
          end
          expect(type, SIGN_RESPONSE, "a signature")
          signature = Reader.new(reader.string)
          algorithm = signature.string_utf8
          raise ProtocolError.new("ssh-agent signed with #{algorithm}, not #{ED25519}") unless algorithm == ED25519
          bytes = signature.string
          raise ProtocolError.new("an Ed25519 signature is 64 bytes, ssh-agent sent #{bytes.size}") unless bytes.size == 64
          bytes
        end
      end

      # Adds an Ed25519 key to the agent. `seed` is the 32-byte private key
      # (openssl_ext's `raw_private_key`); SSH's wire form wants the seed
      # followed by the public key.
      #
      # The request holding the seed is built in a buffer sized exactly, so
      # it is never reallocated and leaves no copy behind, and it is zeroed
      # once sent. The caller's `seed` is the caller's to zero.
      def add_ed25519(seed : Bytes, public_key : Bytes, comment : String) : Nil
        raise ArgumentError.new("an Ed25519 private key is 32 bytes, not #{seed.size}") unless seed.size == 32
        raise ArgumentError.new("an Ed25519 public key is 32 bytes, not #{public_key.size}") unless public_key.size == 32
        size = 4 + 1 + (4 + ED25519.bytesize) + (4 + 32) + (4 + 64) + (4 + comment.bytesize)
        message = Writer.frame(size) do |w|
          w.byte(ADD_IDENTITY)
          w.string(ED25519)
          w.string(public_key)
          w.uint32(64)
          w.raw(seed)
          w.raw(public_key)
          w.string(comment)
        end
        poisoning do
          type, _ = begin
            request(message)
          ensure
            message.fill(0)
          end
          raise Refused.new("ssh-agent would not add #{Identity.ed25519(public_key, comment).label}. The agent may be locked (run ssh-add -X), or it may not accept this kind of key.") if refusal?(type)
          expect(type, SUCCESS, "success")
        end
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

      # A request cut short has already closed its connection; one that
      # failed after a whole answer closes it here.
      private def poisoning(&)
        yield
      rescue ex : ProtocolError
        poison(UNUSABLE) if @io
        raise ex
      end

      private def poison(reason : String) : Nil
        @io.try &.close
        @io = nil
        @poisoned_by = reason
      end

      private def connection : IO
        if io = @io
          return io
        end
        raise NoAgent.new("This ssh-agent client was closed.") if @closed
        path = @path
        raise NoAgent.new(@poisoned_by) unless path
        @io = self.class.socket(path)
      end

      # Sends one framed message and reads one answer, all inside one
      # deadline. A socket's own timeouts bound each wait, not the request,
      # so each wait is given only what is left of the deadline.
      private def request(message : Bytes) : {UInt8, Reader}
        io = connection
        deadline = Time.instant + @timeout
        offset = 0
        while offset < message.size
          io.as(Socket).write_timeout = left(deadline) if io.is_a?(Socket)
          chunk = message[offset, Math.min(WRITE_CHUNK, message.size - offset)]
          io.write(chunk)
          offset += chunk.size
        end
        io.flush
        header = read(io, Bytes.new(4), deadline)
        size = IO::ByteFormat::BigEndian.decode(UInt32, header)
        raise ProtocolError.new("ssh-agent sent an empty message") if size == 0
        if size > MAX_MESSAGE
          # The answer is left unread, so the connection is out of step.
          poison(CUT_SHORT)
          raise ProtocolError.new("ssh-agent sent a #{size}-byte message, over the #{MAX_MESSAGE}-byte limit")
        end
        answer = read(io, Bytes.new(size), deadline)
        {answer[0], Reader.new(answer + 1)}
      rescue IO::TimeoutError
        poison(CUT_SHORT)
        raise Timeout.new("ssh-agent did not answer within #{@timeout.total_seconds} s; is it waiting for a confirmation?", @timeout)
      rescue ex : IO::Error
        poison(CUT_SHORT)
        raise ProtocolError.new("ssh-agent closed the connection mid-answer (#{ex.message})")
      end

      private def read(io : IO, buffer : Bytes, deadline : Time::Instant) : Bytes
        filled = 0
        while filled < buffer.size
          io.as(Socket).read_timeout = left(deadline) if io.is_a?(Socket)
          count = io.read(buffer + filled)
          raise IO::EOFError.new if count == 0
          filled += count
        end
        buffer
      end

      private def left(deadline : Time::Instant) : Time::Span
        span = deadline - Time.instant
        raise IO::TimeoutError.new("past the request's deadline") unless span.positive?
        span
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

      def remaining : Int32
        @bytes.size - @at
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

      # A whole message, its length first. Given the exact size, the buffer
      # is never reallocated, so no copy of its contents is left behind.
      def self.frame(size : Int32 = 64, &) : Bytes
        io = IO::Memory.new(size)
        io.write_bytes(0u32)
        yield new(io)
        bytes = io.to_slice
        IO::ByteFormat::BigEndian.encode((bytes.size - 4).to_u32, bytes)
        bytes
      end

      def initialize(@io : IO::Memory)
      end

      def raw(bytes : Bytes) : Nil
        @io.write(bytes)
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

module Burl
  module Discovery
    # DNS names on the wire, and the presentation form burl prints
    # (RFC 1035 §3.1, §4.1.4 and §5.1).
    #
    # ## Why this is the security-relevant half
    #
    # A name is the first thing read out of every mDNS packet, before
    # anything has decided whether the packet is interesting, from
    # anybody on the segment, unsolicited. Two of the three classic ways
    # a DNS parser is broken live here and both are one arithmetic slip
    # away:
    #
    #   - **The compression pointer loop.** A pointer that names its own
    #     offset, or two that name each other, is a `while` that never
    #     ends -- a two-byte packet that hangs a responder. The cure is
    #     not a hop counter, which merely bounds the damage: a pointer
    #     may only point **strictly backwards**, which RFC 1035 already
    #     requires ("a prior occurrence") and which makes a loop
    #     unconstructible rather than survivable. `#hops` is kept anyway,
    #     as a second wall, because the first one is one comparison.
    #   - **The length that runs off the end.** A label claiming 63 bytes
    #     six bytes from the end of the buffer. Every read here is
    #     bounds-checked against the packet rather than against the
    #     record, because compression means a name legitimately reads
    #     backwards into bytes another record owns.
    #
    # And one that is not a memory bug at all, which is the one that
    # would have bitten burl: **a label may contain a dot.** DNS-SD
    # instance names are UTF-8 and routinely do -- `Paul's MacBook 2.0`
    # is a legal instance label. Joining labels with `.` and handing the
    # result to anything that splits on `.` lets an attacker name an
    # instance `evil._burl._tcp.local` and have it read back as a
    # *different service in a different domain*. So the presentation
    # form escapes, RFC 1035 §5.1's way (`\.`, `\\`, `\DDD`), `.labels`
    # is the only supported way back, and nothing in this tree splits a
    # name on a character.
    #
    # ## What it refuses, rather than guesses (ADR-0039)
    #
    # A malformed name is `Refused`, never a truncated name, never an
    # empty one and never "as much as we got". The caller drops the
    # packet. There is no partial credit on a wire format: half a name
    # is a different name.
    module Name
      # RFC 1035 §2.3.4.
      MAX_LABEL =  63
      MAX_WIRE  = 255

      # A second wall behind the backwards-only rule. 128 is far past
      # any real name -- 255 wire bytes cannot hold that many labels --
      # and the point of it is that it is reached only by a packet
      # trying to.
      MAX_HOPS = 128

      # The two high bits of a length byte.
      LABEL_MASK   = 0xC0_u8
      LABEL_PLAIN  = 0x00_u8
      LABEL_OFFSET = 0xC0_u8

      # Read a name at `offset`, and say where the *record* continues.
      #
      # Those are two different numbers whenever a pointer is followed:
      # the name may end deep in an earlier record, and the reader has to
      # carry on two bytes past the pointer. Returning both is what stops
      # a caller from guessing.
      def self.decode(packet : Bytes, offset : Int32) : {String, Int32}
        labels = [] of String
        wire = 0
        hops = 0
        cursor = offset
        after : Int32? = nil

        loop do
          raise Refused.new("a name runs past the end of the packet") if cursor < 0 || cursor >= packet.size
          length = packet[cursor]

          case length & LABEL_MASK
          when LABEL_PLAIN
            if length.zero?
              after ||= cursor + 1
              break
            end
            size = length.to_i
            raise Refused.new("a label claims #{size} bytes, past the packet's #{packet.size}") if cursor + 1 + size > packet.size
            wire += size + 1
            raise Refused.new("a name is longer than #{MAX_WIRE} wire bytes") if wire + 1 > MAX_WIRE
            labels << escape(String.new(packet[cursor + 1, size]))
            cursor += 1 + size
          when LABEL_OFFSET
            raise Refused.new("a compression pointer is cut in half") if cursor + 1 >= packet.size
            target = ((length & ~LABEL_MASK).to_i << 8) | packet[cursor + 1].to_i
            # Strictly backwards. RFC 1035 §4.1.4 says a pointer names "a
            # prior occurrence", and holding it to that refuses forward
            # pointers and a pointer to itself. It does not make a loop
            # unconstructible: a pointer back into the name's own bytes
            # still reads forward to itself again. `MAX_HOPS` and
            # `MAX_WIRE` are what end that, so a loop is survivable and
            # bounded, never infinite.
            raise Refused.new("a compression pointer at #{cursor} points forward to #{target}") if target >= cursor
            after ||= cursor + 2
            hops += 1
            raise Refused.new("a name follows more than #{MAX_HOPS} compression pointers") if hops > MAX_HOPS
            cursor = target
          else
            # 0b01 and 0b10 are reserved and have been since 1987. A
            # parser that guessed here would be guessing about bytes
            # somebody chose on purpose.
            raise Refused.new("a label length byte uses a reserved form (0x#{length.to_s(16)})")
          end
        end

        {labels.join('.'), after || (offset + 1)}
      end

      # The wire form of a presentation name. No compression, which is
      # always legal to emit and never legal to *require* -- and an
      # encoder that compressed would need offsets it does not have.
      def self.encode(name : String) : Bytes
        io = IO::Memory.new
        wire = 1
        labels(name).each do |label|
          bytes = label.to_slice
          raise Refused.new("a label is longer than #{MAX_LABEL} bytes: #{label.inspect}") if bytes.size > MAX_LABEL
          raise Refused.new("a name has an empty label: #{name.inspect}") if bytes.empty?
          wire += bytes.size + 1
          raise Refused.new("a name is longer than #{MAX_WIRE} wire bytes: #{name.inspect}") if wire > MAX_WIRE
          io.write_byte(bytes.size.to_u8)
          io.write(bytes)
        end
        io.write_byte(0_u8)
        io.to_slice
      end

      # RFC 1035 §5.1's escaping, and the reason the round trip is a
      # property rather than an aspiration: `labels(join(escape(l))) == l`
      # for any bytes a label can hold, dots and backslashes included.
      def self.escape(label : String) : String
        String.build do |io|
          label.each_byte do |byte|
            case byte
            when '.'.ord, '\\'.ord
              io << '\\' << byte.unsafe_chr
            when 0x20..0x7E
              io << byte.unsafe_chr
            else
              io << '\\' << byte.to_s.rjust(3, '0')
            end
          end
        end
      end

      # The only supported way from a presentation name back to labels.
      # Nothing in this tree splits a name on `.` -- that is the bug this
      # method exists to make unavailable.
      def self.labels(name : String) : Array(String)
        stripped = name.ends_with?('.') ? name[0...-1] : name
        return [] of String if stripped.empty?

        out = [] of String
        current = IO::Memory.new
        index = 0
        bytes = stripped.to_slice
        while index < bytes.size
          byte = bytes[index]
          case byte
          when '\\'.ord
            raise Refused.new("a name ends in a trailing backslash: #{name.inspect}") if index + 1 >= bytes.size
            nxt = bytes[index + 1]
            if nxt >= '0'.ord && nxt <= '9'.ord
              raise Refused.new("a decimal escape is cut short: #{name.inspect}") if index + 3 >= bytes.size
              digits = String.new(bytes[index + 1, 3])
              value = digits.to_i?
              raise Refused.new("a decimal escape is not three digits: #{name.inspect}") unless value && value <= 255
              current.write_byte(value.to_u8)
              index += 4
            else
              current.write_byte(nxt)
              index += 2
            end
          when '.'.ord
            out << current.to_s
            current = IO::Memory.new
            index += 1
          else
            current.write_byte(byte)
            index += 1
          end
        end
        out << current.to_s
        out
      end

      # Whether `name` sits directly under `suffix`, compared label by
      # label and case-insensitively (DNS is, RFC 4343). Never a
      # `String#ends_with?`, which is exactly how `evil._burl._tcp.local`
      # gets to be a `_burl._tcp.local` service.
      def self.child_of?(name : String, suffix : String) : Bool
        mine = labels(name)
        theirs = labels(suffix)
        return false unless mine.size == theirs.size + 1
        mine[1..].map(&.downcase) == theirs.map(&.downcase)
      end

      def self.equal?(a : String, b : String) : Bool
        labels(a).map(&.downcase) == labels(b).map(&.downcase)
      end
    end
  end
end

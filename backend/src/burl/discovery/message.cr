require "socket"
require "./name"

module Burl
  module Discovery
    # A DNS message, as much of one as `_burl._tcp` needs, decoded
    # strictly (RFC 1035 §4, RFC 6762 §18, RFC 2782 for SRV).
    #
    # ## Strictly, and what that costs
    #
    # Every count in the header is a claim by the sender about how many
    # records follow, and every `rdlength` is a claim about how far one
    # extends. Both are attacker-controlled and neither is checkable
    # except by reading. So this decoder reads exactly what the counts
    # say, refuses the moment a claim exceeds the buffer, and refuses
    # again if bytes are left over -- because trailing bytes mean one of
    # the claims was wrong in a direction that did not happen to
    # overflow, and a parser that shrugs at that is a parser two
    # implementations will disagree about.
    #
    # `Refused` is the only outcome other than a whole message. There is
    # no "as many records as parsed" mode: half a packet from a stranger
    # is not evidence of anything (ADR-0039).
    #
    # ## What is *not* discarded
    #
    # A record of a type this tree does not model keeps its `rdata`
    # verbatim rather than being dropped. Same rule `todotxt.cr` holds
    # for a line it does not understand: the parser's ignorance is not
    # the sender's problem, and a browser that silently dropped the
    # `NSEC` every real responder sends would be measuring the wrong
    # thing when somebody eventually asks why a host looks half-present.
    module Message
      TYPE_A    =   1_u16
      TYPE_PTR  =  12_u16
      TYPE_TXT  =  16_u16
      TYPE_AAAA =  28_u16
      TYPE_SRV  =  33_u16
      TYPE_ANY  = 255_u16

      CLASS_IN = 1_u16

      # RFC 6762 §10.2 in an answer, §5.4 in a question. The same bit at
      # the same place meaning two different things, which is why it is
      # split off the class rather than left in it: a comparison against
      # `CLASS_IN` that forgot to mask is a browser that ignores every
      # authoritative answer on the network.
      TOP_BIT = 0x8000_u16

      # RFC 6762 §17. Bigger than the 1500-byte path anything here will
      # meet, and small enough that a claim past it is a refusal rather
      # than an allocation.
      MAX_PACKET = 9000

      QR_RESPONSE      = 0x8000_u16
      AA_AUTHORITATIVE = 0x0400_u16

      record Question,
        name : String,
        type : UInt16,
        klass : UInt16,
        unicast : Bool

      record Record_,
        name : String,
        type : UInt16,
        klass : UInt16,
        cache_flush : Bool,
        ttl : UInt32,
        rdata : Bytes,
        target : String?,
        port : UInt16?,
        priority : UInt16?,
        weight : UInt16?,
        address : String?,
        strings : Array(Bytes)?

      record Packet,
        id : UInt16,
        flags : UInt16,
        questions : Array(Question),
        answers : Array(Record_),
        authorities : Array(Record_),
        additionals : Array(Record_) do
        def response? : Bool
          (flags & QR_RESPONSE) != 0
        end

        def records : Array(Record_)
          answers + authorities + additionals
        end
      end

      def self.decode(packet : Bytes) : Packet
        raise Refused.new("a packet of #{packet.size} bytes is not a DNS header") if packet.size < 12
        raise Refused.new("a packet of #{packet.size} bytes is past the #{MAX_PACKET} this reads") if packet.size > MAX_PACKET

        id = read_u16(packet, 0)
        flags = read_u16(packet, 2)
        counts = {read_u16(packet, 4), read_u16(packet, 6), read_u16(packet, 8), read_u16(packet, 10)}
        offset = 12

        questions = Array(Question).new
        counts[0].times do
          question, offset = decode_question(packet, offset)
          questions << question
        end

        sections = counts[1..].map do |count|
          out = Array(Record_).new
          count.times do
            rr, offset = decode_record(packet, offset)
            out << rr
          end
          out
        end

        # The leftover check. A sender whose counts under-claim leaves
        # bytes here, and those bytes are records this reader would have
        # ignored while some other reader on the segment did not.
        raise Refused.new("#{packet.size - offset} bytes trail the records this packet claims") if offset != packet.size

        Packet.new(id, flags, questions, sections[0], sections[1], sections[2])
      end

      private def self.decode_question(packet : Bytes, offset : Int32) : {Question, Int32}
        name, offset = Name.decode(packet, offset)
        raise Refused.new("a question is cut short") if offset + 4 > packet.size
        type = read_u16(packet, offset)
        klass = read_u16(packet, offset + 2)
        {Question.new(name, type, klass & ~TOP_BIT, (klass & TOP_BIT) != 0), offset + 4}
      end

      private def self.decode_record(packet : Bytes, offset : Int32) : {Record_, Int32}
        name, offset = Name.decode(packet, offset)
        raise Refused.new("a record header is cut short") if offset + 10 > packet.size
        type = read_u16(packet, offset)
        klass = read_u16(packet, offset + 2)
        ttl = (read_u16(packet, offset + 4).to_u32 << 16) | read_u16(packet, offset + 6).to_u32
        rdlength = read_u16(packet, offset + 8).to_i
        offset += 10
        raise Refused.new("a record claims #{rdlength} bytes of rdata, past the packet's #{packet.size}") if offset + rdlength > packet.size

        rdata = Bytes.new(rdlength)
        rdata.copy_from(packet[offset, rdlength]) unless rdlength.zero?
        limit = offset + rdlength

        target = nil
        port = nil
        priority = nil
        weight = nil
        address = nil
        strings = nil

        case type
        when TYPE_PTR
          target, after = Name.decode(packet, offset)
          # A name inside rdata may be compressed, so it may *read* back
          # past `offset` -- but it must not *end* past `limit`, or the
          # sender has told two stories about where this record stops.
          raise Refused.new("a PTR's name does not fill its rdata") if after != limit
        when TYPE_SRV
          raise Refused.new("an SRV is shorter than its fixed fields") if rdlength < 7
          priority = read_u16(packet, offset)
          weight = read_u16(packet, offset + 2)
          port = read_u16(packet, offset + 4)
          target, after = Name.decode(packet, offset + 6)
          raise Refused.new("an SRV's target does not fill its rdata") if after != limit
        when TYPE_A
          raise Refused.new("an A record is #{rdlength} bytes, not 4") if rdlength != 4
          address = packet[offset, 4].join('.')
        when TYPE_AAAA
          raise Refused.new("an AAAA record is #{rdlength} bytes, not 16") if rdlength != 16
          # Uncompressed, eight groups. Not the canonical RFC 5952 form,
          # and deliberately not: `::` compression is a presentation
          # choice, and a decoder that made one would be a decoder two
          # readers could disagree with about which address they saw.
          address = (0...8).map { |i| ((packet[offset + i * 2].to_u16 << 8) | packet[offset + i * 2 + 1]).to_s(16) }.join(":")
        when TYPE_TXT
          strings = decode_strings(packet, offset, limit)
        end

        rr = Record_.new(name, type, klass & ~TOP_BIT, (klass & TOP_BIT) != 0,
          ttl, rdata, target, port, priority, weight, address, strings)
        {rr, limit}
      end

      # RFC 6763 §6.1: a TXT rdata is a sequence of length-prefixed
      # strings filling the record exactly. Not a blob, and not one
      # string -- a reader that treated it as one blob would splice a
      # key onto the end of the previous value.
      private def self.decode_strings(packet : Bytes, offset : Int32, limit : Int32) : Array(Bytes)
        out = Array(Bytes).new
        cursor = offset
        while cursor < limit
          size = packet[cursor].to_i
          raise Refused.new("a TXT string claims #{size} bytes, past its record") if cursor + 1 + size > limit
          out << packet[cursor + 1, size].dup
          cursor += 1 + size
        end
        out
      end

      private def self.read_u16(packet : Bytes, offset : Int32) : UInt16
        raise Refused.new("a 16-bit field runs past the packet") if offset + 2 > packet.size
        (packet[offset].to_u16 << 8) | packet[offset + 1].to_u16
      end

      # ## Encoding
      #
      # No compression, for `Name.encode`'s reason and one more: a
      # responder that compressed would be choosing offsets, and every
      # offset it chose would be a thing this tree's decoder had to be
      # right about in a second place. The packets here are small enough
      # that the saving is nothing.
      def self.encode(packet : Packet) : Bytes
        io = IO::Memory.new
        write_u16(io, packet.id)
        write_u16(io, packet.flags)
        write_u16(io, packet.questions.size.to_u16)
        write_u16(io, packet.answers.size.to_u16)
        write_u16(io, packet.authorities.size.to_u16)
        write_u16(io, packet.additionals.size.to_u16)

        packet.questions.each do |question|
          io.write(Name.encode(question.name))
          write_u16(io, question.type)
          write_u16(io, question.klass | (question.unicast ? TOP_BIT : 0_u16))
        end

        (packet.answers + packet.authorities + packet.additionals).each do |rr|
          io.write(Name.encode(rr.name))
          write_u16(io, rr.type)
          write_u16(io, rr.klass | (rr.cache_flush ? TOP_BIT : 0_u16))
          write_u16(io, (rr.ttl >> 16).to_u16)
          write_u16(io, (rr.ttl & 0xFFFF).to_u16)
          write_u16(io, rr.rdata.size.to_u16)
          io.write(rr.rdata)
        end
        io.to_slice
      end

      private def self.write_u16(io : IO, value : UInt16) : Nil
        io.write_byte((value >> 8).to_u8)
        io.write_byte((value & 0xFF).to_u8)
      end

      # ## Builders for the four record types a `_burl._tcp` answer needs
      #
      # `rdata` is built here rather than at the call site so that the
      # bytes a responder emits and the bytes this file's decoder expects
      # are written next to each other, and a change to one is visibly a
      # change to the other.

      def self.ptr(name : String, target : String, ttl : UInt32) : Record_
        rdata = Name.encode(target)
        Record_.new(name, TYPE_PTR, CLASS_IN, false, ttl, rdata, target,
          nil, nil, nil, nil, nil)
      end

      def self.srv(name : String, target : String, port : UInt16, ttl : UInt32) : Record_
        io = IO::Memory.new
        write_u16(io, 0_u16)
        write_u16(io, 0_u16)
        write_u16(io, port)
        io.write(Name.encode(target))
        Record_.new(name, TYPE_SRV, CLASS_IN, true, ttl, io.to_slice, target,
          port, 0_u16, 0_u16, nil, nil)
      end

      def self.txt(name : String, strings : Array(Bytes), ttl : UInt32) : Record_
        io = IO::Memory.new
        strings.each do |string|
          raise Refused.new("a TXT string is #{string.size} bytes, past 255") if string.size > 255
          io.write_byte(string.size.to_u8)
          io.write(string)
        end
        # RFC 6763 §6.1: an empty TXT is one zero-length string, never
        # zero strings -- a record with no rdata at all is a different
        # thing on the wire.
        io.write_byte(0_u8) if strings.empty?
        Record_.new(name, TYPE_TXT, CLASS_IN, true, ttl, io.to_slice, nil,
          nil, nil, nil, nil, strings)
      end

      def self.a(name : String, address : String, ttl : UInt32) : Record_
        parts = address.split('.')
        raise Refused.new("#{address.inspect} is not an IPv4 address") unless parts.size == 4
        rdata = Bytes.new(4)
        parts.each_with_index do |part, index|
          value = part.to_u8?
          raise Refused.new("#{address.inspect} is not an IPv4 address") unless value
          rdata[index] = value
        end
        Record_.new(name, TYPE_A, CLASS_IN, true, ttl, rdata, nil,
          nil, nil, nil, address, nil)
      end

      def self.question(name : String, type : UInt16, unicast : Bool = false) : Question
        Question.new(name, type, CLASS_IN, unicast)
      end

      def self.query(questions : Array(Question)) : Packet
        Packet.new(0_u16, 0_u16, questions, [] of Record_, [] of Record_, [] of Record_)
      end

      def self.response(answers : Array(Record_), additionals : Array(Record_) = [] of Record_) : Packet
        Packet.new(0_u16, QR_RESPONSE | AA_AUTHORITATIVE,
          [] of Question, answers, [] of Record_, additionals)
      end
    end
  end
end

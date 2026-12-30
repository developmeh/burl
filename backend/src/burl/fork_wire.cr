require "./fork_answer"

# A computed answer (`Fork.answer`) from the child that worked it out to
# the process that records it: one JSON line, then each object as a line
# `<kind> <text bytes> <children>`, its text, and its children's hashes as
# 32 bytes each. No object's own hash travels: the reader takes it over
# the text and the list it was handed (`Merkle::Blob.of`).
module Burl
  module Fork
    # What one object's text, and the whole answer, may come to.
    WIRE_OBJECT_MAX = Attachments::SQLAR_MAX_BYTES
    WIRE_MAX        = 536_870_912_i64
    WIRE_END        = "end"
    # Objects read between one `Fiber.yield` and the next.
    WIRE_CHUNK = 500

    private record WireHead, copy_id : String, root : String, note_count : Int32, guidance : String,
      objects : Int32, notes : Array(SyncExchange::NoteRow), retired : Array(SyncExchange::RetiredRow),
      identity : Array(SyncExchange::IdentityTable), write_conflicts : Array(SyncExchange::ConflictRow) do
      include JSON::Serializable
    end

    def self.write_answer(answer : Answer, io : IO) : Nil
      WireHead.new(answer.copy_id, answer.root, answer.note_count, answer.guidance, answer.objects.size,
        answer.notes, answer.retired, answer.identity, answer.write_conflicts).to_json(io)
      io << '\n'
      answer.objects.each do |object|
        io << object.kind << ' ' << object.text.bytesize << ' ' << object.children.size << '\n'
        io << object.text
        object.children.each { |child| io.write(Merkle.bin(child)) }
      end
      io << WIRE_END << '\n'
      io.flush
    end

    # Raises `Error` for an answer that is cut off, is not in this shape,
    # or runs past `max` bytes.
    def self.read_answer(io : IO, max : Int64 = WIRE_MAX) : Answer
      left = max
      line = wire_line(io, left)
      left -= line.bytesize
      head = WireHead.from_json(line)
      raise Error.new("the answer names #{head.objects} objects") if head.objects < 0 || head.objects > left
      objects = Array(Merkle::Blob).new
      buffer = Bytes.new(32)
      head.objects.times do |at|
        Fiber.yield if at % WIRE_CHUNK == WIRE_CHUNK - 1
        said = wire_line(io, left)
        parts = said.split(' ')
        size = parts[1]?.try(&.to_i64?)
        count = parts[2]?.try(&.to_i64?)
        unless parts.size == 3 && size && count && 0 <= size <= WIRE_OBJECT_MAX && 0 <= count <= left // 32
          raise Error.new("the answer's object #{at} is not in shape")
        end
        left -= said.bytesize + size + count * 32
        raise Error.new("the answer is over #{max} bytes") if left < 0
        text = io.read_string(size.to_i32)
        children = Array(String).new(count.to_i32) do
          io.read_fully(buffer)
          buffer.hexstring
        end
        objects << Merkle::Blob.of(parts[0], text, children)
      end
      raise Error.new("the answer is cut off") unless wire_line(io, WIRE_END.bytesize + 1).chomp == WIRE_END
      Answer.new(head.copy_id, head.root, head.note_count, head.guidance, objects, head.notes, head.retired,
        head.identity, head.write_conflicts)
    rescue ex : IO::Error | JSON::ParseException
      raise Error.new("the answer could not be read: #{ex.class.name}")
    end

    private def self.wire_line(io : IO, limit : Int) : String
      line = io.gets('\n', limit.clamp(1, Int32::MAX).to_i32, chomp: false)
      raise Error.new("the answer is cut off") unless line && line.ends_with?('\n')
      line.chomp
    end
  end
end

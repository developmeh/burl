require "digest/crc32"

module Burl
  # A minimal ZIP writer: STORED (uncompressed) entries only, no need for
  # DEFLATE here since the lean tail (ADR-0011) is small markdown text.
  #
  # Every offset is written relative to the start of the ZIP stream itself
  # (byte 0 of `build`'s output), not the `.burl` file it ends up appended
  # to. That's deliberate, not an oversight: a compliant unzip resolves a
  # ZIP with unrelated bytes before it (self-extracting EXEs rely on the
  # same mechanism) by scanning backward for the End Of Central Directory
  # record, comparing the offset it declares against where the central
  # directory actually starts, and applying that delta as a correction to
  # every offset in the file. Writing offsets as if this stream were the
  # whole file is exactly what makes that correction produce the right
  # answer — verified against the stock `unzip` binary, appended after
  # unrelated prefix bytes, before this was trusted (see
  # `backend/db/polyglot_proof.py`, which exercises the real thing this
  # module now implements).
  module ZipWriter
    LOCAL_FILE_SIG  = 0x04034b50_u32
    CENTRAL_DIR_SIG = 0x02014b50_u32
    EOCD_SIG        = 0x06054b50_u32

    record Entry, name : String, data : Bytes

    def self.build(entries : Array(Entry), at : Time = Time.utc) : Bytes
      io = IO::Memory.new
      central = IO::Memory.new
      dos_time, dos_date = dos_datetime(at)

      entries.each do |entry|
        offset = io.pos.to_u32
        crc = Digest::CRC32.checksum(entry.data)
        name_bytes = entry.name.to_slice
        size = entry.data.size.to_u32

        io.write_bytes(LOCAL_FILE_SIG, IO::ByteFormat::LittleEndian)
        io.write_bytes(20_u16, IO::ByteFormat::LittleEndian) # version needed to extract
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # general purpose flags
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # compression method: stored
        io.write_bytes(dos_time, IO::ByteFormat::LittleEndian)
        io.write_bytes(dos_date, IO::ByteFormat::LittleEndian)
        io.write_bytes(crc, IO::ByteFormat::LittleEndian)
        io.write_bytes(size, IO::ByteFormat::LittleEndian) # compressed size == uncompressed (stored)
        io.write_bytes(size, IO::ByteFormat::LittleEndian) # uncompressed size
        io.write_bytes(name_bytes.size.to_u16, IO::ByteFormat::LittleEndian)
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # extra field length
        io.write(name_bytes)
        io.write(entry.data)

        central.write_bytes(CENTRAL_DIR_SIG, IO::ByteFormat::LittleEndian)
        central.write_bytes(20_u16, IO::ByteFormat::LittleEndian) # version made by
        central.write_bytes(20_u16, IO::ByteFormat::LittleEndian) # version needed to extract
        central.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # general purpose flags
        central.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # compression method
        central.write_bytes(dos_time, IO::ByteFormat::LittleEndian)
        central.write_bytes(dos_date, IO::ByteFormat::LittleEndian)
        central.write_bytes(crc, IO::ByteFormat::LittleEndian)
        central.write_bytes(size, IO::ByteFormat::LittleEndian)
        central.write_bytes(size, IO::ByteFormat::LittleEndian)
        central.write_bytes(name_bytes.size.to_u16, IO::ByteFormat::LittleEndian)
        central.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # extra field length
        central.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # file comment length
        central.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # disk number start
        central.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # internal file attributes
        central.write_bytes(0_u32, IO::ByteFormat::LittleEndian) # external file attributes
        central.write_bytes(offset, IO::ByteFormat::LittleEndian)
        central.write(name_bytes)
      end

      central_offset = io.pos.to_u32
      central_size = central.pos.to_u32
      io.write(central.to_slice)

      io.write_bytes(EOCD_SIG, IO::ByteFormat::LittleEndian)
      io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # number of this disk
      io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # disk where central directory starts
      io.write_bytes(entries.size.to_u16, IO::ByteFormat::LittleEndian)
      io.write_bytes(entries.size.to_u16, IO::ByteFormat::LittleEndian)
      io.write_bytes(central_size, IO::ByteFormat::LittleEndian)
      io.write_bytes(central_offset, IO::ByteFormat::LittleEndian)
      io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # comment length

      io.to_slice.dup
    end

    private def self.dos_datetime(t : Time) : {UInt16, UInt16}
      time = (t.hour.to_u16 << 11) | (t.minute.to_u16 << 5) | (t.second.to_u16 // 2)
      date = ((t.year - 1980).to_u16 << 9) | (t.month.to_u16 << 5) | t.day.to_u16
      {time, date}
    end
  end
end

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

    # Raised instead of letting `entries.size.to_u16` overflow bare, deep
    # inside `#build`, once `entries.size` exceeds what the classic EOCD
    # record's `UInt16` entry-count fields can hold (ticket #106).
    #
    # This module deliberately does not grow an EOCD64 record and locator
    # to lift that ceiling -- ZIP64 is a real format extension with a real
    # reader-side burden, and this codebase has no polyglot reader that
    # understands it, only the stock `unzip` binary this module's header
    # comment already leans on. A hard cap, refused legibly, was judged
    # the right size of fix for what #106 called a single-wave, mostly
    # mechanical ticket; see that ticket's decision comment for the
    # reasoning in full.
    #
    # `Notes#create` (`notes.cr`) is the primary place this is meant to be
    # caught -- at note-creation time, while there is still something to
    # do about it. This is the backstop underneath every path that builds
    # a tail without going through `#create` (`Database#compact!`,
    # `#save_copy_to`, and the raw `INSERT INTO notes` in `checkout.cr`
    # and `import.cr`), so none of them can surface a bare
    # `OverflowError` instead.
    class TooManyEntriesError < Exception
      getter count : Int32

      def initialize(@count : Int32)
        super("cannot write #{@count} ZIP entries: the classic (non-ZIP64) " \
              "EOCD record's entry-count fields are UInt16 and support at " \
              "most #{UInt16::MAX} (ticket #106)")
      end
    end

    # The fixed part of each record, before its name (and, locally, its
    # data): the byte counts of the `write_bytes` runs below.
    LOCAL_HEADER_BYTES   = 30
    CENTRAL_HEADER_BYTES = 46
    EOCD_BYTES           = 22

    # The exact size `build` writes for `entries`. Plan 1509: an autosave
    # rebuilds the whole tail (13.8 MB on the synthetic notebook), and
    # growing the buffer from empty, then copying it out with `dup`, was
    # about half of the build: 22-26 ms, and 12.7-14.6 ms sized up front
    # (16-cpu box). Sized up front, the stream is written once and
    # returned as it is.
    def self.size_of(entries : Array(Entry)) : Int64
      locals = entries.sum(0_i64) { |e| LOCAL_HEADER_BYTES + e.name.bytesize + e.data.size }
      locals + central_size_of(entries) + EOCD_BYTES
    end

    # The central directory's share of `size_of`, which `build` also sizes
    # its second buffer by, so the two cannot drift apart.
    def self.central_size_of(entries : Array(Entry)) : Int64
      entries.sum(0_i64) { |e| CENTRAL_HEADER_BYTES + e.name.bytesize }
    end

    def self.build(entries : Array(Entry), at : Time = Time.utc) : Bytes
      raise TooManyEntriesError.new(entries.size) if entries.size > UInt16::MAX
      # A tail of 2 GB or more raises OverflowError here, before anything
      # is written. It failed before too, as an IO::EOFError partway through
      # the build (burl-support2); the class is new, not the failure.
      total = size_of(entries)
      io = IO::Memory.new(total.to_i32)
      central = IO::Memory.new(central_size_of(entries).to_i32)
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

      # Exactly `total` bytes were written into a buffer of `total`, so the
      # stream is the buffer: no copy. (Were `size_of` ever wrong, the IO
      # would have grown, still writing the same bytes, only slower.)
      io.to_slice
    end

    private def self.dos_datetime(t : Time) : {UInt16, UInt16}
      time = (t.hour.to_u16 << 11) | (t.minute.to_u16 << 5) | (t.second.to_u16 // 2)
      date = ((t.year - 1980).to_u16 << 9) | (t.month.to_u16 << 5) | t.day.to_u16
      {time, date}
    end
  end
end

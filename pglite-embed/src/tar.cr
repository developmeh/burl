# A minimal ustar reader/writer.
#
# `.burl` is a gzipped tar of the PGlite data directory (ADR-0010), so burl
# needs tar. Crystal's stdlib has gzip but not tar, and `shards install`
# doesn't work inside the nix build sandbox (HANDOFF.md's gotchas), so this
# is hand-rolled — the same call made for the `dylink.0` parser, and for the
# same reason: the format is small, frozen, and 40 years old.
#
# Only what a data directory contains: regular files, directories, symlinks.
# No hard links, no sparse files, no extended headers on write. GNU long-name
# records are read but never written, so an archive produced by GNU tar still
# loads.
module PGlite
  module Tar
    BLOCK_SIZE = 512

    REGULAR   = '0'
    DIRECTORY = '5'
    SYMLINK   = '2'
    # GNU's "the next record's name is this file's contents" extension.
    LONGNAME = 'L'

    class Error < Exception
    end

    record Entry,
      path : String,
      type : Char,
      mode : UInt32,
      size : Int64,
      mtime : Int64,
      link_target : String do
      def file?
        type == REGULAR
      end

      def dir?
        type == DIRECTORY
      end

      def symlink?
        type == SYMLINK
      end
    end

    # ------------------------------------------------------------- writing

    class Writer
      def initialize(@io : IO)
        @closed = false
      end

      def add_file(path : String, content : Bytes, mode : UInt32 = 0o644_u32, mtime : Int64 = 0_i64) : Nil
        write_header(path, REGULAR, mode, content.size.to_i64, mtime, "")
        @io.write(content)
        pad(content.size.to_i64)
      end

      def add_dir(path : String, mode : UInt32 = 0o755_u32, mtime : Int64 = 0_i64) : Nil
        # Trailing slash is what makes it unambiguously a directory to
        # readers that ignore the type flag.
        write_header(path.ends_with?('/') ? path : "#{path}/", DIRECTORY, mode, 0_i64, mtime, "")
      end

      def add_symlink(path : String, target : String, mtime : Int64 = 0_i64) : Nil
        write_header(path, SYMLINK, 0o777_u32, 0_i64, mtime, target)
      end

      # Two zero blocks, which is what marks end-of-archive.
      def close : Nil
        return if @closed
        @closed = true
        @io.write(Bytes.new(BLOCK_SIZE * 2))
      end

      private def write_header(path : String, type : Char, mode : UInt32, size : Int64, mtime : Int64, link : String) : Nil
        raise Error.new("tar link target too long: #{link}") if link.bytesize > 100
        name, prefix = split_path(path)
        header = Bytes.new(BLOCK_SIZE)
        put(header, 0, 100, name)
        put_octal(header, 100, 8, mode.to_i64 & 0o7777)
        put_octal(header, 108, 8, 0_i64) # uid: always 0, there is one user
        put_octal(header, 116, 8, 0_i64) # gid
        put_octal(header, 124, 12, size)
        put_octal(header, 136, 12, mtime)
        header[156] = type.ord.to_u8
        put(header, 157, 100, link)
        put(header, 257, 6, "ustar")
        header[263] = '0'.ord.to_u8
        header[264] = '0'.ord.to_u8
        put(header, 265, 32, "postgres")
        put(header, 297, 32, "postgres")
        put(header, 345, 155, prefix)
        # The checksum field is treated as spaces while the checksum is
        # computed, then overwritten with the result.
        header[148, 8].fill(' '.ord.to_u8)
        put_octal(header, 148, 7, checksum(header))
        header[155] = ' '.ord.to_u8
        @io.write(header)
      end

      # ustar splits long paths across `prefix` (155) and `name` (100), which
      # is enough for anything a Postgres data directory produces.
      private def split_path(path : String) : {String, String}
        return {path, ""} if path.bytesize <= 100
        cut = path.rindex('/', path.bytesize - 100 > 0 ? path.bytesize - 1 : 0)
        while cut && (path.bytesize - cut - 1) > 100
          cut = cut > 0 ? path.rindex('/', cut - 1) : nil
        end
        raise Error.new("path too long for ustar: #{path}") if cut.nil?
        prefix = path[0, cut]
        name = path[(cut + 1)..]
        raise Error.new("path too long for ustar: #{path}") if prefix.bytesize > 155 || name.bytesize > 100
        {name, prefix}
      end

      private def pad(size : Int64) : Nil
        remainder = (size % BLOCK_SIZE).to_i
        @io.write(Bytes.new(BLOCK_SIZE - remainder)) if remainder != 0
      end

      private def put(header : Bytes, offset : Int32, width : Int32, value : String) : Nil
        bytes = value.to_slice
        raise Error.new("tar field overflow: #{value}") if bytes.size > width
        header[offset, bytes.size].copy_from(bytes)
      end

      private def put_octal(header : Bytes, offset : Int32, width : Int32, value : Int64) : Nil
        # width includes the trailing NUL that terminates the field.
        text = value.to_s(8).rjust(width - 1, '0')
        raise Error.new("tar octal overflow: #{value}") if text.bytesize > width - 1
        header[offset, text.bytesize].copy_from(text.to_slice)
      end

      protected def self.checksum(header : Bytes) : Int64
        header.sum(&.to_i64)
      end

      private def checksum(header : Bytes) : Int64
        Writer.checksum(header)
      end
    end

    # ------------------------------------------------------------- reading

    class Reader
      def initialize(@io : IO)
      end

      # Yields each entry with its content. The `Bytes` is only valid for the
      # duration of the block — it is reused between entries.
      def each(&block : Entry, Bytes ->) : Nil
        pending_longname : String? = nil
        header = Bytes.new(BLOCK_SIZE)
        loop do
          break unless read_block(header)
          # A zero block means end-of-archive.
          break if header.all?(&.zero?)
          verify_checksum(header)

          type = header[156].chr
          size = read_octal(header, 124, 12)

          if type == LONGNAME
            pending_longname = String.new(read_content(size)).rstrip('\0')
            next
          end

          name = pending_longname || begin
            prefix = read_string(header, 345, 155)
            base = read_string(header, 0, 100)
            prefix.empty? ? base : "#{prefix}/#{base}"
          end
          pending_longname = nil

          entry = Entry.new(
            path: name.chomp('/'),
            type: type == '\0' ? REGULAR : type,
            mode: (read_octal(header, 100, 8) & 0o7777).to_u32,
            size: size,
            mtime: read_octal(header, 136, 12),
            link_target: read_string(header, 157, 100),
          )
          content = entry.file? ? read_content(size) : Bytes.empty
          skip_content(size) unless entry.file?
          block.call(entry, content)
        end
      end

      private def read_block(into : Bytes) : Bool
        read = @io.read_fully?(into)
        !read.nil?
      end

      private def read_content(size : Int64) : Bytes
        raise Error.new("archive entry larger than 2 GiB") if size > Int32::MAX
        content = Bytes.new(size.to_i)
        @io.read_fully(content) if size > 0
        skip_padding(size)
        content
      end

      private def skip_content(size : Int64) : Nil
        return if size == 0
        @io.skip(size)
        skip_padding(size)
      end

      private def skip_padding(size : Int64) : Nil
        remainder = (size % BLOCK_SIZE).to_i
        @io.skip(BLOCK_SIZE - remainder) if remainder != 0
      end

      private def verify_checksum(header : Bytes) : Nil
        stored = read_octal(header, 148, 8)
        scratch = Bytes.new(BLOCK_SIZE)
        scratch.copy_from(header)
        scratch[148, 8].fill(' '.ord.to_u8)
        actual = Writer.checksum(scratch)
        raise Error.new("tar header checksum mismatch: #{stored} != #{actual}") unless stored == actual
      end

      private def read_string(header : Bytes, offset : Int32, width : Int32) : String
        field = header[offset, width]
        stop = field.index(0_u8) || width
        String.new(field[0, stop])
      end

      private def read_octal(header : Bytes, offset : Int32, width : Int32) : Int64
        text = read_string(header, offset, width).strip
        return 0_i64 if text.empty?
        text.to_i64(8)
      rescue ArgumentError
        raise Error.new("malformed octal tar field at offset #{offset}")
      end
    end
  end
end

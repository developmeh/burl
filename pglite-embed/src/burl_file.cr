# The `.burl` file: one burl database as one portable file (ADR-0010).
#
# Concretely, a gzipped tar of the PGlite data directory, with a plain-text
# metadata member first. That is the whole format — deliberately something
# `tar tzf` can list, because a format only burl can read is a format users
# can lose data to.
#
# What is *not* in here: the Postgres installation (`/pglite/bin`, `lib`,
# `share`, `icu`). That comes from the pinned `pglite.data` on every open, so
# a `.burl` file carries the user's data and nothing else — about 8 MB for an
# empty database rather than the 6 MB install on top.
#
# The known weakness, inherited from the design and flagged in HANDOFF.md E2:
# whole-file save is O(database). myBase had the same property and reviewers
# felt it on large files. `save` is therefore written to stream into the
# gzip writer rather than build an archive in memory first, so the cost is
# CPU, not a second copy of the database.
require "compress/gzip"
require "./vfs"
require "./tar"
require "./paths"

module PGlite
  module BurlFile
    # Bumped when the archive layout changes in a way an older burl could
    # misread. Not the Postgres version — that is recorded separately below.
    FORMAT_VERSION = 1

    # First member of the archive, so `tar tzf` shows it first and a mismatch
    # is diagnosable without burl at all.
    META_PATH = "burl.meta"

    # Everything from the data directory goes under this prefix, so the
    # archive has a single root and cannot scatter files if extracted by
    # hand.
    DATA_PREFIX = "data"

    class Error < Exception
    end

    record Meta,
      format_version : Int32,
      pg_version : String,
      pglite_version : String do
      def to_s(io : IO) : Nil
        io << "burl_format=" << format_version << '\n'
        io << "pg_version=" << pg_version << '\n'
        io << "pglite_version=" << pglite_version << '\n'
      end

      def self.parse(text : String) : Meta
        fields = {} of String => String
        text.each_line do |line|
          line = line.strip
          next if line.empty? || line.starts_with?('#')
          key, _, value = line.partition('=')
          fields[key] = value
        end
        version = fields["burl_format"]?.try(&.to_i?) ||
                  raise Error.new("#{META_PATH} has no readable burl_format")
        Meta.new(version, fields["pg_version"]? || "", fields["pglite_version"]? || "")
      end
    end

    # Writes the data directory at `data_dir` into `io` as a `.burl` archive.
    def self.save(vfs : VFS, io : IO, data_dir : String = Paths::DATA, pglite_version : String = "") : Nil
      unless vfs.exists?(data_dir)
        raise Error.new("no data directory at #{data_dir} — nothing to save")
      end

      Compress::Gzip::Writer.open(io) do |gzip|
        # No time in the gzip header, as `gzip -n`: Crystal's default is
        # `Time.utc`, which made two saves of the same data differ when a
        # second boundary fell between them (plan 281). Every time worth
        # keeping is a member's mtime in the tar, which carries it already.
        gzip.header.modification_time = Time.unix(0)
        tar = Tar::Writer.new(gzip)
        meta = Meta.new(FORMAT_VERSION, read_pg_version(vfs, data_dir), pglite_version)
        tar.add_file(META_PATH, meta.to_s.to_slice, 0o644_u32)

        prefix_length = data_dir.chomp('/').size
        vfs.walk_tree(data_dir) do |path, node|
          relative = path[prefix_length..].lchop('/')
          archived = relative.empty? ? DATA_PREFIX : "#{DATA_PREFIX}/#{relative}"
          case node
          when VFS::DirNode
            tar.add_dir(archived, node.mode & 0o7777, node.mtime)
          when VFS::SymlinkNode
            tar.add_symlink(archived, node.target, node.mtime)
          when VFS::FileNode
            tar.add_file(archived, node.blob.to_slice, node.mode & 0o7777, node.mtime)
          end
        end

        tar.close
      end
    end

    # Reads a `.burl` archive into `data_dir`, replacing whatever is there.
    # Returns the metadata so the caller can decide what to do about a
    # version it doesn't like — this deliberately does not refuse a newer
    # `pg_version` itself, because "refuse to open" is a UI decision.
    def self.load(vfs : VFS, io : IO, data_dir : String = Paths::DATA) : Meta
      meta : Meta? = nil
      seen_any = false

      Compress::Gzip::Reader.open(io) do |gzip|
        Tar::Reader.new(gzip).each do |entry, content|
          if entry.path == META_PATH
            parsed = Meta.parse(String.new(content))
            # The metadata is written first, so by the time any data member
            # appears we have already checked it.
            check_format!(parsed)
            meta = parsed
            next
          end

          raise Error.new("#{META_PATH} is missing or not the first member") unless meta
          unless entry.path == DATA_PREFIX || entry.path.starts_with?("#{DATA_PREFIX}/")
            raise Error.new("unexpected member outside #{DATA_PREFIX}/: #{entry.path}")
          end

          unless seen_any
            # Only clear the destination once the archive has proved itself
            # readable, so a corrupt file cannot destroy a loaded database.
            reset_dir(vfs, data_dir)
            seen_any = true
          end

          relative = entry.path[DATA_PREFIX.size..].lchop('/')
          target = relative.empty? ? data_dir : "#{data_dir}/#{relative}"
          case
          when entry.dir?
            # chmod as well as mkdir: the directory may already exist, either
            # because `reset_dir` just made the data directory itself or
            # because a file member arrived before its own directory entry.
            vfs.mkdir_p(target, entry.mode)
            vfs.chmod(target, entry.mode)
          when entry.symlink?
            # `symlink` is strict about its parent existing, the way the
            # syscall is. An archive burl wrote always has the directory
            # entry first, but one produced by GNU tar need not, so make the
            # parent rather than failing on a legitimate archive.
            vfs.mkdir_p(target[0...target.rindex('/').not_nil!])
            vfs.symlink(entry.link_target, target)
          else
            vfs.write_file(target, content, entry.mode)
          end
          vfs.utimes(target, entry.mtime, entry.mtime) if vfs.exists?(target)
        end
      end

      # Copied out of the closure first: a variable captured by a block keeps
      # its nilable type, so `meta || raise` would not narrow it.
      found = meta
      raise Error.new("not a burl file: no #{META_PATH} member") if found.nil?
      raise Error.new("burl file contains no data directory") unless seen_any
      found
    end

    private def self.check_format!(meta : Meta) : Nil
      return if meta.format_version <= FORMAT_VERSION
      raise Error.new(
        "this file was written by a newer burl (format #{meta.format_version}, " \
        "this build reads up to #{FORMAT_VERSION})")
    end

    # Postgres writes its own major version into PG_VERSION at initdb time.
    # Recording it is the check that catches HANDOFF.md E4's failure mode: a
    # pglite.wasm upgrade that moves the Postgres major version would
    # otherwise present an unreadable data directory as corruption.
    private def self.read_pg_version(vfs : VFS, data_dir : String) : String
      path = "#{data_dir}/PG_VERSION"
      return "" unless vfs.exists?(path)
      String.new(vfs.read_file(path)).strip
    end

    private def self.reset_dir(vfs : VFS, path : String) : Nil
      if vfs.exists?(path)
        node = vfs.lookup(path)
        if dir = node.as?(VFS::DirNode)
          dir.children.clear
          return
        end
        vfs.unlink(path)
      end
      vfs.mkdir_p(path)
    end
  end
end

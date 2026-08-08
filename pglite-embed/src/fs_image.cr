# Mounts PGlite's `pglite.data` — the read-only Postgres installation both
# WASM modules expect to already exist — into a `VFS`.
#
# `pglite.data` has no framing of its own: it is 699 files concatenated, and
# the offsets live in an Emscripten file_packager manifest inlined into
# ElectricSQL's `dist/index.js`. `packages.pglite-fs-manifest` extracts that
# to TSV at build time rather than checking it in, so a wrong offset is
# impossible rather than merely unlikely — the two are pinned together.
require "./vfs"
require "./paths"

module PGlite
  module FsImage
    class Error < Exception
    end

    record ManifestEntry, path : String, start : Int32, finish : Int32 do
      def size : Int32
        finish - start
      end
    end

    # Reads the TSV emitted by `packages.pglite-fs-manifest`.
    def self.parse_manifest(text : String) : Array(ManifestEntry)
      entries = [] of ManifestEntry
      text.each_line do |line|
        next if line.empty? || line.starts_with?('#')
        fields = line.split('\t')
        raise Error.new("malformed manifest line: #{line.inspect}") unless fields.size == 3
        entries << ManifestEntry.new(fields[0], fields[1].to_i, fields[2].to_i)
      end
      raise Error.new("manifest is empty") if entries.empty?
      entries
    end

    # Unpacks `image` into `vfs` according to `manifest`.
    #
    # The file contents are grafted on as views into `image` rather than
    # copied, so the whole 6 MB installation costs one allocation, not 699.
    # That also means `image` must stay alive — which it does, since the VFS
    # holds the slices.
    def self.mount(vfs : VFS, image : Bytes, manifest : Array(ManifestEntry)) : Int32
      expected = manifest.max_of(&.finish)
      unless image.size == expected
        raise Error.new(
          "pglite.data is #{image.size} bytes but its manifest describes #{expected} — " \
          "the two artifacts are out of step; rebuild .#pglite-fs-manifest")
      end

      manifest.each do |entry|
        raise Error.new("manifest entry out of range: #{entry.path}") if entry.start < 0 || entry.finish > image.size || entry.size < 0
        # The executables are 19-byte stubs (PGlite dispatches on the name,
        # it does not exec them) but they are still marked executable, because
        # initdb checks that before deciding it found a usable installation.
        mode = entry.path.includes?("/bin/") ? 0o755_u32 : 0o644_u32
        vfs.graft_file(entry.path, VFS::Blob.from(image[entry.start, entry.size]), mode)
      end
      manifest.size
    end

    # The directories PGlite's own runtime creates before starting either
    # module — the data directory itself, plus the handful of paths Postgres
    # assumes exist because a real install would have made them.
    def self.prepare_runtime_dirs(vfs : VFS) : Nil
      vfs.mkdir_p(Paths::DATA, 0o700_u32)
      vfs.mkdir_p(Paths::HOME, 0o755_u32)
      vfs.mkdir_p("/tmp", 0o777_u32)
      # Postgres puts its lock/socket files here. `--single` never listens,
      # but the path is still checked.
      vfs.mkdir_p("/dev/shm/tmp", 0o777_u32)
    end

    # Descriptors 0, 1 and 2, which POSIX guarantees are already open before
    # `main` runs. Nothing opens them, so without this a module's first
    # `fprintf(stderr, ...)` returns EBADF and its diagnostics vanish —
    # which is exactly the difference between "initdb exited 1" and knowing
    # why.
    def self.attach_standard_streams(vfs : VFS, out_io : IO = STDOUT, err_io : IO = STDERR) : Nil
      mount_devices(vfs, out_io, err_io) unless vfs.exists?("/dev/stdout")
      vfs.register_fd(0, VFS::FD.new(vfs.lookup("/dev/stdin"), VFS::O_RDONLY, "/dev/stdin"))
      vfs.register_fd(1, VFS::FD.new(vfs.lookup("/dev/stdout"), VFS::O_WRONLY, "/dev/stdout"))
      vfs.register_fd(2, VFS::FD.new(vfs.lookup("/dev/stderr"), VFS::O_WRONLY, "/dev/stderr"))
    end

    # /dev/null and the tty devices. Reads and writes bypass storage, so
    # nothing here can end up in a saved `.burl` file.
    def self.mount_devices(vfs : VFS, out_io : IO = STDOUT, err_io : IO = STDERR) : Nil
      vfs.mkdir_p("/dev", 0o755_u32)
      discard = ->(bytes : Bytes) { bytes.size }
      eof = ->(_bytes : Bytes) { 0 }
      vfs.device("/dev/null", eof, discard)
      vfs.device("/dev/zero", ->(bytes : Bytes) { bytes.fill(0); bytes.size }, discard)
      # Postgres reads these directly for `pg_strong_random`, and without them
      # `initdb` gets as far as bootstrapping the catalog and then PANICs with
      # "could not generate secret authorization token".
      random = ->(bytes : Bytes) { Random::Secure.random_bytes(bytes); bytes.size }
      vfs.device("/dev/urandom", random, discard)
      vfs.device("/dev/random", random, discard)
      vfs.device("/dev/tty", eof, ->(bytes : Bytes) { out_io.write(bytes); bytes.size })
      vfs.device("/dev/tty1", eof, ->(bytes : Bytes) { err_io.write(bytes); bytes.size })
      vfs.device("/dev/stdin", eof, discard)
      vfs.device("/dev/stdout", eof, ->(bytes : Bytes) { out_io.write(bytes); bytes.size })
      vfs.device("/dev/stderr", eof, ->(bytes : Bytes) { err_io.write(bytes); bytes.size })
    end
  end
end

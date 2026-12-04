require "../spec_helper"
require "digest/sha256"

# How far an export's peak memory grows while it writes one 256 MiB
# attachment, measured in a child process. raw_export_stream_spec.cr and
# html_export_stream_spec.cr both use it (plan 285 backlog; PLAN 283,
# FLAKYPEAK and FLAKYPEAK2).
#
# ## Why a child
#
# The number is the kernel's peak resident set (`VmHWM`), reset just
# before the export by writing 5 to `/proc/self/clear_refs`. A streamed
# export still reads a fresh 1 MiB chunk per row, and those pages stay
# resident until Boehm collects, which it does after about a tenth of its
# heap has been allocated since the last collection. Measured in the
# process running the suite, the growth is therefore the heap's slack,
# and the heap is whatever the examples before left. Measured on one
# binary, the raw export alone: 3,192 kB on a 14 MiB heap, 23,692 kB with
# 200 MiB held, 65,956 kB with 600 MiB held. One full run measured
# 127,584 kB against a ceiling of 65,536, and a rerun of the same tree
# passed.
#
# So the example starts this spec binary again with an environment
# variable set. Its file calls `ExportPeak.probe` at the top level, which
# in that child builds the fixture, exports it, checks the bytes, prints
# the growth and exits before any example runs. The child's heap holds
# only the fixture. Measured on the raw export: 5,184 kB with the parent
# holding nothing, 5,552 kB with it holding 600 MiB.
module ExportPeak
  MIB = 256

  # A quarter of the file. Whole, an export costs the file's size again
  # (262,144 kB); a chunk at a time, a few MiB.
  CEILING_KB = MIB.to_i64 * 1024 // 4

  # Whether this kernel lets a process reset its own peak (Linux only).
  def self.resettable? : Bool
    File.write("/proc/self/clear_refs", "5")
    true
  rescue File::Error
    false
  end

  # The parent's half: runs the child named by `env` and returns its
  # growth in kB. The child's exit code says which step failed: 3, the
  # fixture did not fire; 4, the file was not written whole; 5, its
  # bytes do not match.
  def self.measure(env : String) : Int64
    output = IO::Memory.new
    error = IO::Memory.new
    status = Process.run(Process.executable_path.not_nil!,
      env: {env => "1"}, output: output, error: error)
    {status.exit_code, error.to_s}.should eq({0, ""})
    output.to_s.to_i64
  end

  # The child's half. Does nothing unless `env` is set; then never
  # returns. The block is the export, given the database and the
  # directory to write into.
  def self.probe(env : String, & : Burl::Database, String ->) : Nil
    return unless ENV[env]?
    with_test_db do |db|
      file_id, expected = fixture(db)
      with_scratch_path(".export-peak") do |dir|
        GC.collect
        File.write("/proc/self/clear_refs", "5")
        before = kb("VmRSS")
        yield db, dir
        grew = kb("VmHWM") - before
        written = Dir.glob(File.join(dir, "**", "big.bin")).first
        LibC._exit(4) unless File.size(written) == MIB.to_i64 * 1024 * 1024
        LibC._exit(5) unless sha256(written) == expected
        STDOUT.print(grew)
        STDOUT.flush
      end
    end
    LibC._exit(0)
  end

  # A 256 MiB attachment grown in SQL from a 2 MiB one's chunks, so this
  # process never holds it before the export would: stored raw (random
  # bytes do not deflate), one row a MiB. Returns its file id and the
  # SHA-256 its bytes must have.
  private def self.fixture(db : Burl::Database) : {Int64, String}
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Holder", "a large file", format: "markdown")
    random = Random.new(285)
    first = random.random_bytes(1024 * 1024)
    second = random.random_bytes(1024 * 1024)
    buffer = IO::Memory.new
    buffer.write(first)
    buffer.write(second)
    att = notes.attachments.add_chunked(note.id, "big.bin", buffer.to_slice)
    file_id = att.file_id.not_nil!
    (2...MIB).each do |seq|
      db.db.exec "INSERT INTO file_chunks (file_id, seq, data, size_raw) " \
                 "SELECT file_id, ?, data, size_raw FROM file_chunks WHERE file_id = ? AND seq = 0", seq, file_id
    end
    total = MIB.to_i64 * 1024 * 1024
    db.db.exec "UPDATE files SET size_raw = ?, size_stored = ? WHERE id = ?", total, total, file_id
    db.save
    LibC._exit(3) unless db.db.scalar("SELECT codec FROM files WHERE id = ?", file_id) == "stored"
    LibC._exit(3) unless db.db.scalar("SELECT COUNT(*) FROM file_chunks WHERE file_id = ?", file_id) == MIB

    expected = Digest::SHA256.new
    expected.update(first)
    expected.update(second)
    (MIB - 2).times { expected.update(first) }
    {file_id, expected.hexfinal}
  end

  private def self.sha256(path : String) : String
    digest = Digest::SHA256.new
    File.open(path) do |io|
      chunk = Bytes.new(1024 * 1024)
      while (n = io.read(chunk)) > 0
        digest.update(chunk[0, n])
      end
    end
    digest.hexfinal
  end

  private def self.kb(key : String) : Int64
    File.read("/proc/self/status").lines.find! { |l| l.starts_with?("#{key}:") }.split[1].to_i64
  end
end

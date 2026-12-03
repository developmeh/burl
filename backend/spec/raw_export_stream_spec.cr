require "./spec_helper"
require "digest/sha256"

# Plan 285 backlog, the raw export's half (burl-coordinator, 2026-11-20):
# File > Export (`#export_markdown`, `RawExport.write`) wrote each
# attachment from `store.open_bytes(a)`, which assembles a tier-2 file
# whole, as the HTML export did (html_export_stream_spec.cr has its
# measurement). It now goes through `Attachments#copy_to` too.
#
# The file is grown in SQL from a 2 MiB attachment's chunks, so this
# process never holds it before the export would. Peak RSS is the
# kernel's (`VmHWM`), reset just before the export by writing 5 to
# `/proc/self/clear_refs`; where that is not available (not Linux) the
# example is pending rather than passing.
#
# The export runs in a child process, this spec binary started again
# with BURL_SPEC_RAW_STREAM_PROBE set, and the example reads its number
# (PLAN 283, FLAKYPEAK). VmHWM counts every page the process touches,
# and a streamed export still touches a page for each 1 MiB chunk it
# reads until the GC collects. Boehm collects after about a tenth of
# its heap has been allocated since the last collection, so the growth
# measured is the heap's slack, not the stream. Measured on one binary:
# 3,192 kB on a 14 MiB heap, 23,692 kB with 200 MiB held, 65,956 kB
# with 600 MiB held. Late in the full suite the heap is whatever the
# examples before left, so one run measured 127,584 kB and a rerun
# passed. The child's heap holds only the fixture.

private RAW_STREAM_MIB = 256

private RAW_STREAM_PROBE = "BURL_SPEC_RAW_STREAM_PROBE"

private def rs_kb(key : String) : Int64
  File.read("/proc/self/status").lines.find! { |l| l.starts_with?("#{key}:") }.split[1].to_i64
end

private def rs_peak_resettable? : Bool
  File.write("/proc/self/clear_refs", "5")
  true
rescue File::Error
  false
end

# The child's whole job: build the fixture, export it, check the bytes,
# and print how far the peak grew. Its exit code says which step failed.
private def raw_stream_probe : NoReturn
  with_test_db do |db|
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
    (2...RAW_STREAM_MIB).each do |seq|
      db.db.exec "INSERT INTO file_chunks (file_id, seq, data, size_raw) " \
                 "SELECT file_id, ?, data, size_raw FROM file_chunks WHERE file_id = ? AND seq = 0", seq, file_id
    end
    total = RAW_STREAM_MIB.to_i64 * 1024 * 1024
    db.db.exec "UPDATE files SET size_raw = ?, size_stored = ? WHERE id = ?", total, total, file_id
    db.save
    # The fixture: stored raw (random bytes do not deflate), one row a MiB.
    LibC._exit(3) unless db.db.scalar("SELECT codec FROM files WHERE id = ?", file_id) == "stored"
    LibC._exit(3) unless db.db.scalar("SELECT COUNT(*) FROM file_chunks WHERE file_id = ?", file_id) == RAW_STREAM_MIB

    expected = Digest::SHA256.new
    expected.update(first)
    expected.update(second)
    (RAW_STREAM_MIB - 2).times { expected.update(first) }

    with_scratch_path(".raw-export-stream") do |dir|
      GC.collect
      File.write("/proc/self/clear_refs", "5")
      before = rs_kb("VmRSS")
      db.export_markdown(dir)
      grew = rs_kb("VmHWM") - before
      written = Dir.glob(File.join(dir, "**", "big.bin")).first
      LibC._exit(4) unless File.size(written) == total # the file was written whole
      actual = Digest::SHA256.new
      File.open(written) do |io|
        chunk = Bytes.new(1024 * 1024)
        while (n = io.read(chunk)) > 0
          actual.update(chunk[0, n])
        end
      end
      LibC._exit(5) unless actual.hexfinal == expected.hexfinal
      STDOUT.print(grew)
      STDOUT.flush
    end
  end
  LibC._exit(0)
end

raw_stream_probe if ENV[RAW_STREAM_PROBE]?

describe "a raw File > Export of a large attachment (plan 285 backlog)" do
  it "writes it a chunk at a time: peak memory stays far under the file's size, and the bytes match" do
    pending!("needs /proc/self/clear_refs (Linux)") unless rs_peak_resettable?
    output = IO::Memory.new
    error = IO::Memory.new
    status = Process.run(Process.executable_path.not_nil!,
      env: {RAW_STREAM_PROBE => "1"}, output: output, error: error)
    # 3: the fixture did not fire. 4: the file was not written whole.
    # 5: its bytes do not match.
    {status.exit_code, error.to_s}.should eq({0, ""})
    grew = output.to_s.to_i64
    # Whole, it costs the file's size again (262,144 kB here); a chunk
    # at a time, a few MiB. A quarter of the file is the line between.
    grew.should be < (RAW_STREAM_MIB * 1024 // 4)
  end
end

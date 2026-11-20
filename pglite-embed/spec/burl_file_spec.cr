require "./spec_helper"

include PGlite

# A stand-in for what initdb leaves behind: a version stamp, nested
# directories, a symlink (initdb makes them for tablespaces), and a file with
# binary content that must survive byte for byte.
private def populate(fs : PGlite::VFS) : Nil
  fs.mkdir_p(Paths::DATA, 0o700_u32)
  fs.write_file("#{Paths::DATA}/PG_VERSION", "18\n", 0o600_u32)
  fs.write_file("#{Paths::DATA}/postgresql.conf", "shared_buffers = 128MB\n", 0o600_u32)
  fs.write_file("#{Paths::DATA}/base/1/2608", Bytes.new(8192) { |i| (i % 256).to_u8 }, 0o600_u32)
  fs.mkdir_p("#{Paths::DATA}/pg_wal", 0o700_u32)
  fs.mkdir_p("#{Paths::DATA}/pg_tblspc", 0o700_u32)
  fs.symlink("../elsewhere", "#{Paths::DATA}/pg_tblspc/16385")
end

private def save_to_memory(fs : PGlite::VFS) : IO::Memory
  buffer = IO::Memory.new
  BurlFile.save(fs, buffer, pglite_version: "0.5.4")
  buffer.rewind
  buffer
end

describe PGlite::BurlFile do
  it "round-trips a data directory into a fresh filesystem" do
    source = new_vfs
    populate(source)
    archive = save_to_memory(source)

    target = new_vfs
    meta = BurlFile.load(target, archive)

    meta.format_version.should eq(BurlFile::FORMAT_VERSION)
    meta.pg_version.should eq("18")
    meta.pglite_version.should eq("0.5.4")

    String.new(target.read_file("#{Paths::DATA}/PG_VERSION")).should eq("18\n")
    String.new(target.read_file("#{Paths::DATA}/postgresql.conf")).should eq("shared_buffers = 128MB\n")
    target.read_file("#{Paths::DATA}/base/1/2608").should eq(source.read_file("#{Paths::DATA}/base/1/2608"))
    target.lookup("#{Paths::DATA}/pg_wal").dir?.should be_true
    target.readlink("#{Paths::DATA}/pg_tblspc/16385").should eq("../elsewhere")
  end

  it "preserves modes and mtimes" do
    source = new_vfs
    populate(source)
    source.utimes("#{Paths::DATA}/PG_VERSION", 1_700_000_000_i64, 1_700_000_000_i64)
    archive = save_to_memory(source)

    target = new_vfs
    BurlFile.load(target, archive)
    node = target.lookup("#{Paths::DATA}/PG_VERSION")
    (node.mode & 0o7777).should eq(0o600)
    node.mtime.should eq(1_700_000_000)
    (target.lookup(Paths::DATA).mode & 0o7777).should eq(0o700)
  end

  it "produces the same bytes for the same input" do
    a = new_vfs
    populate(a)
    b = new_vfs
    populate(b)
    save_to_memory(a).to_slice.should eq(save_to_memory(b).to_slice)
  end

  # Plan 281: the example above failed once (2026-09-27, in a combined
  # check) and passed on a rebuild. Its two saves ran within one second of
  # each other almost always, and the gzip header carried the second each
  # was written in (Crystal's `Gzip::Header#modification_time` defaults to
  # `Time.utc`), so the two differed only when a second boundary fell
  # between them. Here one falls there every time.
  it "produces the same bytes for the same input saved in different seconds" do
    a = new_vfs
    populate(a)
    first = save_to_memory(a).to_slice
    started = Time.utc.to_unix
    sleep (1000 - Time.utc.to_unix_ms % 1000 + 20).milliseconds
    Time.utc.to_unix.should be > started # the fixture fired: a second went by
    b = new_vfs
    populate(b)
    save_to_memory(b).to_slice.should eq(first)
  end

  # Bytes 4 to 7 of a gzip stream are its MTIME (RFC 1952); 0 means none.
  it "writes no time into the gzip header" do
    fs = new_vfs
    populate(fs)
    header = save_to_memory(fs).to_slice
    header[0, 2].should eq(Bytes[0x1f, 0x8b]) # the fixture fired: it is gzip
    header[4, 4].should eq(Bytes[0, 0, 0, 0])
  end

  it "carries only the data directory, not the Postgres installation" do
    fs = new_vfs
    populate(fs)
    fs.write_file("#{Paths::ROOT}/share/postgresql/postgres.bki", "x" * 100_000)
    archive = save_to_memory(fs)

    target = new_vfs
    BurlFile.load(target, archive)
    target.exists?("#{Paths::ROOT}/share/postgresql/postgres.bki").should be_false
  end

  it "replaces the destination rather than merging into it" do
    source = new_vfs
    populate(source)
    archive = save_to_memory(source)

    target = new_vfs
    populate(target)
    target.write_file("#{Paths::DATA}/stale", "should not survive")
    BurlFile.load(target, archive)
    target.exists?("#{Paths::DATA}/stale").should be_false
  end

  it "refuses a file written by a newer burl" do
    source = new_vfs
    populate(source)
    archive = save_to_memory(source)
    # Rewrite the metadata member with a future format version.
    future = IO::Memory.new
    Compress::Gzip::Writer.open(future) do |gzip|
      tar = Tar::Writer.new(gzip)
      meta = BurlFile::Meta.new(BurlFile::FORMAT_VERSION + 1, "18", "0.5.4")
      tar.add_file(BurlFile::META_PATH, meta.to_s.to_slice)
      tar.add_dir("data")
      tar.close
    end
    future.rewind
    expect_raises(BurlFile::Error, /newer burl/) { BurlFile.load(new_vfs, future) }
  end

  it "rejects an archive with no metadata member" do
    plain = IO::Memory.new
    Compress::Gzip::Writer.open(plain) do |gzip|
      tar = Tar::Writer.new(gzip)
      tar.add_file("data/PG_VERSION", "18\n".to_slice)
      tar.close
    end
    plain.rewind
    expect_raises(BurlFile::Error, /burl.meta/) { BurlFile.load(new_vfs, plain) }
  end

  it "leaves a loaded database intact when the new file turns out to be corrupt" do
    good = new_vfs
    populate(good)

    corrupt = IO::Memory.new(save_to_memory(good).to_slice.dup)
    # Damage the gzip payload past its header, so the failure happens
    # mid-stream rather than on the first byte.
    corrupt.to_slice[40..].fill(0xff_u8)
    corrupt.rewind

    expect_raises(Exception) { BurlFile.load(good, corrupt) }
    String.new(good.read_file("#{Paths::DATA}/PG_VERSION")).should eq("18\n")
  end

  it "refuses to save when there is no data directory" do
    expect_raises(BurlFile::Error, /nothing to save/) { BurlFile.save(new_vfs, IO::Memory.new) }
  end

  it "records an empty pg_version when initdb has not run yet" do
    fs = new_vfs
    fs.mkdir_p(Paths::DATA)
    archive = save_to_memory(fs)
    BurlFile.load(new_vfs, archive).pg_version.should eq("")
  end
end

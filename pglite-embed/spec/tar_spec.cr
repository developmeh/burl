require "./spec_helper"
require "file_utils"

include PGlite

private def round_trip(&block : Tar::Writer ->) : Array({Tar::Entry, Bytes})
  buffer = IO::Memory.new
  writer = Tar::Writer.new(buffer)
  block.call(writer)
  writer.close
  buffer.rewind
  entries = [] of {Tar::Entry, Bytes}
  Tar::Reader.new(buffer).each { |entry, content| entries << {entry, content.dup} }
  entries
end

describe PGlite::Tar do
  it "round-trips a regular file with its mode and mtime" do
    entries = round_trip do |tar|
      tar.add_file("data/PG_VERSION", "18\n".to_slice, 0o600_u32, 1_754_000_000_i64)
    end
    entries.size.should eq(1)
    entry, content = entries[0]
    entry.path.should eq("data/PG_VERSION")
    entry.file?.should be_true
    entry.mode.should eq(0o600)
    entry.mtime.should eq(1_754_000_000)
    String.new(content).should eq("18\n")
  end

  it "round-trips directories and symlinks" do
    entries = round_trip do |tar|
      tar.add_dir("data/base", 0o700_u32)
      tar.add_symlink("data/link", "../elsewhere")
    end
    entries[0][0].dir?.should be_true
    entries[0][0].path.should eq("data/base")
    entries[1][0].symlink?.should be_true
    entries[1][0].link_target.should eq("../elsewhere")
  end

  it "handles content that is not a multiple of the block size" do
    [0, 1, 511, 512, 513, 2048].each do |size|
      payload = Bytes.new(size) { |i| (i % 251).to_u8 }
      entries = round_trip do |tar|
        tar.add_file("a", payload)
        tar.add_file("b", "sentinel".to_slice)
      end
      entries.size.should eq(2)
      entries[0][1].should eq(payload)
      String.new(entries[1][1]).should eq("sentinel")
    end
  end

  it "splits a long path across the ustar prefix field" do
    deep = "data/" + (["directory-with-a-fairly-long-name"] * 4).join("/") + "/leaf.dat"
    deep.size.should be > 100
    entries = round_trip { |tar| tar.add_file(deep, "x".to_slice) }
    entries[0][0].path.should eq(deep)
  end

  it "refuses a path that ustar cannot represent" do
    buffer = IO::Memory.new
    tar = Tar::Writer.new(buffer)
    expect_raises(Tar::Error, /too long/) do
      tar.add_file("data/#{"n" * 120}", "x".to_slice)
    end
  end

  it "stops at the end-of-archive marker and ignores trailing bytes" do
    buffer = IO::Memory.new
    tar = Tar::Writer.new(buffer)
    tar.add_file("only", "x".to_slice)
    tar.close
    buffer.write("garbage that a padded archive may carry".to_slice)
    buffer.rewind
    count = 0
    Tar::Reader.new(buffer).each { |_, _| count += 1 }
    count.should eq(1)
  end

  it "rejects a corrupted header rather than returning nonsense" do
    buffer = IO::Memory.new
    tar = Tar::Writer.new(buffer)
    tar.add_file("f", "x".to_slice)
    tar.close
    bytes = buffer.to_slice
    bytes[0] = 'Z'.ord.to_u8 # changes the name, so the checksum no longer matches
    expect_raises(Tar::Error, /checksum/) do
      Tar::Reader.new(IO::Memory.new(bytes)).each { |_, _| }
    end
  end

  it "reads a GNU long-name record, which burl never writes but tar does" do
    long = "data/" + ("segment/" * 20) + "leaf"
    buffer = IO::Memory.new
    writer = Tar::Writer.new(buffer)
    # A GNU longname record is an ordinary member with type 'L' whose content
    # is the next member's real name.
    writer.add_file("././@LongLink", "#{long}\0".to_slice)
    buffer.rewind
    header = buffer.to_slice
    header[156] = Tar::LONGNAME.ord.to_u8
    # Rebuild the checksum for the edited header.
    scratch = Bytes.new(Tar::BLOCK_SIZE)
    scratch.copy_from(header[0, Tar::BLOCK_SIZE])
    scratch[148, 8].fill(' '.ord.to_u8)
    sum = scratch.sum(&.to_i64).to_s(8).rjust(7, '0')
    header[148, 7].copy_from(sum.to_slice)
    header[155] = ' '.ord.to_u8

    tail = IO::Memory.new
    tail.write(header)
    second = Tar::Writer.new(tail)
    second.add_file("short-name-that-gets-overridden", "payload".to_slice)
    second.close
    tail.rewind

    entries = [] of {Tar::Entry, Bytes}
    Tar::Reader.new(tail).each { |entry, content| entries << {entry, content.dup} }
    entries.size.should eq(1)
    entries[0][0].path.should eq(long)
    String.new(entries[0][1]).should eq("payload")
  end
end

# The point of using tar at all is that a `.burl` file is not a private
# format: `tar tzf` should list it and `tar xzf` should extract it. That only
# holds if the headers are right, which is worth proving against a real tar
# rather than against burl's own reader.
describe "interoperability with system tar" do
  tar_binary = Process.find_executable("tar")

  pending "is listed and extracted correctly by GNU tar" unless tar_binary

  if tar_binary
    it "is listed and extracted correctly by GNU tar" do
      source = new_vfs
      source.mkdir_p("#{PGlite::Paths::DATA}/base/1", 0o700_u32)
      source.write_file("#{PGlite::Paths::DATA}/PG_VERSION", "18\n", 0o600_u32)
      source.write_file("#{PGlite::Paths::DATA}/base/1/2608", Bytes.new(9000) { |i| (i % 256).to_u8 })
      source.mkdir_p("#{PGlite::Paths::DATA}/pg_tblspc", 0o700_u32)
      source.symlink("../elsewhere", "#{PGlite::Paths::DATA}/pg_tblspc/16385")

      dir = File.tempname("burl-tar-interop")
      Dir.mkdir_p(dir)
      begin
        archive = File.join(dir, "test.burl")
        File.open(archive, "w") { |file| PGlite::BurlFile.save(source, file) }

        listing = IO::Memory.new
        status = Process.run(tar_binary, ["tzf", archive], output: listing, error: Process::Redirect::Inherit)
        status.success?.should be_true
        names = listing.to_s.lines.map(&.chomp('/')).sort
        names.should contain("burl.meta")
        names.should contain("data/PG_VERSION")
        names.should contain("data/base/1/2608")

        extracted = File.join(dir, "out")
        Dir.mkdir(extracted)
        Process.run(tar_binary, ["xzf", archive, "-C", extracted],
          output: Process::Redirect::Inherit, error: Process::Redirect::Inherit).success?.should be_true

        File.read(File.join(extracted, "data/PG_VERSION")).should eq("18\n")
        File.size(File.join(extracted, "data/base/1/2608")).should eq(9000)
        File.info(File.join(extracted, "data/pg_tblspc/16385"), follow_symlinks: false)
          .type.symlink?.should be_true
        File.readlink(File.join(extracted, "data/pg_tblspc/16385")).should eq("../elsewhere")
        (File.info(File.join(extracted, "data/PG_VERSION")).permissions.value & 0o777).should eq(0o600)
      ensure
        FileUtils.rm_rf(dir)
      end
    end
  end
end

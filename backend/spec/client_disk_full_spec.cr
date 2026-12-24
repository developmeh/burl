require "./spec_helper"
require "../src/burl/serve"

# A download that cannot be written here is told apart from a transfer that
# stopped early (plan 2985). Both are an `IO::Error` to the loop that copies
# the body, and a full disk used to be told as the connection's fault.
#
# The disk is never filled. `/dev/full` answers every write with ENOSPC, and
# a file-size limit on this process stops a real download part way, with the
# kernel's own write error.

lib LibC
  fun setrlimit(resource : Int, rlim : Rlimit*) : Int
end

module Burl::Serve::Client
  def self.spec_copy_body(source : IO, sink : IO)
    stream_body(source, sink)
  end
end

private DF_LIMIT = 8_i64 * 1024 * 1024
private DF_BYTES = "x" * (DF_LIMIT + 1024 * 1024)
private DF_HASH  = Digest::SHA256.hexdigest(DF_BYTES)

private def df_host(&)
  server = StandIn.on_channel do |context|
    context.response.headers["ETag"] = %("#{DF_HASH}")
    context.response.headers[Burl::Serve::Host::DIGEST_HEADER] = DF_HASH
    context.response.content_type = "application/octet-stream"
    context.response.content_length = DF_BYTES.bytesize
    context.response.print(DF_BYTES)
  end
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  dir = File.tempname("burl-df")
  Dir.mkdir(dir, 0o700)
  begin
    yield "http://127.0.0.1:#{address.port}", dir
  ensure
    server.close
    FileUtils.rm_rf(dir)
  end
end

# No file of this process grows past `bytes` while the block runs: the write
# that would fails with EFBIG. Its signal is ignored, or it would end the run.
private def df_file_limit(bytes : Int64, &)
  resource = 1 # RLIMIT_FSIZE
  was = uninitialized LibC::Rlimit
  LibC.getrlimit(resource, pointerof(was)).should eq(0)
  Signal::XFSZ.ignore
  begin
    limit = was
    limit.rlim_cur = LibC::RlimT.new(bytes)
    LibC.setrlimit(resource, pointerof(limit)).should eq(0)
    yield
  ensure
    LibC.setrlimit(resource, pointerof(was))
    Signal::XFSZ.reset
  end
end

# The error `block` raises for a write that failed, checked for what it says.
private def df_not_written(reason : String, &) : Burl::Serve::Client::Error
  error = expect_raises(Burl::Serve::Client::Error) { yield }
  error.should_not be_a(Burl::Serve::Client::Incomplete)
  message = error.message.to_s
  message.should_not contain("stopped early")
  message.should contain("could not write")
  message.should contain(reason)
  error
end

describe "a download that cannot be written is not one that stopped early" do
  it "says the disk has no room, and not that the transfer failed" do
    File.open("/dev/full", "w") do |full|
      full.sync = true
      df_not_written("No space left on device") do
        Burl::Serve::Client.spec_copy_body(IO::Memory.new("x" * 100_000), full)
      end
    end
  end

  it "still takes a failed read for a transfer that stopped (control)" do
    reader, writer = IO.pipe
    reader.read_timeout = 50.milliseconds
    writer << "four"
    writer.flush
    streamed, interrupted = Burl::Serve::Client.spec_copy_body(reader, IO::Memory.new)
    streamed.should eq(4)
    interrupted.should be_a(IO::TimeoutError)
    reader.close
    writer.close
  end

  it "keeps a pull's partial and its meta, as for an interrupted one" do
    df_host do |url, dir|
      destination = File.join(dir, "pulled.burl")
      df_file_limit(DF_LIMIT) do
        df_not_written("File too large") do
          Burl::Serve::Client.fetch(url, "000000", destination, gzip: false)
        end
      end
      File.exists?(destination).should be_false
      File.size(Burl::Serve::Client.partial_path(destination)).should eq(DF_LIMIT)
      File.exists?(Burl::Serve::Client.meta_path_for(destination)).should be_true
    end
  end

  it "keeps a blob's partial too" do
    df_host do |url, dir|
      spool = File.join(dir, ".notebook.burl.parts")
      df_file_limit(DF_LIMIT) do
        df_not_written("File too large") do
          Burl::Serve::Client.blob?(url, "000000", DF_HASH, spool: spool, expected_size: DF_BYTES.bytesize.to_i64)
        end
      end
      File.size(Burl::Serve::Client.blob_partial_path(spool, DF_HASH)).should eq(DF_LIMIT)
    end
  end
end

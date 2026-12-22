require "./spec_helper"
require "../src/burl/serve"

# Plan 2542, ATREST M2 (Paul, 2026-12-13). A resumable download keeps its
# partial only in a directory burl made for it -- a rehydrate's spool, or a
# pull's `.<name>.pull` beside the destination -- so nothing but this user
# can put a name where burl opens one, whatever the parent's mode, and a
# pull into /tmp works. A directory of that name that someone else
# prepared is refused before a byte is written, with "<directory> holds
# files burl did not make. Nothing was fetched."

private SPO_BYTES = "four"
private SPO_HASH  = Digest::SHA256.hexdigest(SPO_BYTES)

# A host that answers every GET with the same four bytes, the way a blob
# or a snapshot is served, and needs no code.
private def spo_host(&)
  server = StandIn.on_channel do |context|
    context.response.headers["ETag"] = %("#{SPO_HASH}")
    context.response.headers[Burl::Serve::Host::DIGEST_HEADER] = SPO_HASH
    context.response.content_type = "application/octet-stream"
    context.response.content_length = SPO_BYTES.bytesize
    context.response.print(SPO_BYTES)
  end
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{address.port}"
  ensure
    server.close
  end
end

# A scratch directory standing for the notebook's (or the destination's)
# directory, and a file in it that must be left as it is.
private def spo_scratch(&)
  dir = File.tempname("burl-spo")
  Dir.mkdir(dir, 0o700)
  begin
    sentinel = File.join(dir, "sentinel")
    File.write(sentinel, "keep")
    yield dir, sentinel
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def spo_mode(path : String) : Int32
  File.info(path).permissions.value.to_i & 0o777
end

private SPO_REFUSAL = "holds files burl did not make. Nothing was fetched."

describe "ATREST M2: a rehydrate's partials are kept only where burl made them" do
  it "refuses a blob partial that is a link, and leaves the file it names as it was" do
    spo_host do |url|
      spo_scratch do |dir, sentinel|
        spool = File.join(dir, ".notebook.burl.parts")
        Dir.mkdir(spool, 0o700)
        File.symlink(sentinel, Burl::Serve::Client.blob_partial_path(spool, SPO_HASH))
        expect_raises(Burl::Serve::Client::Refused, "#{spool} #{SPO_REFUSAL}") do
          Burl::Serve::Client.blob?(url, "000000", SPO_HASH, spool: spool, expected_size: 4_i64)
        end
        File.read(sentinel).should eq("keep")
      end
    end
  end

  it "refuses a spool directory others can write" do
    spo_host do |url|
      spo_scratch do |dir, _sentinel|
        spool = File.join(dir, ".notebook.burl.parts")
        Dir.mkdir(spool)
        File.chmod(spool, 0o777)
        expect_raises(Burl::Serve::Client::Refused, "#{spool} #{SPO_REFUSAL}") do
          Burl::Serve::Client.blob?(url, "000000", SPO_HASH, spool: spool, expected_size: 4_i64)
        end
        Dir.children(spool).should be_empty
      end
    end
  end

  it "refuses a spool that is a link to a directory" do
    spo_host do |url|
      spo_scratch do |dir, _sentinel|
        elsewhere = File.join(dir, "elsewhere")
        Dir.mkdir(elsewhere, 0o700)
        spool = File.join(dir, ".notebook.burl.parts")
        File.symlink(elsewhere, spool)
        expect_raises(Burl::Serve::Client::Refused, "#{spool} #{SPO_REFUSAL}") do
          Burl::Serve::Client.blob?(url, "000000", SPO_HASH, spool: spool, expected_size: 4_i64)
        end
        Dir.children(elsewhere).should be_empty
      end
    end
  end

  # Control: a spool burl makes itself takes the blob, made 0700 and its
  # partial 0600; an older build's 0755 spool of this user's is still used.
  it "keeps a blob in a spool it makes itself, and in an older build's 0755 one (control)" do
    spo_host do |url|
      spo_scratch do |dir, _sentinel|
        spool = File.join(dir, ".notebook.burl.parts")
        Burl::Serve::Client.blob?(url, "000000", SPO_HASH, spool: spool, expected_size: 4_i64).should eq(SPO_BYTES.to_slice)
        spo_mode(spool).should eq(0o700)
        spo_mode(Burl::Serve::Client.blob_partial_path(spool, SPO_HASH)).should eq(0o600)
        older = File.join(dir, ".older.burl.parts")
        Dir.mkdir(older)
        File.chmod(older, 0o755)
        Burl::Serve::Client.blob?(url, "000000", SPO_HASH, spool: older, expected_size: 4_i64).should eq(SPO_BYTES.to_slice)
      end
    end
  end
end

describe "ATREST M2: a pull keeps its partial in a directory of its own beside the destination" do
  it "refuses a pull directory that is a link, and writes nothing through it" do
    spo_host do |url|
      spo_scratch do |dir, _sentinel|
        destination = File.join(dir, "pulled.burl")
        elsewhere = File.join(dir, "elsewhere")
        Dir.mkdir(elsewhere, 0o700)
        pull_dir = Burl::Serve::Client.pull_dir_for(destination)
        File.symlink(elsewhere, pull_dir)
        expect_raises(Burl::Serve::Client::Refused, "#{pull_dir} #{SPO_REFUSAL}") do
          Burl::Serve::Client.fetch(url, "000000", destination)
        end
        Dir.children(elsewhere).should be_empty
        File.exists?(destination).should be_false
      end
    end
  end

  it "refuses a pull directory that others can enter" do
    spo_host do |url|
      spo_scratch do |dir, _sentinel|
        destination = File.join(dir, "pulled.burl")
        pull_dir = Burl::Serve::Client.pull_dir_for(destination)
        Dir.mkdir(pull_dir)
        File.chmod(pull_dir, 0o755)
        expect_raises(Burl::Serve::Client::Refused, "#{pull_dir} #{SPO_REFUSAL}") do
          Burl::Serve::Client.fetch(url, "000000", destination)
        end
        File.exists?(destination).should be_false
      end
    end
  end

  it "pulls into a world-writable sticky directory, and removes its own directory after" do
    spo_host do |url|
      spo_scratch do |dir, _sentinel|
        shared = File.join(dir, "tmp")
        Dir.mkdir(shared)
        File.chmod(shared, 0o1777)
        destination = File.join(shared, "pulled.burl")
        Burl::Serve::Client.fetch(url, "000000", destination)
        File.read(destination).should eq(SPO_BYTES)
        Dir.exists?(Burl::Serve::Client.pull_dir_for(destination)).should be_false
      end
    end
  end

  it "refuses a destination name that is a dangling link, before fetching, and leaves it as it was" do
    spo_host do |url|
      spo_scratch do |dir, _sentinel|
        shared = File.join(dir, "tmp")
        Dir.mkdir(shared)
        File.chmod(shared, 0o1777)
        destination = File.join(shared, "pulled.burl")
        File.symlink(File.join(dir, "not-yet"), destination)
        expect_raises(Burl::Serve::Client::Refused, "#{destination} already exists; fetch somewhere else") do
          Burl::Serve::Client.fetch(url, "000000", destination)
        end
        File.symlink?(destination).should be_true
        File.exists?(File.join(dir, "not-yet")).should be_false
        Dir.exists?(Burl::Serve::Client.pull_dir_for(destination)).should be_false
        # Control: another name in the same directory pulls.
        other = File.join(shared, "other.burl")
        Burl::Serve::Client.fetch(url, "000000", other)
        File.read(other).should eq(SPO_BYTES)
      end
    end
  end

  it "does not resume or touch an older build's partial beside the destination" do
    spo_host do |url|
      spo_scratch do |dir, sentinel|
        destination = File.join(dir, "pulled.burl")
        older = File.join(dir, ".pulled.burl.part")
        File.symlink(sentinel, older)
        Burl::Serve::Client.fetch(url, "000000", destination)
        File.read(destination).should eq(SPO_BYTES)
        File.read(sentinel).should eq("keep")
        File.symlink?(older).should be_true
      end
    end
  end
end

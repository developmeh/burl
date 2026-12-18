require "./spec_helper"
require "file_utils"
require "../src/burl/serve"

# Plan 2638, SP2: a file SQLite opens in place is never made directly in
# the shared temp folder. `PrivateTemp.create` puts its file inside a new
# 0700 folder of its own, and `PrivateTemp.discard` removes that folder with
# whatever SQLite left beside the file. /receive's spooled copy sits in such
# a folder too.

# Each file `PrivateTemp.create` made, with its folder's mode as it was
# made.
PTC_MADE = [] of {String, Int32}

module Burl::PrivateTemp
  def self.create(prefix : String, extension : String, dir : String = Dir.tempdir) : String
    path = previous_def
    PTC_MADE << {path, File.info(File.dirname(path)).permissions.value.to_i32 & 0o777}
    path
  end
end

# Each file /receive spooled, with its folder's mode as it was written.
PTC_RECEIVED = [] of {String, Int32}

class Burl::Serve::Host
  private def spool_upload(source : IO, path : String, digest : OpenSSL::Digest? = nil) : Bool
    PTC_RECEIVED << {path, File.info(File.dirname(path)).permissions.value.to_i32 & 0o777}
    previous_def
  end
end

# A home with one note, and a copy of it with one more line, at `copy`.
private def ptc_pair(&)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "Home note", body: "one")
    home.save
    with_scratch_path do |copy|
      home.publish_snapshot_to(copy)
      sender = Burl::Database.open(copy)
      begin
        id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
        Burl::Notes.new(sender.db).append_body(id, "sent as a file")
        sender.save
      ensure
        sender.close
      end
      yield home, copy
    end
  end
end

# A file that is not a notebook.
private def ptc_junk(&)
  with_scratch_path do |path|
    File.write(path, "not a notebook")
    yield path
  end
end

# The folder `create` made, after the first `since` files, for a file whose
# name starts `prefix`: made 0700, under the temp folder, and gone now.
private def ptc_made_and_gone(since : Int32, prefix : String) : Nil
  path, mode = PTC_MADE[since..].find { |(made, _)| File.basename(made).starts_with?(prefix) }.not_nil!
  folder = File.dirname(path)
  mode.should eq(0o700)
  File.dirname(folder).should eq(Dir.tempdir)
  File.basename(folder).should start_with("#{prefix}-")
  Dir.exists?(folder).should be_false
end

describe "Burl::PrivateTemp.create (plan 2638, SP2)" do
  it "makes its file inside a new folder only this user can enter" do
    path = Burl::PrivateTemp.create("burl-ptc", ".burl")
    folder = File.dirname(path)
    begin
      File.dirname(folder).should eq(Dir.tempdir)
      File.basename(folder).should start_with("burl-ptc-")
      info = File.info(folder, follow_symlinks: false)
      info.directory?.should be_true
      (info.permissions.value & 0o777).should eq(0o700)
      info.owner_id.should eq(LibC.getuid.to_s)
      File.basename(path).should eq("burl-ptc.burl")
      (File.info(path).permissions.value & 0o777).should eq(0o600)
      File.size(path).should eq(0)
      Dir.children(folder).should eq(["burl-ptc.burl"])
    ensure
      Burl::PrivateTemp.discard(path)
    end
  end

  it "makes a different folder for a second file" do
    first = Burl::PrivateTemp.create("burl-ptc", ".burl")
    second = Burl::PrivateTemp.create("burl-ptc", ".burl")
    begin
      File.dirname(first).should_not eq(File.dirname(second))
    ensure
      Burl::PrivateTemp.discard(first)
      Burl::PrivateTemp.discard(second)
    end
  end
end

describe "Burl::PrivateTemp.discard (plan 2638, SP2)" do
  it "removes the folder, the file and what SQLite left beside it" do
    path = Burl::PrivateTemp.create("burl-ptc", ".burl")
    File.write(path, "scratch")
    {"-wal", "-shm", "-journal"}.each { |side| File.write(path + side, "left") }
    Burl::PrivateTemp.discard(path)
    Dir.exists?(File.dirname(path)).should be_false
  end

  it "never removes a folder it did not make" do
    parent = File.join(Dir.tempdir, "ptc-not-made-#{Random::Secure.hex(4)}")
    Dir.mkdir(parent)
    path = File.join(parent, "burl-ptc.burl")
    File.write(path, "kept")
    begin
      expect_raises(ArgumentError) { Burl::PrivateTemp.discard(path) }
      File.read(path).should eq("kept")
    ensure
      FileUtils.rm_rf(parent)
    end
  end

  it "never removes a folder of another name, even one PrivateTemp.dir made" do
    folder = Burl::PrivateTemp.dir(Dir.tempdir, "burl-ptc")
    path = File.join(folder, "other.burl")
    File.write(path, "kept")
    begin
      expect_raises(ArgumentError) { Burl::PrivateTemp.discard(path) }
      File.read(path).should eq("kept")
    ensure
      Burl::PrivateTemp.remove_dir(folder)
    end
  end
end

describe "an import's scratch copy (plan 2638, SP2)" do
  it "is made in a 0700 folder of its own, gone once the import lands" do
    ptc_pair do |home, copy|
      since = PTC_MADE.size
      Burl::Import.apply!(home, copy).nothing_to_do.should be_false
      ptc_made_and_gone(since, "burl-import")
    end
  end

  it "is made in a 0700 folder of its own, gone once the import is refused" do
    ptc_pair do |home, _copy|
      ptc_junk do |junk|
        since = PTC_MADE.size
        expect_raises(Exception) { Burl::Import.apply!(home, junk) }
        ptc_made_and_gone(since, "burl-import")
      end
    end
  end
end

describe "a dry run's mirror of home (plan 2638, SP2)" do
  it "is made in a 0700 folder of its own, gone after the report" do
    ptc_pair do |home, copy|
      since = PTC_MADE.size
      Burl::Import.report(home, copy)
      ptc_made_and_gone(since, "burl-dry-run")
    end
  end

  it "is made in a 0700 folder of its own, gone after a refused report" do
    ptc_pair do |home, _copy|
      ptc_junk do |junk|
        since = PTC_MADE.size
        begin
          Burl::Import.report(home, junk)
        rescue Exception
        end
        ptc_made_and_gone(since, "burl-dry-run")
        ptc_made_and_gone(since, "burl-import")
      end
    end
  end
end

private def ptc_receive(home : Burl::Database, spool : String, bytes : Bytes) : Int32
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(home, gate, spool, log: nil, receive_enabled: true)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
      headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: bytes).status_code
  ensure
    host.close
  end
end

private def ptc_with_spool(&)
  spool = File.join(Dir.tempdir, "ptc-spool-#{Random::Secure.hex(4)}")
  Dir.mkdir(spool)
  begin
    yield spool
  ensure
    FileUtils.rm_rf(spool)
  end
end

# The last file /receive spooled: in a 0700 folder of its own under
# `spool`, and nothing left in `spool` now.
private def ptc_received_and_gone(spool : String) : Nil
  path, mode = PTC_RECEIVED.last
  folder = File.dirname(path)
  File.dirname(folder).should eq(spool)
  mode.should eq(0o700)
  Dir.children(spool).should be_empty
end

describe "the copy /receive spools (plan 2638, SP2)" do
  it "is written in a 0700 folder of its own, gone once it is drained" do
    ptc_pair do |home, copy|
      ptc_with_spool do |spool|
        ptc_receive(home, spool, File.read(copy).to_slice).should eq(200)
        ptc_received_and_gone(spool)
      end
    end
  end

  it "is written in a 0700 folder of its own, gone once it is refused" do
    ptc_pair do |home, _copy|
      ptc_with_spool do |spool|
        ptc_receive(home, spool, "not a notebook".to_slice).should_not eq(200)
        ptc_received_and_gone(spool)
      end
    end
  end
end

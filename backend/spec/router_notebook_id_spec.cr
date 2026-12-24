require "./spec_helper"
require "../src/burl/router"

# `burl-backend router stop NOTEBOOK KEY` and `start` read the notebook's id
# (`Router::Revoke.notebook_id`, which `revoke-key` asks too) and leave its
# files as they are.

private RNI_KEY = "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"

# A scratch config folder and socket, and the notebook `file` attached as "book".
private def rni_attached(file : String = "book.burl", &)
  dir = File.tempname("burl-router-id")
  Dir.mkdir_p(File.join(dir, "books"))
  saved = {ENV["XDG_CONFIG_HOME"]?, ENV["BURL_ROUTER_SOCKET"]?}
  ENV["XDG_CONFIG_HOME"] = File.join(dir, "config")
  ENV["BURL_ROUTER_SOCKET"] = File.join(dir, "r.sock")
  begin
    path = File.join(dir, "books", file)
    Burl::Database.create(path).close
    Burl::Router::Settings.new.attach(path, "book")
    yield path
  ensure
    saved[0] ? (ENV["XDG_CONFIG_HOME"] = saved[0].not_nil!) : ENV.delete("XDG_CONFIG_HOME")
    saved[1] ? (ENV["BURL_ROUTER_SOCKET"] = saved[1].not_nil!) : ENV.delete("BURL_ROUTER_SOCKET")
    FileUtils.rm_rf(dir)
  end
end

private def rni_router(*argv : String) : {Int32, String, String}
  printed = IO::Memory.new
  err = IO::Memory.new
  code = Burl::Router::CLI.run(argv.to_a, printed, err)
  {code, printed.to_s, err.to_s}
end

private def rni_files(path : String) : Hash(String, String)
  Dir.children(File.dirname(path)).sort!.to_h { |name| {name, File.read(File.join(File.dirname(path), name))} }
end

describe "a notebook's id, for one key's Stop in it" do
  it "is read with commits waiting in the -wal, which stay there" do
    rni_attached do |path|
      waiting = "#{path}.waiting"
      db = Burl::Database.open(path)
      begin
        Burl::Notes.new(db.db).create(nil, "Waits in the log", body: "one")
        File.copy("#{path}-wal", waiting)
      ensure
        db.close
      end
      File.rename(waiting, "#{path}-wal")
      File.size("#{path}-wal").should be > 0 # the fixture fired
      before = rni_files(path)

      rni_router("stop", "book", RNI_KEY).should eq({0, "stopped #{RNI_KEY} in book\n", ""})
      rni_files(path).should eq(before)
      rni_router("start", "book", RNI_KEY).should eq({0, "started #{RNI_KEY} in book\n", ""})
      rni_files(path).should eq(before)
    end
  end

  it "makes no file where the notebook was moved away" do
    rni_attached do |path|
      File.rename(path, "#{path}.moved")
      before = rni_files(path)
      code, printed, err = rni_router("stop", "book", RNI_KEY)
      code.should_not eq(0)
      printed.should be_empty
      err.should contain("book has no notebook id")
      rni_files(path).should eq(before)
    end
  end

  {"a+b.burl", "c%20d.burl"}.each do |file|
    it "is found in a file named #{file}, and no other file is made" do
      rni_attached(file) do |path|
        before = rni_files(path)
        rni_router("stop", "book", RNI_KEY).should eq({0, "stopped #{RNI_KEY} in book\n", ""})
        rni_files(path).should eq(before)
      end
    end
  end

  it "is nil for a file that is no notebook" do
    rni_attached do |path|
      other = "#{path}.txt"
      File.write(other, "only text\n" * 200)
      Burl::Router::Revoke.notebook_id(other).should be_nil
      Burl::Router::Revoke.notebook_id(path).should_not be_nil # the control
    end
  end
end

require "./spec_helper"

# `Database.read_beside`: a notebook read while another program holds it
# open, or after one stopped without closing it.

# The other program: this spec binary run again with
# `BURL_SPEC_BESIDE_HOLDER` set to a notebook's path. It opens the notebook,
# commits a note it does not fold into the file, and says so; told to go on,
# it commits one more; told again, it closes.
if held_path = ENV["BURL_SPEC_BESIDE_HOLDER"]?
  held = Burl::Database.open(held_path)
  held_notes = Burl::Notes.new(held.db)
  held_notes.create(nil, "In the log", body: "one")
  STDOUT.puts "holds"
  STDOUT.flush
  if STDIN.gets
    held_notes.create(nil, "After the read", body: "two")
    STDOUT.puts "wrote"
    STDOUT.flush
    STDIN.gets
  end
  held.close
  LibC._exit(0)
end

# A closed notebook with note "In the file" and no side files, at `name` in
# a folder of its own.
private def rbs_notebook(name : String = "book.burl", &)
  dir = File.tempname("burl-read-beside")
  Dir.mkdir_p(dir)
  path = File.join(dir, name)
  db = Burl::Database.create(path)
  Burl::Notes.new(db.db).create(nil, "In the file", body: "zero")
  db.save
  db.close
  rbs_files(path).should eq([name]) # the fixture fired
  yield path
ensure
  FileUtils.rm_rf(dir) if dir
end

private def rbs_files(path : String) : Array(String)
  Dir.children(File.dirname(path)).sort!
end

private def rbs_titles(path : String) : Array(String)
  Burl::Database.read_beside(path) { |db| db.query_all("SELECT title FROM notes ORDER BY id", as: String) }
end

# The bytes and the inode of the notebook and of its `-wal`.
private def rbs_kept(path : String) : Array({String, UInt64})
  [path, "#{path}-wal"].map do |file|
    {Digest::SHA256.hexdigest(File.read(file)), Burl::Database.file_key(file).not_nil![1]}
  end
end

private def rbs_held(path : String, & : Process ->)
  holder = Process.new(Process.executable_path.not_nil!, env: {"BURL_SPEC_BESIDE_HOLDER" => path},
    input: :pipe, output: :pipe, error: :inherit)
  begin
    holder.output.gets.should eq("holds")
    File.size("#{path}-wal").should be > 0 # the fixture fired
    yield holder
  ensure
    # An example that waited for the holder itself has its status already.
    unless holder.terminated?
      holder.terminate(graceful: false)
      holder.wait
    end
  end
end

describe "Burl::Database.read_beside" do
  it "reads what another program committed and still holds, and that program writes on" do
    rbs_notebook do |path|
      rbs_held(path) do |holder|
        kept = rbs_kept(path)
        rbs_titles(path).should eq(["In the file", "In the log"])
        rbs_kept(path).should eq(kept)
        rbs_files(path).should eq(["book.burl", "book.burl-shm", "book.burl-wal"])

        holder.input.puts "go on"
        holder.output.gets.should eq("wrote")
        rbs_titles(path).should eq(["In the file", "In the log", "After the read"])
        holder.input.puts "close"
        holder.wait.success?.should be_true
      end
      rbs_titles(path).should eq(["In the file", "In the log", "After the read"])
    end
  end

  it "reads the commits a stopped program left, and leaves them where they are" do
    rbs_notebook do |path|
      rbs_held(path, &.terminate(graceful: false))
      kept = rbs_kept(path)
      rbs_titles(path).should eq(["In the file", "In the log"])
      rbs_kept(path).should eq(kept)
      rbs_files(path).should eq(["book.burl", "book.burl-shm", "book.burl-wal"])
    end
  end

  it "reads the file alone when the -wal has no -shm, and makes none" do
    rbs_notebook do |path|
      rbs_held(path, &.terminate(graceful: false))
      File.delete("#{path}-shm")
      kept = rbs_kept(path)
      rbs_titles(path).should eq(["In the file"])
      rbs_kept(path).should eq(kept)
      rbs_files(path).should eq(["book.burl", "book.burl-wal"])
    end
  end

  it "makes no file beside a notebook nobody holds" do
    rbs_notebook do |path|
      before = File.read(path)
      rbs_titles(path).should eq(["In the file"])
      rbs_files(path).should eq(["book.burl"])
      File.read(path).should eq(before)
    end
  end

  it "reads through a link what is held at the file it leads to" do
    rbs_notebook do |path|
      link = File.join(File.dirname(path), "link.burl")
      File.symlink(path, link)
      rbs_held(path) { rbs_titles(link).should eq(["In the file", "In the log"]) }
    end
  end

  {"a+b.burl", "c%20d.burl", "e f.burl", "g?h#i.burl"}.each do |name|
    it "takes the name #{name} as it is written" do
      rbs_notebook(name) do |path|
        rbs_titles(path).should eq(["In the file"])
        rbs_files(path).should eq([name])
        rbs_held(path) { rbs_titles(path).should eq(["In the file", "In the log"]) }
      end
    end
  end

  it "refuses every write through it" do
    rbs_notebook do |path|
      rbs_held(path) do
        expect_raises(SQLite3::Exception) { Burl::Database.read_beside(path, &.exec("UPDATE notes SET title = 'x'")) }
      end
    end
  end

  it "raises for a file that is gone and makes none, and for one that is no notebook" do
    rbs_notebook do |path|
      gone = File.join(File.dirname(path), "gone.burl")
      expect_raises(Burl::Database::NotFoundError) { rbs_titles(gone) }
      rbs_files(path).should eq(["book.burl"])

      other = File.join(File.dirname(path), "other.burl")
      File.write(other, "not a notebook, only text\n" * 100)
      expect_raises(SQLite3::Exception) { rbs_titles(other) }
      File.read(other).should eq("not a notebook, only text\n" * 100)
    end
  end
end

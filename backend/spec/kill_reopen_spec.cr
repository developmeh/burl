require "./spec_helper"
require "compress/zip"

# #409: a writer SIGKILLed inside the save's and the publish's windows,
# then the file reopened. The RLIMIT_FSIZE half (6072525) forced a
# failure into the truncate-then-tail window as an exception; this is the
# other half, a real kill, where no rescue runs.
#
# The writer is another process: this spec binary run again with
# BURL_SPEC_KILL_AT set to one of `Database.window_hook`'s points. It
# opens the notebook, commits a note, parks at that point and says so,
# and the spec kills it there. **A kill reached by construction, not
# raced**: the child cannot be anywhere but inside the window when it is
# killed, and each example asserts the file's state is the window's
# before asserting anything after it.
#
# **One state of ADR-0017's table is not reached here: a kill partway
# through the tail's own `write_at`**, which leaves a partial tail rather
# than none. Benign by reading (burl-support2, 2026-11-20): SQLite ignores
# the bytes past the image, so every committed row reads as it does with
# no tail, and the next save's `#lean_tail_current?` fails on the file's
# size and writes the tail whole. A point inside it would mean splitting
# `write_at` for a spec, so it is stated here rather than tested. A kill
# inside the checkpoint itself is SQLite's crash safety, not burl's.

private KILLED_TITLE = "Committed by the killed writer"
# Big enough to take overflow pages at the end of the file, so a save
# that cut the image short would cut into it.
private KILLED_BODY = "x" * 20_000

private def park_at(point : String) : Nil
  Burl::Database.window_hook = ->(at : String) {
    if at == point
      STDOUT.puts "in-window #{point}"
      STDOUT.flush
      loop { sleep 1.second }
    end
    nil
  }
end

# The child: commit, park, and never come back.
private def killed_writer(path : String, point : String, publish_to : String?) : NoReturn
  db = Burl::Database.open(path)
  Burl::Notes.new(db.db).create(nil, KILLED_TITLE, body: KILLED_BODY)
  park_at(point)
  publish_to ? db.publish_copy_to(publish_to) : db.save
  # Reaching here means the point never fired: the window was not entered.
  STDOUT.puts "finished without reaching #{point}"
  STDOUT.flush
  LibC._exit(0)
end

if at = ENV["BURL_SPEC_KILL_AT"]?
  killed_writer(ENV["BURL_SPEC_KILL_DB"], at, ENV["BURL_SPEC_KILL_PUBLISH"]?.presence)
end

# The bytes a SQLite image claims, from its header (page size at 16, page
# count at 28), so the file's state can be read without opening it.
private def image_bytes(path : String) : Int64
  header = Bytes.new(32)
  File.open(path) { |file| file.read_fully(header) }
  page_size = IO::ByteFormat::BigEndian.decode(UInt16, header[16, 2]).to_i64
  page_size = 65_536_i64 if page_size == 1
  page_size * IO::ByteFormat::BigEndian.decode(UInt32, header[28, 4]).to_i64
end

# The ZIP tail's entries, read from the bytes after the image: Crystal's
# `Compress::Zip::File` seeks into the SQLite image rather than allowing
# for data before the archive, as `unzip` does (`atomic_save_spec.cr`
# says the same). Empty when there is no readable tail.
private def zip_entries(path : String) : Array(String)
  bytes = File.read(path).to_slice
  image = image_bytes(path)
  return [] of String if bytes.size <= image
  Compress::Zip::File.open(IO::Memory.new(bytes[image..])) { |zip| zip.entries.map(&.filename) }
rescue
  [] of String
end

# Starts the child at `point`, waits for it to say it is in the window,
# kills it there, and reaps it. Returns the line it said.
private def kill_inside(path : String, point : String, publish_to : String? = nil) : String
  env = {"BURL_SPEC_KILL_AT" => point, "BURL_SPEC_KILL_DB" => path,
         "BURL_SPEC_KILL_PUBLISH" => publish_to || ""}
  child = Process.new(Process.executable_path.not_nil!, env: env,
    output: Process::Redirect::Pipe, error: Process::Redirect::Inherit)
  said = child.output.gets.to_s
  child.signal(Signal::KILL) unless child.terminated?
  child.wait
  said
end

private def with_saved_notebook(&)
  dir = File.tempname("kr")
  Dir.mkdir_p(dir)
  path = File.join(dir, "n.burl")
  db = Burl::Database.create(path)
  Burl::Notes.new(db.db).create(nil, "Committed before the writer started")
  db.save
  db.close
  begin
    yield path, dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

# Every committed row, read back through a fresh open.
private def titles_and_killed_body(path : String) : {Array(String), String?}
  db = Burl::Database.open(path)
  begin
    notes = Burl::Notes.new(db.db)
    titles = notes.all.map(&.title).sort
    body = notes.all.find { |n| n.title == KILLED_TITLE }.try(&.body)
    {titles, body}
  ensure
    db.close
  end
end

describe "a writer killed inside a window, and the file reopened (#409)" do
  {% for point in %w[save.after_checkpoint save.after_truncate] %}
    it "keeps every committed row after a kill at {{point.id}}, and the next save writes a tail unzip reads" do
      with_saved_notebook do |path, _|
        zip_entries(path).should_not be_empty
        {% if point == "save.after_checkpoint" %}
          image_before = image_bytes(path)
        {% end %}
        kill_inside(path, {{point}}).should eq("in-window {{point.id}}")

        # The window's state, so the kill is known to have landed in it.
        {% if point == "save.after_checkpoint" %}
          # Checkpointed, not yet truncated: the WAL is empty, and the
          # killed writer's pages are in the image, so it grew.
          wal = "#{path}-wal"
          (!File.exists?(wal) || File.size(wal).zero?).should be_true
          image_bytes(path).should be > image_before
        {% else %}
          # Truncated, no tail: nothing past the image. Not "exactly the
          # image": a save that cut short is in this window too, and what
          # it costs is for the rows below to say.
          File.size(path).should be <= image_bytes(path)
          zip_entries(path).should be_empty
        {% end %}

        titles, body = titles_and_killed_body(path)
        titles.should eq([KILLED_TITLE, "Committed before the writer started"].sort)
        body.should eq(KILLED_BODY)

        db = Burl::Database.open(path)
        db.save
        db.close
        zip_entries(path).should_not be_empty
      end
    end
  {% end %}

  {% for point in %w[copy.after_image publish.before_rename] %}
    it "leaves an existing published copy byte for byte after a kill at {{point.id}}, and the next publish sweeps the dead writer's temp" do
      with_saved_notebook do |path, dir|
        dest = File.join(dir, "published.burl")
        db = Burl::Database.open(path)
        db.publish_copy_to(dest)
        db.close
        before = File.read(dest)

        kill_inside(path, {{point}}, publish_to: dest).should eq("in-window {{point.id}}")

        # The property first: the destination is the old copy, byte for
        # byte. A publish that wrote in place would have lost it here.
        File.read(dest).should eq(before)

        # The window's state: the dead writer's temp is beside the
        # destination, with no tail yet or complete, by the point.
        temps = Dir.children(dir).select(&.includes?(".publish-"))
        temps.size.should eq(1)
        {% if point == "copy.after_image" %}
          File.size(File.join(dir, temps.first)).should eq(image_bytes(File.join(dir, temps.first)))
        {% else %}
          zip_entries(File.join(dir, temps.first)).should_not be_empty
        {% end %}

        # The live notebook holds the killed writer's committed note.
        titles_and_killed_body(path)[1].should eq(KILLED_BODY)

        # #83's sweep runs on the next publish from this device, so the
        # assertion is after one, and only about this device's own temp.
        db = Burl::Database.open(path)
        db.publish_copy_to(dest)
        db.close
        Dir.children(dir).select(&.includes?(".publish-")).should be_empty
        titles_and_killed_body(dest)[1].should eq(KILLED_BODY)
      end
    end
  {% end %}
end

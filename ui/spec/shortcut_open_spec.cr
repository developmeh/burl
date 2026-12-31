require "./spec_helper"
require "../src/burl_ui/*"

# #420's click half (plan 285, lane-285b): a shortcut is an attachment
# that records a path on this machine and is never stat'ed on list
# (`Attachment`, ADR-0037). Before lane-285b a click on one whose file is
# gone handed the missing path to the OS opener, and said nothing. Now
# the click looks, launches nothing, and names the path in the footer.
class Burl::UI::App
  getter so_launched = [] of String

  def so_open!(attachment : Burl::Attachment) : Nil
    open_attachment!(attachment)
  end

  def so_status : String?
    link_status_text
  end
end

private def so_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Talks", "")
        app = Burl::UI::App.new(notes, db)
        # The OS opener, recorded instead of run.
        Burl::UI::Platform.launcher = ->(_command : String, args : Array(String)) do
          app.so_launched << args[0]
          nil
        end
        yield app, Burl::Attachments.new(db.db), note.id, dir
      end
    ensure
      Burl::UI::Platform.reset_launcher
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "opening a shortcut (#420, plan 285, lane-285b)" do
  it "launches nothing for a shortcut whose file is gone, and names the path" do
    so_app do |app, attachments, note_id, dir|
      gone = File.join(dir, "moved-away", "talk.pdf")
      shortcut = attachments.add_shortcut(note_id, gone)
      app.so_open!(shortcut)

      app.so_launched.should be_empty
      app.so_status.to_s.should contain(%(could not open "talk.pdf"))
      app.so_status.to_s.should contain(gone)
    end
  end

  # The presence control: a shortcut whose file is there still opens.
  it "opens a shortcut whose file is there" do
    so_app do |app, attachments, note_id, dir|
      here = File.join(dir, "talk.pdf")
      File.write(here, "%PDF")
      app.so_open!(attachments.add_shortcut(note_id, here))

      app.so_launched.should eq([here])
    end
  end
end

# D2 (REVIEW 2026 item 1, ruled by ADR-0055 section 3: "Home shows it as
# `on <machine>` and does not open it"). A shortcut a drain brought in
# records a path chosen on another machine, so a click launches nothing
# even when a file is at that path here, and the footer says why.
describe "a shortcut another machine brought in (D2)" do
  it "opens nothing, even with a file at its path, and names the machine and the path" do
    so_app do |app, attachments, note_id, dir|
      here = File.join(dir, "talk.pdf")
      File.write(here, "%PDF")
      shortcut = attachments.add_shortcut(note_id, here)
      attachments.@db.exec("UPDATE shortcuts SET origin = 'pauls-mbp' WHERE id = ?", shortcut.shortcut_id)
      drained = attachments.list(note_id).first
      drained.origin.should eq("pauls-mbp")
      app.so_open!(drained)

      app.so_launched.should be_empty
      app.so_status.should eq(%(not opening "talk.pdf" - its path was chosen on pauls-mbp: #{here}))
    end
  end

  it "reads (on <machine>) in its row, and a shortcut made here still reads (link)" do
    so_app do |_app, attachments, note_id, dir|
      mine = attachments.add_shortcut(note_id, File.join(dir, "mine.pdf"))
      theirs = attachments.add_shortcut(note_id, File.join(dir, "talk.pdf"))
      attachments.@db.exec("UPDATE shortcuts SET origin = ? WHERE id = ?", "pauls\nmbp", theirs.shortcut_id)
      rows = attachments.list(note_id).to_h { |a| {a.filename, Burl::UI::App.attachment_detail(a)} }
      rows.should eq({"mine.pdf" => "link", "talk.pdf" => "on pauls mbp"})
      mine.origin.should be_nil
    end
  end
end

class Burl::UI::App
  def so_image_bytes(attachment : Burl::Attachment) : Bytes?
    attachment_image_bytes(attachment)
  end
end

# burl-coordinator's ruling on D2, 2026-12-01: a drained shortcut used as an
# inline image is not read from its path either. It reaches the body as the
# state an unreadable picture already draws (`ImageFailure::Unreadable`,
# "file missing"), and its texture key does not stat the path.
describe "a shortcut another machine brought in, as an inline image (D2)" do
  it "is never read or stat'ed, while one made here still is" do
    so_app do |app, attachments, note_id, dir|
      mine_path = File.join(dir, "mine.png")
      theirs_path = File.join(dir, "theirs.png")
      File.write(mine_path, "PNG-ish")
      File.write(theirs_path, "PNG-ish")
      attachments.add_shortcut(note_id, mine_path)
      theirs = attachments.add_shortcut(note_id, theirs_path)
      attachments.@db.exec("UPDATE shortcuts SET origin = 'pauls-mbp' WHERE id = ?", theirs.shortcut_id)
      listed = attachments.list(note_id).to_h { |a| {a.filename, a} }

      app.so_image_bytes(listed["mine.png"]).should eq("PNG-ish".to_slice)
      app.so_image_bytes(listed["theirs.png"]).should be_nil
      Burl::UI::InlineImages::Key.for(listed["mine.png"]).size.should eq(7)
      Burl::UI::InlineImages::Key.for(listed["theirs.png"]).size.should eq(-1)
    end
  end
end

# An embedded attachment is written to a fresh temp directory under its
# stored name and then opened. Opening a notebook does not check those
# names, so the click does: a name that is not one file name is not
# written and not opened, and the footer says so.
private def so_with_tempdir(dir : String, &)
  previous = ENV["TMPDIR"]?
  ENV["TMPDIR"] = dir
  begin
    yield
  ensure
    previous ? (ENV["TMPDIR"] = previous) : ENV.delete("TMPDIR")
  end
end

describe "opening an embedded attachment by its stored name" do
  it "writes nothing and opens nothing when the stored name is not one file name" do
    so_app do |app, attachments, note_id, dir|
      tmp = File.join(dir, "tmp")
      Dir.mkdir_p(tmp)
      added = attachments.add_sqlar(note_id, "outline.txt", "hello".to_slice)
      attachments.@db.exec("UPDATE sqlar SET filename = ?, name = ? WHERE name = ?",
        "../../escaped.txt", "notes/#{note_id}/../../escaped.txt", added.sqlar_name)
      planted = attachments.list(note_id).first
      planted.filename.should eq("../../escaped.txt")

      so_with_tempdir(tmp) { app.so_open!(planted) }

      app.so_launched.should be_empty
      File.exists?(File.join(dir, "escaped.txt")).should be_false
      Dir.children(tmp).should be_empty
      app.so_status.should eq(%(not opening "../../escaped.txt" - its name is not allowed))
    end
  end

  # The presence control: a plain name is written inside the temp
  # directory and opened.
  it "writes a plain name inside the temp directory and opens it" do
    so_app do |app, attachments, note_id, dir|
      tmp = File.join(dir, "tmp")
      Dir.mkdir_p(tmp)
      attachments.add_sqlar(note_id, "outline.txt", "hello".to_slice)

      so_with_tempdir(tmp) { app.so_open!(attachments.list(note_id).first) }

      app.so_launched.size.should eq(1)
      opened = app.so_launched.first
      opened.should start_with(tmp + "/")
      File.basename(opened).should eq("outline.txt")
      File.read(opened).should eq("hello")
    end
  end

  # The same attachment opened twice: the second open never meets the first
  # one's file, and no other user can enter either folder.
  it "writes each copy into a new folder that only this user can enter" do
    so_app do |app, attachments, note_id, dir|
      tmp = File.join(dir, "tmp")
      Dir.mkdir_p(tmp)
      attachments.add_sqlar(note_id, "outline.txt", "hello".to_slice)
      attachment = attachments.list(note_id).first

      so_with_tempdir(tmp) do
        app.so_open!(attachment)
        File.write(app.so_launched.first, "edited")
        app.so_open!(attachment)
      end

      app.so_launched.size.should eq(2)
      first, second = app.so_launched
      File.read(first).should eq("edited")
      File.read(second).should eq("hello")
      folders = app.so_launched.map { |path| File.dirname(path) }
      folders.uniq.size.should eq(2)
      folders.each do |folder|
        File.dirname(folder).should eq(tmp)
        (File.info(folder).permissions.value & 0o777).should eq(0o700)
      end
    end
  end
end

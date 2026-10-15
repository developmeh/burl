require "./spec_helper"
require "../src/burl/mcp"
require "file_utils"

# Plan 284's backlog (burl-ff, found on lane-285b's pass; lane-relpath):
# `burl_attachment_add` with a relative path stored it as given, so a
# shortcut resolved against burl-mcp's working directory when it was
# attached and against burl-ui's when its chip was clicked -- two
# different directories, and the click opened nothing, or something
# else. A shortcut now stores the absolute path of the file that was
# attached, so whoever opens it later opens that same file.

# Runs the block with the process's working directory at `dir`, and puts
# it back. The working directory is process-wide, so this is the one
# place these examples move it.
private def in_dir(dir : String, &)
  previous = Dir.current
  Dir.cd(dir)
  begin
    yield
  ensure
    Dir.cd(previous)
  end
end

# A scratch session directory holding `notes/x.pdf`, 2 MiB, which is
# over a 1 MiB link threshold and so lands as a shortcut.
private def with_session_dir(&)
  dir = File.tempname("burl-relpath")
  Dir.mkdir_p(File.join(dir, "notes"))
  File.write(File.join(dir, "notes", "x.pdf"), Bytes.new(2 * 1024 * 1024))
  elsewhere = File.tempname("burl-relpath-elsewhere")
  Dir.mkdir_p(elsewhere)
  begin
    yield File.realpath(dir), elsewhere
  ensure
    FileUtils.rm_rf(dir)
    FileUtils.rm_rf(elsewhere)
  end
end

describe "a shortcut attached by a relative path (plan 284 backlog, lane-relpath)" do
  it "stores the absolute path, so it opens the same file from another directory" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Root")
      attachments = Burl::Attachments.new(db.db)
      with_session_dir do |dir, elsewhere|
        attachment = in_dir(dir) { attachments.add_file(note.id, "notes/x.pdf", link_threshold_mb: 1) }
        # The fixture fired: it is the shortcut tier, not an embedded copy.
        attachment.kind.should eq(Burl::Attachment::Kind::Shortcut)
        stored = attachments.list(note.id).first.external_path.not_nil!
        stored.should eq(File.join(dir, "notes", "x.pdf"))
        # The click's side: burl-ui runs somewhere else, and the stored
        # path still names the file that was attached.
        in_dir(elsewhere) { File.exists?(stored).should be_true }
      end
    end
  end

  it "does the same through burl_attachment_add, the agent's door" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Root")
      tools = Burl::MCP::Tools.new(notes, db)
      with_session_dir do |dir, elsewhere|
        added = in_dir(dir) do
          JSON.parse(tools.call("burl_attachment_add",
            JSON.parse(%({"note_id":#{note.id},"path":"notes/x.pdf","link_threshold_mb":1}))))
        end
        added["kind"].should eq("shortcut")
        added["external_path"].should eq(File.join(dir, "notes", "x.pdf"))
        in_dir(elsewhere) { File.exists?(added["external_path"].as_s).should be_true }
      end
    end
  end

  # Already true on master (the tool checks before `add_file`), pinned
  # here because the AC names it: the refusal names the path it could not
  # find, as given.
  it "refuses a relative path that names no file, naming it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Root")
      tools = Burl::MCP::Tools.new(notes, db)
      with_session_dir do |dir, _|
        in_dir(dir) do
          expect_raises(Burl::MCP::Tools::ToolFailure, /No file at notes\/missing\.pdf/) do
            tools.call("burl_attachment_add",
              JSON.parse(%({"note_id":#{note.id},"path":"notes/missing.pdf"})))
          end
        end
        Burl::Attachments.new(db.db).list(note.id).should be_empty
      end
    end
  end
end

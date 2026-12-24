require "./spec_helper"
require "../src/burl/mcp"

# Plan 1967, pass 5 (burl-mcp): what a tool call can reach on the machine
# that runs the server.
#
# `burl_attachment_add` takes a regular file from any folder (Paul,
# 2026-12-21), and its answer names the file with links followed.

# A notebook in `dir`, a file outside it in `elsewhere`, and the tools over
# the notebook. Both directories are removed afterwards.
private def with_mcp_sandbox(&)
  dir = File.tempname("burl-sec-mcp")
  elsewhere = File.tempname("burl-sec-elsewhere")
  Dir.mkdir(dir)
  Dir.mkdir(elsewhere)
  secret = File.join(elsewhere, "secret.txt")
  File.write(secret, "not for the notebook")
  begin
    db = Burl::Database.create(File.join(dir, "notebook.burl"))
    begin
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Carrier")
      tools = Burl::MCP::Tools.new(notes, db)
      yield tools, notes, note, dir, elsewhere, secret, db
    ensure
      db.close
    end
  ensure
    FileUtils.rm_rf(dir)
    FileUtils.rm_rf(elsewhere)
  end
end

private def report_on(tools, path : String)
  tools.call("burl_merge_report", JSON.parse(%({"path":#{path.to_json}})))
end

private def create_at(tools, path : String)
  tools.call("burl_database_create", JSON.parse(%({"path":#{path.to_json}})))
end

private def attach(tools, note, path : String)
  tools.call("burl_attachment_add",
    JSON.parse(%({"note_id":#{note.id},"path":#{path.to_json}})))
end

describe "burl-mcp and the machine it runs on (plan 1967, pass 5)" do
  describe "burl_attachment_add (F1)" do
    it "attaches a file from outside the notebook's directory, and names it (Paul, 2026-12-21)" do
      with_mcp_sandbox do |tools, notes, note, _dir, _elsewhere, secret|
        added = JSON.parse(attach(tools, note, secret))
        added["source_path"].should eq(File.realpath(secret))
        held = notes.attachments.list(note.id)
        held.map(&.filename).should eq(["secret.txt"])
        String.new(notes.attachments.open_bytes(held.first)).should eq("not for the notebook")
      end
    end

    it "attaches a file inside the notebook's directory" do
      with_mcp_sandbox do |tools, notes, note, dir, _elsewhere, _secret|
        inside = File.join(dir, "mine.txt")
        File.write(inside, "ok")
        attach(tools, note, inside)
        notes.attachments.list(note.id).size.should eq(1)
      end
    end

    it "names the file a path with .. leads to" do
      with_mcp_sandbox do |tools, _notes, note, dir, elsewhere, secret|
        Dir.mkdir(File.join(dir, "sub"))
        climbing = "#{dir}/sub/../../#{File.basename(elsewhere)}/secret.txt"
        File.exists?(climbing).should be_true
        JSON.parse(attach(tools, note, climbing))["source_path"].should eq(File.realpath(secret))
      end
    end

    it "names the file a symlink leads to, and attaches it under that file's name" do
      with_mcp_sandbox do |tools, notes, note, dir, _elsewhere, secret|
        link = File.join(dir, "innocent.txt")
        File.symlink(secret, link)
        added = JSON.parse(attach(tools, note, link))
        added["source_path"].should eq(File.realpath(secret))
        added["filename"].should eq("secret.txt")
        notes.attachments.list(note.id).map(&.filename).should eq(["secret.txt"])
      end
    end

    it "names the file under a symlinked directory by where it is" do
      with_mcp_sandbox do |tools, _notes, note, dir, elsewhere, secret|
        File.symlink(elsewhere, File.join(dir, "linkdir"))
        added = JSON.parse(attach(tools, note, File.join(dir, "linkdir", "secret.txt")))
        added["source_path"].should eq(File.realpath(secret))
      end
    end

    # Reading either would never end: a device has no end, and a pipe waits
    # for a writer. The link is the case where the path itself looks plain.
    it "refuses a device, and a link to one" do
      with_mcp_sandbox do |tools, notes, note, dir, _elsewhere, _secret|
        link = File.join(dir, "zeros.txt")
        File.symlink("/dev/zero", link)
        ["/dev/zero", link].each do |path|
          error = expect_raises(Burl::MCP::Tools::ToolFailure) { attach(tools, note, path) }
          error.message.to_s.should eq("/dev/zero is not a regular file, so it cannot be attached")
        end
        notes.attachments.list(note.id).should be_empty
      end
    end

    it "refuses a pipe nobody writes to, and a link to one, without waiting" do
      with_mcp_sandbox do |tools, notes, note, dir, elsewhere, _secret|
        pipe = File.join(elsewhere, "pipe")
        LibC.mkfifo(pipe, 0o600).should eq(0)
        link = File.join(dir, "pipe.txt")
        File.symlink(pipe, link)
        [pipe, link].each do |path|
          error = expect_raises(Burl::MCP::Tools::ToolFailure) { attach(tools, note, path) }
          error.message.to_s.should eq("#{File.realpath(pipe)} is not a regular file, so it cannot be attached")
        end
        notes.attachments.list(note.id).should be_empty
      end
    end

    it "says there is no file at a link that leads nowhere" do
      with_mcp_sandbox do |tools, _notes, note, dir, elsewhere, _secret|
        link = File.join(dir, "gone.txt")
        File.symlink(File.join(elsewhere, "gone"), link)
        expect_raises(Burl::MCP::Tools::ToolFailure, /No file at .*gone\.txt/) { attach(tools, note, link) }
      end
    end
  end

  # Both tools take a file from any folder (Paul, 2026-12-24).
  describe "burl_merge_report" do
    it "reports a copy that lies outside the notebook's directory, and writes nothing beside it" do
      with_mcp_sandbox do |tools, _notes, _note, _dir, elsewhere, _secret, db|
        copy = File.join(elsewhere, "copy.burl")
        db.publish_snapshot_to(copy)
        before = Dir.children(elsewhere).sort!
        bytes = File.read(copy)
        report = JSON.parse(report_on(tools, copy))
        report["path"].should eq(File.realpath(copy))
        report["empty"].should eq(true)
        Dir.children(elsewhere).sort!.should eq(before)
        File.read(copy).should eq(bytes)
      end
    end

    it "says why a file that is no copy is not reported, and leaves it alone" do
      with_mcp_sandbox do |tools, _notes, _note, _dir, _elsewhere, secret|
        error = expect_raises(Burl::MCP::Tools::ToolFailure) { report_on(tools, secret) }
        error.message.to_s.should_not contain("--attach-root")
        File.read(secret).should eq("not for the notebook")
      end
    end

    # Reading either would never end.
    it "refuses a pipe nobody writes to, and a device, without waiting" do
      with_mcp_sandbox do |tools, _notes, _note, _dir, elsewhere, _secret|
        pipe = File.join(elsewhere, "pipe.burl")
        LibC.mkfifo(pipe, 0o600).should eq(0)
        [pipe, "/dev/zero"].each do |path|
          error = expect_raises(Burl::MCP::Tools::ToolFailure) { report_on(tools, path) }
          error.message.to_s.should eq("#{File.realpath(path)} is not a regular file, so it cannot be compared")
        end
      end
    end
  end

  describe "burl_database_create" do
    it "creates a notebook in any folder" do
      with_mcp_sandbox do |tools, _notes, _note, _dir, elsewhere, _secret|
        target = File.join(elsewhere, "new.burl")
        JSON.parse(create_at(tools, target))["path"].should eq(File.join(File.realpath(elsewhere), "new.burl"))
        File.exists?(target).should be_true
      end
    end

    it "never writes over a file, a link or a folder that is there" do
      with_mcp_sandbox do |tools, _notes, _note, dir, elsewhere, secret|
        link = File.join(dir, "link.burl")
        File.symlink(secret, link)
        dangling = File.join(dir, "dangling.burl")
        File.symlink(File.join(elsewhere, "gone.burl"), dangling)
        folder = File.join(elsewhere, "folder.burl")
        Dir.mkdir(folder)
        there = File.join(elsewhere, "there.burl")
        File.write(there, "not a notebook")
        [there, link, dangling, folder].each do |path|
          error = expect_raises(Burl::MCP::Tools::ToolFailure) { create_at(tools, path) }
          error.message.to_s.should end_with("already exists; burl-mcp will not overwrite it")
        end
        File.read(secret).should eq("not for the notebook")
        File.read(there).should eq("not a notebook")
        File.exists?(File.join(elsewhere, "gone.burl")).should be_false
        Dir.children(folder).should be_empty
      end
    end

    # In any folder, a name some other program reads (a shell's start file,
    # a key list) is not for this tool to make.
    it "takes only a name that ends in .burl" do
      with_mcp_sandbox do |tools, _notes, _note, _dir, elsewhere, _secret|
        [".bashrc", "authorized_keys", "start.desktop", "notes.burl.txt", "notes",
         "other.burl-wal", "other.burl-shm", "other.burl-journal"].each do |name|
          error = expect_raises(Burl::MCP::Tools::ToolFailure) { create_at(tools, File.join(elsewhere, name)) }
          error.message.to_s.should eq("#{name} does not name a notebook; end the name in .burl")
        end
        Dir.children(elsewhere).should eq(["secret.txt"])
        create_at(tools, File.join(elsewhere, "SHOUTED.BURL"))
        File.exists?(File.join(elsewhere, "SHOUTED.BURL")).should be_true
      end
    end
  end

  describe "burl_shader_set (L3)" do
    it "refuses a source over the cap and stores nothing" do
      with_mcp_sandbox do |tools, _notes, _note, _dir, _elsewhere, _secret|
        big = "x" * (Burl::MCP::Tools::MAX_SHADER_SOURCE_BYTES + 1)
        error = expect_raises(Burl::MCP::Tools::ToolFailure) do
          tools.call("burl_shader_set", JSON.parse({name: "big", source: big}.to_json))
        end
        error.message.to_s.should contain("#{Burl::MCP::Tools::MAX_SHADER_SOURCE_BYTES}")
        JSON.parse(tools.call("burl_shader_list", JSON.parse("{}")))["shaders"].as_a.should be_empty
      end
    end

    it "stores a source at the cap" do
      with_mcp_sandbox do |tools, _notes, _note, _dir, _elsewhere, _secret|
        at_cap = "x" * Burl::MCP::Tools::MAX_SHADER_SOURCE_BYTES
        tools.call("burl_shader_set", JSON.parse({name: "ok", source: at_cap}.to_json))
        JSON.parse(tools.call("burl_shader_list", JSON.parse("{}")))["shaders"].as_a.size.should eq(1)
      end
    end
  end

  describe "PathRoots.split" do
    it "takes every --attach-root out of the arguments and keeps the rest in order" do
      Burl::MCP::PathRoots.split(["a.burl", "--attach-root", "/x", "--as", "bot", "--attach-root", "/y"])
        .should eq({["/x", "/y"], ["a.burl", "--as", "bot"]})
    end

    it "refuses the flag with no directory after it" do
      Burl::MCP::PathRoots.split(["a.burl", "--attach-root"]).should be_nil
    end
  end
end

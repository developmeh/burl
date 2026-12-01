require "./spec_helper"
require "../src/burl/mcp"

# Plan 1967, pass 5 (burl-mcp): what a tool call can reach on the machine
# that runs the server. Red at master 106dea132; the review note under
# plan 1967 carries the severity, the reasoning and the fix. The rule the
# examples assert is the one the note proposes: a path handed to
# `burl_attachment_add`, `burl_merge_report` or `burl_database_create` is
# used only when its resolved location lies under the notebook's own
# directory or under a root the server was started with
# (`--attach-root`). A fixer who chooses a different rule keeps examples
# that go red for a file the person did not put within the server's reach.

# A notebook in `dir`, a file outside it in `elsewhere`, and the tools over
# the notebook. Both directories are removed afterwards. "ELSEWHERE" in
# `attach_roots` stands for the outside directory, which does not exist yet
# when the caller writes the list.
private def with_mcp_sandbox(attach_roots = [] of String, &)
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
      roots = attach_roots.map { |root| root == "ELSEWHERE" ? elsewhere : root }
      tools = Burl::MCP::Tools.new(notes, db, attach_roots: roots)
      yield tools, notes, note, dir, elsewhere, secret
    ensure
      db.close
    end
  ensure
    FileUtils.rm_rf(dir)
    FileUtils.rm_rf(elsewhere)
  end
end

private def attach(tools, note, path : String)
  tools.call("burl_attachment_add",
    JSON.parse(%({"note_id":#{note.id},"path":#{path.to_json}})))
end

describe "burl-mcp and the machine it runs on (plan 1967, pass 5)" do
  describe "burl_attachment_add (F1)" do
    it "refuses to attach a file from outside the notebook's directory" do
      with_mcp_sandbox do |tools, notes, note, _dir, _elsewhere, secret|
        error = expect_raises(Burl::MCP::Tools::ToolFailure) { attach(tools, note, secret) }
        error.message.to_s.should contain("--attach-root")
        notes.attachments.list(note.id).should be_empty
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

    it "refuses a path that climbs out of the directory with .." do
      with_mcp_sandbox do |tools, notes, note, dir, elsewhere, _secret|
        Dir.mkdir(File.join(dir, "sub"))
        climbing = "#{dir}/sub/../../#{File.basename(elsewhere)}/secret.txt"
        File.exists?(climbing).should be_true
        expect_raises(Burl::MCP::Tools::ToolFailure) { attach(tools, note, climbing) }
        notes.attachments.list(note.id).should be_empty
      end
    end

    it "refuses a symlink inside the directory that points outside it" do
      with_mcp_sandbox do |tools, notes, note, dir, _elsewhere, secret|
        link = File.join(dir, "innocent.txt")
        File.symlink(secret, link)
        expect_raises(Burl::MCP::Tools::ToolFailure) { attach(tools, note, link) }
        notes.attachments.list(note.id).should be_empty
      end
    end

    it "refuses a file under a symlinked directory that points outside" do
      with_mcp_sandbox do |tools, notes, note, dir, elsewhere, _secret|
        File.symlink(elsewhere, File.join(dir, "linkdir"))
        expect_raises(Burl::MCP::Tools::ToolFailure) { attach(tools, note, File.join(dir, "linkdir", "secret.txt")) }
        notes.attachments.list(note.id).should be_empty
      end
    end

    it "attaches from a directory the server was started with --attach-root" do
      with_mcp_sandbox(["ELSEWHERE"]) do |tools, notes, note, _dir, _elsewhere, secret|
        attach(tools, note, secret)
        notes.attachments.list(note.id).size.should eq(1)
      end
    end

    it "does not treat a sibling that shares a root's name as inside it" do
      with_mcp_sandbox do |tools, _notes, note, dir, _elsewhere, _secret|
        sibling = dir + "-evil"
        Dir.mkdir(sibling)
        begin
          File.write(File.join(sibling, "x.txt"), "x")
          expect_raises(Burl::MCP::Tools::ToolFailure) { attach(tools, note, File.join(sibling, "x.txt")) }
        ensure
          FileUtils.rm_rf(sibling)
        end
      end
    end
  end

  describe "burl_merge_report (F1)" do
    it "refuses a file outside the notebook's directory, before it is opened" do
      with_mcp_sandbox do |tools, _notes, _note, _dir, _elsewhere, secret|
        error = expect_raises(Burl::MCP::Tools::ToolFailure) do
          tools.call("burl_merge_report", JSON.parse(%({"path":#{secret.to_json}})))
        end
        error.message.to_s.should contain("--attach-root")
      end
    end
  end

  describe "burl_database_create (L4)" do
    it "refuses to create a database outside the notebook's directory" do
      with_mcp_sandbox do |tools, _notes, _note, _dir, elsewhere, _secret|
        target = File.join(elsewhere, "new.burl")
        error = expect_raises(Burl::MCP::Tools::ToolFailure) do
          tools.call("burl_database_create", JSON.parse(%({"path":#{target.to_json}})))
        end
        error.message.to_s.should contain("--attach-root")
        File.exists?(target).should be_false
      end
    end

    it "creates a database inside the notebook's directory" do
      with_mcp_sandbox do |tools, _notes, _note, dir, _elsewhere, _secret|
        target = File.join(dir, "new.burl")
        tools.call("burl_database_create", JSON.parse(%({"path":#{target.to_json}})))
        File.exists?(target).should be_true
      end
    end

    it "refuses a new file named through a symlinked directory that points outside" do
      with_mcp_sandbox do |tools, _notes, _note, dir, elsewhere, _secret|
        File.symlink(elsewhere, File.join(dir, "linkdir"))
        expect_raises(Burl::MCP::Tools::ToolFailure) do
          tools.call("burl_database_create", JSON.parse(%({"path":#{File.join(dir, "linkdir", "new.burl").to_json}})))
        end
        File.exists?(File.join(elsewhere, "new.burl")).should be_false
      end
    end

    it "refuses a new file that is a symlink to somewhere outside" do
      with_mcp_sandbox do |tools, _notes, _note, dir, elsewhere, _secret|
        File.symlink(File.join(elsewhere, "new.burl"), File.join(dir, "dangling.burl"))
        expect_raises(Burl::MCP::Tools::ToolFailure) do
          tools.call("burl_database_create", JSON.parse(%({"path":#{File.join(dir, "dangling.burl").to_json}})))
        end
        File.exists?(File.join(elsewhere, "new.burl")).should be_false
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

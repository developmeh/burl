require "./spec_helper"
require "../src/burl/mcp"

# Plan 430 backlog (f): every path that names an attachment refuses a
# filename that is not one, through the one `Attachments.check_filename!`.
# A tier-1 file's sqlar name is `notes/<id>/<filename>`, which
# `sqlite3 file.burl -A x` writes as a path, so `../../x` would land
# outside `notes/` (burl-support's break pass of slice 1, 2026-11-18).
#
# Predicted before the first run: every bad name refused on every path,
# nothing written, and the good name accepted on every path (the control,
# so a path refusing everything cannot pass).

private BAD_NAMES = {"../../x", "a/b.png", "..", ".", "nul\0.png", "", "  "}

# Names with a tab, a carriage return, a line break, an escape, a delete and
# a C1 control character.
private CONTROL_NAMES = {"a\tb.png", "a\rb.png", "a\nb.png", "a\eb.png", "a\u007Fb.png", "a\u0085b.png"}

private def af_with_file(&)
  path = File.tempname("burl-af", ".png")
  File.write(path, "png bytes")
  begin
    yield path
  ensure
    File.delete(path) if File.exists?(path)
  end
end

# Each add path, by the name a spec failure reports.
private def af_paths(attachments : Burl::Attachments, note_id : Int64, path : String)
  {
    "add"          => ->(name : String) { attachments.add(note_id, name, "bytes".to_slice); nil },
    "add_sqlar"    => ->(name : String) { attachments.add_sqlar(note_id, name, "bytes".to_slice); nil },
    "add_chunked"  => ->(name : String) { attachments.add_chunked(note_id, name, "bytes".to_slice); nil },
    "add_shortcut" => ->(name : String) { attachments.add_shortcut(note_id, path, name); nil },
    "add_file"     => ->(name : String) { attachments.add_file(note_id, path, 64, filename: name); nil },
  }
end

describe "an attachment's filename (plan 430 backlog (f))" do
  it "is refused on every add path when it is not a filename, and nothing is written" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip")
      attachments = notes.attachments
      af_with_file do |path|
        af_paths(attachments, note.id, path).each do |label, add|
          BAD_NAMES.each do |name|
            begin
              add.call(name)
              fail "#{label} accepted #{name.inspect}"
            rescue Burl::Attachments::Refused
            end
          end
        end
      end
      attachments.list(note.id).should be_empty
    end
  end

  it "is accepted on every add path when it is one (the control)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      attachments = notes.attachments
      af_with_file do |path|
        af_paths(attachments, 0_i64, path).each_key do |label|
          note = notes.create(nil, label)
          af_paths(attachments, note.id, path)[label].call("shot one.png")
          attachments.list(note.id).map(&.filename).should eq(["shot one.png"])
        end
      end
    end
  end

  it "is refused by burl_attachment_add as a tool failure, naming the bad name" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip")
      tools = Burl::MCP::Tools.new(notes, db)
      af_with_file do |path|
        expect_raises(Burl::MCP::Tools::ToolFailure, %("../../x" is not a filename)) do
          tools.call("burl_attachment_add",
            JSON.parse(%({"note_id":#{note.id},"path":#{path.to_json},"filename":"../../x"})))
        end
        notes.attachments.list(note.id).should be_empty
        tools.call("burl_attachment_add",
          JSON.parse(%({"note_id":#{note.id},"path":#{path.to_json},"filename":"ok.png"})))
        notes.attachments.list(note.id).map(&.filename).should eq(["ok.png"])
      end
    end
  end

  it "is refused with a control character in it, on every add path, and nothing is written" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip")
      af_with_file do |path|
        af_paths(notes.attachments, note.id, path).each_value do |add|
          CONTROL_NAMES.each do |name|
            expect_raises(Burl::Attachments::Refused, "holds a control character") { add.call(name) }
          end
        end
      end
      notes.attachments.list(note.id).should be_empty
    end
  end

  it "is refused when the control character is in the file's own name, here and by burl_attachment_add" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip")
      tools = Burl::MCP::Tools.new(notes, db)
      path = File.tempname("burl-af", "a\tb.png")
      File.write(path, "png bytes")
      begin
        expect_raises(Burl::Attachments::Refused, "holds a control character") do
          notes.attachments.add_file(note.id, path, 64)
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, "holds a control character") do
          tools.call("burl_attachment_add", JSON.parse(%({"note_id":#{note.id},"path":#{path.to_json}})))
        end
        notes.attachments.list(note.id).should be_empty
        # The same file under a name given for it.
        notes.attachments.add_file(note.id, path, 64, filename: "ok.png").filename.should eq("ok.png")
      ensure
        File.delete?(path)
      end
    end
  end

  it "is refused by a rename and by its preview, and the file keeps its name" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "![](shot.png)")
      notes.attachments.add_sqlar(note.id, "shot.png", "png".to_slice)
      verb = Burl::Verbs.find("attachment.rename").not_nil!
      CONTROL_NAMES.each do |name|
        args = Burl::Verbs::Args.new(JSON.parse({"file" => "shot.png", "note" => note.id, "name" => name}.to_json))
        expect_raises(Burl::Verbs::Refused, "holds a control character") { verb.preview(notes, args) }
        expect_raises(Burl::Verbs::Refused, "holds a control character") { verb.run(notes, args) }
      end
      notes.attachments.list(note.id).map(&.filename).should eq(["shot.png"])
      notes.find(note.id).not_nil!.body.should eq("![](shot.png)")
    end
  end

  it "may be changed from an old name with a control character, and an undo puts that name back" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Trip", format: "markdown", body: "![](a%09b.png)")
      Burl::WriteTransaction.open(db.db) do |conn|
        notes.attachments.insert_unhashed(conn, note.id, "a\tb.png", "png".to_slice)
        Burl::Merkle.new(conn).touch!(note.id)
      end
      verb = Burl::Verbs.find("attachment.rename").not_nil!
      args = Burl::Verbs::Args.new(JSON.parse({"file" => "a\tb.png", "note" => note.id, "name" => "ok.png"}.to_json))
      done = verb.run(notes, args)
      notes.attachments.list(note.id).map(&.filename).should eq(["ok.png"])
      notes.find(note.id).not_nil!.body.should eq("![](ok.png)")
      verb.undo(notes, JSON.parse(done.undo.to_json))
      notes.attachments.list(note.id).map(&.filename).should eq(["a\tb.png"])
      notes.find(note.id).not_nil!.body.should eq("![](a%09b.png)")
    end
  end
end

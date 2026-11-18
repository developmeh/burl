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
end

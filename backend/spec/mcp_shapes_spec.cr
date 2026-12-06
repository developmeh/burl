require "./spec_helper"
require "../src/burl/mcp"

# Plan 2270, MCP-SHAPES-1: three refusals agents met again and again
# (fleet-post, 342 burl transcripts, 2026-10-30 to 2026-12-06), each given
# as its first sentence the call to make instead. The inputs below are the
# ones agents sent, from ~/.local/state/fleet-post/gl/failures.jsonl, with
# their note and line ids replaced by this spec's.

private def msh_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Note", body: "one\ntwo\nthree\nfour\nfive\nsix")
    yield Burl::MCP::Tools.new(notes, db), notes, note.id
  end
end

private def msh_refusal(tools : Burl::MCP::Tools, tool : String, args : String) : String
  ex = expect_raises(Burl::MCP::Tools::ToolFailure) { tools.call(tool, JSON.parse(args)) }
  ex.message.to_s
end

# The message's first sentence: up to its first full stop and space.
private def msh_first(message : String) : String
  message.split(". ", 2).first
end

describe "the refusals agents met most, each opening with the fix" do
  describe "burl_note_grep without id" do
    it "points to burl_search when no note was named, as for a notebook-wide search" do
      msh_tools do |tools, _, _|
        refusal = msh_refusal(tools, "burl_note_grep", %({"pattern": "v38 build plan"}))
        msh_first(refusal).should start_with("To search the whole notebook, use burl_search")
        refusal.should contain("needs its id")
      end
    end

    it "says to pass the note as id when it was named note_id" do
      msh_tools do |tools, _, id|
        refusal = msh_refusal(tools, "burl_note_grep", %({"pattern": "sha256", "note_id": "#{id}"}))
        msh_first(refusal).should start_with("Pass the note as id, not note_id")
      end
    end

    it "still greps with id (the control)" do
      msh_tools do |tools, _, id|
        found = JSON.parse(tools.call("burl_note_grep", JSON.parse(%({"id": #{id}, "pattern": "three"}))))
        found["hunks"].as_a.size.should eq(1)
      end
    end
  end

  describe "a line write with neither base nor force" do
    it "opens burl_note_set_line's refusal with the call that gets a base, and writes nothing" do
      msh_tools do |tools, notes, id|
        line = notes.blocks.of(id)[1].stable_id
        refusal = msh_refusal(tools, "burl_note_set_line", %({"id": #{id}, "stable_id": "#{line}", "text": "x"}))
        msh_first(refusal).should eq("Pass base: the hash burl_note_read returned on its last read of this note " \
                                     "(read it again to get one), or force: true for a blind write")
        refusal.should contain("burl_note_set_line needs either base or force")
        notes.find(id).not_nil!.body.should eq("one\ntwo\nthree\nfour\nfive\nsix")
      end
    end

    it "opens burl_note_insert_lines' refusal the same way, naming the tool, and writes nothing" do
      msh_tools do |tools, notes, id|
        line = notes.blocks.of(id)[1].stable_id
        refusal = msh_refusal(tools, "burl_note_insert_lines", %({"id": #{id}, "after": "#{line}", "lines": ["x"]}))
        msh_first(refusal).should start_with("Pass base: the hash burl_note_read returned")
        refusal.should contain("burl_note_insert_lines needs either base or force")
        notes.find(id).not_nil!.body.should eq("one\ntwo\nthree\nfour\nfive\nsix")
      end
    end

    # MCP-SHAPES-2 B: set_body's refusal through the same helper.
    it "opens burl_note_set_body's refusal the same way, naming the tool, and writes nothing" do
      msh_tools do |tools, notes, id|
        refusal = msh_refusal(tools, "burl_note_set_body", %({"id": #{id}, "lines": [{"stable_id": null, "text": "x"}]}))
        msh_first(refusal).should start_with("Pass base: the hash burl_note_read returned")
        refusal.should contain("burl_note_set_body needs either base or force")
        notes.find(id).not_nil!.body.should eq("one\ntwo\nthree\nfour\nfive\nsix")
      end
    end
  end

  describe "burl_note_read's after, given anything but next" do
    first = "Pass after exactly as the previous page's next gave it, unchanged, or leave it out to read from the start"

    it "opens with passing next unchanged, for a line id, a line number, null, a word and a cut-off cursor" do
      msh_tools do |tools, notes, id|
        line = notes.blocks.of(id)[2].stable_id
        [
          %("#{line}"),
          %("33"),
          %(468),
          %("null"),
          %("x"),
          %("#{line}@0"),
          %("#{line}@2efa16079bc9c2265a5e50b689d24b6f49f9f6e147eea79..."),
        ].each do |after|
          refusal = msh_refusal(tools, "burl_note_read", %({"id": #{id}, "limit": 3, "after": #{after}}))
          msh_first(refusal).should eq(first)
          refusal.should contain("is not a cursor next gave")
        end
      end
    end

    it "reads on with next as given (the control)" do
      msh_tools do |tools, _, id|
        page = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id": #{id}, "limit": 3}))))
        cursor = page["next"].as_s
        on = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id": #{id}, "limit": 3, "after": #{cursor.to_json}}))))
        on["body"].as_s.should eq("four\nfive\nsix")
      end
    end
  end

  # MCP-SHAPES-2 B: burl_note_set_line's own two.
  describe "burl_note_set_line's text and line" do
    it "opens a newline's refusal with the two tools that write several lines, and writes nothing" do
      msh_tools do |tools, notes, id|
        page = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id": #{id}}))))
        line = notes.blocks.of(id)[1].stable_id
        text = "burl install: SHA-256 verified\nburl install: minisign signature verified"
        refusal = msh_refusal(tools, "burl_note_set_line",
          %({"id": #{id}, "stable_id": "#{line}", "text": #{text.to_json}, "base": #{page["hash"].as_s.to_json}}))
        msh_first(refusal).should eq("Send text as one line, or use burl_note_insert_lines to add lines or " \
                                     "burl_note_replace_lines to replace several")
        refusal.should contain("must be one line")
        notes.find(id).not_nil!.body.should eq("one\ntwo\nthree\nfour\nfive\nsix")
      end
    end

    it "names the note another note's line belongs to, and what to pass, and writes neither note" do
      msh_tools do |tools, notes, id|
        other = notes.create(nil, "TODO lane-other (2026-11-17)", body: "x 2026-11-17 done\nopen")
        stranger = notes.blocks.of(other.id)[1].stable_id
        page = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id": #{id}}))))
        refusal = msh_refusal(tools, "burl_note_set_line",
          %({"id": #{id}, "stable_id": "#{stranger}", "text": "x 2026-11-17 open", "base": #{page["hash"].as_s.to_json}}))
        msh_first(refusal).should eq("stable_id #{stranger} belongs to note #{other.id} (\"TODO lane-other (2026-11-17)\"), " \
                                     "not note #{id}: pass id #{other.id} to write that line, or take a line id from " \
                                     "note #{id}'s burl_note_read blocks")
        notes.find(id).not_nil!.body.should eq("one\ntwo\nthree\nfour\nfive\nsix")
        notes.find(other.id).not_nil!.body.should eq("x 2026-11-17 done\nopen")
      end
    end

    it "keeps the old refusal for a line no note holds, which has no note to name" do
      msh_tools do |tools, _, id|
        page = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id": #{id}}))))
        refusal = msh_refusal(tools, "burl_note_set_line",
          %({"id": #{id}, "stable_id": "01a21435510cc7c5d8897de8d7f6feb3", "text": "x", "base": #{page["hash"].as_s.to_json}}))
        refusal.should contain("is not a line of this note")
        refusal.should_not contain("belongs to note")
      end
    end

    it "writes the line when it is this note's (the control)" do
      msh_tools do |tools, notes, id|
        page = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id": #{id}}))))
        line = notes.blocks.of(id)[1].stable_id
        tools.call("burl_note_set_line",
          JSON.parse(%({"id": #{id}, "stable_id": "#{line}", "text": "TWO", "base": #{page["hash"].as_s.to_json}})))
        notes.find(id).not_nil!.body.should eq("one\nTWO\nthree\nfour\nfive\nsix")
      end
    end
  end
end

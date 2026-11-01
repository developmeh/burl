require "./spec_helper"
require "../src/burl/mcp"

# Plan 280, TASKIDS: a line a task tool rewrote at home, and the copy
# changed differently, merges as the editor's edit does -- one conflict
# when the same characters changed, one merged line when different ones
# did. A regression guard: it passes today, because the task tools merge
# against the note's own read hash (`task_note_with_hash`), which keeps
# the edited line's id. A write that re-mints it (`Notes#set_body`, the
# fallback `#merge_task_body` takes only when that base is unrecoverable)
# keeps both versions as two lines instead (BOTHLINES); with that
# fallback forced, both examples here go red.

private TID_TITLE  = "Todo"
private TID_BODY   = "first task\nalpha beta gamma\nlast task"
private TID_DEVICE = "laptop-copy"

private def tid_note(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == TID_TITLE } || raise "no note"
end

private def tid_fork(&)
  with_test_db do |home|
    with_scratch_path do |cp|
      Burl::Notes.new(home.db).create(nil, TID_TITLE, body: TID_BODY, format: "todotxt")
      home.save
      home.publish_copy_to(cp)
      yield home, cp
    end
  end
end

# The copy changes line 1 as its editor would, keeping the line's id.
private def tid_copy_edit(cp : String, text : String)
  copy = Burl::Database.open(cp)
  begin
    notes = Burl::Notes.new(copy.db)
    note = tid_note(copy)
    lines = notes.blocks.of(note.id).map_with_index { |b, i| {b.stable_id.as(String?), i == 1 ? text : b.text} }
    notes.set_body_lines(note.id, lines)
    copy.save
  ensure
    copy.close
  end
end

# Home's assistant rewrites line 1 through `burl_task_edit`.
private def tid_task_edit(home : Burl::Database, text : String)
  notes = Burl::Notes.new(home.db)
  tools = Burl::MCP::Tools.new(notes, home)
  tools.call("burl_task_edit", JSON.parse(%({"note_id":#{tid_note(home).id},"line":1,"text":#{text.to_json}})))
  home.save
end

describe "a task line a tool rewrote, changed on the other copy too (plan 280, TASKIDS)" do
  it "queues one conflict when both changed the same characters (K1)" do
    tid_fork do |home, cp|
      tid_copy_edit(cp, "alpha beta Z")
      tid_task_edit(home, "alpha beta Y")

      home.import_from!(cp).conflict_count.should eq(1)
      tid_note(home).body.should eq("first task\nalpha beta Y\nlast task")
    end
  end

  it "merges into one line when they changed different characters (K2)" do
    tid_fork do |home, cp|
      tid_copy_edit(cp, "alpha beta Z")
      tid_task_edit(home, "X beta gamma")

      home.import_from!(cp).conflict_count.should eq(0)
      tid_note(home).body.should eq("first task\nX beta Z\nlast task")
    end
  end
end

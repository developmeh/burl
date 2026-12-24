require "./spec_helper"
require "../src/burl/mcp"

# ADR-0031 rule 1: a line burl completes carries both dates, and its MCP
# amendment binds the task tools to it. Rule 3 does not bind them, so a line
# with no creation date gets today's, whatever its id says.

private def td_today : String
  Time.local.to_s("%Y-%m-%d")
end

private def td_with(body : String, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Tasks", body: body, format: "todotxt")
    yield Burl::MCP::Tools.new(notes, db), notes, note.id, db
  end
end

private def td_call(tools : Burl::MCP::Tools, name : String, id : Int64, rest : String) : Nil
  tools.call(name, JSON.parse(%({"note_id":#{id},"line":0#{rest}})))
end

private def td_body(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

# The two calls that tick a line, each with the arguments it takes beyond the
# line's address.
private TD_TICKS = {"burl_task_complete" => "", "burl_task_edit" => %(,"done":true)}

describe "the dates a task tool's tick leaves (ADR-0031)" do
  TD_TICKS.each do |tool, rest|
    describe tool do
      it "gives an undated line today as its creation date and as its completion date" do
        td_with("Call Mom +family") do |tools, notes, id|
          td_call(tools, tool, id, rest)
          td_body(notes, id).should eq("x #{td_today} #{td_today} Call Mom +family")
        end
      end

      it "keeps the creation date a line has" do
        td_with("2026-08-01 Pay rent") do |tools, notes, id|
          td_call(tools, tool, id, rest)
          td_body(notes, id).should eq("x #{td_today} 2026-08-01 Pay rent")
        end
      end

      it "stamps today, not the day the line's id was made" do
        td_with("Buy milk") do |tools, notes, id, db|
          old = Time.utc(2026, 1, 5, 12).to_unix_ms.to_s(16).rjust(12, '0') + "7" + "0" * 19
          db.db.exec("UPDATE blocks SET stable_id = ? WHERE note_id = ?", old, id)
          td_call(tools, tool, id, rest)
          td_body(notes, id).should eq("x #{td_today} #{td_today} Buy milk")
        end
      end
    end
  end

  it "dates a line whose words the same call writes" do
    td_with("Buy milk") do |tools, notes, id|
      td_call(tools, "burl_task_edit", id, %(,"text":"Buy oat milk","done":true))
      td_body(notes, id).should eq("x #{td_today} #{td_today} Buy oat milk")
    end
  end

  it "keeps the creation date when the line is opened again" do
    td_with("Buy milk") do |tools, notes, id|
      td_call(tools, "burl_task_complete", id, "")
      td_call(tools, "burl_task_complete", id, %(,"done":false))
      td_body(notes, id).should eq("#{td_today} Buy milk")
    end
  end
end

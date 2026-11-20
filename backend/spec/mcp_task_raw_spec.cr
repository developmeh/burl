require "./spec_helper"
require "../src/burl/mcp"

# #413: a task tool addressed by `{note_id, line}` acted on whichever line
# sat at that index, so a line the owner inserted, deleted or moved above
# the target between `burl_task_list` and the call made it edit a
# different task, silently. The five addressing tools now take the `raw`
# `burl_task_list` printed and refuse, writing nothing, when the line at
# that index no longer reads it. Without `raw` they behave as before.

private BODY = "alpha\nbeta\ngamma\ndelta"

# What a peer does to the note between the listing and the call. Each
# leaves something other than "gamma" on line 2, which is where the
# listing put it.
private PEER = {
  "inserts a line above" => "new\nalpha\nbeta\ngamma\ndelta",
  "deletes a line above" => "beta\ngamma\ndelta",
  "moves the target up"  => "gamma\nalpha\nbeta\ndelta",
}

# Every addressing call, aimed at "gamma" on line 2 with its raw. The
# block builds the arguments with or without raw, so one table drives
# the refusal and the unchanged-without-raw arms alike.
private CALLS = {
  "burl_task_complete"             => {"burl_task_complete", %({"line":2%s})},
  "burl_task_edit"                 => {"burl_task_edit", %({"line":2,"text":"edited"%s})},
  "burl_task_delete"               => {"burl_task_delete", %({"line":2%s})},
  "burl_task_move"                 => {"burl_task_move", %({"line":2,"before_line":0%s})},
  "burl_task_create (before_line)" => {"burl_task_create", %({"text":"born","before_line":2%s})},
  "burl_task_create (parent_line)" => {"burl_task_create", %({"text":"born","parent_line":2%s})},
}

private def call_args(template : String, note_id : Int64, raw : String?) : JSON::Any
  extra = raw ? %(,"raw":#{raw.to_json}) : ""
  json = (template % extra).sub("{", %({"note_id":#{note_id},))
  JSON.parse(json)
end

private def with_task_note(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Tasks", body: BODY, format: "todotxt")
    yield Burl::MCP::Tools.new(notes, db), notes, note.id
  end
end

describe "the task tools' raw argument (#413)" do
  it "is the line burl_task_list prints, so a caller has it to send back" do
    with_task_note do |tools, _, id|
      listed = JSON.parse(tools.call("burl_task_list", JSON.parse(%({"note_id":#{id}}))))
      gamma = listed["open"]["tasks"].as_a.find! { |task| task["line"].as_i == 2 }
      gamma["raw"].as_s.should eq("gamma")
    end
  end

  CALLS.each do |label, (tool, template)|
    describe label do
      it "acts when raw still matches: the positive control for the refusals below" do
        with_task_note do |tools, notes, id|
          tools.call(tool, call_args(template, id, "gamma"))
          notes.find(id).not_nil!.body.should_not eq(BODY)
        end
      end

      PEER.each do |change, peer_body|
        it "is refused and writes nothing when a peer #{change}" do
          with_task_note do |tools, notes, id|
            notes.set_body(id, peer_body)
            expect_raises(Burl::MCP::Tools::ToolFailure, /line 2 of note #{id} .*"gamma" -- the note changed since your burl_task_list/) do
              tools.call(tool, call_args(template, id, "gamma"))
            end
            notes.find(id).not_nil!.body.should eq(peer_body)
          end
        end

        it "acts on whatever is there now when raw is omitted, as before, after a peer #{change}" do
          with_task_note do |tools, notes, id|
            notes.set_body(id, peer_body)
            tools.call(tool, call_args(template, id, nil))
            notes.find(id).not_nil!.body.should_not eq(peer_body)
          end
        end
      end
    end
  end

  it "checks before_raw on burl_task_move's destination too" do
    with_task_note do |tools, notes, id|
      notes.set_body(id, "alpha\ngamma\nnew\nbeta\ndelta")
      # "gamma" is now on line 1; the call names it there with a matching
      # raw, and names its destination as line 0 reading "beta", which
      # line 0 does not.
      expect_raises(Burl::MCP::Tools::ToolFailure, /before_line 0 of note #{id} now reads "alpha", not the before_raw you passed, "beta"/) do
        tools.call("burl_task_move", JSON.parse(
          %({"note_id":#{id},"line":1,"raw":"gamma","before_line":0,"before_raw":"beta"})))
      end
      notes.find(id).not_nil!.body.should eq("alpha\ngamma\nnew\nbeta\ndelta")
    end
  end

  it "says a line past the note's end is past it" do
    with_task_note do |tools, notes, id|
      notes.set_body(id, "alpha\nbeta")
      expect_raises(Burl::MCP::Tools::ToolFailure, /line 2 of note #{id} is past the note's end \(it has 2 lines\)/) do
        tools.call("burl_task_complete", JSON.parse(%({"note_id":#{id},"line":2,"raw":"gamma"})))
      end
    end
  end

  it "refuses raw on burl_task_create when no line is named" do
    with_task_note do |tools, notes, id|
      expect_raises(Burl::MCP::Tools::ToolFailure, /raw was given without parent_line or before_line/) do
        tools.call("burl_task_create", JSON.parse(%({"note_id":#{id},"text":"born","raw":"gamma"})))
      end
      notes.find(id).not_nil!.body.should eq(BODY)
    end
  end

  it "is in all five tools' schemas, and burl_task_move's has before_raw" do
    defs = Burl::MCP::Tools::DEFINITIONS.to_h { |d| {d.name, JSON.parse(d.input_schema)["properties"]} }
    %w[burl_task_complete burl_task_edit burl_task_delete burl_task_move burl_task_create].each do |name|
      defs[name].as_h.has_key?("raw").should be_true
    end
    defs["burl_task_move"].as_h.has_key?("before_raw").should be_true
  end
end

require "./spec_helper"
require "../src/burl/mcp"

# Plan 308, slice 4: burl_question_ask and burl_question_answers, the
# MCP pair over burl-md.

# The session socket is injected, so what `announce` says never depends on
# the process running the spec (under an agent's shell, under nix).
QUESTIONS_NO_SESSION = Burl::MCP::SessionSocket.new(nil, nil, "4000 (bash): /run/fake/4000.sock is absent")

private def with_question_tools(session : Burl::MCP::SessionSocket = QUESTIONS_NO_SESSION, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    announcer = Burl::MCP::Announcer.new(notes, db, resolver: -> { session },
      sender: ->(_p : String, _l : String) { nil }, interval: 1.hour, log: IO::Memory.new)
    yield Burl::MCP::Tools.new(notes, db, announcer), notes, announcer
  end
end

# A peer that appends the same text right after every append, inside
# the window between `burl_question_ask`'s write and its read-back.
private class PeerAppendsToo < Burl::Notes
  property peer : Burl::Notes? = nil

  def append_body(id : Int64, text : String) : Array(String)
    written = super
    peer.try &.append_body(id, text)
    written
  end
end

private def call_json(tools : Burl::MCP::Tools, name : String, args : String) : JSON::Any
  JSON.parse(tools.call(name, JSON.parse(args)))
end

private def ask(tools : Burl::MCP::Tools, note_id : Int64, extra : String = %("options":["Yes","No"])) : JSON::Any
  call_json(tools, "burl_question_ask",
    %({"note_id":#{note_id},"title":"Ship it?","kind":"single",#{extra}}))
end

describe "burl_question_ask" do
  it "appends the block after one blank line, rewriting nothing above it" do
    with_question_tools do |tools, notes|
      note = notes.create(nil, "Plan", body: "Some context.\n\n")
      ask(tools, note.id, %("options":["Yes","No"],"other":true))
      notes.find(note.id).not_nil!.body.should eq(
        "Some context.\n\n## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n- [ ] Other: ___")
    end
  end

  it "opens an empty note with the question, no blank line first" do
    with_question_tools do |tools, notes|
      note = notes.create(nil, "Empty")
      ask(tools, note.id)
      notes.find(note.id).not_nil!.body.should eq("## Ship it? {single}\n\n- [ ] Yes\n- [ ] No")
    end
  end

  it "answers with the question as read back, and the ask and announce shapes agreed with 309" do
    with_question_tools do |tools, notes|
      note = notes.create(nil, "Plan", body: "Context.")
      result = ask(tools, note.id)
      result["id"].as_i64.should eq(note.id)
      q = result["question"]
      q["line"].as_i.should eq(2)
      q["title"].as_s.should eq("Ship it?")
      q["kind"].as_s.should eq("single")
      q["state"].as_s.should eq("unanswered")
      q["options"].as_a.map(&.["text"].as_s).should eq(["Yes", "No"])

      # The shapes plan 309's slice 2 fills: changing either is a schema
      # change lane-309a has to hear about.
      result["ask"].as_h.keys.sort.should eq(["line", "note_id", "stable_id"])
      result["ask"]["note_id"].as_i64.should eq(note.id)
      result["ask"]["line"].as_i.should eq(2)
      result["announce"].as_h.should eq({"socket" => JSON::Any.new(nil),
                                         "reason" => JSON::Any.new(QUESTIONS_NO_SESSION.reason)})
    end
  end

  it "reports the session socket resolved at ask time, and holds the ask only when there is one" do
    session = Burl::MCP::SessionSocket.new("/run/fake/9726.sock", "9726 (.claude-unwrapp) owns /run/fake/9726.sock", nil)
    with_question_tools(session) do |tools, notes, announcer|
      note = notes.create(nil, "Plan")
      result = ask(tools, note.id)
      result["announce"].as_h.should eq({"socket" => JSON::Any.new("/run/fake/9726.sock"),
                                         "reason" => JSON::Any.new(nil)})
      announcer.outstanding.should eq(1)
    end
    with_question_tools do |tools, notes, announcer|
      ask(tools, notes.create(nil, "Plan").id)
      announcer.outstanding.should eq(0)
      announcer.polling?.should be_false
    end
  end

  it "names the question by its heading line's block, which survives text inserted above" do
    with_question_tools do |tools, notes|
      note = notes.create(nil, "Plan", body: "Context.")
      stable_id = ask(tools, note.id)["ask"]["stable_id"].as_s
      heading = notes.blocks.of(note.id).find { |b| b.stable_id == stable_id }.not_nil!
      heading.text.should eq("## Ship it? {single}")

      read = call_json(tools, "burl_note_read", %({"id":#{note.id}}))
      lines = [{"stable_id" => nil.as(String?), "text" => "Inserted above."}]
      read["blocks"].as_a.zip(read["body"].as_s.split('\n')) do |id, text|
        lines << {"stable_id" => id.as_s.as(String?), "text" => text}
      end
      tools.call("burl_note_set_body", JSON.parse({id: note.id, lines: lines, base: read["hash"].as_s}.to_json))

      answers = call_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))
      answers["questions"][0]["line"].as_i.should eq(3)
      answers["questions"][0]["stable_id"].as_s.should eq(stable_id)
    end
  end

  # burl-ff, 2026-10-05: a peer appends the identical question after this
  # call's append and before its read-back. Matching by text keyed this
  # ask on the peer's heading -- this asker was never announced, and the
  # peer's answer reached both. The ask must name the row it wrote.
  it "keys the ask on the row it wrote when a peer appends the same question in between" do
    with_test_db do |db|
      notes = PeerAppendsToo.new(db.db)
      notes.peer = Burl::Notes.new(db.db)
      announcer = Burl::MCP::Announcer.new(notes, db, resolver: -> { QUESTIONS_NO_SESSION },
        sender: ->(_p : String, _l : String) { nil }, log: IO::Memory.new)
      tools = Burl::MCP::Tools.new(notes, db, announcer)
      note = notes.create(nil, "Plan")
      result = ask(tools, note.id)

      headings = BurlMd.questions(notes.find(note.id).not_nil!.body).map(&.line)
      headings.should eq([0, 5]) # the fixture fired: two identical questions
      ours = notes.blocks.of(note.id)[0].stable_id
      result["ask"]["stable_id"].as_s.should eq(ours)
      result["question"]["line"].as_i.should eq(0)
    end
  end

  it "takes this call's question when the note already ends in an identical one" do
    with_question_tools do |tools, notes|
      note = notes.create(nil, "Plan")
      first = ask(tools, note.id)
      second = ask(tools, note.id)
      second["question"]["line"].as_i.should eq(5)
      second["ask"]["stable_id"].should_not eq(first["ask"]["stable_id"])
    end
  end

  it "asks a short-answer question with no options" do
    with_question_tools do |tools, notes|
      note = notes.create(nil, "Plan")
      result = ask(tools, note.id, %("options":[],"other":true))
      result["question"]["options"].as_a.map(&.["field"].as_bool).should eq([true])
      notes.find(note.id).not_nil!.body.should end_with("- [ ] ___")
    end
  end

  describe "refusals" do
    it "refuses a note that is not markdown, writing nothing" do
      with_question_tools do |tools, notes|
        note = notes.create(nil, "Tasks", body: "task one", format: "todotxt")
        expect_raises(Burl::MCP::Tools::ToolFailure, /is a todotxt note: a question is markdown/) do
          ask(tools, note.id)
        end
        notes.find(note.id).not_nil!.body.should eq("task one")
      end
    end

    it "refuses an archived note, through the central refusal" do
      with_question_tools do |tools, notes|
        note = notes.create(nil, "Settled", body: "x")
        Burl::Archive.archive!(notes, note.id)
        expect_raises(Burl::MCP::Tools::ToolFailure, /is archived/) { ask(tools, note.id) }
        notes.find(note.id).not_nil!.body.should eq("x")
      end
    end

    it "refuses a kind that is not single or multi" do
      with_question_tools do |tools, notes|
        note = notes.create(nil, "Plan")
        expect_raises(Burl::MCP::Tools::ToolFailure, %(kind must be "single" or "multi", not "radio")) do
          call_json(tools, "burl_question_ask", %({"note_id":#{note.id},"title":"Q","kind":"radio","options":["A"]}))
        end
      end
    end

    it "passes burl-md's refusal through, writing nothing" do
      with_question_tools do |tools, notes|
        note = notes.create(nil, "Plan", body: "x")
        expect_raises(Burl::MCP::Tools::ToolFailure, "a question needs at least one option, or other") do
          ask(tools, note.id, %("options":[]))
        end
        notes.find(note.id).not_nil!.body.should eq("x")
      end
    end

    # burl-ff's break 5: `["Yes"]` read back fine and then read as a
    # short answer under R1, so the agent asked one thing and Paul saw
    # another.
    it "refuses a choice of one option, writing nothing" do
      with_question_tools do |tools, notes|
        note = notes.create(nil, "Plan", body: "x")
        expect_raises(Burl::MCP::Tools::ToolFailure, "a choice needs at least two options") do
          ask(tools, note.id, %("options":["Yes"]))
        end
        notes.find(note.id).not_nil!.body.should eq("x")
      end
    end

    # burl-ff's N3: an option worded `Other: ` reads as a filled field.
    it "refuses an option worded Other: , writing nothing" do
      with_question_tools do |tools, notes|
        note = notes.create(nil, "Plan", body: "x")
        expect_raises(Burl::MCP::Tools::ToolFailure, "starts with Other: ") do
          ask(tools, note.id, %("options":["Yes","Other: maybe"]))
        end
        notes.find(note.id).not_nil!.body.should eq("x")
      end
    end
  end
end

describe "burl_question_answers" do
  it "reads each question's state, and the answer once the person has ticked one" do
    with_question_tools do |tools, notes|
      note = notes.create(nil, "Plan")
      stable_id = ask(tools, note.id, %("options":["Yes","No"],"other":true))["ask"]["stable_id"].as_s

      before = call_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))
      before["count"].as_i.should eq(1)
      before["answered"].as_i.should eq(0)

      # The person answers in burl: burl-md's edit, written as the UI
      # will write it.
      body = notes.find(note.id).not_nil!.body
      q = BurlMd.questions(body).first
      notes.set_body(note.id, BurlMd.apply(body, BurlMd.answer(body, q, 2, "Juniper")))

      after = call_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))
      after["answered"].as_i.should eq(1)
      question = after["questions"][0]
      question["stable_id"].as_s.should eq(stable_id)
      question["state"].as_s.should eq("answered")
      question["answered"].as_bool.should be_true
      question["answers"].as_a.map(&.as_s).should eq(["Other: Juniper"])
      question["problem"].raw.should be_nil
    end
  end

  # burl-ff's break 5: the MCP reads a filled field by the same R1 and
  # R2 the reading view draws it by (`Item#filled_label`), so the two
  # cannot disagree about whether `Other: Juniper` is a field.
  it "reports a filled field as a field, with its label, as the reading view reads it" do
    with_question_tools do |tools, notes|
      body = "## Ship it? {single}\n\n- [ ] Yes\n- [x] Other: Juniper\n\n## Name it {single}\n\n- [x] Cedar"
      note = notes.create(nil, "Plan", body: body)
      qs = call_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))["questions"]
      other = qs[0]["options"][1]
      other["field"].as_bool.should be_true
      other["label"].as_s.should eq("Other: ")
      other["filled"].as_bool.should be_true
      # R1: the only item of a question is its field, labelled "".
      lone = qs[1]["options"][0]
      lone["field"].as_bool.should be_true
      lone["label"].as_s.should eq("")
      # The control: a plain choice beside them is not a field.
      qs[0]["options"][0]["field"].as_bool.should be_false
      qs[0]["options"][0]["label"].raw.should be_nil
      qs[0]["options"][0]["filled"].as_bool.should be_false
    end
  end

  # burl-ff's N1: a typed short answer that starts with a date reads back
  # exactly; the adoption-stamp strip is not applied to an R1 field.
  it "reads a typed date-first short answer exactly" do
    with_question_tools do |tools, notes|
      note = notes.create(nil, "Plan", body: "## When? {single}\n\n- [x] 2026-10-12 morning")
      q = call_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))["questions"][0]
      q["answers"].as_a.map(&.as_s).should eq(["2026-10-12 morning"])
      q["options"][0]["text"].as_s.should eq("2026-10-12 morning")
    end
  end

  it "reports an invalid question with its problem" do
    with_question_tools do |tools, notes|
      note = notes.create(nil, "Plan", body: "## Q {single}\n\n- [x] A\n- [x] B")
      question = call_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))["questions"][0]
      question["state"].as_s.should eq("invalid")
      question["problem"].as_s.should eq("2 options ticked under {single}")
    end
  end

  it "reads no questions out of a note in another format, whatever its text" do
    with_question_tools do |tools, notes|
      note = notes.create(nil, "Tasks", body: "## Q {single}\n\n- [ ] A", format: "plain")
      answers = call_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))
      answers["format"].as_s.should eq("plain")
      answers["count"].as_i.should eq(0)
      # The control: the same text in a markdown note is a question.
      md = notes.create(nil, "Md", body: "## Q {single}\n\n- [ ] A")
      call_json(tools, "burl_question_answers", %({"note_id":#{md.id}}))["count"].as_i.should eq(1)
    end
  end
end

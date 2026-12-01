require "./spec_helper"
require "../src/burl/mcp"

# Plan 1303, slice 2: `burl_question_stale`, an agent closing a question
# as stale or reopening it, and the asker told it was closed.
#
# Each example's comment says what was predicted before it first ran.

private QS_NO_SESSION = Burl::MCP::SessionSocket.new(nil, nil, "4000 (bash): /run/fake/4000.sock is absent")

private QS_BODY = <<-MD
  Context first.

  ## Ship it? {single}

  - [ ] Yes
  - [ ] No

  ## Which platforms? {multi}

  - [x] Linux
  - [ ] macOS
  MD

private def with_stale_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    announcer = Burl::MCP::Announcer.new(notes, db, resolver: -> { QS_NO_SESSION },
      sender: ->(_p : String, _l : String) { nil }, interval: 1.hour, log: IO::Memory.new)
    yield Burl::MCP::Tools.new(notes, db, announcer), notes, db
  end
end

private def qs_call(tools : Burl::MCP::Tools, args : Hash) : JSON::Any
  JSON.parse(tools.call("burl_question_stale", JSON.parse(args.to_json)))
end

# The heading line's stable_id of the question titled *title*.
private def heading_id(tools : Burl::MCP::Tools, note_id : Int64, title : String) : String
  answers = JSON.parse(tools.call("burl_question_answers", JSON.parse(%({"note_id":#{note_id}}))))
  answers["questions"].as_a.find! { |q| q["title"] == title }["stable_id"].as_s
end

describe "burl_question_stale (plan 1303, slice 2)" do
  it "closes an unanswered question as stale, one line, and burl reads it so" do
    # Predicted: changed true, the heading line gains " stale", nothing
    # else in the body moves, and the question reads stale.
    with_stale_tools do |tools, notes, _|
      note = notes.create(nil, "Asks", format: "markdown", body: QS_BODY)
      id = heading_id(tools, note.id, "Ship it?")
      reply = qs_call(tools, {"note_id" => note.id, "stable_id" => id})
      reply["changed"].should be_true
      reply["question"]["state"].should eq("stale")
      reply["question"]["stale_marked"].should be_true
      reply["question"]["stable_id"].should eq(id)

      body = notes.find(note.id).not_nil!.body
      body.should eq(QS_BODY.sub("## Ship it? {single}", "## Ship it? {single stale}"))
      notes.blocks.of(note.id).find! { |b| b.stable_id == id }.text.should eq("## Ship it? {single stale}")
    end
  end

  it "answers changed false and writes nothing when called again" do
    # Predicted: the second call leaves the note hash where the first put it.
    with_stale_tools do |tools, notes, _|
      note = notes.create(nil, "Asks", format: "markdown", body: QS_BODY)
      id = heading_id(tools, note.id, "Ship it?")
      qs_call(tools, {"note_id" => note.id, "stable_id" => id})
      _, hash = notes.find_with_hash(note.id).not_nil!
      again = qs_call(tools, {"note_id" => note.id, "stable_id" => id, "stale" => true})
      again["changed"].should be_false
      again["merge"].should eq(JSON::Any.new(nil))
      notes.find_with_hash(note.id).not_nil![1].should eq(hash)
    end
  end

  it "reopens it with stale false" do
    with_stale_tools do |tools, notes, _|
      note = notes.create(nil, "Asks", format: "markdown", body: QS_BODY)
      id = heading_id(tools, note.id, "Ship it?")
      qs_call(tools, {"note_id" => note.id, "stable_id" => id})
      reply = qs_call(tools, {"note_id" => note.id, "stable_id" => id, "stale" => false})
      reply["changed"].should be_true
      reply["question"]["state"].should eq("unanswered")
      notes.find(note.id).not_nil!.body.should eq(QS_BODY)
    end
  end

  it "refuses an answered question, and an invalid one, and writes nothing" do
    with_stale_tools do |tools, notes, _|
      note = notes.create(nil, "Asks", format: "markdown",
        body: QS_BODY + "\n\n## Both? {single}\n\n- [x] A\n- [x] B")
      before = notes.find(note.id).not_nil!.body
      {"Which platforms?" => "answered", "Both?" => "invalid"}.each do |title, state|
        id = heading_id(tools, note.id, title)
        expect_raises(Burl::MCP::Tools::ToolFailure, /is #{state}, and only an unanswered question can be closed/) do
          qs_call(tools, {"note_id" => note.id, "stable_id" => id})
        end
      end
      notes.find(note.id).not_nil!.body.should eq(before)
    end
  end

  it "clears the inert word from an answered question that carries it" do
    # Ruling (c): stale false works wherever the word is.
    with_stale_tools do |tools, notes, _|
      note = notes.create(nil, "Asks", format: "markdown",
        body: "## Ship it? {single stale}\n\n- [x] Yes\n- [ ] No")
      id = heading_id(tools, note.id, "Ship it?")
      reply = qs_call(tools, {"note_id" => note.id, "stable_id" => id, "stale" => false})
      reply["changed"].should be_true
      reply["question"]["state"].should eq("answered")
      reply["question"]["stale_marked"].should be_false
    end
  end

  it "refuses a line that is not a question's heading, and an id from no line of the note" do
    with_stale_tools do |tools, notes, _|
      note = notes.create(nil, "Asks", format: "markdown", body: QS_BODY)
      option = notes.blocks.of(note.id).find! { |b| b.text == "- [ ] Yes" }.stable_id
      expect_raises(Burl::MCP::Tools::ToolFailure, /is not a question's heading/) do
        qs_call(tools, {"note_id" => note.id, "stable_id" => option})
      end
      expect_raises(Burl::MCP::Tools::ToolFailure, /is not a line of note/) do
        qs_call(tools, {"note_id" => note.id, "stable_id" => "0" * 32})
      end
    end
  end

  it "refuses a note that is not markdown" do
    with_stale_tools do |tools, notes, _|
      note = notes.create(nil, "Todo", format: "todotxt", body: "a task")
      expect_raises(Burl::MCP::Tools::ToolFailure, /is a todotxt note/) do
        qs_call(tools, {"note_id" => note.id, "stable_id" => notes.blocks.of(note.id).first.stable_id})
      end
    end
  end

  it "is refused on an archived note before it writes" do
    # Predicted: the read-only refusal every note_id write gets.
    with_stale_tools do |tools, notes, _|
      note = notes.create(nil, "Asks", format: "markdown", body: QS_BODY)
      id = heading_id(tools, note.id, "Ship it?")
      Burl::Archive.archive!(notes, note.id)
      expect_raises(Burl::MCP::Tools::ToolFailure, /archived/) do
        qs_call(tools, {"note_id" => note.id, "stable_id" => id})
      end
    end
  end

  it "keeps a line the person typed between the read and the write" do
    # Predicted: the write is merged against the version it read, so a
    # concurrent edit to another line survives (burl_task_complete's
    # shape). Simulated by editing between two calls on one version.
    with_stale_tools do |tools, notes, _|
      note = notes.create(nil, "Asks", format: "markdown", body: QS_BODY)
      id = heading_id(tools, note.id, "Ship it?")
      context = notes.blocks.of(note.id).first
      notes.blocks.set_text(context.stable_id, "Context, edited by the person.")
      qs_call(tools, {"note_id" => note.id, "stable_id" => id})
      body = notes.find(note.id).not_nil!.body
      body.lines.first.should eq("Context, edited by the person.")
      body.should contain("## Ship it? {single stale}")
    end
  end

  it "counts stale questions in burl_question_answers" do
    with_stale_tools do |tools, notes, _|
      note = notes.create(nil, "Asks", format: "markdown", body: QS_BODY)
      qs_call(tools, {"note_id" => note.id, "stable_id" => heading_id(tools, note.id, "Ship it?")})
      answers = JSON.parse(tools.call("burl_question_answers", JSON.parse(%({"note_id":#{note.id}}))))
      {answers["count"], answers["answered"], answers["stale"]}.should eq({2, 1, 1})
      answers["questions"].as_a.map { |q| {q["state"].as_s, q["stale_marked"].as_bool} }
        .should eq([{"stale", true}, {"answered", false}])
    end
  end

  it "is a writing tool, with a definition" do
    Burl::MCP::Tools::MUTATING.includes?("burl_question_stale").should be_true
    Burl::MCP::Tools::DEFINITIONS.any? { |d| d.name == "burl_question_stale" }.should be_true
  end
end

describe "the announcer and a stale question (plan 1303, slice 2)" do
  it "tells the asker once that the question was closed, and drops the ask" do
    # Predicted: one message, first line "burl: question closed as
    # stale: ...", outstanding back to 0, and nothing more on later ticks.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      sent = [] of String
      socket = Burl::MCP::SessionSocket.new("/run/fake/42.sock", "42 (claude) owns /run/fake/42.sock", nil)
      announcer = Burl::MCP::Announcer.new(notes, db, resolver: -> { socket },
        sender: ->(_p : String, line : String) { sent << line; nil }, interval: 1.hour, log: IO::Memory.new)
      tools = Burl::MCP::Tools.new(notes, db, announcer)
      note = notes.create(nil, "Release plan", format: "markdown", body: "Context.")
      asked = JSON.parse(tools.call("burl_question_ask",
        JSON.parse(%({"note_id":#{note.id},"title":"Ship it?","kind":"single","options":["Yes","No"]}))))
      stable_id = asked["ask"]["stable_id"].as_s
      announcer.outstanding.should eq(1)
      announcer.tick
      sent.should be_empty # the control: unanswered and open sends nothing

      qs_call(tools, {"note_id" => note.id, "stable_id" => stable_id})
      announcer.tick
      sent.size.should eq(1)
      content = JSON.parse(sent[0])["message"]["content"].as_s
      content.lines.first.should eq("burl: question closed as stale in note #{note.id}")
      content.should_not contain("Ship it?")
      content.should_not contain("Release plan")
      content.should contain("ask stable_id #{stable_id}")
      announcer.outstanding.should eq(0)

      qs_call(tools, {"note_id" => note.id, "stable_id" => stable_id, "stale" => false})
      announcer.tick
      sent.size.should eq(1)
    end
  end
end

require "./spec_helper"
require "../src/burl/mcp"

# Plan 2542, REVIEW 2653 (Paul, 2026-12-18): "Make the move, and tell the
# agent in the answer which guidance the note left". `burl_note_move`
# answers with `guidance_left`: each note that carried guidance over the
# moved note before the move and does not after, outermost first, by title
# and link. The field is absent when the move left none.

# Rules > Team > Work > Task, and a root note Elsewhere. Rules and Team
# carry guidance; Rules' is accepted and Team's is not.
private def with_guided_move(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    guidance = Burl::Guidance.new(db.db)
    rules = notes.create(nil, "Rules", body: "r")
    team = notes.create(rules.id, "Team", body: "t")
    work = notes.create(team.id, "Work", body: "w")
    task = notes.create(work.id, "Task", body: "k")
    elsewhere = notes.create(nil, "Elsewhere", body: "e")
    guidance.set(rules.id, ["rules for everything"])
    guidance.set(team.id, ["rules for the team"])
    guidance.accept!(rules.id)
    db.save
    tools = Burl::MCP::Tools.new(notes, db)
    yield tools, notes, guidance, {rules: rules, team: team, work: work, task: task, elsewhere: elsewhere}
  end
end

private def moved(tools : Burl::MCP::Tools, arguments : String) : JSON::Any
  JSON.parse(tools.call("burl_note_move", JSON.parse(arguments)))
end

private def left_titles(answer : JSON::Any) : Array(String)
  answer["guidance_left"].as_a.map(&.["title"].as_s)
end

describe "burl_note_move names the guidance a moved note left (plan 2542, REVIEW 2653)" do
  it "names every carrier above the note, outermost first, when it moves to the root" do
    with_guided_move do |tools, notes, _, n|
      answer = moved(tools, %({"id":#{n[:task].id}}))
      left_titles(answer).should eq(["Rules", "Team"])
      # The move is made.
      notes.find(n[:task].id).not_nil!.parent_id.should be_nil
      # And the answer is still the note's own.
      answer["id"].as_i64.should eq(n[:task].id)
    end
  end

  it "gives each carrier the link its own read gives" do
    with_guided_move do |tools, _, _, n|
      answer = moved(tools, %({"id":#{n[:task].id},"parent_id":#{n[:elsewhere].id}}))
      read = JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{n[:rules].id}}))))
      first = answer["guidance_left"].as_a.first
      first["link"].as_s.should eq(read["link"].as_s)
      first["link"].as_s.should eq("burl://note/#{n[:rules].stable_id}")
      first.as_h.keys.sort!.should eq(["link", "title"])
    end
  end

  it "has no guidance_left when the note stays under the same carriers" do
    with_guided_move do |tools, notes, _, n|
      other = notes.create(n[:team].id, "Other", body: "o")
      answer = moved(tools, %({"id":#{n[:task].id},"parent_id":#{other.id}}))
      answer.as_h.has_key?("guidance_left").should be_false
      notes.find(n[:task].id).not_nil!.parent_id.should eq(other.id)
    end
  end

  it "names only the inner carrier when the note leaves it and stays under the outer one" do
    with_guided_move do |tools, notes, _, n|
      side = notes.create(n[:rules].id, "Side", body: "s")
      answer = moved(tools, %({"id":#{n[:task].id},"parent_id":#{side.id}}))
      left_titles(answer).should eq(["Team"])
    end
  end

  it "names a carrier this machine has not accepted" do
    with_guided_move do |tools, notes, guidance, n|
      # Setup control: Team's guidance is what blocks Task's cascade.
      guidance.cascade(n[:task].id).blocked.not_nil!.note_title.should eq("Team")
      side = notes.create(n[:rules].id, "Side", body: "s")
      left_titles(moved(tools, %({"id":#{n[:task].id},"parent_id":#{side.id}}))).should eq(["Team"])
    end
  end

  it "names the carriers a stop cuts off when the note moves under the stop, though they are still above it" do
    with_guided_move do |tools, notes, guidance, n|
      quiet = notes.create(n[:team].id, "Quiet", body: "q")
      guidance.stop!(quiet.id)
      answer = moved(tools, %({"id":#{n[:task].id},"parent_id":#{quiet.id}}))
      left_titles(answer).should eq(["Rules", "Team"])
      # Setup control: both are still ancestors of the moved note.
      notes.ancestors(n[:task].id).map(&.title).should eq(["Rules", "Team", "Quiet", "Task"])
    end
  end

  it "does not name a carrier that was already outside the note's stop" do
    with_guided_move do |tools, _, guidance, n|
      # Work stops the cascade, so Rules and Team never carried over Task.
      guidance.stop!(n[:work].id)
      answer = moved(tools, %({"id":#{n[:task].id}}))
      answer.as_h.has_key?("guidance_left").should be_false
    end
  end

  it "has no guidance_left when the move brings the note under more guidance" do
    with_guided_move do |tools, notes, _, n|
      loose = notes.create(nil, "Loose", body: "l")
      answer = moved(tools, %({"id":#{loose.id},"parent_id":#{n[:work].id}}))
      answer.as_h.has_key?("guidance_left").should be_false
    end
  end

  it "never names the moved note's own guidance, which goes with it" do
    with_guided_move do |tools, _, guidance, n|
      guidance.set(n[:task].id, ["rules for the task"])
      left_titles(moved(tools, %({"id":#{n[:task].id}}))).should eq(["Rules", "Team"])
    end
  end

  it "names the carrier a carrying note itself leaves" do
    with_guided_move do |tools, _, _, n|
      left_titles(moved(tools, %({"id":#{n[:team].id}}))).should eq(["Rules"])
    end
  end

  it "answers a move that makes a cycle with an error, and the note is where it was" do
    with_guided_move do |tools, notes, guidance, n|
      expect_raises(Burl::Notes::CycleError) do
        tools.call("burl_note_move", JSON.parse(%({"id":#{n[:team].id},"parent_id":#{n[:task].id}})))
      end
      notes.find(n[:team].id).not_nil!.parent_id.should eq(n[:rules].id)
      guidance.cascade(n[:task].id).blocked.not_nil!.note_title.should eq("Team")
    end
  end

  it "answers a move into the Archive with an error, and the note is where it was" do
    with_guided_move do |tools, notes, guidance, n|
      Burl::Archive.archive!(notes, n[:elsewhere].id)
      expect_raises(Exception, /moved inside the Archive/) do
        tools.call("burl_note_move", JSON.parse(%({"id":#{n[:task].id},"parent_id":#{n[:elsewhere].id}})))
      end
      notes.find(n[:task].id).not_nil!.parent_id.should eq(n[:work].id)
      guidance.cascade(n[:task].id).blocked.not_nil!.note_title.should eq("Team")
    end
  end

  it "lists the carriers above a note without the note itself, outermost first (Guidance#carriers_above)" do
    with_guided_move do |_, _, guidance, n|
      guidance.set(n[:task].id, ["rules for the task"])
      guidance.carriers_above(n[:task].id).map(&.title).should eq(["Rules", "Team"])
      guidance.carriers_above(n[:rules].id).should be_empty
    end
  end

  it "leaves guidance_left out when the operator denied guidance, as a read leaves out its guidance field" do
    with_guided_move do |tools, notes, _, n|
      begin
        ENV[Burl::Guidance::Operator::CONSUME_VAR] = "deny"
        answer = moved(tools, %({"id":#{n[:task].id}}))
        answer.as_h.has_key?("guidance_left").should be_false
        answer.as_h.has_key?("guidance").should be_false
        # The move is made all the same.
        notes.find(n[:task].id).not_nil!.parent_id.should be_nil
      ensure
        ENV.delete(Burl::Guidance::Operator::CONSUME_VAR)
      end
    end
  end

  it "says in the tool's description that the answer names the guidance left" do
    move = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_note_move" }.not_nil!
    move.description.should contain("guidance_left")
  end
end

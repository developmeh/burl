require "./spec_helper"
require "./support/recipe_wire"

# The three places security-coordinator found failing open (2026-12-23),
# and the question text a reason must not carry.
# Tools whose host refuses no write, so only the end check stands. `Delete`
# takes an archived note, which the tool does not.
private class LenientTools < Burl::MCP::Tools
  def put_away_words(id : Int64) : String?
    nil
  end
end

private def guard_host(notes : Burl::Notes) : Burl::Recipe::SentHost
  Burl::Recipe::SentHost.new(notes, Burl::Recipe::Vocabulary.of(notes), "a", ->(_id : Int64) { nil.as(String?) })
end

private def written(put_away = Set{1_i64}, before = {1_i64 => "a"}, after = {1_i64 => "a"},
                    wrote = Set(Int64).new, gave = Set(Int64).new) : Int64?
  Burl::Recipe::SentBase.put_away_written(put_away, before, after, wrote, gave)
end

describe "what a sent run is held to whatever the verb does" do
  it "runs no step it cannot find the verb of" do
    with_wire do |_, notes, _|
      host = guard_host(notes)
      none = JSON.parse("{}")
      expect_raises(Burl::Verbs::Refused, "a sent recipe") { host.run("no.such_verb", none) }
      expect_raises(Burl::Verbs::Refused, "a sent recipe") { host.preview("no.such_verb", none) }
    end
  end

  it "finds a note put away that a run wrote, by what was written or by its hash" do
    written.should be_nil
    written(wrote: Set{1_i64}).should eq(1)
    written(after: {1_i64 => "b"}).should eq(1)
    written(after: {} of Int64 => String).should eq(1)
    written(wrote: Set{2_i64}).should be_nil
  end

  it "takes back a run that wrote a note put away, when nothing before the end refused it" do
    with_wire do |db, notes, tools|
      old = notes.create(nil, "Old", "kept")
      tools.call("burl_note_archive", JSON.parse(%({"id":#{old.id}})))
      lenient = LenientTools.new(notes, db, recipes: true)
      answer = wire_run(lenient, wire_recipe("Delete [[Old]]"), base: wire_base(tools, old.id))
      answer.status.should eq("failed")
      answer.reason.should eq("a note put away would be written")
      notes.find(old.id).not_nil!.archived?.should be_true
    end
  end

  it "lets a note put away give up a file" do
    written(wrote: Set{1_i64}, after: {1_i64 => "b"}, gave: Set{1_i64}).should be_nil
    # Only the note the file left.
    written(put_away: Set{1_i64, 2_i64}, wrote: Set{1_i64}, gave: Set{2_i64}).should eq(1)
  end

  it "renames a note an archived note links to" do
    with_wire do |_, notes, tools|
      live = notes.create(nil, "Live")
      old = notes.create(nil, "Old", "see [[Live]]")
      tools.call("burl_note_archive", JSON.parse(%({"id":#{old.id}})))
      wire_run(tools, wire_recipe(%(Rename [[Live]] to "Alive")), base: wire_base(tools, live.id)).status.should eq("ran")
    end
  end

  it "reads from an archived note" do
    with_wire do |_, notes, tools|
      old = notes.create(nil, "Old", "- [ ] a")
      notes.create(nil, "Out")
      tools.call("burl_note_archive", JSON.parse(%({"id":#{old.id}})))
      recipe = wire_recipe("Tasks of [[Old]] as t", "Decompose t as one and rest", %(Add text "{one.text}" to [[Out]]))
      wire_run(tools, recipe).status.should eq("ran")
    end
  end

  it "changes no note that stood there and has no hash" do
    with_wire do |db, notes, tools|
      log = notes.create(nil, "Log", "- [ ] a")
      db.db.exec "DELETE FROM note_hashes WHERE note_id = ?", log.id
      answer = wire_run(tools, wire_recipe(%(Replace line like "*a" in [[Log]] with "gone")))
      answer.status.should eq("failed")
      answer.reason.should contain("no hash")
      wire_body(notes, log.id).should eq("- [ ] a")
    end
  end

  {
    "changes" => %(Delete line like "## Hush*" in [[Plan]]),
    "answers" => %(Add text "- [x] yes" to line like "- [ ] yes" in [[Plan]]),
    "deletes" => "Delete [[Plan]]",
  }.each do |what, step|
    it "gives no question's text where a step #{what} one" do
      with_wire do |_, notes, tools|
        notes.create(nil, "Plan", "## Hush hush? {single}\n\n- [ ] yes")
        answer = wire_run(tools, wire_recipe(step), preview: true)
        answer.json.to_json.should_not contain("Hush hush?\\\"") if answer.status == "failed"
        answer.reason.should_not contain("Hush") if answer.status == "failed"
      end
    end
  end
end

# The 2 s run from when the text arrives, so the reading of it counts.
describe "the clock of a sent run" do
  it "has started before the text is read" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      log = notes.create(nil, "Log")
      start = Time.instant
      asked = 0
      # The first time asked for is the arrival; every later one is 3 s on.
      clock = -> { (asked += 1) == 1 ? start : start + 3.seconds }
      tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(clock: clock))
      answer = wire_run(tools, wire_recipe(%(Add text "a" to [[Log]])))
      answer.status.should eq("failed")
      answer.reason.should contain("took longer")
      wire_body(notes, log.id).should eq("")
    end
  end
end

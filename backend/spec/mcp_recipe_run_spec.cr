require "./spec_helper"
require "./support/recipe_wire"

# Note 2955: `burl_recipe_run`, with *Security read* winning where the two
# differ.

describe "burl_recipe_run" do
  describe "a run that succeeds" do
    it "makes, fills and reads back in one call, with each step's changes and the hashes" do
      with_wire do |_, notes, tools|
        reports = notes.create(nil, "Reports")
        answer = wire_run(tools, wire_recipe(
          %(Make markdown note "Check 12" under [[Reports]] as report),
          %(Add text "green" to report)))
        answer.error.should be_false
        answer.status.should eq("ran")
        made = notes.children(reports.id).first
        made.body.should eq("green")
        answer["steps"].as_a.map(&.["line"].as_i).should eq([2, 3])
        answer["steps"][0]["binds"].as_s.should eq("report")
        answer["steps"][1]["changes"][0]["added"].as_a.map(&.as_s).should eq(["green"])
        hashes = answer["notes"].as_a.to_h { |n| {n["id"].as_i64, n["hash"].as_s} }
        hashes[made.id].should eq(wire_hash(tools, made.id))
      end
    end

    # A run that only adds or makes needs no base.
    it "adds to a note that has text, with no base" do
      with_wire do |_, notes, tools|
        log = notes.create(nil, "Log", "- one")
        wire_run(tools, wire_recipe(%(Add text "- two" to [[Log]]))).status.should eq("ran")
        wire_body(notes, log.id).should eq("- one\n- two")
      end
    end

    it "shows at most 50 changed lines for a step and counts the rest" do
      with_wire do |_, notes, tools|
        notes.create(nil, "Log")
        block = (1..60).map { |i| "    line #{i}" }.join('\n')
        answer = wire_run(tools, "Recipe: r\n  Add text to [[Log]]:\n    \"\"\"\n#{block}\n    \"\"\"")
        change = answer["steps"][0]["changes"][0]
        change["added"].as_a.size.should eq(50)
        change["more"].as_i.should eq(10)
      end
    end
  end

  describe "a marked recipe" do
    it "runs nothing and answers with the lint's fields" do
      with_wire do |db, notes, tools|
        notes.create(nil, "Log")
        answer = nil
        leaves_no_trace(db) do
          answer = wire_run(tools, wire_recipe(%(Add text "a" to [[Log]]), "Frobnicate the log"))
        end
        answer = answer.not_nil!
        answer.error.should be_true
        answer.status.should eq("marked")
        issue = answer["issues"][0]
        issue["line"].as_i.should eq(3)
        issue["message"].as_s.should start_with("No verb reads this step.")
      end
    end

    # A mark must teach (burl-coordinator, 2026-12-23).
    it "gives up to three nearest step patterns for a step no verb reads" do
      with_wire do |_, notes, tools|
        notes.create(nil, "Log")
        answer = wire_run(tools, wire_recipe(%(Append "a" to [[Log]])))
        nearest = answer["issues"][0]["nearest"].as_a.map(&.as_s)
        nearest.size.should be <= 3
        nearest.should contain("Add text {t: text} to {n: note}")
      end
    end

    it "gives the names that are bound there for a name that is not" do
      with_wire do |_, notes, tools|
        notes.create(nil, "In", "- [ ] a", format: "markdown")
        answer = wire_run(tools, wire_recipe(%(Tasks of [[In]] as open), %(Set status of done to "done")))
        issue = answer["issues"].as_a.find! { |i| i["message"].as_s == "done is not bound." }
        issue["bound"].as_a.map(&.as_s).should contain("open")
      end
    end

    it "marks a sent recipe with a Schedule: line, or a Verb: header" do
      with_wire do |_, notes, tools|
        notes.create(nil, "Log")
        scheduled = "Recipe: r\n  Schedule: every weekday at 07:00\n  Add text \"a\" to [[Log]]"
        wire_run(tools, scheduled).status.should eq("marked")
        verb = "Verb: Tidy {folder: note}\n  Doc: d\n  folder: f\n  Archive folder"
        wire_run(tools, verb).status.should eq("marked")
      end
    end

    it "refuses a text over 64 KiB before it is read" do
      with_wire do |_, _, tools|
        long = wire_recipe(%(Add text "#{"a" * 70_000}" to [[Log]]))
        expect_raises(Burl::MCP::Tools::ToolFailure, "64 KiB") do
          tools.call("burl_recipe_run", JSON::Any.new({"recipe" => JSON::Any.new(long)}))
        end
      end
    end
  end

  # Paul, 2026-12-21, REVIEW 2890: "It is all undone".
  describe "a run that fails" do
    it "writes nothing, and names the step, why, and what came before" do
      with_wire do |db, notes, tools|
        log = notes.create(nil, "Log")
        answer = nil
        leaves_no_trace(db) do
          answer = wire_run(tools, wire_recipe(%(Add text "moved" to [[Log]]),
            %(Add text "y" to line like "zzz" in [[Log]])))
        end
        answer = answer.not_nil!
        answer.error.should be_true
        answer.status.should eq("failed")
        answer["wrote"].as_bool.should be_false
        answer["failed"]["line"].as_i.should eq(3)
        answer.reason.should eq(%(there is no line like "zzz" in Log))
        answer["steps"][0]["outcome"].as_s.should eq("not kept")
        answer["steps"][0]["changes"][0]["added"].as_a.map(&.as_s).should eq(["moved"])
        wire_body(notes, log.id).should eq("")
      end
    end
  end

  describe "preview" do
    it "answers as the run would and leaves no trace" do
      with_wire do |db, notes, tools|
        log = notes.create(nil, "Log", "- [ ] one")
        before = wire_hash(tools, log.id)
        recipe = wire_recipe(%(Make markdown note "n" under [[Log]] as made), %(Add text "a" to made),
          %(Tasks of [[Log]] as t), %(Set status of t to "done"))
        answer = nil
        leaves_no_trace(db) { answer = wire_run(tools, recipe, preview: true) }
        answer = answer.not_nil!
        answer.error.should be_false
        answer.status.should eq("preview")
        # A step after one that writes is shown as it would run.
        answer["steps"][1]["changes"][0]["added"].as_a.map(&.as_s).should eq(["a"])
        # The hashes as they stand before the run, never the rolled-back
        # ones, and none for a note the run would make.
        answer["base"].as_h.should eq({log.id.to_s => JSON::Any.new(before)})
        wire_hash(tools, log.id).should eq(before)
        notes.children(log.id).should be_empty
      end
    end

    it "gives the same words for a step that would fail" do
      with_wire do |db, notes, tools|
        notes.create(nil, "Log")
        answer = nil
        step = %(Add text "y" to line like "zzz" in [[Log]])
        leaves_no_trace(db) { answer = wire_run(tools, wire_recipe(step), preview: true) }
        answer.not_nil!.status.should eq("failed")
        answer.not_nil!.reason.should eq(%(there is no line like "zzz" in Log))
      end
    end
  end

  # security-coordinator, 2026-12-23: required when a run changes or
  # deletes text that stood there.
  describe "base" do
    change = wire_recipe(%(Replace line like "Status: *" in [[Plan]] with "Status: done"))

    it "writes nothing without one, and answers as its preview does" do
      with_wire do |db, notes, tools|
        plan = notes.create(nil, "Plan", "Status: open")
        answer = nil
        leaves_no_trace(db) { answer = wire_run(tools, change) }
        answer = answer.not_nil!
        answer.error.should be_false
        answer.status.should eq("needs_base")
        answer["missing"].as_a.map(&.["title"].as_s).should eq(["Plan"])
        answer["steps"][0]["changes"][0]["removed"].as_a.map(&.as_s).should eq(["Status: open"])
        # The next call is the real run.
        wire_run(tools, change, base: answer["base"]).status.should eq("ran")
        wire_body(notes, plan.id).should eq("Status: done")
      end
    end

    it "takes the hash of an earlier burl_note_read" do
      with_wire do |_, notes, tools|
        plan = notes.create(nil, "Plan", "Status: open")
        wire_run(tools, change, base: wire_base(tools, plan.id)).status.should eq("ran")
      end
    end

    it "stops when a person changed the note since it was read" do
      with_wire do |db, notes, tools|
        plan = notes.create(nil, "Plan", "Status: open")
        base = wire_base(tools, plan.id)
        notes.set_body(plan.id, "Status: blocked by Ana")
        answer = nil
        leaves_no_trace(db) { answer = wire_run(tools, change, base: base) }
        answer = answer.not_nil!
        answer.status.should eq("needs_base")
        answer["changed"].as_a.map(&.["title"].as_s).should eq(["Plan"])
        wire_body(notes, plan.id).should eq("Status: blocked by Ana")
      end
    end

    it "stops, and says which, when one more note matches than the base has" do
      with_wire do |_, notes, tools|
        inbox = notes.create(nil, "Inbox", "- [ ] a +x", format: "markdown")
        recipe = wire_recipe(%(Tasks of [[Inbox]] with project "x" as t), %(Set status of t to "done"),
          %(Tasks of [[Later]] with project "x" as u), %(Set status of u to "done"))
        later = notes.create(nil, "Later", "", format: "markdown")
        base = wire_base(tools, inbox.id)
        notes.set_body(later.id, "- [ ] b +x")
        answer = wire_run(tools, recipe, base: base)
        answer.status.should eq("needs_base")
        answer["missing"].as_a.map(&.["title"].as_s).should eq(["Later"])
        wire_body(notes, inbox.id).should eq("- [ ] a +x")
      end
    end

    it "stops a run that only adds when a note given in base has changed" do
      with_wire do |_, notes, tools|
        log = notes.create(nil, "Log", "- one")
        base = wire_base(tools, log.id)
        notes.set_body(log.id, "- other")
        answer = wire_run(tools, wire_recipe(%(Add text "- two" to [[Log]])), base: base)
        answer.status.should eq("needs_base")
        wire_body(notes, log.id).should eq("- other")
      end
    end

    it "is needed to delete a note" do
      with_wire do |_, notes, tools|
        notes.create(nil, "Old", "text")
        answer = wire_run(tools, wire_recipe("Delete [[Old]]"))
        answer.status.should eq("needs_base")
        ran = wire_run(tools, wire_recipe("Delete [[Old]]"), base: answer["base"])
        ran["steps"][0]["deleted"].as_a.map(&.["title"].as_s).should eq(["Old"])
      end
    end
  end

  describe "limits" do
    it "writes nothing when more notes would be written than the limit" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(notes_written: 1))
        notes.create(nil, "A")
        notes.create(nil, "B")
        answer = nil
        leaves_no_trace(db) do
          answer = wire_run(tools, wire_recipe(%(Add text "a" to [[A]]), %(Add text "b" to [[B]])))
        end
        answer.not_nil!.status.should eq("failed")
        answer.not_nil!.reason.should contain("2 notes")
      end
    end

    # The notes under a deleted note count (security-coordinator).
    it "counts the notes under a deleted note" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(notes_written: 2))
        top = notes.create(nil, "Top")
        notes.create(top.id, "a")
        notes.create(top.id, "b")
        wire_run(tools, wire_recipe("Delete [[Top]]"), preview: true).status.should eq("failed")
      end
    end

    it "writes nothing once the window has been held too long, preview too" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(hold: Time::Span.zero))
        notes.create(nil, "A")
        {false, true}.each do |preview|
          leaves_no_trace(db) do
            answer = wire_run(tools, wire_recipe(%(Add text "a" to [[A]])), preview: preview)
            answer.status.should eq("failed")
            answer.reason.should contain("took longer than")
          end
        end
      end
    end
  end

  it "takes no write lock for a recipe that only reads" do
    with_wire do |db, notes, tools|
      notes.create(nil, "In", "- [ ] a", format: "markdown")
      other = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(other.db).atomically do
          wire_run(tools, wire_recipe(%(Tasks of [[In]] as t), "Count t as n")).status.should eq("ran")
        end
      ensure
        other.close
      end
    end
  end

  it "emits one span with the outcome and no note text" do
    spans = [] of Burl::OTel::Span
    before = Burl::Trace.tracer
    Burl::Trace.tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { spans << span; nil })
    begin
      with_wire do |_, notes, tools|
        notes.create(nil, "Secretive")
        wire_run(tools, wire_recipe(%(Add text "hush" to [[Secretive]])))
      end
    ensure
      Burl::Trace.tracer = before
    end
    mine = spans.select { |s| s.name == "burl.mcp.recipe" }
    mine.size.should eq(1)
    said = mine[0].attributes.inspect
    said.should contain("burl.mcp.recipe.outcome")
    said.should contain("burl.mcp.recipe.held_ms")
    said.should_not contain("Secretive")
    said.should_not contain("hush")
  end
end

require "./spec_helper"
require "./support/recipe_wire"

# What security-coordinator's read of slice 1 added (2026-12-23).

# Every table's row count and, for each note, what a preview may not move.
private def every_row(db : Burl::Database) : Hash(String, Int64)
  names = db.db.query_all("SELECT name FROM sqlite_master WHERE type = 'table' AND sql NOT LIKE 'CREATE VIRTUAL%'", as: String)
  names.to_h { |name| {name, db.db.scalar(%(SELECT COUNT(*) FROM "#{name}")).as(Int64)} }
end

describe "burl_recipe_run, after security's read" do
  # Attribution, signatures, accepts, questions, conflicts, and the queues
  # a phone or a sync reads are each rows in some table.
  it "adds and removes no row in any table when it previews" do
    with_wire do |db, notes, tools|
      log = notes.create(nil, "Log", "## Which? {single}\n\n- [ ] a\n- [ ] b\n\nStatus: open")
      before = every_row(db)
      wire_run(tools, wire_recipe(%(Replace line like "Status: *" in [[Log]] with "Status: done"),
        %(Make markdown note "n" under [[Log]])), preview: true).status.should eq("preview")
      every_row(db).should eq(before)
      wire_body(notes, log.id).should contain("Status: open")
    end
  end

  it "runs with the base its preview gave" do
    with_wire do |_, notes, tools|
      plan = notes.create(nil, "Plan", "Status: open")
      recipe = wire_recipe(%(Replace line like "Status: *" in [[Plan]] with "Status: done"))
      preview = wire_run(tools, recipe, preview: true)
      wire_run(tools, recipe, base: preview["base"]).status.should eq("ran")
      wire_body(notes, plan.id).should eq("Status: done")
    end
  end

  it "says how many questions an Archive closed, by number only" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Plan", "## Hush hush? {single}\n\n- [ ] a\n- [ ] b")
      recipe = wire_recipe("Archive [[Plan]]")
      answer = wire_run(tools, recipe, preview: true)
      step = answer["steps"][0]
      step["questions_closed"].as_i.should eq(1)
      step.to_json.should_not contain("Hush")
    end
  end

  # A scheduled run's stop, and the tool's own refusals.
  it "does not move a note out of guidance" do
    with_wire do |db, notes, tools|
      top = notes.create(nil, "Team")
      held = notes.create(top.id, "Held")
      other = notes.create(nil, "Other")
      Burl::Guidance.new(db.db).set(top.id, ["Be brief."])
      leaves_no_trace(db) do
        answer = wire_run(tools, wire_recipe("Move [[Held]] under [[Other]]"), base: wire_base(tools, held.id))
        answer.status.should eq("failed")
        answer.reason.should contain("guidance")
      end
      notes.find(held.id).not_nil!.parent_id.should eq(top.id)
      other.id.should_not eq(held.id)
    end
  end

  {"Archive" => "Write Archive to archive a note", "Deleted" => "Write Delete to move a note to Deleted"}.each do |section, words|
    it "does not move a note under #{section}, nor under a note put away there" do
      with_wire do |_, notes, tools|
        notes.create(nil, "Live")
        away = notes.create(nil, "Away")
        tool = section == "Archive" ? "burl_note_archive" : "burl_note_delete"
        tools.call(tool, JSON.parse(%({"id":#{away.id}})))
        wire_run(tools, wire_recipe(%(Move [[Live]] under [[#{section}]]))).reason.should contain(words)
        wire_run(tools, wire_recipe("Move [[Live]] under [[Away]]")).status.should eq("failed")
      end
    end
  end

  # The limits count what a verb note does, at any depth.
  it "counts the notes a verb note's verb note writes against the limit" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(notes_written: 1))
      notes.create(nil, "A")
      notes.create(nil, "B")
      notes.create(nil, "Inner", "Verb: Inner\n  Doc: d\n  Add text \"b\" to [[B]]", format: "recipe")
      notes.create(nil, "Outer", "Verb: Outer\n  Doc: d\n  Add text \"a\" to [[A]]\n  Inner", format: "recipe")
      leaves_no_trace(db) { wire_run(tools, wire_recipe("Outer")).status.should eq("failed") }
    end
  end

  # An attachment that is a shortcut is a record of a path: rename and move
  # change the record, as the two tools do, and never the file.
  it "renames and moves a shortcut without touching its file" do
    with_wire do |_, notes, tools|
      path = File.tempname("burl-wire", ".txt")
      File.write(path, "on disk")
      begin
        from = notes.create(nil, "From")
        to = notes.create(nil, "To")
        notes.attachments.add_shortcut(from.id, path, "a.txt")
        recipe = wire_recipe(%(Rename attachment "a.txt" of [[From]] to "b.txt"),
          %(Move attachment "b.txt" of [[From]] to [[To]]))
        wire_run(tools, recipe).status.should eq("ran")
        moved = notes.attachments.list(to.id).first
        moved.filename.should eq("b.txt")
        moved.external_path.should eq(path)
        File.read(path).should eq("on disk")
      ensure
        File.delete(path)
      end
    end
  end
end

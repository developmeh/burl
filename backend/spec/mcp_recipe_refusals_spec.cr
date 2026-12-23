require "./spec_helper"
require "./support/recipe_wire"

# Note 2872, decision 1: a sent recipe can do no more than the same agent
# can by calling tools.

# The words `tool` refuses `args` with.
private def refusal(tools : Burl::MCP::Tools, tool : String, args : String) : String
  tools.call(tool, JSON.parse(args))
  raise "#{tool} was not refused"
rescue ex : Burl::MCP::Tools::ToolFailure
  ex.message.not_nil!
end

# One refusal the tools make for a note named "Old", and the recipe that
# would do the same thing. `%id` is Old's id, `%other` a live note's.
private record Door, tool : String, args : String, step : String

private DOORS = [
  Door.new("burl_note_append", %({"id":%id,"text":"x"}), %(Add text "x" to [[Old]])),
  Door.new("burl_note_replace_lines", %({"id":%id}), %(Replace line like "keep*" in [[Old]] with "x")),
  Door.new("burl_note_delete", %({"id":%id}), %(Delete [[Old]])),
  Door.new("burl_note_rename", %({"id":%id,"title":"New"}), %(Rename [[Old]] to "New")),
  Door.new("burl_note_create", %({"parent_id":%id,"title":"c"}), %(Make markdown note "c" under [[Old]])),
  Door.new("burl_note_move", %({"id":%id,"parent_id":%other}), %(Move [[Old]] under [[Live]])),
  Door.new("burl_note_move", %({"id":%other,"parent_id":%id}), %(Move [[Live]] under [[Old]])),
  Door.new("burl_annotation_add", %({"id":%id}), %(Add remark "r" to line like "keep*" in [[Old]])),
  Door.new("burl_task_edit", %({"note_id":%id}), %(Set priority of task like "keep*" in [[Old]] to "A")),
  Door.new("burl_task_delete", %({"note_id":%id}), %(Delete task like "keep*" in [[Old]])),
  Door.new("burl_table_add_row", %({"note_id":%id}), %(Add a row to [[Old]] from row)),
]

private def door_setup(notes : Burl::Notes) : {Burl::Note, Burl::Note}
  old = notes.create(nil, "Old", "- [ ] keep this\n\n| A |\n|---|\n| 1 |")
  {old, notes.create(nil, "Live")}
end

describe "a sent recipe is refused what the tools are refused" do
  {"burl_note_archive" => "archived", "burl_note_delete" => "in Deleted"}.each do |put_away, state|
    DOORS.each do |door|
      it "#{door.step} where the note is #{state}, in #{door.tool}'s words" do
        with_wire do |db, notes, tools|
          old, live = door_setup(notes)
          tools.call(put_away, JSON.parse(%({"id":#{old.id}})))
          args = door.args.gsub("%id", old.id).gsub("%other", live.id)
          expected = refusal(tools, door.tool, args)
          steps = door.step.ends_with?("from row") ? [%(Declare "2" as row), door.step] : [door.step]
          leaves_no_trace(db) do
            answer = wire_run(tools, "Recipe: r\n" + steps.map { |s| "  #{s}" }.join('\n'),
              base: wire_base(tools, old.id))
            answer.status.should eq("failed")
            answer.reason.should eq(expected)
          end
        end
      end
    end
  end

  # An archived note may give up a file, as the tool lets it.
  it "moves an attachment off an archived note, as burl_attachment_move does" do
    with_wire do |_, notes, tools|
      old = notes.create(nil, "Old")
      live = notes.create(nil, "Live")
      notes.attachments.add(old.id, "a.txt", "a".to_slice, "text/plain")
      tools.call("burl_note_archive", JSON.parse(%({"id":#{old.id}})))
      wire_run(tools, wire_recipe(%(Move attachment "a.txt" of [[Old]] to [[Live]]))).status.should eq("ran")
      notes.attachments.list(live.id).map(&.filename).should eq(["a.txt"])
    end
  end

  it "runs a recipe that only reads on a file from a newer burl, and no other" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "In", "- [ ] a")
      db.db.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}"
      newer = Burl::Database.open(db.path)
      begin
        tools = wire_tools(Burl::Notes.new(newer.db), newer)
        wire_run(tools, wire_recipe("Tasks of [[In]] as t")).status.should eq("ran")
        {false, true}.each do |preview|
          wire_run(tools, wire_recipe(%(Add text "x" to [[In]])), preview: preview).status.should eq("failed")
        end
      ensure
        newer.close
      end
    end
  end

  # A scheduled run's stops, since nobody pressed Run (note 2898).
  it "does not delete a note with an open question" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Plan", "## Which? {single}\n\n- [ ] a\n- [ ] b")
      wire_run(tools, wire_recipe("Delete [[Plan]]"), preview: true).status.should eq("failed")
    end
  end

  it "gives no text of a question, or of a note put away, in a reason" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Plan", "## Hush hush? {single}\n\n- [ ] a")
      old = notes.create(nil, "Old", "buried words")
      tools.call("burl_note_archive", JSON.parse(%({"id":#{old.id}})))
      answers = [
        wire_run(tools, wire_recipe("Delete [[Plan]]"), preview: true),
        wire_run(tools, wire_recipe(%(Add text "x" to line like "buried*" in [[Old]])), preview: true),
      ]
      answers.each do |answer|
        answer.reason.should_not contain("Hush")
        answer.reason.should_not contain("buried words")
      end
    end
  end
end

# The list security-coordinator reads (note 2955, *Security read*). A new
# writing verb does not compile without `sent`, and fails here until it is
# listed.
describe "which verbs a sent recipe has" do
  it "refuses seen.clear_all alone" do
    specs = Burl::Verbs::REGISTRY.map(&.verb_spec)
    specs.reject(&.sent).map(&.name).should eq(["seen.clear_all"])
    specs.size.should eq(67)
  end

  it "refuses Clear all, written in the recipe or in a verb note it calls" do
    with_wire do |db, notes, tools|
      notes.create(nil, "Sweep", "Verb: Sweep up\n  Doc: d\n  Clear all \"both\"", format: "recipe")
      [%(Clear all "both"), "Sweep up"].each do |step|
        leaves_no_trace(db) do
          answer = wire_run(tools, wire_recipe(step))
          answer.status.should eq("failed")
          answer.reason.should contain("Clear all")
        end
      end
    end
  end

  it "names each verb note that ran, with its changes under it" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Log")
      notes.create(nil, "Stamp it", "Verb: Stamp it\n  Doc: d\n  Add text \"stamped\" to [[Log]]", format: "recipe")
      step = wire_run(tools, wire_recipe("Stamp it"))["steps"][0]
      step["verb_note"].as_s.should eq("Stamp it")
      step["steps"][0]["changes"][0]["added"].as_a.map(&.as_s).should eq(["stamped"])
    end
  end
end

# Note 2872, decision 5: a value is only ever text.
describe "text from a note is never read as anything else" do
  {
    "a name in braces" => "{today}",
    "a link"           => "[[Secret]]",
    "a quote mark"     => %(say "hi" to "),
    "with literal"     => "x with literal",
    "a step"           => "Delete [[Secret]]",
    "a star"           => "*",
  }.each do |what, value|
    it "writes #{what} as it reads" do
      with_wire do |_, notes, tools|
        notes.create(nil, "In", "- [ ] #{value}")
        sink = notes.create(nil, "Out")
        secret = notes.create(nil, "Secret", "kept")
        answer = wire_run(tools, wire_recipe("Tasks of [[In]] as t", "First of t as one",
          %(Add text "got: {one.words}" to [[Out]])))
        answer.status.should eq("ran")
        wire_body(notes, sink.id).should eq("got: #{value}")
        wire_body(notes, secret.id).should eq("kept")
      end
    end
  end

  # A code block's text is many lines.
  it "writes many lines that hold steps as text" do
    with_wire do |_, notes, tools|
      notes.create(nil, "In", "## C\n\n```\nDelete [[Secret]]\n\"\"\"\n  Archive [[Secret]]\n```")
      sink = notes.create(nil, "Out")
      secret = notes.create(nil, "Secret", "kept")
      answer = wire_run(tools, wire_recipe(%(Find code named "C" in [[In]] as found), "First of found as block",
        %(Add text "{block.text}" to [[Out]])))
      answer.status.should eq("ran")
      wire_body(notes, sink.id).should eq("Delete [[Secret]]\n\"\"\"\n  Archive [[Secret]]")
      notes.find(secret.id).not_nil!.archived?.should be_false
    end
  end

  # `*` in a query is a wildcard only where the recipe's own text has it.
  it "matches a value inside a query's brackets as words" do
    with_wire do |_, notes, tools|
      notes.create(nil, "In", "- [ ] *")
      sink = notes.create(nil, "Out", "one\ntwo")
      answer = wire_run(tools, wire_recipe("Tasks of [[In]] as t", "First of t as one",
        %(Replace line like "{one.words}" in [[Out]] with "gone")), base: wire_base(tools, sink.id))
      answer.status.should eq("failed")
      wire_body(notes, sink.id).should eq("one\ntwo")
    end
  end
end

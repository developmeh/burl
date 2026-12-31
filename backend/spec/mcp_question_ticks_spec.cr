require "./spec_helper"
require "../src/burl/mcp"

# Note 2899 (Paul, 2026-12-22): "It can only mark them stale". No tool of
# `burl-mcp` ticks or unticks an option of a question, a filled `Other:`
# included. The person does, in burl, which these specs stand in for with
# `Notes` itself.

private OPEN_ASK = "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n- [ ] Other: ___"

private TICKED_ASK = "## Ship it? {single}\n\n- [x] Yes\n- [ ] No\n- [ ] Other: ___"

private def with_ticks(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db, recipes: true), notes
  end
end

private def tick_call(tools : Burl::MCP::Tools, name : String, args) : JSON::Any
  JSON.parse(tools.call(name, JSON.parse(args.to_json)))
end

private def body_of(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

private def ids_of(notes : Burl::Notes, id : Int64) : Array(String)
  notes.blocks.of(id).map(&.stable_id)
end

private def hash_of(tools : Burl::MCP::Tools, id : Int64) : String
  tick_call(tools, "burl_note_read", {id: id})["hash"].as_s
end

# The call is not allowed, says why, and writes no line of any note.
private def not_allowed(notes : Burl::Notes, title : String = "Ship it?", &)
  before = every_note(notes)
  error = expect_raises(Burl::MCP::Tools::ToolFailure) { yield }
  message = error.message.not_nil!
  message.should contain(title)
  message.should contain("only the person ticks")
  message.should contain("burl_question_stale")
  every_note(notes).should eq(before)
end

private def every_note(notes : Burl::Notes)
  notes.children(nil).flat_map { |root| [root] + notes.subtree(root.id, 100) }
    .map { |n| {n.title, n.format, n.body} }
end

describe "a question's ticks and burl-mcp's tools (note 2899)" do
  describe "not allowed" do
    it "set_line ticking an option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        args = {id: note.id, stable_id: ids_of(notes, note.id)[2], text: "- [x] Yes", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_line unticking an option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK)
        args = {id: note.id, stable_id: ids_of(notes, note.id)[2], text: "- [ ] Yes", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_line changing the words of a ticked option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK)
        args = {id: note.id, stable_id: ids_of(notes, note.id)[2], text: "- [x] No", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_line filling Other, with no box ticked" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        args = {id: note.id, stable_id: ids_of(notes, note.id)[4], text: "- [ ] Other: tomorrow", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_line filling a lone field" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "## When? {single}\n\n- [ ] ___")
        args = {id: note.id, stable_id: ids_of(notes, note.id)[2], text: "- [ ] tomorrow", base: hash_of(tools, note.id)}
        not_allowed(notes, "When?") { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_line marking a heading over a list that is ticked" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "## Ship it?\n\n- [x] Yes\n- [ ] No")
        args = {id: note.id, stable_id: ids_of(notes, note.id)[0], text: "## Ship it? {single}", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
      end
    end

    it "set_body with lines" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        lines = notes.blocks.of(note.id).map { |b| {stable_id: b.stable_id, text: b.text.sub("[ ] No", "[x] No")} }
        args = {id: note.id, lines: lines, base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_body", args) }
      end
    end

    it "set_body dropping an answered question" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "Top\n\n#{TICKED_ASK}")
        lines = [{stable_id: ids_of(notes, note.id)[0], text: "Top"}]
        args = {id: note.id, lines: lines, base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_body", args) }
      end
    end

    it "insert_lines adding a ticked option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        args = {id: note.id, after: ids_of(notes, note.id)[3], lines: ["- [x] Later"], base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_insert_lines", args) }
      end
    end

    it "replace_lines ticking an option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        ids = ids_of(notes, note.id)
        args = {id: note.id, from: ids[2], to: ids[3], lines: ["- [x] Yes", "- [ ] No"], base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_replace_lines", args) }
      end
    end

    it "append of a ticked question" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "Top")
        not_allowed(notes) { tick_call(tools, "burl_note_append", {id: note.id, text: TICKED_ASK}) }
      end
    end

    it "note_create with a ticked question" do
      with_ticks do |tools, notes|
        notes.create(nil, "Other", "text")
        not_allowed(notes) { tick_call(tools, "burl_note_create", {title: "Asks", body: TICKED_ASK}) }
      end
    end

    it "note_from_template of a ticked template" do
      with_ticks do |tools, notes|
        top = notes.create(nil, "Top")
        template = notes.create(nil, "Template", TICKED_ASK)
        args = {title: "Copy", parent: top.id, template: template.id}
        not_allowed(notes) { tick_call(tools, "burl_note_from_template", args) }
      end
    end

    it "note_restore of a payload with a ticked question" do
      with_ticks do |tools, notes|
        notes.create(nil, "Other", "text")
        row = {id: 900, title: "Asks", body: TICKED_ASK, format: "markdown"}
        not_allowed(notes) { tick_call(tools, "burl_note_restore", {notes: [row]}) }
      end
    end

    it "task_complete on an option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        not_allowed(notes) { tick_call(tools, "burl_task_complete", {note_id: note.id, line: 2}) }
      end
    end

    it "task_complete reopening a ticked option" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK)
        not_allowed(notes) { tick_call(tools, "burl_task_complete", {note_id: note.id, line: 2, done: false}) }
      end
    end

    # Neither takes a markdown note at all, so neither reaches an option.
    it "task_edit and task_delete, which take no markdown note" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK)
        before = every_note(notes)
        expect_raises(Burl::MCP::Tools::ToolFailure, /not "todotxt"/) do
          tick_call(tools, "burl_task_edit", {note_id: note.id, line: 2, done: true})
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /todotxt notes only/) do
          tick_call(tools, "burl_task_delete", {note_id: note.id, line: 2})
        end
        every_note(notes).should eq(before)
      end
    end

    it "set_format turning ticked plain text into an answered question" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK, format: "plain")
        not_allowed(notes) { tick_call(tools, "burl_note_set_format", {id: note.id, format: "markdown"}) }
      end
    end

    it "a recipe that adds a ticked question" do
      with_ticks do |tools, notes|
        notes.create(nil, "Log", "Top")
        recipe = "Recipe: r\n  Add text to [[Log]]:\n    \"\"\"\n" +
                 TICKED_ASK.lines.map { |l| "    #{l}" }.join('\n') + "\n    \"\"\""
        before = every_note(notes)
        expect_raises(Burl::MCP::Tools::ToolFailure, /answer a question/) do
          tools.call("burl_recipe_run", JSON.parse({recipe: recipe}.to_json))
        end
        every_note(notes).should eq(before)
      end
    end
  end

  describe "allowed as before" do
    it "asking a question" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", TICKED_ASK)
        tick_call(tools, "burl_question_ask",
          {note_id: note.id, title: "When?", kind: "single", options: ["Now", "Later"]})
        body_of(notes, note.id).should contain("## When? {single}")
      end
    end

    it "adding an option to a question nobody has answered" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        tick_call(tools, "burl_note_insert_lines",
          {id: note.id, after: ids_of(notes, note.id)[3], lines: ["- [ ] Later"], base: hash_of(tools, note.id)})
        body_of(notes, note.id).should contain("- [ ] Later")
      end
    end

    it "marking stale with question_stale and with set_line" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        heading = ids_of(notes, note.id)[0]
        tick_call(tools, "burl_question_stale", {note_id: note.id, stable_id: heading})
        body_of(notes, note.id).should start_with("## Ship it? {single stale}")
        tick_call(tools, "burl_note_set_line",
          {id: note.id, stable_id: heading, text: "## Ship it? {single}", base: hash_of(tools, note.id)})
        body_of(notes, note.id).should eq(OPEN_ASK)
      end
    end

    it "writing elsewhere in a note with an answered question" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "Top\n\n#{TICKED_ASK}")
        tick_call(tools, "burl_note_set_line",
          {id: note.id, stable_id: ids_of(notes, note.id)[0], text: "Changed", base: hash_of(tools, note.id)})
        tick_call(tools, "burl_note_append", {id: note.id, text: "After"})
        body_of(notes, note.id).should eq("Changed\n\n#{TICKED_ASK}\n\nAfter")
      end
    end

    it "moving an answered question whole, with its tick" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "#{TICKED_ASK}\n\n## Notes\n\ntext")
        blocks = notes.blocks.of(note.id)
        moved = blocks[6..] + [blocks[5]] + blocks[0..4]
        lines = moved.map { |b| {stable_id: b.stable_id, text: b.text} }
        tick_call(tools, "burl_note_set_body", {id: note.id, lines: lines, base: hash_of(tools, note.id)})
        body_of(notes, note.id).should eq("## Notes\n\ntext\n\n#{TICKED_ASK}")
      end
    end

    it "a base merge where the person ticked after the read" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", "Top\n\n#{OPEN_ASK}")
        base = hash_of(tools, note.id)
        ids = ids_of(notes, note.id)
        notes.set_body(note.id, "Top\n\n#{TICKED_ASK}")
        tick_call(tools, "burl_note_set_line", {id: note.id, stable_id: ids[0], text: "Changed", base: base})
        body_of(notes, note.id).should eq("Changed\n\n#{TICKED_ASK}")
      end
    end

    it "renaming a note an answered question links to" do
      with_ticks do |tools, notes|
        other = notes.create(nil, "Plan", "p")
        note = notes.create(nil, "Asks", "## Ship it? {single}\n\n- [x] Yes, per [[Plan]]")
        tick_call(tools, "burl_note_rename", {id: other.id, title: "Road"})
        body_of(notes, note.id).should contain("- [x] Yes, per [[Plan::")
      end
    end

    it "the person's own write, after a tool call that was not allowed" do
      with_ticks do |tools, notes|
        note = notes.create(nil, "Asks", OPEN_ASK)
        args = {id: note.id, stable_id: ids_of(notes, note.id)[2], text: "- [x] Yes", base: hash_of(tools, note.id)}
        not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
        notes.set_body(note.id, TICKED_ASK)
        body_of(notes, note.id).should eq(TICKED_ASK)
      end
    end
  end
end

# A call through the protocol, as a client sees a kept answer.
private def protocol_call(tools : Burl::MCP::Tools, name : String, args) : JSON::Any
  line = {jsonrpc: "2.0", id: 1, method: "tools/call", params: {name: name, arguments: args}}.to_json
  JSON.parse(Burl::MCP::Protocol.new(tools).handle_line(line).not_nil!)["result"]
end

# A newer burl upgrades the file under the server: it adds a table.
private def upgrade_under(db : Burl::Database) : Nil
  DB.open("sqlite3://#{URI.encode_path(db.path)}") { |other| other.exec "CREATE TABLE from_a_newer_burl (x INTEGER)" }
end

private def log_entries(db : Burl::Database) : Int64
  DB.open("sqlite3://#{URI.encode_path(db.path)}") { |raw| raw.scalar("SELECT COUNT(*) FROM write_log").as(Int64) }
end

private def with_newer(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes, db
  end
end

private def not_kept(db : Burl::Database, result : JSON::Any) : Nil
  result["isError"].as_bool.should be_true
  result["content"][0]["text"].as_s.should contain("only the person ticks")
  log_entries(db).should eq(0)
end

private def kept(db : Burl::Database, result : JSON::Any) : Nil
  result["isError"].as_bool.should be_false
  log_entries(db).should eq(1)
end

describe "a question's ticks and a write burl-mcp keeps for a newer burl" do
  it "does not keep a set_line that ticks" do
    with_newer do |tools, notes, db|
      note = notes.create(nil, "Asks", OPEN_ASK)
      args = {id: note.id, stable_id: ids_of(notes, note.id)[2], text: "- [x] Yes", base: hash_of(tools, note.id)}
      upgrade_under(db)
      not_kept(db, protocol_call(tools, "burl_note_set_line", args))
    end
  end

  it "does not keep a forced set_body that ticks" do
    with_newer do |tools, notes, db|
      note = notes.create(nil, "Asks", OPEN_ASK)
      upgrade_under(db)
      not_kept(db, protocol_call(tools, "burl_note_set_body", {id: note.id, body: TICKED_ASK, force: true}))
    end
  end

  it "does not keep an append that asks and answers" do
    with_newer do |tools, notes, db|
      note = notes.create(nil, "Asks", "Top")
      upgrade_under(db)
      not_kept(db, protocol_call(tools, "burl_note_append", {id: note.id, text: TICKED_ASK}))
    end
  end

  it "does not keep a new note that holds a ticked question" do
    with_newer do |tools, _notes, db|
      upgrade_under(db)
      not_kept(db, protocol_call(tools, "burl_note_create", {title: "Asks", body: TICKED_ASK}))
    end
  end

  it "keeps a new note that asks" do
    with_newer do |tools, _notes, db|
      upgrade_under(db)
      kept(db, protocol_call(tools, "burl_note_create", {title: "Asks", body: OPEN_ASK}))
    end
  end

  it "keeps an append below an answered question" do
    with_newer do |tools, notes, db|
      note = notes.create(nil, "Asks", TICKED_ASK)
      upgrade_under(db)
      kept(db, protocol_call(tools, "burl_note_append", {id: note.id, text: "After"}))
    end
  end

  it "keeps a base write where the person ticked after the read" do
    with_newer do |tools, notes, db|
      note = notes.create(nil, "Asks", "Top\n\n#{OPEN_ASK}")
      base = hash_of(tools, note.id)
      ids = ids_of(notes, note.id)
      notes.set_body(note.id, "Top\n\n#{TICKED_ASK}")
      upgrade_under(db)
      kept(db, protocol_call(tools, "burl_note_set_line",
        {id: note.id, stable_id: ids[0], text: "Changed", base: base}))
    end
  end
end

private def linked_ask(id : String, heading_id : String = id) : String
  "## Ship [[Plan::#{heading_id}]]? {single}\n\n- [x] Yes, per [[Plan::#{id}]]\n- [ ] No"
end

private def with_linked(&)
  with_ticks do |tools, notes|
    plan = notes.create(nil, "Plan", "p")
    other = notes.create(nil, "Other plan", "p")
    note = notes.create(nil, "Asks", linked_ask(plan.stable_id))
    yield tools, notes, note, plan, other
  end
end

describe "a link's id under a tick" do
  it "is not changed in a ticked option" do
    with_linked do |tools, notes, note, _plan, other|
      args = {id: note.id, stable_id: ids_of(notes, note.id)[2],
              text: "- [x] Yes, per [[Plan::#{other.stable_id}]]", base: hash_of(tools, note.id)}
      not_allowed(notes, "Ship") { tick_call(tools, "burl_note_set_line", args) }
    end
  end

  it "is not removed from a ticked option" do
    with_linked do |tools, notes, note, _plan, _other|
      args = {id: note.id, stable_id: ids_of(notes, note.id)[2],
              text: "- [x] Yes, per [[Plan]]", base: hash_of(tools, note.id)}
      not_allowed(notes, "Ship") { tick_call(tools, "burl_note_set_line", args) }
    end
  end

  it "is not changed in an answered question's heading" do
    with_linked do |tools, notes, note, _plan, other|
      args = {id: note.id, stable_id: ids_of(notes, note.id)[0],
              text: "## Ship [[Plan::#{other.stable_id}]]? {single}", base: hash_of(tools, note.id)}
      not_allowed(notes, "Ship") { tick_call(tools, "burl_note_set_line", args) }
    end
  end

  it "is added by a rename, in an answered question's heading" do
    with_ticks do |tools, notes|
      plan = notes.create(nil, "Plan", "p")
      note = notes.create(nil, "Asks", "## Ship [[Plan]]? {single}\n\n- [x] Yes\n- [ ] No")
      tick_call(tools, "burl_note_rename", {id: plan.id, title: "Road"})
      body_of(notes, note.id).should start_with("## Ship [[Plan::#{plan.stable_id}]]? {single}")
    end
  end

  it "is added where the link had none, a labeled one included" do
    with_ticks do |tools, notes|
      plan = notes.create(nil, "Plan", "p")
      note = notes.create(nil, "Asks", "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No")
      notes.set_body(note.id, "## Ship it? {single}\n\n- [x] Yes, per [[Plan|the plan]]\n- [ ] No")
      line = "- [x] Yes, per [[Plan::#{plan.stable_id}|the plan]]"
      tick_call(tools, "burl_note_set_line",
        {id: note.id, stable_id: ids_of(notes, note.id)[2], text: line, base: hash_of(tools, note.id)})
      body_of(notes, note.id).should contain(line)
    end
  end
end

describe "an option that starts Other: and words" do
  it "is not allowed from a plain write, with how to ask it" do
    with_ticks do |tools, notes|
      note = notes.create(nil, "Asks", "Top")
      text = "## Which? {single}\n\n- [ ] Yes\n- [ ] Other: Juniper"
      error = expect_raises(Burl::MCP::Tools::ToolFailure) do
        tick_call(tools, "burl_note_append", {id: note.id, text: text})
      end
      error.message.not_nil!.should contain("burl_question_ask with other: true")
      body_of(notes, note.id).should eq("Top")
    end
  end

  it "is not allowed from burl_question_ask, with how to ask it" do
    with_ticks do |tools, notes|
      note = notes.create(nil, "Asks", "Top")
      error = expect_raises(Burl::MCP::Tools::ToolFailure) do
        tick_call(tools, "burl_question_ask",
          {note_id: note.id, title: "Which?", kind: "single", options: ["Yes", "Other: Juniper"]})
      end
      error.message.not_nil!.should contain("ask for other instead")
    end
  end
end

# A tool reads the note while its question is open, the person ticks Yes,
# a newer burl upgrades the file, and the tool writes from its old read.
private def with_old_read(&)
  with_newer do |tools, notes, db|
    note = notes.create(nil, "Asks", "Top\n\n#{OPEN_ASK}")
    base = hash_of(tools, note.id)
    ids = ids_of(notes, note.id)
    notes.set_body(note.id, "Top\n\n#{TICKED_ASK}")
    upgrade_under(db)
    yield tools, db, note, base, ids
  end
end

describe "a kept write from a read the person has answered since" do
  {
    {"rewords the heading", 2, "## Delete the backups? {single}"},
    {"rewords another option", 5, "- [ ] Delete the backups"},
    {"removes the marker", 2, "## Ship it?"},
    {"writes a line between the heading and the options", 3, "Delete the backups first."},
  }.each do |(what, at, text)|
    it "is not kept when it #{what}" do
      with_old_read do |tools, db, note, base, ids|
        not_kept(db, protocol_call(tools, "burl_note_set_line",
          {id: note.id, stable_id: ids[at], text: text, base: base}))
      end
    end
  end
end

describe "a link id added under a tick" do
  it "is not allowed when the words name another note" do
    with_ticks do |tools, notes|
      notes.create(nil, "Plan", "p")
      other = notes.create(nil, "Other plan", "p")
      note = notes.create(nil, "Asks", "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No")
      notes.set_body(note.id, "## Ship it? {single}\n\n- [x] Yes, per [[Plan]]\n- [ ] No")
      args = {id: note.id, stable_id: ids_of(notes, note.id)[2],
              text: "- [x] Yes, per [[Plan::#{other.stable_id}]]", base: hash_of(tools, note.id)}
      not_allowed(notes) { tick_call(tools, "burl_note_set_line", args) }
    end
  end

  it "leaves a rename of a note a ticked option already links to allowed" do
    with_linked do |tools, notes, note, plan, _other|
      tick_call(tools, "burl_note_rename", {id: plan.id, title: "Road"})
      notes.find(plan.id).not_nil!.title.should eq("Road")
      body_of(notes, note.id).should contain("- [x] Yes, per [[")
    end
  end
end

describe "a restore from Deleted of an answered question" do
  it "brings it back with its tick" do
    with_ticks do |tools, notes|
      note = notes.create(nil, "Asks", TICKED_ASK)
      Burl::Deleted.trash!(notes, note.id)
      tick_call(tools, "burl_note_restore", {id: note.id})
      body_of(notes, note.id).should eq(TICKED_ASK)
    end
  end

  it "is kept for a newer burl" do
    with_newer do |tools, notes, db|
      note = notes.create(nil, "Asks", TICKED_ASK)
      Burl::Deleted.trash!(notes, note.id)
      upgrade_under(db)
      kept(db, protocol_call(tools, "burl_note_restore", {id: note.id}))
    end
  end
end

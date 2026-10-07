require "./spec_helper"
require "../src/burl/mcp"

# Plan 185 slice 1's AC: an agent can read what Paul wrote against a
# line, with the line, over the MCP (ADR-0052 decision 7).
private AUTHOR = "ann-mcp-device"

private def call_json(tools : Burl::MCP::Tools, name : String, args : String) : JSON::Any
  JSON.parse(tools.call(name, JSON.parse(args)))
end

private def with_margin(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Plan", body: "# Scope\nship the table\n## Risks\nthe goldens move")
    other = notes.create(nil, "Other", body: "plain")
    ids = notes.blocks.of(note.id).map(&.stable_id)
    yield db, notes, Burl::MCP::Tools.new(notes, db), note, other, ids
  end
end

describe "burl_annotation_list" do
  it "returns a remark with its line, heading and snapshot (the slice's AC)" do
    with_margin do |_, notes, tools, note, _, ids|
      made = notes.annotate(note.id, ids[3], "how many move?", AUTHOR)

      got = call_json(tools, "burl_annotation_list", %({"id":#{note.id}}))

      got["count"].as_i.should eq(1)
      got["truncated"].as_bool.should be_false
      got["retired_count"].as_i.should eq(0)
      row = got["annotations"][0]
      row["stable_id"].as_s.should eq(made.stable_id)
      row["note_id"].as_i64.should eq(note.id)
      row["note_title"].as_s.should eq("Plan")
      row["text"].as_s.should eq("how many move?")
      row["author"].as_s.should eq(AUTHOR)
      row["at"].as_s.should eq(made.at)
      row["line"].as_i.should eq(3)
      row["line_text"].as_s.should eq("the goldens move")
      row["line_snapshot"].as_s.should eq("the goldens move")
      row["heading"].as_s.should eq("Risks")
      row["heading_level"].as_i.should eq(2)
      row["retired_at"].raw.should be_nil
    end
  end

  # The case the snapshot exists for (Paul, 2026-10-05): once the line is
  # gone, the snapshot is all that says what the remark was about -- and
  # the "now" fields are null, not omitted.
  it "shows a retired remark with null line fields and its snapshot" do
    with_margin do |_, notes, tools, note, _, ids|
      notes.annotate(note.id, ids[1], "too vague", AUTHOR)
      notes.blocks.delete(ids[1])

      row = call_json(tools, "burl_annotation_list", %({"id":#{note.id}}))["annotations"][0]

      row["retired_at"].as_s.should_not be_empty
      row.as_h.has_key?("line").should be_true
      row["line"].raw.should be_nil
      row["line_text"].raw.should be_nil
      row["heading"].raw.should be_nil
      row["line_snapshot"].as_s.should eq("ship the table")
    end
  end

  it "shows the line as it reads now beside the snapshot as it read then" do
    with_margin do |_, notes, tools, note, _, ids|
      notes.annotate(note.id, ids[1], "which table?", AUTHOR)
      notes.blocks.set_text(ids[1], "ship the annotations table")
      row = call_json(tools, "burl_annotation_list", %({"id":#{note.id}}))["annotations"][0]
      row["line_text"].as_s.should eq("ship the annotations table")
      row["line_snapshot"].as_s.should eq("ship the table")
    end
  end

  it "lists the whole file when id is omitted, and one note when it is given" do
    with_margin do |_, notes, tools, note, other, ids|
      notes.annotate(note.id, ids[1], "on plan", AUTHOR)
      notes.annotate(other.id, notes.blocks.of(other.id)[0].stable_id, "on other", AUTHOR)

      all = call_json(tools, "burl_annotation_list", "{}")
      all["count"].as_i.should eq(2)
      all["annotations"].as_a.map { |r| r["text"].as_s }.sort.should eq(["on other", "on plan"])

      one = call_json(tools, "burl_annotation_list", %({"id":#{other.id}}))
      one["annotations"].as_a.map { |r| r["text"].as_s }.should eq(["on other"])
      # Not markdown, so no heading -- null, not omitted.
      one["annotations"][0]["heading"].raw.should be_nil
    end
  end

  it "leaves retired remarks out when asked, and still counts them" do
    with_margin do |_, notes, tools, note, _, ids|
      notes.annotate(note.id, ids[1], "live", AUTHOR)
      notes.annotate(note.id, ids[3], "orphan", AUTHOR)
      notes.blocks.delete(ids[3])

      both = call_json(tools, "burl_annotation_list", %({"id":#{note.id}}))
      both["annotations"].as_a.map { |r| r["text"].as_s }.should eq(["live", "orphan"])

      live = call_json(tools, "burl_annotation_list", %({"id":#{note.id},"include_retired":false}))
      live["count"].as_i.should eq(1)
      live["retired_count"].as_i.should eq(1)
      live["annotations"].as_a.map { |r| r["text"].as_s }.should eq(["live"])
    end
  end

  it "pages with offset and limit" do
    with_margin do |_, notes, tools, note, _, ids|
      3.times { |i| notes.annotate(note.id, ids[1], "r#{i}", AUTHOR) }
      page = call_json(tools, "burl_annotation_list", %({"id":#{note.id},"offset":1,"limit":1}))
      page["count"].as_i.should eq(3)
      page["truncated"].as_bool.should be_true
      page["annotations"].as_a.map { |r| r["text"].as_s }.should eq(["r1"])
    end
  end

  # Both arms, #558's negative half: a field that is always false would
  # pass the first assertion and tell a caller nothing.
  it "says whether the remark's note is archived" do
    with_margin do |_, notes, tools, note, _, ids|
      notes.annotate(note.id, ids[1], "x", AUTHOR)
      call_json(tools, "burl_annotation_list", "{}")["annotations"][0]["archived"].as_bool.should be_false
      Burl::Archive.archive!(notes, note.id)
      call_json(tools, "burl_annotation_list", "{}")["annotations"][0]["archived"].as_bool.should be_true
    end
  end

  it "refuses an unknown note id" do
    with_margin do |_, _, tools, _, _, _|
      expect_raises(Burl::MCP::Tools::ToolFailure, /No note with id/) do
        tools.call("burl_annotation_list", JSON.parse(%({"id":999999})))
      end
    end
  end

  # Read-only is a ruling (Paul, 2026-10-04), so it is held as a fact
  # about the registry rather than left to a description: one name in the
  # family until slice 5 is briefed, and it writes nothing.
  it "is the only annotation tool, and it does not mutate" do
    names = Burl::MCP::Tools::DEFINITIONS.map(&.name)
    names.select(&.includes?("annotation")).should eq(["burl_annotation_list"])
    Burl::MCP::Tools::MUTATING.includes?("burl_annotation_list").should be_false
    definition = Burl::MCP::Tools::DEFINITIONS.find! { |d| d.name == "burl_annotation_list" }
    definition.description.should contain("READ-ONLY")
  end

  it "writes nothing: the file's root is unchanged by a read" do
    with_margin do |db, notes, tools, note, _, ids|
      notes.annotate(note.id, ids[1], "x", AUTHOR)
      notes.blocks.delete(ids[1])
      root = db.merkle.root_hash
      changes = db.db.scalar("SELECT total_changes()").as(Int64)
      call_json(tools, "burl_annotation_list", "{}")
      db.merkle.root_hash.should eq(root)
      db.db.scalar("SELECT total_changes()").as(Int64).should eq(changes)
    end
  end

  # ADR-0052's amendment, decision 12: a removed remark is a person's act
  # of taking it back, so it is left out by default -- the opposite of a
  # retired one -- and comes back flagged when asked for.
  it "leaves a removed remark out by default, and returns it flagged when asked" do
    with_margin do |_, notes, tools, note, _, ids|
      kept = notes.annotate(note.id, ids[1], "kept", AUTHOR)
      gone = notes.annotate(note.id, ids[3], "gone", AUTHOR)
      notes.remove_annotation(gone.stable_id, "2026-10-07T02:00:00.000Z")

      plain = call_json(tools, "burl_annotation_list", %({"id":#{note.id}}))
      plain["annotations"].as_a.map(&.["text"].as_s).should eq(["kept"])
      {plain["count"].as_i, plain["removed_count"].as_i, plain["include_removed"].as_bool}
        .should eq({1, 1, false})
      plain["annotations"][0]["removed"].as_bool.should be_false

      asked = call_json(tools, "burl_annotation_list", %({"id":#{note.id},"include_removed":true}))
      rows = asked["annotations"].as_a
      rows.map(&.["stable_id"].as_s).sort.should eq([kept.stable_id, gone.stable_id].sort)
      removed = rows.find! { |r| r["stable_id"].as_s == gone.stable_id }
      {removed["removed"].as_bool, removed["removed_seq"].as_i, removed["removed_at"].as_s}
        .should eq({true, 1, "2026-10-07T02:00:00.000Z"})
      asked["removed_count"].as_i.should eq(1)
    end
  end

  it "states both defaults in its description and schema" do
    definition = Burl::MCP::Tools::DEFINITIONS.find! { |d| d.name == "burl_annotation_list" }
    definition.description.should contain("include_retired defaults to TRUE")
    definition.description.should contain("include_removed to FALSE")
    schema = JSON.parse(definition.input_schema)["properties"]
    schema["include_retired"]["description"].as_s.should end_with("default TRUE")
    schema["include_removed"]["description"].as_s.should end_with("default FALSE")
  end
end

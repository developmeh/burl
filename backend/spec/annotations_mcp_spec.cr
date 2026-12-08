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

  # Held as a fact about the registry rather than left to a description:
  # the family is a read and one add (plan 185 slice 5). Nothing edits or
  # removes a remark over the MCP until Paul rules it in, and the read
  # writes nothing.
  it "is a read, an add, a remove and a restore, and only the read does not mutate" do
    names = Burl::MCP::Tools::DEFINITIONS.map(&.name)
    names.select(&.includes?("annotation")).sort.should eq([
      "burl_annotation_add", "burl_annotation_list", "burl_annotation_remove", "burl_annotation_restore",
    ])
    Burl::MCP::Tools::MUTATING.includes?("burl_annotation_list").should be_false
    {"burl_annotation_add", "burl_annotation_remove", "burl_annotation_restore"}.each do |name|
      Burl::MCP::Tools::MUTATING.includes?(name).should be_true
    end
  end

  # SLICE MEMO: a list marks what it returned as seen, in `note_seen`,
  # outside the merkle hash. So the root never moves, the first read
  # writes only the marks, and a second read writes nothing at all.
  it "leaves the file's root unchanged, and writes nothing once its remarks are seen" do
    with_margin do |db, notes, tools, note, _, ids|
      notes.annotate(note.id, ids[1], "x", AUTHOR)
      notes.blocks.delete(ids[1])
      root = db.merkle.root_hash
      seen_rows = db.db.scalar("SELECT COUNT(*) FROM note_seen").as(Int64)
      call_json(tools, "burl_annotation_list", "{}")["marked_seen"].as_bool.should be_true
      db.merkle.root_hash.should eq(root)
      db.db.scalar("SELECT COUNT(*) FROM note_seen").as(Int64).should eq(seen_rows + 1)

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

# Plan 185 slice 5: an agent answers in the margin, under its own name.
private def with_agent_margin(as_name : String? = nil, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db, writer: Burl::Attribution.agent(as_name))
    note = notes.create(nil, "Plan", body: "# Scope\nship the table\n## Risks\nthe goldens move")
    other = notes.create(nil, "Other", body: "plain")
    ids = notes.blocks.of(note.id).map(&.stable_id)
    yield db, notes, Burl::MCP::Tools.new(notes, db), note, other, ids
  end
end

private def add_args(note_id : Int64, line : String, text : String) : String
  {"id" => note_id, "line_stable_id" => line, "text" => text}.to_json
end

private def remark_rows(db : Burl::Database) : Int64
  db.db.scalar("SELECT COUNT(*) FROM annotations").as(Int64)
end

# What a refusal must leave: no remark, and the note's hash where it was.
private def refuses_without_writing(db : Burl::Database, note_id : Int64, message : Regex, &)
  rows = remark_rows(db)
  hash = db.merkle.hash_of(note_id)
  ex = expect_raises(Burl::MCP::Tools::ToolFailure) { yield }
  ex.message.not_nil!.should match(message)
  remark_rows(db).should eq(rows)
  db.merkle.hash_of(note_id).should eq(hash)
end

describe "burl_annotation_add" do
  # The slice's AC: an agent's answer appears in the margin under Paul's
  # remark, with the agent's name on it.
  it "puts an agent's answer under a person's remark, with the agent's name" do
    with_agent_margin("burl-annmcp") do |_, notes, tools, note, _, ids|
      person = Burl::DeviceId.current
      notes.annotate(note.id, ids[3], "how many move?", person, "2026-11-16T10:00:00.000Z")
      asked = call_json(tools, "burl_annotation_list", %({"id":#{note.id}}))["annotations"][0]

      added = call_json(tools, "burl_annotation_add",
        add_args(note.id, asked["line_stable_id"].as_s, "eleven, all remark-*"))

      added["author"].as_s.should eq("burl-annmcp")
      added["line"].as_i.should eq(3)
      added["line_snapshot"].as_s.should eq("the goldens move")
      margin = call_json(tools, "burl_annotation_list", %({"id":#{note.id}}))["annotations"].as_a
      margin.map { |r| {r["author"].as_s, r["text"].as_s} }.should eq([
        {person, "how many move?"}, {"burl-annmcp", "eleven, all remark-*"},
      ])
      Burl::DeviceId.shaped?(margin[0]["author"].as_s).should be_true
      Burl::DeviceId.shaped?(margin[1]["author"].as_s).should be_false
    end
  end

  it "names an agent launched without --as for the client and the machine" do
    with_agent_margin do |_, _, tools, note, _, ids|
      added = call_json(tools, "burl_annotation_add", add_args(note.id, ids[1], "a remark"))
      added["author"].as_s.should eq("burl-mcp on #{Burl::Attribution.host}")
    end
  end

  # A handle with no writer (a library caller, or a spec) still writes as
  # an agent: never as this machine's person, which a device id would say.
  it "writes as an agent, never as the device, when the handle has no writer" do
    with_margin do |_, _, tools, note, _, ids|
      added = call_json(tools, "burl_annotation_add", add_args(note.id, ids[1], "a remark"))
      added["author"].as_s.should eq("burl-mcp on #{Burl::Attribution.host}")
      added["author"].as_s.should_not eq(Burl::DeviceId.current)
    end
  end

  it "reads a later reply on the same line after the earlier remarks" do
    with_agent_margin do |_, notes, tools, note, _, ids|
      notes.annotate(note.id, ids[1], "first", Burl::DeviceId.current)
      call_json(tools, "burl_annotation_add", add_args(note.id, ids[1], "second"))
      call_json(tools, "burl_annotation_add", add_args(note.id, ids[1], "third"))
      call_json(tools, "burl_annotation_list", %({"id":#{note.id}}))["annotations"].as_a
        .map(&.["text"].as_s).should eq(["first", "second", "third"])
    end
  end

  it "saves the file, as every write through this server does" do
    with_agent_margin do |db, _, tools, note, _, ids|
      call_json(tools, "burl_annotation_add", add_args(note.id, ids[1], "saved"))
      db.unflushed?.should be_false
    end
  end

  describe "refusals, each leaving nothing written" do
    it "refuses empty and blank text" do
      with_agent_margin do |db, _, tools, note, _, ids|
        {"", "  \n "}.each do |text|
          refuses_without_writing(db, note.id, /needs text.*Nothing was written/) do
            tools.call("burl_annotation_add", JSON.parse(add_args(note.id, ids[1], text)))
          end
        end
      end
    end

    it "refuses an unknown note" do
      with_agent_margin do |db, _, tools, note, _, ids|
        refuses_without_writing(db, note.id, /No note with id 999999/) do
          tools.call("burl_annotation_add", JSON.parse(add_args(999999_i64, ids[1], "x")))
        end
      end
    end

    it "refuses an archived note" do
      with_agent_margin do |db, notes, tools, note, _, ids|
        Burl::Archive.archive!(notes, note.id)
        refuses_without_writing(db, note.id, /is archived.*nothing was written/) do
          tools.call("burl_annotation_add", JSON.parse(add_args(note.id, ids[1], "x")))
        end
      end
    end

    it "refuses another note's line" do
      with_agent_margin do |db, notes, tools, note, other, _|
        theirs = notes.blocks.of(other.id)[0].stable_id
        refuses_without_writing(db, note.id, /is not a line of note #{note.id}/) do
          tools.call("burl_annotation_add", JSON.parse(add_args(note.id, theirs, "x")))
        end
      end
    end

    it "refuses a line that has since been deleted" do
      with_agent_margin do |db, notes, tools, note, _, ids|
        notes.blocks.delete(ids[1])
        refuses_without_writing(db, note.id, /is not a line of note/) do
          tools.call("burl_annotation_add", JSON.parse(add_args(note.id, ids[1], "x")))
        end
      end
    end

    it "refuses a file another writer holds, with the retry advice" do
      with_short_busy_timeout do
        with_agent_margin do |db, _, tools, note, _, ids|
          db.save
          other = Burl::Database.open(db.path)
          begin
            other.db.exec "BEGIN IMMEDIATE"
            refuses_without_writing(db, note.id, /Nothing changed\. Call the same tool again/) do
              tools.call("burl_annotation_add", JSON.parse(add_args(note.id, ids[1], "x")))
            end
            other.db.exec "ROLLBACK"
          ensure
            other.close
          end
        end
      end
    end
  end

  # A file a newer burl wrote: every write is refused, and the refusal is
  # not the retry advice, which would never stop being wrong for it.
  it "refuses a file holding schema this build does not know, without retry advice" do
    with_scratch_path do |path|
      seed = Burl::Database.create(path)
      note = Burl::Notes.new(seed.db).create(nil, "Plan", body: "a line")
      seed.close
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      raw.exec "CREATE TABLE annmcp_future_table (id INTEGER PRIMARY KEY)"
      raw.close

      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db, writer: Burl::Attribution.agent(nil))
        line = notes.blocks.of(note.id)[0].stable_id
        tools = Burl::MCP::Tools.new(notes, db)
        ex = expect_raises(Exception) do
          tools.call("burl_annotation_add", JSON.parse(add_args(note.id, line, "x")))
        end
        ex.message.not_nil!.should contain("annmcp_future_table")
        ex.message.not_nil!.should_not contain("Call the same tool again")
        remark_rows(db).should eq(0)
      ensure
        db.close
      end
    end
  end
end

# REVIEW 1328 item 2 (Paul, 2026-11-16): *"An agent may remove any
# remark"*. SLICE REMOVE's AC 1-3 and 5.
private PERSON_ID = "0123456789abcdef0123456789abcdef"

private def remove_args(stable_id : String) : String
  {"stable_id" => stable_id}.to_json
end

private def removed_state(db : Burl::Database, stable_id : String) : {Bool, Int64}
  db.db.query_one("SELECT removed, removed_seq FROM annotations WHERE stable_id = ?",
    stable_id, as: {Bool, Int64})
end

describe "burl_annotation_remove" do
  it "removes a person's remark, and the list leaves it out unless asked (AC 1)" do
    with_agent_margin do |db, notes, tools, note, _, ids|
      paul = notes.annotate(note.id, ids[1], "paul's remark", PERSON_ID)
      kept = notes.annotate(note.id, ids[3], "kept", PERSON_ID)
      hash = db.merkle.hash_of(note.id)

      answer = call_json(tools, "burl_annotation_remove", remove_args(paul.stable_id))
      {answer["stable_id"].as_s, answer["removed"].as_bool, answer["removed_seq"].as_i}
        .should eq({paul.stable_id, true, 1})
      answer["author"].as_s.should eq(PERSON_ID)

      call_json(tools, "burl_annotation_list", %({"id":#{note.id}}))["annotations"].as_a
        .map(&.["stable_id"].as_s).should eq([kept.stable_id])
      asked = call_json(tools, "burl_annotation_list", %({"id":#{note.id},"include_removed":true}))
      asked["annotations"].as_a.find! { |r| r["stable_id"].as_s == paul.stable_id }["removed"]
        .as_bool.should be_true
      db.merkle.hash_of(note.id).should_not eq(hash)
      db.unflushed?.should be_false
    end
  end

  it "removes an agent's remark too: there is no author check" do
    with_agent_margin("someone-else") do |_, notes, tools, note, _, ids|
      theirs = notes.annotate(note.id, ids[1], "another agent's", "burl-mcp on elsewhere")
      call_json(tools, "burl_annotation_remove", remove_args(theirs.stable_id))["removed"]
        .as_bool.should be_true
    end
  end

  # AC 2: the count stays odd, and the file is not touched at all.
  it "answers a remark already removed unchanged, and does not count again" do
    with_agent_margin do |db, notes, tools, note, _, ids|
      paul = notes.annotate(note.id, ids[1], "x", PERSON_ID)
      call_json(tools, "burl_annotation_remove", remove_args(paul.stable_id))
      hash = db.merkle.hash_of(note.id)

      again = call_json(tools, "burl_annotation_remove", remove_args(paul.stable_id))
      {again["removed"].as_bool, again["removed_seq"].as_i}.should eq({true, 1})
      removed_state(db, paul.stable_id).should eq({true, 1_i64})
      db.merkle.hash_of(note.id).should eq(hash)
    end
  end

  it "removes a retired orphan, which stays retired" do
    with_agent_margin do |db, notes, tools, note, _, ids|
      orphan = notes.annotate(note.id, ids[1], "orphan", PERSON_ID)
      notes.blocks.delete(ids[1])
      answer = call_json(tools, "burl_annotation_remove", remove_args(orphan.stable_id))
      answer["removed"].as_bool.should be_true
      answer["retired_at"].as_s?.should_not be_nil
      removed_state(db, orphan.stable_id).should eq({true, 1_i64})
    end
  end

  # AC 3, each refusal measured with nothing written.
  describe "refusals, each leaving nothing written" do
    it "refuses an unknown remark id" do
      with_agent_margin do |db, notes, tools, note, _, ids|
        notes.annotate(note.id, ids[1], "x", PERSON_ID)
        refuses_without_writing(db, note.id, /no annotation nope.*Nothing was written/) do
          tools.call("burl_annotation_remove", JSON.parse(remove_args("nope")))
        end
      end
    end

    # Refused before dispatch by the remark's note, with the same message
    # every write gets for an archived note.
    it "refuses a remark on an archived note" do
      with_agent_margin do |db, notes, tools, note, _, ids|
        paul = notes.annotate(note.id, ids[1], "x", PERSON_ID)
        Burl::Archive.archive!(notes, note.id)
        refuses_without_writing(db, note.id, /is archived.*nothing was written/) do
          tools.call("burl_annotation_remove", JSON.parse(remove_args(paul.stable_id)))
        end
        removed_state(db, paul.stable_id).should eq({false, 0_i64})
      end
    end

    it "refuses a file another writer holds, with the retry advice" do
      with_short_busy_timeout do
        with_agent_margin do |db, notes, tools, note, _, ids|
          paul = notes.annotate(note.id, ids[1], "x", PERSON_ID)
          db.save
          other = Burl::Database.open(db.path)
          begin
            other.db.exec "BEGIN IMMEDIATE"
            refuses_without_writing(db, note.id, /Nothing changed\. Call the same tool again/) do
              tools.call("burl_annotation_remove", JSON.parse(remove_args(paul.stable_id)))
            end
            other.db.exec "ROLLBACK"
          ensure
            other.close
          end
          removed_state(db, paul.stable_id).should eq({false, 0_i64})
        end
      end
    end
  end

  it "refuses a file holding schema this build does not know, without retry advice" do
    with_scratch_path do |path|
      seed = Burl::Database.create(path)
      seed_notes = Burl::Notes.new(seed.db)
      note = seed_notes.create(nil, "Plan", body: "a line")
      paul = seed_notes.annotate(note.id, seed_notes.blocks.of(note.id)[0].stable_id, "x", PERSON_ID)
      seed.close
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      raw.exec "CREATE TABLE annremove_future_table (id INTEGER PRIMARY KEY)"
      raw.close

      db = Burl::Database.open(path)
      begin
        tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db, writer: Burl::Attribution.agent(nil)), db)
        ex = expect_raises(Exception) do
          tools.call("burl_annotation_remove", JSON.parse(remove_args(paul.stable_id)))
        end
        ex.message.not_nil!.should contain("annremove_future_table")
        ex.message.not_nil!.should_not contain("Call the same tool again")
        removed_state(db, paul.stable_id).should eq({false, 0_i64})
      ensure
        db.close
      end
    end
  end

  # AC 5, offline: an agent removes on a fork while Paul replies at home
  # on the same line. After the drain both have landed, and the removal
  # took only its own remark.
  it "lands a fork's removal and a home reply on the same line, each on both copies" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        home_notes = Burl::Notes.new(home.db)
        note = home_notes.create(nil, "Alpha", body: "one\ntwo")
        line = home_notes.blocks.of(note.id)[0].stable_id
        asked = home_notes.annotate(note.id, line, "paul asks", PERSON_ID, "2026-11-16T10:00:00.000Z")
        home.save
        home.publish_copy_to(copy_path)

        copy = Burl::Database.open(copy_path)
        begin
          tools = Burl::MCP::Tools.new(Burl::Notes.new(copy.db, writer: Burl::Attribution.agent(nil)), copy)
          call_json(tools, "burl_annotation_remove", remove_args(asked.stable_id))
        ensure
          copy.save
          copy.close
        end
        home_notes.annotate(note.id, line, "paul again", PERSON_ID, "2026-11-16T10:10:00.000Z")
        home.save

        home.import_from!(copy_path).conflict_count.should eq(0)
        home_notes.annotations(note.id).map(&.text).should eq(["paul again"])
        removed_state(home, asked.stable_id).should eq({true, 1_i64})

        home.save
        copy = Burl::Database.open(copy_path)
        begin
          copy.import_from!(home.path).conflict_count.should eq(0)
          Burl::Notes.new(copy.db).annotations(note.id).map(&.text).should eq(["paul again"])
        ensure
          copy.close
        end
      end
    end
  end

  # AC 5's second half: removed by an agent on a fork, restored by Paul at
  # home after the drain. The higher removed_seq wins on both copies.
  it "follows removed_seq when one copy removes and another restores" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        home_notes = Burl::Notes.new(home.db)
        note = home_notes.create(nil, "Alpha", body: "one")
        asked = home_notes.annotate(note.id, home_notes.blocks.of(note.id)[0].stable_id, "keep me", PERSON_ID)
        home.save
        home.publish_copy_to(copy_path)

        copy = Burl::Database.open(copy_path)
        begin
          tools = Burl::MCP::Tools.new(Burl::Notes.new(copy.db, writer: Burl::Attribution.agent(nil)), copy)
          call_json(tools, "burl_annotation_remove", remove_args(asked.stable_id))
        ensure
          copy.save
          copy.close
        end
        home.import_from!(copy_path).conflict_count.should eq(0)
        removed_state(home, asked.stable_id).should eq({true, 1_i64})
        home_notes.restore_annotation(asked.stable_id)
        home.save

        copy = Burl::Database.open(copy_path)
        begin
          copy.import_from!(home.path).conflict_count.should eq(0)
          removed_state(copy, asked.stable_id).should eq({false, 2_i64})
          Burl::Notes.new(copy.db).annotations(note.id).map(&.text).should eq(["keep me"])
        ensure
          copy.close
        end
      end
    end
  end
end

# Paul, 2026-11-16, relayed by burl-coordinator: *"Yes, add restore"*.
# The undo of burl_annotation_remove, with the same refusals.
describe "burl_annotation_restore" do
  it "brings a removed remark back as the next act, and the list shows it again" do
    with_agent_margin do |db, notes, tools, note, _, ids|
      paul = notes.annotate(note.id, ids[1], "paul's remark", PERSON_ID)
      call_json(tools, "burl_annotation_remove", remove_args(paul.stable_id))
      hash = db.merkle.hash_of(note.id)

      back = call_json(tools, "burl_annotation_restore", remove_args(paul.stable_id))
      {back["removed"].as_bool, back["removed_seq"].as_i}.should eq({false, 2})
      call_json(tools, "burl_annotation_list", %({"id":#{note.id}}))["annotations"].as_a
        .map(&.["stable_id"].as_s).should eq([paul.stable_id])
      db.merkle.hash_of(note.id).should_not eq(hash)
      db.unflushed?.should be_false
    end
  end

  it "answers a remark that is not removed unchanged, and does not count" do
    with_agent_margin do |db, notes, tools, note, _, ids|
      paul = notes.annotate(note.id, ids[1], "x", PERSON_ID)
      hash = db.merkle.hash_of(note.id)
      same = call_json(tools, "burl_annotation_restore", remove_args(paul.stable_id))
      {same["removed"].as_bool, same["removed_seq"].as_i}.should eq({false, 0})
      db.merkle.hash_of(note.id).should eq(hash)
    end
  end

  describe "refusals, each leaving nothing written" do
    it "refuses an unknown remark id" do
      with_agent_margin do |db, notes, tools, note, _, ids|
        notes.annotate(note.id, ids[1], "x", PERSON_ID)
        refuses_without_writing(db, note.id, /no annotation nope.*Nothing was written/) do
          tools.call("burl_annotation_restore", JSON.parse(remove_args("nope")))
        end
      end
    end

    it "refuses a removed remark on an archived note" do
      with_agent_margin do |db, notes, tools, note, _, ids|
        paul = notes.annotate(note.id, ids[1], "x", PERSON_ID)
        notes.remove_annotation(paul.stable_id)
        Burl::Archive.archive!(notes, note.id)
        refuses_without_writing(db, note.id, /is archived.*nothing was written/) do
          tools.call("burl_annotation_restore", JSON.parse(remove_args(paul.stable_id)))
        end
        removed_state(db, paul.stable_id).should eq({true, 1_i64})
      end
    end

    it "refuses a file another writer holds, with the retry advice" do
      with_short_busy_timeout do
        with_agent_margin do |db, notes, tools, note, _, ids|
          paul = notes.annotate(note.id, ids[1], "x", PERSON_ID)
          notes.remove_annotation(paul.stable_id)
          db.save
          other = Burl::Database.open(db.path)
          begin
            other.db.exec "BEGIN IMMEDIATE"
            refuses_without_writing(db, note.id, /Nothing changed\. Call the same tool again/) do
              tools.call("burl_annotation_restore", JSON.parse(remove_args(paul.stable_id)))
            end
            other.db.exec "ROLLBACK"
          ensure
            other.close
          end
          removed_state(db, paul.stable_id).should eq({true, 1_i64})
        end
      end
    end
  end

  it "refuses a file holding schema this build does not know, without retry advice" do
    with_scratch_path do |path|
      seed = Burl::Database.create(path)
      seed_notes = Burl::Notes.new(seed.db)
      note = seed_notes.create(nil, "Plan", body: "a line")
      paul = seed_notes.annotate(note.id, seed_notes.blocks.of(note.id)[0].stable_id, "x", PERSON_ID)
      seed_notes.remove_annotation(paul.stable_id)
      seed.close
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      raw.exec "CREATE TABLE annrestore_future_table (id INTEGER PRIMARY KEY)"
      raw.close

      db = Burl::Database.open(path)
      begin
        tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db, writer: Burl::Attribution.agent(nil)), db)
        ex = expect_raises(Exception) do
          tools.call("burl_annotation_restore", JSON.parse(remove_args(paul.stable_id)))
        end
        ex.message.not_nil!.should contain("annrestore_future_table")
        ex.message.not_nil!.should_not contain("Call the same tool again")
        removed_state(db, paul.stable_id).should eq({true, 1_i64})
      ensure
        db.close
      end
    end
  end
end

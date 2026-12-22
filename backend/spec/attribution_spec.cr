require "./spec_helper"
require "../src/burl/mcp"

# Plan 411, ID1-NAMES: every body write records who made it. The rows are
# read straight off the two v32 tables, joined through the write, as the
# hover card will read them (1104's build notes: "groups by write_id").

private AGENT = Burl::Attribution::Writer.new("burl-44", "mcp", "lenovo")
private HUMAN = Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")

# Every line row with its write, as {line, author, client, host}.
private def at_rows(db : Burl::Database) : Array({String, String, String, String})
  db.db.query_all(<<-SQL, as: {String, String, String, String})
    SELECT l.line_stable_id, w.author, w.client, w.host
    FROM line_attributions l JOIN attribution_writes w USING (write_id)
    ORDER BY l.line_stable_id, l.seq
    SQL
end

private def at_counts(db : Burl::Database) : {Int64, Int64}
  {db.db.scalar("SELECT count(*) FROM attribution_writes").as(Int64),
   db.db.scalar("SELECT count(*) FROM line_attributions").as(Int64)}
end

# Every line in the file, as attribution tells versions apart.
private def at_lines(db : Burl::Database) : Set(Burl::Attribution::Line)
  db.db.query_all("SELECT stable_id, text, rich_spans FROM blocks", as: {String, String, String?}).to_set
end

private def at_ids(db : Burl::Database, note_id : Int64) : Array(String)
  Burl::Blocks.new(db.db).of(note_id).map(&.stable_id)
end

private def with_process(writer : Burl::Attribution::Writer?, &)
  saved = Burl::Attribution.process
  Burl::Attribution.process = writer
  begin
    yield
  ensure
    Burl::Attribution.process = saved
  end
end

private def at_call(tools : Burl::MCP::Tools, name : String, args : String) : JSON::Any
  JSON.parse(tools.call(name, JSON.parse(args)))
end

private def who(row : {String, String, String, String}) : {String, String, String}
  {row[1], row[2], row[3]}
end

# The rows a write must leave on a fixture seeded with no writer: one per
# line it made that was not there before, all naming `writer`.
private def expect_recorded(db : Burl::Database, before : Set(Burl::Attribution::Line),
                            writer : Burl::Attribution::Writer) : Array(String)
  wrote = (at_lines(db) - before).map(&.[0]).sort
  added = at_rows(db)
  added.map(&.[0]).sort.should eq(wrote)
  added.each { |row| who(row).should eq({writer.author, writer.client, writer.host}) }
  wrote
end

describe Burl::Attribution do
  describe "Notes' six body writers" do
    it "create records every line it writes, under the handle's writer" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db, writer: AGENT)
        note = notes.create(nil, "A", body: "one\ntwo")
        at_rows(db).map(&.[0]).sort.should eq(at_ids(db, note.id).sort)
        at_rows(db).map { |r| who(r) }.uniq.should eq([{"burl-44", "mcp", "lenovo"}])
        at_counts(db).should eq({1_i64, 2_i64})
      end
    end

    it "set_body records only the line it changed" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db, writer: nil)
        note = notes.create(nil, "A", body: "one\ntwo\nthree")
        before = at_lines(db)
        Burl::Notes.new(db.db, writer: AGENT).set_body(note.id, "one\nTWO\nthree")
        expect_recorded(db, before, AGENT).size.should eq(1)
      end
    end

    it "append_body records only the appended lines, its blank separator included" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db, writer: nil).create(nil, "A", body: "one")
        first = at_ids(db, note.id)
        before = at_lines(db)
        written = Burl::Notes.new(db.db, writer: AGENT).append_body(note.id, "two\nthree")
        recorded = expect_recorded(db, before, AGENT)
        recorded.should eq((at_ids(db, note.id) - first).sort)
        (written - recorded).should be_empty
      end
    end

    it "set_body_lines records only the line given new text" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db, writer: nil).create(nil, "A", body: "one\ntwo")
        ids = at_ids(db, note.id)
        before = at_lines(db)
        Burl::Notes.new(db.db, writer: HUMAN).set_body_lines(note.id, [{ids[0].as(String?), "one"}, {ids[1].as(String?), "TWO"}])
        expect_recorded(db, before, HUMAN).should eq([ids[1]])
      end
    end

    it "merge_body_lines records only the line given new text" do
      with_test_db do |db|
        seed = Burl::Notes.new(db.db, writer: nil)
        note = seed.create(nil, "A", body: "one\ntwo")
        base = seed.blocks.of(note.id)
        before = at_lines(db)
        Burl::Notes.new(db.db, writer: HUMAN).merge_body_lines(note.id,
          [{base[0].stable_id.as(String?), "ONE"}, {base[1].stable_id.as(String?), "two"}], base, Burl::Blocks::Side::Mine)
        expect_recorded(db, before, HUMAN).should eq([base[0].stable_id])
      end
    end

    it "merge_body records only the line given new text" do
      with_test_db do |db|
        seed = Burl::Notes.new(db.db, writer: nil)
        note = seed.create(nil, "A", body: "one\ntwo")
        base = seed.blocks.of(note.id)
        before = at_lines(db)
        Burl::Notes.new(db.db, writer: AGENT).merge_body(note.id, "one\ntwo, edited", base)
        expect_recorded(db, before, AGENT).size.should eq(1)
      end
    end

    it "keeps both rows when a line goes A to B to A, at seq 0 and seq 1" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db, writer: HUMAN)
        note = notes.create(nil, "A", body: "A")
        id = at_ids(db, note.id).first
        Burl::Notes.new(db.db, writer: AGENT).set_body_lines(note.id, [{id.as(String?), "B"}])
        notes.set_body_lines(note.id, [{id.as(String?), "A"}])
        seqs = db.db.query_all("SELECT seq FROM line_attributions WHERE line_stable_id = ? ORDER BY seq", id, as: Int64)
        seqs.should eq([0_i64, 0_i64, 1_i64])
        a = Burl::Attribution.content_hash(id, "A", nil)
        db.db.query_all("SELECT seq FROM line_attributions WHERE line_stable_id = ? AND content_hash = ? ORDER BY seq",
          id, a, as: Int64).should eq([0_i64, 1_i64])
      end
    end

    it "takes the process's writer when a handle names none, as burl-ui's bypasses do" do
      with_test_db do |db|
        with_process(HUMAN) { Burl::Notes.new(db.db).create(nil, "A", body: "one") }
        at_rows(db).map { |r| who(r) }.should eq([{"lenovo", "ui", "lenovo"}])
      end
    end

    it "records nothing when no writer is set" do
      with_test_db do |db|
        with_process(nil) do
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "A", body: "one")
          notes.set_body(note.id, "two")
        end
        at_counts(db).should eq({0_i64, 0_i64})
      end
    end

    it "gives a write's caller the same answer with or without a writer" do
      answers = [AGENT, nil].map do |writer|
        with_test_db do |db|
          notes = Burl::Notes.new(db.db, writer: writer)
          note = notes.create(nil, "A", body: "one\ntwo")
          base = notes.blocks.of(note.id)
          merged = notes.merge_body(note.id, "one\nTWO", base)
          appended = notes.append_body(note.id, "three")
          {merged.body, merged.diverged, appended.size, notes.find(note.id).not_nil!.body}
        end
      end
      answers[0].should eq(answers[1])
    end
  end

  describe "what writes no row" do
    it "a read, and a write that changes no line; a changing write is the control" do
      with_test_db do |db|
        seed = Burl::Notes.new(db.db, writer: nil)
        note = seed.create(nil, "A", body: "one\ntwo")
        notes = Burl::Notes.new(db.db, writer: AGENT)
        tools = Burl::MCP::Tools.new(notes, db)
        notes.find(note.id)
        notes.blocks.of(note.id)
        notes.search("one")
        at_call(tools, "burl_note_read", %({"id":#{note.id}}))
        at_call(tools, "burl_tree", %({}))
        notes.set_body(note.id, "one\ntwo")
        at_counts(db).should eq({0_i64, 0_i64})

        notes.set_body(note.id, "one\nTWO")
        at_counts(db).should eq({1_i64, 1_i64})
      end
    end

    it "a checkout: a restored line keeps the rows of whoever wrote its text" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db, writer: HUMAN)
        note = notes.create(nil, "A", body: "one")
        checkpoint = db.merkle.retain!("before the agent")
        Burl::Notes.new(db.db, writer: AGENT).set_body(note.id, "agent's line")
        counts = at_counts(db)
        with_process(AGENT) { Burl::Checkout.revert!(db, checkpoint) }
        at_counts(db).should eq(counts)
        line = Burl::Blocks.new(db.db).of(note.id).first
        hash = Burl::Attribution.content_hash(line.stable_id, line.text, line.rich_spans)
        db.db.query_all(<<-SQL, line.stable_id, hash, as: {String, String}).should eq([{"lenovo", "ui"}])
          SELECT w.author, w.client FROM line_attributions l JOIN attribution_writes w USING (write_id)
          WHERE l.line_stable_id = ? AND l.content_hash = ?
          SQL
      end
    end
  end

  # Every tool that changes the served file is either run here, with its
  # rows checked, or named as writing no line text. A tool added to
  # `MUTATING` and to neither fails the first example.
  describe "burl-mcp's tools" do
    no_line_text = {
      "burl_note_rename", "burl_note_move", "burl_note_set_format", "burl_note_delete",
      "burl_note_restore", "burl_note_archive", "burl_attachment_add", "burl_attachment_delete",
      "burl_shader_set", "burl_shader_delete", "burl_binding_set", "burl_binding_delete",
      # guidance_blocks, which line_attributions does not cover
      # (burl-coordinator, 2026-11-05).
      "burl_guidance_write",
      # A remark is an `annotations` row, which carries its own author
      # (plan 185 slice 5); no line of the body changes.
      "burl_annotation_add",
      # A removal is a remark's counter; no line changes (REVIEW 1328).
      "burl_annotation_remove", "burl_annotation_restore",
      # Plan 430 slice 1a: an attachment's name and its note; no line.
      "burl_attachment_rename", "burl_attachment_move",
    }
    # A delete leaves no new line, and a move keeps each line's id and
    # text, so neither changes who wrote a line.
    may_write_none = {"burl_task_delete", "burl_task_move"}

    table = "| Version | Status |\n| --- | --- |\n| v1 | open |"
    board = "## R {board: Todo, Done}\n\n- [ ] card col:Todo"
    writers = {
      "burl_note_create"   => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_note_create", %({"title":"New","body":"x\\ny"})) },
      "burl_note_set_body" => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_note_set_body", %({"id":#{id},"body":"(A) one\\ntwo\\nx thing\\nfour","force":true})) },
      "burl_note_set_line" => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) {
        # `base`, not `force`: a forced write no longer replaces a line with text (plan 284 slice 1).
        base = at_call(t, "burl_note_read", %({"id":#{id}}))["hash"].as_s
        at_call(t, "burl_note_set_line", %({"id":#{id},"stable_id":#{ids[1].to_json},"text":"TWO","base":#{base.to_json}}))
      },
      "burl_note_append"        => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_note_append", %({"id":#{id},"text":"four"})) },
      "burl_note_insert_lines"  => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_note_insert_lines", %({"id":#{id},"after":#{ids[0].to_json},"lines":["new"],"force":true})) },
      "burl_note_replace_lines" => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_note_replace_lines", %({"id":#{id},"from":#{ids[1].to_json},"to":#{ids[1].to_json},"lines":["r"],"force":true})) },
      "burl_task_complete"      => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_task_complete", %({"note_id":#{id},"line":0})) },
      "burl_task_create"        => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_task_create", %({"note_id":#{id},"text":"task two"})) },
      "burl_task_edit"          => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_task_edit", %({"note_id":#{id},"line":0,"text":"(B) edited"})) },
      "burl_task_delete"        => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_task_delete", %({"note_id":#{id},"line":2})) },
      "burl_task_move"          => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_task_move", %({"note_id":#{id},"line":2,"before_line":0})) },
      "burl_question_ask"       => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_question_ask", %({"note_id":#{id},"title":"Ship it?","kind":"single","options":["Yes","No"]})) },
      "burl_view_create"        => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_view_create", %({"tag":["+burl"]})) },
      "burl_table_set_cell"     => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) {
        read = at_call(t, "burl_table_read", %({"note_id":#{id}}))
        row = read["tables"][0]["rows"][0]["stable_id"].as_s
        at_call(t, "burl_table_set_cell", %({"note_id":#{id},"row":"#{row}","column":"Status","text":"done","base":#{read["hash"].as_s.to_json}}))
      },
      "burl_table_add_row" => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_table_add_row", %({"note_id":#{id},"table":0,"cells":["v2","open"],"force":true})) },
      "burl_board_move"    => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) {
        card = ids[2]
        base = at_call(t, "burl_note_read", %({"id":#{id}}))["hash"].as_s
        at_call(t, "burl_board_move", %({"note_id":#{id},"card":"#{card}","column":"Done","base":#{base.to_json}}))
      },
      # Plan 430 slice 1b: the +p task moves to a note made for it, where
      # its line is new, so it is recorded as the agent's. Whether a moved
      # line should keep its first author is on plan 430's backlog.
      "burl_task_move_to_note" => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) {
        to = at_call(t, "burl_note_create", %({"title":"Today","format":"todotxt","body":"Water plants"}))["id"].as_i64
        at_call(t, "burl_task_move_to_note", %({"project":"p","from":#{id},"to":#{to}}))
      },
      # Plan 430 slice 1c: the copy's lines are new lines, written by the
      # caller; the template is copied under itself.
      "burl_note_from_template" => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) {
        at_call(t, "burl_note_from_template", %({"title":"Copy","parent":#{id},"template":#{id}}))
      },
      # Plan 1303: the heading is line 0 of the question body below.
      "burl_question_stale" => ->(t : Burl::MCP::Tools, id : Int64, ids : Array(String)) { at_call(t, "burl_question_stale", %({"note_id":#{id},"stable_id":#{ids[0].to_json}})) },
    }
    question = "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No"
    bodies = {"burl_table_set_cell" => table, "burl_table_add_row" => table, "burl_board_move" => board,
              "burl_question_stale" => question, "burl_task_move_to_note" => "(A) one +p\ntwo\nx thing"}

    it "names every writing tool once, as run here or as writing no line text" do
      named = writers.keys.to_set + no_line_text.to_set
      (writers.keys.to_set & no_line_text.to_set).should be_empty
      named.should eq(Burl::MCP::Tools::MUTATING.to_set)
    end

    writers.each do |name, call|
      it "#{name} records the agent for exactly the lines it wrote" do
        with_test_db do |db|
          seed = Burl::Notes.new(db.db, writer: nil)
          format = name.starts_with?("burl_task_") ? "todotxt" : "markdown"
          note = seed.create(nil, "T", body: bodies[name]? || "(A) one\ntwo\nx thing", format: format)
          before = at_lines(db)
          tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db, writer: AGENT), db)
          call.call(tools, note.id, at_ids(db, note.id))
          wrote = expect_recorded(db, before, AGENT)
          wrote.should_not be_empty unless may_write_none.includes?(name)
        end
      end
    end
  end

  describe "a drain" do
    it "gives a line merged from both sides one import row, and a line taken whole none" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          notes = Burl::Notes.new(home.db, writer: nil)
          note = notes.create(nil, "Alpha", body: "alpha beta gamma\ntwo")
          home.save
          copy_id = home.publish_copy_to(copy_path)
          ids = at_ids(home, note.id)
          copy = Burl::Database.open(copy_path)
          begin
            blocks = Burl::Blocks.new(copy.db)
            blocks.set_text(ids[0], "alpha beta GAMMA")
            blocks.set_text(ids[1], "two, theirs")
          ensure
            copy.save
            copy.close
          end
          Burl::Blocks.new(home.db).set_text(ids[0], "ALPHA beta gamma")
          home.save
          with_process(HUMAN) { home.import_from!(copy_path) }

          Burl::Blocks.new(home.db).of(note.id).map(&.text).should eq(["ALPHA beta GAMMA", "two, theirs"])
          at_rows(home).should eq([{ids[0], "copy #{copy_id[0, 8]}", "import", Burl::Attribution.host}])
          import_id = home.db.scalar("SELECT import_id FROM imports").as(String)
          home.db.scalar("SELECT write_id FROM attribution_writes").should eq(import_id)
        end
      end
    end

    it "names the sender's alias when the sender has one" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          notes = Burl::Notes.new(home.db, writer: nil)
          note = notes.create(nil, "Alpha", body: "alpha beta gamma")
          home.save
          copy_id = home.publish_copy_to(copy_path)
          home.db.exec "INSERT INTO senders (token, alias) VALUES (?, 'Mac copy')", copy_id
          id = at_ids(home, note.id)[0]
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Blocks.new(copy.db).set_text(id, "alpha beta GAMMA")
          ensure
            copy.save
            copy.close
          end
          Burl::Blocks.new(home.db).set_text(id, "ALPHA beta gamma")
          home.save
          home.import_from!(copy_path)
          at_rows(home).map(&.[1]).should eq(["Mac copy"])
        end
      end
    end
  end

  # Arrival order is what the reader reads (Paul, 2026-11-06: "You first,
  # else last arrived"), so a copy has to keep it. Planted so the order the
  # rows arrived in and the order of their key disagree: "w-z" arrives
  # first, "w-a" last, and the key sorts "w-a" first.
  describe "arrival order" do
    plant = ->(db : Burl::Database, line : Burl::Blocks::Block) do
      hash = Burl::Attribution.content_hash(line.stable_id, line.text, line.rich_spans)
      {"w-z" => "pauls-air", "w-a" => "pauls-mbp"}.each do |write_id, machine|
        db.db.exec("INSERT INTO attribution_writes (write_id, author, client, host) VALUES (?, ?, 'ui', ?)",
          write_id, machine, machine)
        db.db.exec("INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES (?, ?, 0, ?)",
          line.stable_id, hash, write_id)
      end
      nil
    end

    it "survives a drain: the copy's last-arrived row is still last at home" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          note = Burl::Notes.new(home.db, writer: nil).create(nil, "Alpha", body: "alpha")
          home.save
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            plant.call(copy, Burl::Blocks.new(copy.db).of(note.id).first)
          ensure
            copy.save
            copy.close
          end
          home.import_from!(copy_path)
          line = Burl::Blocks.new(home.db).of(note.id).first
          Burl::Attribution.line_author(home.db, line.stable_id, line.text, line.rich_spans).not_nil!.name.should eq("pauls-mbp")
        end
      end
    end

    it "survives a fork: home's last-arrived row is still last in the copy" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          note = Burl::Notes.new(home.db, writer: nil).create(nil, "Alpha", body: "alpha")
          plant.call(home, Burl::Blocks.new(home.db).of(note.id).first)
          home.save
          Burl::Fork.write!(home, note.id, copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            line = Burl::Blocks.new(copy.db).of(note.id).first
            Burl::Attribution.line_author(copy.db, line.stable_id, line.text, line.rich_spans).not_nil!.name.should eq("pauls-mbp")
          ensure
            copy.close
          end
        end
      end
    end
  end

  describe "a conflict's resolution" do
    {% for res in %w(Theirs Edited Mine) %}
      it "{{ res.id.downcase }}: records what the resolution wrote" do
        with_test_db do |home|
          with_scratch_path do |copy_path|
            notes = Burl::Notes.new(home.db, writer: nil)
            note = notes.create(nil, "Alpha", body: "one\ntwo")
            home.save
            copy_id = home.publish_copy_to(copy_path)
            id = at_ids(home, note.id)[0]
            copy = Burl::Database.open(copy_path)
            begin
              Burl::Blocks.new(copy.db).set_text(id, "THEIRS on the train")
            ensure
              copy.save
              copy.close
            end
            Burl::Blocks.new(home.db).set_text(id, "MINE at the desk")
            home.save
            home.import_from!(copy_path).conflict_count.should eq(1)
            at_counts(home).should eq({0_i64, 0_i64})
            row = Burl::Conflicts.pending(home).first
            cli = Burl::Attribution::Writer.new("lenovo", "cli", "lenovo")
            with_process(cli) do
              Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::{{ res.id }},
                {{ res == "Edited" ? "typed by hand" : nil }})
            end
            {% if res == "Theirs" %}
              at_rows(home).should eq([{id, "copy #{copy_id[0, 8]}", "import", Burl::Attribution.host}])
            {% elsif res == "Edited" %}
              at_rows(home).should eq([{id, "lenovo", "cli", "lenovo"}])
            {% else %}
              at_counts(home).should eq({0_i64, 0_i64})
            {% end %}
          end
        end
      end
    {% end %}
  end

  describe "naming" do
    it "spells a machine by its hostname's first label, as discovery does" do
      Burl::Machine.name("lenovo.local").should eq("lenovo")
      Burl::Machine.name("lenovo").should eq("lenovo")
      Burl::Machine.name(".local").should be_nil
    end

    it "names an agent with no --as for the client and the machine" do
      Burl::Attribution.agent(nil).author.should eq("burl-mcp on #{Burl::Attribution.host}")
      Burl::Attribution.agent("burl-44").should eq(Burl::Attribution::Writer.new("burl-44", "mcp", Burl::Attribution.host, aliased: true))
    end

    it "takes --as out of burl-mcp's arguments, before or after the path" do
      Burl::Attribution.split_as(["x.burl"]).should eq({nil, ["x.burl"]})
      Burl::Attribution.split_as(["x.burl", "--as", "burl-44"]).should eq({"burl-44", ["x.burl"]})
      Burl::Attribution.split_as(["--as", "burl-44", "x.burl"]).should eq({"burl-44", ["x.burl"]})
      Burl::Attribution.split_as(["x.burl", "--as"]).should be_nil
      Burl::Attribution.split_as(["x.burl", "--as", " "]).should be_nil
    end

    # Plan 185 slice 5 (ruled 2026-11-16): a remark's author of exactly 32
    # hex characters reads as a person's device id, so an agent may not
    # take a name of that shape. Both sides of the rule: one character
    # short, one long, or one non-hex character is a name and is taken.
    it "refuses an --as name shaped like a device id, and takes one just off that shape" do
      Burl::Attribution.split_as(["x.burl", "--as", "0123456789abcdef0123456789abcdef"]).should be_nil
      Burl::Attribution.split_as(["x.burl", "--as", "0123456789ABCDEF0123456789ABCDEF"]).should be_nil
      Burl::Attribution.split_as(["x.burl", "--as", " 0123456789abcdef0123456789abcdef "]).should be_nil
      {"0123456789abcdef0123456789abcde", "0123456789abcdef0123456789abcdef0",
       "0123456789abcdef0123456789abcdeg"}.each do |name|
        Burl::Attribution.split_as(["x.burl", "--as", name]).should eq({name, ["x.burl"]})
      end
    end

    it "reads a device id as a person and an agent's name as not one" do
      Burl::DeviceId.shaped?(UUID.v7.hexstring).should be_true
      Burl::DeviceId.shaped?(Burl::Attribution.agent(nil).author).should be_false
      Burl::DeviceId.shaped?("burl-annmcp").should be_false
      Burl::DeviceId.shaped?("").should be_false
    end
  end

  # Epic RECIPES 2. Predicted: a scheduled run's line, and the todo.txt line
  # it ticks and the next one, are the recipe's, unsigned; what the person
  # writes after it is theirs again. A run by hand is theirs too.
  it "records a scheduled recipe's writes as the recipe's" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db, writer: HUMAN)
      seed = Burl::Notes.new(db.db, writer: nil)
      seed.create(nil, "Chores", format: "todotxt", body: "[[Tidy]] due:2099-01-05 rec:1d")
      inbox = seed.create(nil, "Inbox", format: "todotxt", body: "").id
      recipe = seed.create(nil, "Tidy", body: "Recipe: r\n  Schedule: every day at 07:00\n  Add text \"swept\" to [[Inbox]]", format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      before = at_lines(db)
      Burl::Recipe::TodoSchedule.run_all!(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 0), "device-a").map(&.outcome).should eq ["ran"]
      notes.find(inbox).not_nil!.body.should contain "swept"
      expect_recorded(db, before, Burl::Attribution.recipe("Tidy"))
      db.db.query_one("SELECT count(*) FROM attribution_writes WHERE author = 'recipe Tidy' AND signature IS NOT NULL", as: Int64).should eq 0
      notes.writer.should eq HUMAN
    end
  end
end

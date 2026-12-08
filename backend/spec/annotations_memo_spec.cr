require "./spec_helper"
require "../src/burl/mcp"

# Plan 185, SLICE MEMO: a note read over the MCP says how many remarks
# and questions it holds, and how many are new to this session. The
# mechanics are burl-coordinator's rulings of 2026-11-16, recorded in
# note 1331.
private PERSON  = "0123456789abcdef0123456789abcdef"
private SESSION = "11111111-2222-3333-4444-555555555555"

private QUESTIONS = "# Plan\n\n## Which colour? {single}\n\n- [ ] red\n- [x] blue\n\n" \
                    "## Ship it? {single}\n\n- [ ] yes\n- [ ] no"

private def memo_json(tools : Burl::MCP::Tools, name : String, args : String) : JSON::Any
  JSON.parse(tools.call(name, JSON.parse(args)))
end

# A Tools whose reader is the Claude session `session`. The reader is
# fixed at first use, so each Tools built here reads as its own session.
private def session_tools(notes : Burl::Notes, db : Burl::Database, session : String) : Burl::MCP::Tools
  tools = Burl::MCP::Tools.new(notes, db)
  previous = ENV["CLAUDE_CODE_SESSION_ID"]?
  ENV["CLAUDE_CODE_SESSION_ID"] = session
  begin
    # A read of any note computes its memo, which fixes the reader. It
    # marks nothing.
    any = notes.all.first? || raise "session_tools needs a note to read"
    memo_json(tools, "burl_note_read", %({"id":#{any.id}}))
  ensure
    previous ? (ENV["CLAUDE_CODE_SESSION_ID"] = previous) : ENV.delete("CLAUDE_CODE_SESSION_ID")
  end
  tools
end

private def memo_of(tools : Burl::MCP::Tools, note_id : Int64) : JSON::Any?
  memo_json(tools, "burl_note_read", %({"id":#{note_id}}))["memo"]?
end

private def counts(memo : JSON::Any?) : {Int32, Int32, Int32, Int32}?
  memo.try { |m| {m["remarks"].as_i, m["new_remarks"].as_i, m["open_questions"].as_i, m["new_answers"].as_i} }
end

private def with_memo_db(body : String = "one\ntwo\nthree", &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db, writer: Burl::Attribution.agent(nil))
    note = notes.create(nil, "Plan", body: body)
    yield db, notes, note, notes.blocks.of(note.id).map(&.stable_id)
  end
end

private def changes(db : Burl::Database) : Int64
  db.db.scalar("SELECT total_changes()").as(Int64)
end

describe "burl_note_read's memo (SLICE MEMO)" do
  # AC 1.
  it "counts remarks new to this session until a list shows them, and a later one" do
    with_memo_db do |db, notes, note, ids|
      tools = session_tools(notes, db, SESSION)
      notes.annotate(note.id, ids[0], "first", PERSON)
      notes.annotate(note.id, ids[1], "second", PERSON)
      counts(memo_of(tools, note.id)).should eq({2, 2, 0, 0})

      memo_json(tools, "burl_annotation_list", %({"id":#{note.id}}))["marked_seen"].as_bool.should be_true
      counts(memo_of(tools, note.id)).should eq({2, 0, 0, 0})

      notes.annotate(note.id, ids[2], "third", PERSON)
      counts(memo_of(tools, note.id)).should eq({3, 1, 0, 0})
    end
  end

  # AC 2.
  it "keeps marks per session: a second session still sees every remark as new" do
    with_memo_db do |db, notes, note, ids|
      first = session_tools(notes, db, SESSION)
      3.times { |i| notes.annotate(note.id, ids[i], "r#{i}", PERSON) }
      memo_json(first, "burl_annotation_list", %({"id":#{note.id}}))
      counts(memo_of(first, note.id)).should eq({3, 0, 0, 0})

      second = session_tools(notes, db, "another-session")
      counts(memo_of(second, note.id)).should eq({3, 3, 0, 0})
    end
  end

  it "marks only the page a list returned" do
    with_memo_db do |db, notes, note, ids|
      tools = session_tools(notes, db, SESSION)
      3.times { |i| notes.annotate(note.id, ids[i], "r#{i}", PERSON) }
      memo_json(tools, "burl_annotation_list", %({"id":#{note.id},"limit":2}))
      counts(memo_of(tools, note.id)).should eq({3, 1, 0, 0})
    end
  end

  it "does not count an agent's own reply as new to it" do
    with_memo_db do |db, notes, note, ids|
      tools = session_tools(notes, db, SESSION)
      memo_json(tools, "burl_annotation_add", {"id" => note.id, "line_stable_id" => ids[0], "text" => "mine"}.to_json)
      counts(memo_of(tools, note.id)).should eq({1, 0, 0, 0})
    end
  end

  it "leaves a removed remark out of both counts" do
    with_memo_db do |db, notes, note, ids|
      tools = session_tools(notes, db, SESSION)
      kept = notes.annotate(note.id, ids[0], "kept", PERSON)
      gone = notes.annotate(note.id, ids[1], "gone", PERSON)
      memo_json(tools, "burl_annotation_remove", {"stable_id" => gone.stable_id}.to_json)
      counts(memo_of(tools, note.id)).should eq({1, 1, 0, 0})
      kept.stable_id.should_not be_empty
    end
  end

  # AC 3.
  it "counts open questions, and answers new to this session until it reads them" do
    with_memo_db(QUESTIONS) do |db, notes, note, _|
      tools = session_tools(notes, db, SESSION)
      counts(memo_of(tools, note.id)).should eq({0, 0, 1, 1})

      memo_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))["marked_seen"].as_bool.should be_true
      counts(memo_of(tools, note.id)).should eq({0, 0, 1, 0})

      # A changed answer is new again.
      changed = note.body.sub("- [ ] red\n- [x] blue", "- [x] red\n- [ ] blue")
      notes.set_body(note.id, changed)
      counts(memo_of(tools, note.id)).should eq({0, 0, 1, 1})

      # Answering the open question: one fewer open, one more new.
      memo_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))
      answered = notes.find(note.id).not_nil!.body.sub("- [ ] yes", "- [x] yes")
      notes.set_body(note.id, answered)
      counts(memo_of(tools, note.id)).should eq({0, 0, 0, 1})
    end
  end

  # Plan 1303's Stale state, as master's reader gives it (coordinator,
  # ruling 2): a question closed as stale is neither open nor a new
  # answer, and a stale heading with a tick reads Answered, so its answer
  # counts as one. Predicted {0, 0, 0, 2}, then {0, 0, 1, 0} reopened
  # (and {0, 0, 0, 0} between, which was wrong: no memo at all).
  it "counts a stale question as neither open nor a new answer, and a ticked one as answered" do
    body = "# Plan\n\n## Which colour? {single}\n\n- [ ] red\n- [x] blue\n\n" \
           "## Ship it? {single stale}\n\n- [ ] yes\n- [ ] no\n\n" \
           "## Merge it? {single stale}\n\n- [x] yes\n- [ ] no"
    with_memo_db(body) do |db, notes, note, _|
      # The fixture fired: one Stale, and the ticked stale heading Answered.
      read = BurlMd.questions(note.body)
      read.map { |q| {q.title, q.state, q.stale_marked?} }.should eq([
        {"Which colour?", BurlMd::State::Answered, false},
        {"Ship it?", BurlMd::State::Stale, true},
        {"Merge it?", BurlMd::State::Answered, true},
      ])

      tools = session_tools(notes, db, SESSION)
      counts(memo_of(tools, note.id)).should eq({0, 0, 0, 2})
      memo_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))["marked_seen"].as_bool.should be_true
      # Nothing left to report, so no memo (all four counts 0).
      memo_of(tools, note.id).should be_nil

      # The control: reopened, the same question is open.
      notes.set_body(note.id, notes.find(note.id).not_nil!.body.sub("## Ship it? {single stale}", "## Ship it? {single}"))
      counts(memo_of(tools, note.id)).should eq({0, 0, 1, 0})
    end
  end

  it "counts no question in a note that is not markdown" do
    with_memo_db do |db, notes, _, _|
      tools = session_tools(notes, db, SESSION)
      plain = notes.create(nil, "Plain", body: "## Which colour? {single}\n\n- [x] blue", format: "plain")
      memo_of(tools, plain.id).should be_nil
    end
  end

  # AC 4: the marks are not merged by a drain, and a drained remark has
  # none, so it is new however old its `at` is.
  it "counts a remark that arrives by a drain as new, whatever its at" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db, writer: Burl::Attribution.agent(nil))
        note = notes.create(nil, "Alpha", body: "one\ntwo")
        line = notes.blocks.of(note.id)[0].stable_id
        notes.annotate(note.id, line, "home's", PERSON, "2026-11-16T10:00:00.000Z")
        home.save
        home.publish_copy_to(copy_path)

        tools = session_tools(notes, home, SESSION)
        memo_json(tools, "burl_annotation_list", %({"id":#{note.id}}))
        counts(memo_of(tools, note.id)).should eq({1, 0, 0, 0})

        copy = Burl::Database.open(copy_path)
        begin
          copy_notes = Burl::Notes.new(copy.db)
          copy_notes.annotate(copy_notes.resolve_stable_id(note.stable_id).not_nil!, line,
            "from the fork, stamped long ago", PERSON, "2020-01-01T00:00:00.000Z")
        ensure
          copy.save
          copy.close
        end
        home.import_from!(copy_path).conflict_count.should eq(0)
        counts(memo_of(tools, note.id)).should eq({2, 1, 0, 0})
      end
    end
  end

  # AC 5.
  it "adds nothing to a note with nothing to report" do
    with_memo_db do |db, notes, note, _|
      tools = session_tools(notes, db, SESSION)
      read = memo_json(tools, "burl_note_read", %({"id":#{note.id}}))
      read.as_h.has_key?("memo").should be_false
    end
  end

  it "still reports the count once every remark is seen" do
    with_memo_db do |db, notes, note, ids|
      tools = session_tools(notes, db, SESSION)
      notes.annotate(note.id, ids[0], "seen", PERSON)
      memo_json(tools, "burl_annotation_list", %({"id":#{note.id}}))
      counts(memo_of(tools, note.id)).should eq({1, 0, 0, 0})
    end
  end

  it "rides on a first page only" do
    with_memo_db((1..30).map { |i| "line #{i}" }.join("\n")) do |db, notes, note, ids|
      tools = session_tools(notes, db, SESSION)
      notes.annotate(note.id, ids[0], "r", PERSON)
      first = memo_json(tools, "burl_note_read", %({"id":#{note.id},"limit":5}))
      first["memo"]?.should_not be_nil
      later = memo_json(tools, "burl_note_read", %({"id":#{note.id},"limit":5,"after":#{first["next"].to_json}}))
      later.as_h.has_key?("memo").should be_false
    end
  end
end

# The coordinator's tightening: a mark writes only when it changes.
describe "SLICE MEMO's marks" do
  it "write nothing when a seen note's remarks and answers are read again" do
    with_memo_db(QUESTIONS) do |db, notes, note, ids|
      tools = session_tools(notes, db, SESSION)
      notes.annotate(note.id, ids[0], "r", PERSON)

      # The control: the first reads do write.
      before = changes(db)
      memo_json(tools, "burl_annotation_list", %({"id":#{note.id}}))
      memo_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))
      changes(db).should be > before

      root = db.merkle.root_hash
      before = changes(db)
      # Commits as well as row changes: an upsert that changes nothing
      # still opens a transaction and commits it, and a save follows
      # (measured: a mark that wrote every time passed on rows alone).
      commits = db.commits
      memo_json(tools, "burl_annotation_list", %({"id":#{note.id}}))
      memo_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))
      memo_of(tools, note.id)
      changes(db).should eq(before)
      db.commits.should eq(commits)
      db.merkle.root_hash.should eq(root)
    end
  end

  it "are skipped on a held file, and the list and answers still come back" do
    with_short_busy_timeout do
      with_memo_db(QUESTIONS) do |db, notes, note, ids|
        tools = session_tools(notes, db, SESSION)
        notes.annotate(note.id, ids[0], "r", PERSON)
        db.save
        other = Burl::Database.open(db.path)
        begin
          other.db.exec "BEGIN IMMEDIATE"
          list = memo_json(tools, "burl_annotation_list", %({"id":#{note.id}}))
          {list["marked_seen"].as_bool, list["count"].as_i}.should eq({false, 1})
          answers = memo_json(tools, "burl_question_answers", %({"note_id":#{note.id}}))
          {answers["marked_seen"].as_bool, answers["count"].as_i}.should eq({false, 2})
          other.db.exec "ROLLBACK"
        ensure
          other.close
        end
        counts(memo_of(tools, note.id)).should eq({1, 1, 1, 1})
      end
    end
  end

  it "are skipped on a file a newer burl wrote, and the list still comes back" do
    with_scratch_path do |path|
      seed = Burl::Database.create(path)
      seed_notes = Burl::Notes.new(seed.db)
      note = seed_notes.create(nil, "Plan", body: "a line")
      seed_notes.annotate(note.id, seed_notes.blocks.of(note.id)[0].stable_id, "r", PERSON)
      seed.close
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      raw.exec "CREATE TABLE memo_future_table (id INTEGER PRIMARY KEY)"
      raw.close

      db = Burl::Database.open(path)
      begin
        tools = session_tools(Burl::Notes.new(db.db), db, SESSION)
        list = memo_json(tools, "burl_annotation_list", %({"id":#{note.id}}))
        {list["marked_seen"].as_bool, list["count"].as_i}.should eq({false, 1})
        db.db.scalar("SELECT COUNT(*) FROM note_seen").as(Int64).should eq(0)
      ensure
        db.close
      end
    end
  end
end

# Ruling 1: a reader key can never be a device id, and `Seen` -- the
# bold tree and the bell's changed count -- never reads a reader's rows.
describe "a reader key" do
  it "is the session, or else the agent, and is never shaped like a device id" do
    Burl::SeenMarks.reader("burl-mcp on lenovo", SESSION).should eq("session:#{SESSION}")
    Burl::SeenMarks.reader("burl-mcp on lenovo", nil).should eq("agent:burl-mcp on lenovo")
    Burl::SeenMarks.reader("burl-mcp on lenovo", "  ").should eq("agent:burl-mcp on lenovo")
    # A session id or author shaped like a device id still makes a key
    # that is not one.
    key = Burl::SeenMarks.reader("x", PERSON)
    Burl::SeenMarks.reader?(key).should be_true
    Burl::DeviceId.shaped?(key).should be_false
  end

  it "is refused as a reader unless it is one, and refused as a device when it is one" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      {PERSON, "device-a", "burl-mcp on lenovo"}.each do |bad|
        expect_raises(ArgumentError, /is not a reader key/) { Burl::SeenMarks.new(db.db, bad) }
      end
      {"session:#{SESSION}", "agent:x"}.each do |reader|
        expect_raises(ArgumentError, /is a reader key, not a device id/) { Burl::Seen.new(db.db, notes, reader) }
      end
      # The control: a device id and a spec's device pass.
      Burl::Seen.new(db.db, notes, PERSON)
      Burl::Seen.new(db.db, notes, "device-a")
    end
  end

  it "leaves Seen's clock, its bold set and a note's changes untouched by its marks" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N", body: "one\ntwo")
      seen = Burl::Seen.new(db.db, notes, PERSON)
      seen.enable!
      notes.set_body(note.id, "one\ntwo\nthree")
      clock = seen.clock
      bold = seen.unseen_ids
      changed = seen.changes(note.id)
      bold.should eq([note.id])

      # The worst case: a reader mark keyed by the note's own stable id,
      # beside an ordinary remark mark.
      marks = Burl::SeenMarks.new(db.db, "session:#{SESSION}")
      marks.mark!([{note.stable_id, Bytes[1, 2, 3]}, {"remark-id", Burl::SeenMarks::REMARK}]).wrote.should be_true
      db.db.scalar("SELECT COUNT(*) FROM note_seen WHERE device = ?", "session:#{SESSION}").as(Int64).should eq(2)

      seen.clock.should eq(clock)
      seen.unseen_ids.should eq(bold)
      seen.changes(note.id).should eq(changed)
    end
  end
end

# The rescue in `SeenMarks#mark!` reports only refusals. A plain SQL
# error still raises, because a wider rescue once hid one.
describe "SeenMarks.refusal?" do
  it "is true for a refused write and false for a plain SQL error" do
    Burl::SeenMarks.refusal?(Burl::NewerFileRefused.new).should be_true
    Burl::SeenMarks.refusal?(Burl::HeldElsewhereRefused.new).should be_true
    with_test_db do |db|
      plain = expect_raises(SQLite3::Exception, /NOT NULL/) do
        db.db.exec "INSERT INTO note_seen (note_stable_id, device, seen_hash) VALUES ('n', 'agent:x', NULL)"
      end
      Burl::SeenMarks.refusal?(plain).should be_false
    end
  end

  # burl-support F1: "could not write here" by result code is a refusal.
  it "is true for a write refused as read-only (SQLITE_READONLY)" do
    with_scratch_path do |path|
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        raw.exec "PRAGMA query_only = 1"
        readonly = expect_raises(SQLite3::Exception) { raw.exec "CREATE TABLE t (id INTEGER)" }
        (readonly.code.to_i & 0xff).should eq(8)
        Burl::SeenMarks.refusal?(readonly).should be_true
      ensure
        # The refused statement raises again as it is finalised.
        begin
          raw.close
        rescue SQLite3::Exception
        end
      end
    end
  end
end

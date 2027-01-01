require "./spec_helper"
require "../src/burl/phone_conflicts"
require "../src/burl/phone_views"

# Plan note 3067, PHONE-KEPT-ANSWER: a phone still on 1.85 that fetched a
# notebook from a newer home kept a tapped answer in the copy's write log
# and nothing ever added it. The updated engine sets such entries aside
# beside the copy, shows each on the conflicts sheet, and writes one only
# on a tap. Helpers are prefixed `pka_`, since every backend spec shares one
# binary.

private PKA_BODY = <<-MD
  ## Ship it? {single}

  - [ ] Yes
  - [ ] No

  ## Which days? {multi}

  - [ ] Monday
  - [ ] Friday
  - [ ] Other: ___
  MD

private def pka_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
  previous_process = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      Burl::Attribution.process = previous_process
    end
  end
end

# A home with note "Review", and a phone copy of it at `path`, closed, its
# baseline recorded as a pull records it.
private record PkaCopy, home : Burl::Database, note : Int64, sid : String, path : String,
  lines : Array({String?, String}) do
  # The note's lines with line `row` reading `text`: what a tap on 1.85 kept.
  def with(row : Int32, text : String) : Array({String?, String})
    changed = lines.dup
    changed[row] = {changed[row][0], text}
    changed
  end

  def keep(change : Array({String?, String}), kind : String = "save", raw : String? = nil) : Nil
    DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
      db.exec "INSERT INTO write_log (at, note, kind, base, change, writer) VALUES (?, ?, ?, ?, ?, '1.85.0')",
        "2026-12-20T10:00:00.000Z", sid, kind, Burl::WriteLog::UNKNOWN_BASE, raw || change.to_json
    end
  end

  def logged : Int64
    DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |db| db.scalar("SELECT count(*) FROM write_log").as(Int64) }
  end
end

private def pka_copy(&)
  pka_env do |app|
    with_test_db do |home|
      note = Burl::Notes.new(home.db).create(nil, "Review", body: PKA_BODY)
      home.save
      path = File.join(app, "phone.burl")
      home.publish_copy_to(path)
      Burl::PhoneEngine.confirm!(path, Burl::PhoneEngine.last_write(path))
      lines = Burl::Blocks.new(home.db).of(note.id).map { |b| {b.stable_id.as(String?), b.text} }
      yield PkaCopy.new(home, note.id, note.stable_id, path, lines)
    end
  end
end

# The copy, open and published as the app has it.
private def pka_open(copy : PkaCopy, &)
  with_scratch_path(".pages") do |pages|
    engine = Burl::PhoneEngine.open(copy.path, "SM-S921U")
    begin
      engine.publish(pages)
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", copy.sid, as: Int64)
      yield engine, id
    ensure
      engine.close unless engine.closed?
    end
  end
end

# The kept lines on the sheet: {row, what the note reads, what was kept, the question}.
private def pka_owed(engine : Burl::PhoneEngine, id : Int64) : Array({Int32, String, String, String?})
  engine.conflicts(id).flat_map do |line|
    line.versions.map { |v| {line.row, line.mine, v.text, v.about} }
  end
end

# What the dialog counts and quotes.
private def pka_said(engine : Burl::PhoneEngine) : {Int32, Array(String)}
  said = engine.kept_untold
  {said[0], said[1]}
end

private def pka_take(engine : Burl::PhoneEngine, id : Int64, row : Int32, version : Int32 = 1) : String
  line = engine.conflicts(id).find! { |c| c.row == row }
  engine.answer_conflict(id, line.line, version)
end

# `#write_answer` handed an edit made against a line the note no longer has.
class Burl::PhoneEngine
  def pka_stale_edit(note_id : Int64) : String
    write_answer(note_id, 0, 0, nil, nil) { [BurlMd::Edit.new(2, "- [ ] Maybe", "- [x] Maybe")] }
  end
end

describe "an answer a 1.85 phone kept in its copy's write log" do
  it "refuses an edit made against a line the note no longer has" do
    pka_copy do |copy|
      pka_open(copy) do |engine, id|
        expect_raises(Burl::PhoneEngine::Refused, /The note changed before your answer was saved\./) { engine.pka_stale_edit(id) }
        engine.lines(id)[2][1].should eq("- [ ] Yes")
      end
    end
  end

  it "keeps a tap on a newer file with the lines it read as its base" do
    pka_copy do |copy|
      pka_open(copy) do |engine, id|
        other = "sqlite3://#{URI.encode_path(File.expand_path(copy.path))}"
        DB.open(other) { |db| db.exec "CREATE TABLE from_a_newer_burl (x INTEGER)" }
        expect_raises(Burl::KeptInLog) { engine.answer(id, 0, 0) }
        base = DB.open(other) { |db| db.query_one("SELECT base FROM write_log", as: String) }
        base.should eq(Burl::WriteLog.base_of(Burl::Blocks.new(copy.home.db).of(copy.note)))
      end
    end
  end

  it "is set aside at open and shown, and nothing is written until a tap" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      pka_open(copy) do |engine, id|
        copy.logged.should eq(0)
        pka_owed(engine, id).should eq([{2, "- [ ] Yes", "- [x] Yes", "Ship it?"}])
        engine.conflicts(id)[0].versions[0].origin.should eq("kept")
        engine.conflict_counts.should eq({id => 1})
        engine.lines(id)[2][1].should eq("- [ ] Yes")
        Burl::PhoneEngine.pending_at(copy.path).should eq(0)
        pka_said(engine).should eq({1, [] of String})
        pka_said(engine).should eq({0, [] of String})
      end
    end
  end

  it "is written once by the tap that takes it, and is not offered again" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      pka_open(copy) do |engine, id|
        line = engine.conflicts(id)[0].line
        engine.answer_conflict(id, line, 1)
        engine.lines(id)[2][1].should eq("- [x] Yes")
        engine.conflicts(id).should be_empty
        Burl::PhoneEngine.pending_at(copy.path).should eq(1)
        expect_raises(Burl::PhoneEngine::Refused) { engine.answer_conflict(id, line, 1) }
      end
      pka_open(copy) do |engine, id|
        engine.conflicts(id).should be_empty
        Burl::PhoneEngine.pending_at(copy.path).should eq(1)
      end
    end
  end

  it "leaves the note as it is when that is what is chosen" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      pka_open(copy) do |engine, id|
        pka_take(engine, id, 2, 0)
        engine.conflicts(id).should be_empty
        engine.lines(id)[2][1].should eq("- [ ] Yes")
        Burl::PhoneEngine.pending_at(copy.path).should eq(0)
      end
    end
  end

  it "keeps only the latest tap of a single question, and every tap of a multi" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      copy.keep(copy.with(7, "- [x] Monday"))
      copy.keep(copy.with(3, "- [x] No"))
      copy.keep(copy.with(8, "- [x] Friday"))
      pka_open(copy) do |engine, id|
        pka_owed(engine, id).map(&.[2]).should eq(["- [x] No", "- [x] Monday", "- [x] Friday"])
        pka_take(engine, id, 3)
        pka_take(engine, id, 7)
        pka_take(engine, id, 8)
        engine.lines(id).map(&.[1]).select(&.starts_with?("- [x]")).should eq(["- [x] No", "- [x] Monday", "- [x] Friday"])
      end
    end
  end

  it "writes a typed Other answer" do
    pka_copy do |copy|
      copy.keep(copy.with(9, "- [x] Other: Sunday"))
      pka_open(copy) do |engine, id|
        pka_owed(engine, id).map(&.[2]).should eq(["- [x] Other: Sunday"])
        pka_take(engine, id, 9)
        engine.lines(id)[9][1].should eq("- [x] Other: Sunday")
      end
    end
  end

  it "counts and words an entry that is more than answers, and never offers it" do
    pka_copy do |copy|
      copy.keep(copy.lines + [{nil.as(String?), "a new line"}])
      copy.keep(copy.with(0, "## Ship it today? {single}"))
      copy.keep([] of {String?, String}, kind: "delete", raw: "{}")
      copy.keep([] of {String?, String}, raw: "not json")
      pka_open(copy) do |engine, id|
        engine.conflicts(id).should be_empty
        answers, words = engine.kept_untold
        answers.should eq(0)
        words.size.should eq(4)
        words[0].should contain("a new line")
        words[3].should contain("not json")
      end
      copy.logged.should eq(0)
      Burl::PhoneEngine.kept_at(copy.path).size.should eq(4)
    end
  end

  it "refuses a tap when the option changed since, and keeps it" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      pka_open(copy) do |engine, id|
        notes = Burl::Notes.new(engine.db.db)
        changed = notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text} }
        changed[2] = {changed[2][0], "- [ ] Yes, on Monday"}
        notes.set_body_lines(id, changed)
        expect_raises(Burl::PhoneEngine::Refused, /The note changed before your answer was saved\./) { pka_take(engine, id, 2) }
        engine.lines(id)[2][1].should eq("- [ ] Yes, on Monday")
        engine.conflicts(id).size.should eq(1)
      end
    end
  end

  it "refuses a tap on a question closed since, and keeps it" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      pka_open(copy) do |engine, id|
        notes = Burl::Notes.new(engine.db.db)
        changed = notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text} }
        changed[0] = {changed[0][0], "## Ship it? {single stale}"}
        notes.set_body_lines(id, changed)
        expect_raises(Burl::PhoneEngine::Refused, /closed/) { pka_take(engine, id, 2) }
        engine.conflicts(id).size.should eq(1)
      end
    end
  end

  it "starts a fetched file with an empty write log" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      Burl::PhoneEngine.empty_log!(copy.path)
      copy.logged.should eq(0)
      File.exists?("#{copy.path}-wal").should be_false
    end
  end

  it "keeps the old copy's entries across a pull into the same path, and none the fetched file brought" do
    pka_copy do |copy|
      fresh = "#{copy.path}.pulling"
      copy.home.publish_copy_to(fresh)
      PkaCopy.new(copy.home, copy.note, copy.sid, fresh, copy.lines).keep(copy.with(3, "- [x] No"))
      copy.keep(copy.with(2, "- [x] Yes"))
      Burl::PhoneEngine.replace!(fresh, copy.path)
      copy.logged.should eq(0)
      pka_open(copy) do |engine, id|
        pka_owed(engine, id).map(&.[2]).should eq(["- [x] Yes"])
      end
    end
  end

  it "loses nothing when stopped after the entry is set aside, or before its row is deleted" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      Burl::PhoneEngine.put_aside_closed(copy.path)
      # Stopped before the delete: the same row is read again.
      copy.keep(copy.with(2, "- [x] Yes"))
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(copy.path))}") { |db| db.exec "UPDATE write_log SET seq = 1" }
      Burl::PhoneEngine.put_aside_closed(copy.path)
      Burl::PhoneEngine.kept_at(copy.path).size.should eq(1)
      # Stopped after the old copy was deleted and before the new one took its place.
      File.delete(copy.path)
      Burl::PhoneEngine.kept_at(copy.path).size.should eq(1)
    end
  end

  it "keeps the later of two taps on a {single} question when stopped before the rows are deleted" do
    pka_copy do |copy|
      2.times do
        copy.keep(copy.with(2, "- [x] Yes"))
        copy.keep(copy.with(3, "- [x] No"))
        Burl::PhoneEngine.put_aside_closed(copy.path)
      end
      Burl::PhoneEngine.kept_at(copy.path).map(&.line).should eq([copy.lines[3][0]])
    end
  end

  it "writes the answer that was shown when an earlier one on the line is already true" do
    pka_copy do |copy|
      copy.keep(copy.with(7, "- [x] Monday"))
      pka_open(copy) { |engine, id| engine.answer(id, 1, 0) }
      copy.keep(copy.lines)
      pka_open(copy) do |engine, id|
        pka_owed(engine, id).map(&.[2]).should eq(["- [ ] Monday"])
        pka_take(engine, id, 7)
        engine.lines(id)[7][1].should eq("- [ ] Monday")
      end
    end
  end

  it "reads nothing from a log left beside an earlier download" do
    pka_copy do |copy|
      fresh = "#{copy.path}.pulling"
      copy.home.publish_copy_to(fresh)
      stale = Bytes.empty
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(fresh))}") do |db|
        db.using_connection do |on|
          on.scalar "PRAGMA journal_mode = WAL"
          on.scalar "PRAGMA wal_autocheckpoint = 0"
          on.exec "CREATE TABLE from_a_stale_log (x INTEGER)"
          stale = File.open("#{fresh}-wal", &.getb_to_end)
        end
      end
      {"", "-wal", "-shm"}.each { |suffix| File.delete?("#{fresh}#{suffix}") }
      copy.home.publish_copy_to(fresh)
      File.write("#{fresh}-wal", stale)
      Burl::PhoneEngine.empty_log!(fresh)
      File.exists?("#{fresh}-wal").should be_false
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(fresh))}") do |db|
        db.query_one?("SELECT 1 FROM sqlite_master WHERE name = 'from_a_stale_log'", as: Int64).should be_nil
      end
    end
  end

  it "opens the copy and leaves the rows when the kept file cannot be written" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      Dir.mkdir("#{copy.path}.kept.part")
      pka_open(copy) { |engine, id| engine.lines(id)[2][1].should eq("- [ ] Yes") }
      copy.logged.should eq(1)
      Dir.delete("#{copy.path}.kept.part")
    end
  end

  it "cannot count for the remove sheet when the kept file cannot be written, and says so" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      Dir.mkdir("#{copy.path}.kept.part")
      expect_raises(File::Error) { Burl::PhoneEngine.kept_waiting_at(copy.path) }
      Dir.delete("#{copy.path}.kept.part")
    end
  end

  it "says the words of an answer whose line is gone, and does not count it" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      copy.keep(copy.with(7, "- [x] Monday"))
      pka_open(copy) do |engine, id|
        engine.db.db.exec "DELETE FROM blocks WHERE stable_id = ?", copy.lines[2][0]
        pka_said(engine).should eq({1, ["Ship it? - [x] Yes"]})
        pka_said(engine).should eq({0, [] of String})
        # Gone after it was counted: said then, once.
        engine.db.db.exec "DELETE FROM blocks WHERE stable_id = ?", copy.lines[7][0]
        pka_said(engine).should eq({0, ["Which days? - [x] Monday"]})
        pka_said(engine).should eq({0, [] of String})
      end
    end
  end

  it "cuts very long words for the dialog, and keeps them whole in the file" do
    pka_copy do |copy|
      long = "a" * 500
      copy.keep([] of {String?, String}, "append", long)
      pka_open(copy) do |engine, id|
        engine.kept_untold[1].should eq(["#{"append: #{long}"[0, 200]}..."])
      end
      Burl::PhoneEngine.kept_at(copy.path).map(&.words).should eq(["append: #{long}"])
    end
  end

  it "names each note its counted answers are on, once, its title cleaned and cut" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      copy.keep(copy.with(7, "- [x] Monday"))
      pka_open(copy) do |engine, id|
        engine.db.db.exec "UPDATE notes SET title = ? WHERE id = ?", "Re\u{202E}view\n" + "x" * 80, id
        notes = engine.kept_untold[2]
        notes.map(&.[0]).should eq(["Review #{"x" * 53}..."])
        notes[0][1].should eq(engine.tree.find! { |r| r.id == id }.page)
      end
    end
  end

  it "is counted apart from conflicts, in the counts and the tree" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      pka_open(copy) do |engine, id|
        engine.kept_counts.should eq({id => 1})
        engine.conflict_counts.should eq({id => 1})
        row = engine.tree.find! { |r| r.id == id }
        {row.conflicts, row.kept}.should eq({1, 1})
      end
    end
  end

  it "sits in the copy's own directory, which removing the notebook deletes" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      Burl::PhoneEngine.put_aside_closed(copy.path)
      Dir.children(File.dirname(copy.path)).should contain("#{File.basename(copy.path)}.kept")
    end
  end

  it "is counted for the remove sheet, opened since or not" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      copy.keep(copy.with(7, "- [x] Monday"))
      Burl::PhoneEngine.kept_waiting_at(copy.path).should eq(2)
      pka_open(copy) { |engine, id| pka_take(engine, id, 2) }
      Burl::PhoneEngine.kept_waiting_at(copy.path).should eq(1)
      pka_open(copy) { |engine, id| pka_take(engine, id, 7, 0) }
      Burl::PhoneEngine.kept_waiting_at(copy.path).should eq(0)
    end
  end

  it "is written whole: a half-written temporary file changes nothing" do
    pka_copy do |copy|
      copy.keep(copy.with(2, "- [x] Yes"))
      Burl::PhoneEngine.put_aside_closed(copy.path)
      File.write("#{copy.path}.kept.part", "[{\"seq")
      Burl::PhoneEngine.kept_at(copy.path).size.should eq(1)
      copy.keep(copy.with(7, "- [x] Monday"))
      Burl::PhoneEngine.put_aside_closed(copy.path)
      Burl::PhoneEngine.kept_at(copy.path).size.should eq(2)
      File.exists?("#{copy.path}.kept.part").should be_false
    end
  end

  it "reports a kept file it cannot read, and keeps it under another name" do
    pka_copy do |copy|
      File.write("#{copy.path}.kept", "not json")
      copy.keep(copy.with(2, "- [x] Yes"))
      pka_open(copy) do |engine, id|
        answers, words = engine.kept_untold
        answers.should eq(1)
        words.size.should eq(1)
        words[0].should contain("cannot be read")
        pka_owed(engine, id).map(&.[2]).should eq(["- [x] Yes"])
      end
      File.read("#{copy.path}.kept.unreadable").should eq("not json")
      File.write("#{copy.path}.kept", "again")
      Burl::PhoneEngine.kept_at(copy.path)
      File.read("#{copy.path}.kept.unreadable-2").should eq("again")
      File.read("#{copy.path}.kept.unreadable").should eq("not json")
    end
  end

  it "waits through a sync, and once taken reaches home once" do
    pka_env do |app|
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        review = notes.create(nil, "Review", body: PKA_BODY)
        home.save
        gate = Burl::Serve::Gate.new
        with_scratch_path(".spool") do |spool|
          Dir.mkdir_p(spool)
          host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, host_key: Burl::Serve::HostKey.generate,
            receive_enabled: true, forks_enabled: true)
          host.sync_enabled = true
          host.bind("127.0.0.1", 0)
          spawn { host.listen }
          Fiber.yield
          begin
            path = File.join(app, "phone.burl")
            Burl::PhoneEngine.pull_first(host.base_url, gate.code, review.stable_id, path)
            lines = Burl::Blocks.new(home.db).of(review.id).map { |b| {b.stable_id.as(String?), b.text} }
            copy = PkaCopy.new(home, review.id, review.stable_id, path, lines)
            copy.keep(copy.with(2, "- [x] Yes"))
            pka_open(copy) do |engine, _|
              engine.sync(host.base_url, gate.code, review.stable_id).sent.should be_nil
              id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", review.stable_id, as: Int64)
              pka_take(engine, id, 2)
              engine.sync(host.base_url, gate.code, review.stable_id).answers.should eq(1)
              engine.sync(host.base_url, gate.code, review.stable_id).answers.should eq(0)
            end
            home_lines = Burl::Blocks.new(home.db).of(review.id).map(&.text)
            home_lines.count("- [x] Yes").should eq(1)
            home_lines.size.should eq(lines.size)
          ensure
            host.close
          end
        end
      end
    end
  end
end

require "./spec_helper"

# WLOG-2 (plan 2320, ADR-0070): a save on a file a newer burl upgraded is
# kept in `write_log` and raises `KeptInLog`. Every other write to such a
# file stays refused, a log whose shape is not the frozen one takes
# nothing, and a writer that read nothing records its base as unknown.

# The newer burl, in another process: a second connection on the file.
private def wla_other(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |other| yield other }
end

# Every row of every table but the log, as text: what "nothing else in
# the file changes" is held to.
private def wla_rows(path : String) : String
  out = [] of String
  wla_other(path) do |raw|
    tables = raw.query_all("SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' " \
                           "AND name <> 'write_log' ORDER BY name", as: String)
    tables.each do |table|
      columns = raw.query_all("SELECT name FROM pragma_table_info(?) ORDER BY cid", table, as: String)
      next if columns.empty?
      raw.query("SELECT * FROM \"#{table}\" ORDER BY rowid") do |rs|
        rs.each do
          out << "#{table}: " + columns.map { (v = rs.read).is_a?(Bytes) ? v.hexstring : v.to_s }.join("|")
        end
      end
    rescue SQLite3::Exception
      # A virtual table with no rowid; its shadow tables carry its rows.
    end
  end
  out.join("\n")
end

private def wla_entries(path : String) : Array({String, String, String?, String, String?, String})
  wla_other(path) do |raw|
    raw.query_all("SELECT note, kind, base, change, by, writer FROM write_log ORDER BY seq",
      as: {String, String, String?, String, String?, String})
  end
end

# Points one live note at an object whose tag no burl knows: a newer
# burl's rewrite, as `Merkle#live_tree_from_the_future?` reads it.
private def wla_wind_tag(other : DB::Database) : Nil
  old = other.query_one("SELECT hash FROM note_hashes LIMIT 1", as: Bytes)
  body = other.query_one("SELECT body FROM objects WHERE hash = ?", old, as: String)
  tag = body[(body.index(':').not_nil! + 1)...body.index(',').not_nil!]
  fresh = Random::Secure.random_bytes(old.size)
  newer = body.sub(tag, "burl-note-v99")
  other.exec "INSERT INTO objects (hash, kind, size, body) SELECT ?, kind, ?, ? FROM objects WHERE hash = ?",
    fresh, newer.bytesize, newer, old
  other.exec "UPDATE note_hashes SET hash = ? WHERE hash = ?", fresh, old
end

# The three ways another process moves an open file past this build
# (`SchemaKnowledge.recheck!`), and the two an open finds.
WLA_WHILE_OPEN = {
  "a newer format number" => {Burl::NewerFormatRefused, ->(o : DB::Database) { o.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}"; nil }},
  "a newer table"         => {Burl::UnknownSchemaRefused, ->(o : DB::Database) { o.exec "CREATE TABLE from_a_newer_burl (x INTEGER)"; nil }},
  "a newer merkle tag"    => {Burl::NewerTagRefused, ->(o : DB::Database) { wla_wind_tag(o); nil }},
}
WLA_AT_OPEN = {
  "a newer table" => {Burl::UnknownSchemaRefused, ->(o : DB::Database) { o.exec "CREATE TABLE from_a_newer_burl (x INTEGER)"; nil }},
  "a newer tag"   => {Burl::NewerFileRefused, ->(o : DB::Database) { wla_wind_tag(o); nil }},
}

# A file with one note of three lines, `Alpha`, moved past this build by
# `move` while open; yields the open database, its notes and the note.
private def wla_while_open(move : Proc(DB::Database, Nil), &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
    wla_other(db.path) { |other| move.call(other) }
    yield db, notes, note
  end
end

# The same file, moved before it is opened.
private def wla_at_open(move : Proc(DB::Database, Nil), &)
  with_scratch_path do |path|
    seed = Burl::Database.create(path)
    note = Burl::Notes.new(seed.db).create(nil, "Alpha", body: "one\ntwo\nthree")
    seed.close
    wla_other(path) { |other| move.call(other) }
    db = Burl::Database.open(path)
    begin
      yield db, Burl::Notes.new(db.db), note
    ensure
      db.close
    end
  end
end

private def wla_lines(db : Burl::Database, id : Int64) : Array(Burl::Blocks::Block)
  Burl::Blocks.new(db.db).of(id)
end

# A write the log never keeps (ADR-0070 section 2, a record kind): the
# probe that every write but a kept one is still refused. A create and a
# rename are kept since WLOG-6.
private def wla_remark(notes : Burl::Notes, note : Burl::Note) : Nil
  notes.annotate(note.id, notes.blocks.of(note.id).first.stable_id, "a remark")
  nil
end

describe "a save on a file a newer burl upgraded (WLOG-2)" do
  it "keeps set_body's text in the log, base unknown, and changes nothing else" do
    wla_while_open(WLA_WHILE_OPEN["a newer table"][1]) do |db, notes, note|
      before = wla_rows(db.path)
      kept = expect_raises(Burl::KeptInLog) { notes.set_body(note.id, "one\nTWO\nthree") }
      kept.refused.should be_a(Burl::UnknownSchemaRefused)
      wla_rows(db.path).should eq(before)
      entries = wla_entries(db.path)
      entries.size.should eq(1)
      stable, kind, base, change, by, writer = entries[0]
      stable.should eq(notes.find(note.id).not_nil!.stable_id)
      kind.should eq("save")
      base.should eq(%("unknown"))
      change.should eq([[nil, "one"], [nil, "TWO"], [nil, "three"]].to_json)
      by.should be_nil
      writer.should eq(Burl::VERSION)
      kept.seq.should eq(1)
    end
  end

  it "records the caller's read as merge_body's base, and its lines as the change" do
    wla_while_open(WLA_WHILE_OPEN["a newer table"][1]) do |db, notes, note|
      read = wla_lines(db, note.id)
      before = wla_rows(db.path)
      expect_raises(Burl::KeptInLog) { notes.merge_body(note.id, "one\nTWO\nthree", read) }
      wla_rows(db.path).should eq(before)
      _, _, base, change, _, _ = wla_entries(db.path)[0]
      base.should eq(read.map { |b| [b.stable_id, b.text] }.to_json)
      change.should eq([[read[0].stable_id, "one"], [read[1].stable_id, "TWO"], [read[2].stable_id, "three"]].to_json)
    end
  end

  it "records merge_body_lines' read as its base, and a forced write's as unknown" do
    wla_while_open(WLA_WHILE_OPEN["a newer format number"][1]) do |db, notes, note|
      read = wla_lines(db, note.id)
      lines = [{read[0].stable_id.as(String?), "ONE"}, {read[1].stable_id.as(String?), "two"}]
      before = wla_rows(db.path)
      expect_raises(Burl::KeptInLog) { notes.merge_body_lines(note.id, lines, read, Burl::Blocks::Side::Mine) }
      expect_raises(Burl::KeptInLog) { notes.force_body_lines(note.id, lines) }
      wla_rows(db.path).should eq(before)
      entries = wla_entries(db.path)
      entries.map { |e| e[2] }.should eq([read.map { |b| [b.stable_id, b.text] }.to_json, %("unknown")])
      entries.map { |e| e[3] }.uniq.should eq([lines.to_json])
    end
  end

  it "keeps set_body_lines' lines with an unknown base" do
    wla_while_open(WLA_WHILE_OPEN["a newer merkle tag"][1]) do |db, notes, note|
      read = wla_lines(db, note.id)
      lines = [{read[0].stable_id.as(String?), "one"}, {nil.as(String?), "new"}]
      before = wla_rows(db.path)
      expect_raises(Burl::KeptInLog) { notes.set_body_lines(note.id, lines) }
      wla_rows(db.path).should eq(before)
      _, _, base, change, _, _ = wla_entries(db.path)[0]
      base.should eq(%("unknown"))
      change.should eq(lines.to_json)
    end
  end

  it "keeps the whole body an append would leave, with an unknown base" do
    wla_while_open(WLA_WHILE_OPEN["a newer table"][1]) do |db, notes, note|
      read = wla_lines(db, note.id)
      before = wla_rows(db.path)
      expect_raises(Burl::KeptInLog) { notes.append_body(note.id, "four\nfive") }
      wla_rows(db.path).should eq(before)
      _, _, base, change, _, _ = wla_entries(db.path)[0]
      base.should eq(%("unknown"))
      change.should eq((read.map { |b| [b.stable_id, b.text] } + [[nil, ""], [nil, "four"], [nil, "five"]]).to_json)
    end
  end

  it "records burl-mcp's name as the entry's by" do
    wla_while_open(WLA_WHILE_OPEN["a newer table"][1]) do |db, notes, note|
      Burl::NoteLog.by = "mcp:spec"
      begin
        expect_raises(Burl::KeptInLog) { notes.set_body(note.id, "x") }
      ensure
        Burl::NoteLog.by = nil
      end
      wla_entries(db.path)[0][4].should eq("mcp:spec")
    end
  end

  describe "every other write stays refused" do
    WLA_WHILE_OPEN.each do |arm, arm_case|
      refusal, move = arm_case
      it "while open, on #{arm}: a save is kept, a remark refuses as today with no entry" do
        wla_while_open(move) do |db, notes, note|
          before = wla_rows(db.path)
          expect_raises(Exception) { wla_remark(notes, note) }.class.should eq(refusal)
          wla_entries(db.path).should be_empty
          kept = expect_raises(Burl::KeptInLog) { notes.set_body(note.id, "kept") }
          kept.refused.class.should eq(refusal)
          expect_raises(Exception) { wla_remark(notes, note) }.class.should eq(refusal)
          wla_entries(db.path).size.should eq(1)
          wla_rows(db.path).should eq(before)
        end
      end
    end

    WLA_AT_OPEN.each do |arm, arm_case|
      refusal, move = arm_case
      it "at open, on #{arm}: a save is kept, a remark refuses as today with no entry" do
        wla_at_open(move) do |db, notes, note|
          before = wla_rows(db.path)
          expect_raises(Exception) { wla_remark(notes, note) }.class.should eq(refusal)
          wla_entries(db.path).should be_empty
          kept = expect_raises(Burl::KeptInLog) { notes.set_body(note.id, "kept") }
          kept.refused.class.should eq(refusal)
          expect_raises(Exception) { wla_remark(notes, note) }.class.should eq(refusal)
          wla_entries(db.path).size.should eq(1)
          wla_rows(db.path).should eq(before)
        end
      end
    end

    it "keeps nothing on a file this build may write: the save lands, as today" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one")
        notes.set_body(note.id, "two")
        notes.find(note.id).not_nil!.body.should eq("two")
        wla_entries(db.path).should be_empty
      end
    end

    it "keeps nothing on a newer file held elsewhere: the hold's refusal stands" do
      wla_while_open(WLA_WHILE_OPEN["a newer table"][1]) do |db, notes, note|
        Burl::SchemaKnowledge.hold!(db.db)
        begin
          expect_raises(Burl::HeldElsewhereRefused) { notes.set_body(note.id, "x") }
        ensure
          Burl::SchemaKnowledge.release!(db.db)
        end
        wla_entries(db.path).should be_empty
      end
    end

    it "keeps nothing on a newer file that is damaged: the damage's refusal stands" do
      wla_while_open(WLA_WHILE_OPEN["a newer table"][1]) do |db, notes, note|
        Burl::SchemaKnowledge.damage!(db.db, "spec")
        expect_raises(Burl::DamagedRefused) { notes.set_body(note.id, "x") }
        wla_entries(db.path).should be_empty
      end
    end

    it "keeps nothing when another process holds the lock: the lock's refusal stands" do
      wla_while_open(WLA_WHILE_OPEN["a newer table"][1]) do |db, notes, note|
        wla_other(db.path) do |other|
          other.using_connection do |conn|
            conn.exec "BEGIN IMMEDIATE"
            begin
              Burl::WriteTransaction.with_busy_timeout(1) do
                expect_raises(Burl::WriteRefused) { notes.set_body(note.id, "x") }
              end
            ensure
              conn.exec "ROLLBACK"
            end
          end
        end
        wla_entries(db.path).should be_empty
      end
    end
  end

  describe "a log whose shape is not the frozen one takes nothing" do
    {
      "an extra column" => "ALTER TABLE write_log ADD COLUMN extra TEXT",
      "a trigger"       => "CREATE TRIGGER write_log_spy AFTER INSERT ON write_log BEGIN DELETE FROM notes; END",
      "an index"        => "CREATE INDEX write_log_note_idx ON write_log (note)",
    }.each do |what, ddl|
      it "with #{what}, the save refuses as today and the log stays empty" do
        wla_while_open(->(o : DB::Database) { o.exec ddl; nil }) do |db, notes, note|
          before = wla_rows(db.path)
          expect_raises(Burl::UnknownSchemaRefused) { notes.set_body(note.id, "x") }
          wla_entries(db.path).should be_empty
          wla_rows(db.path).should eq(before)
        end
      end
    end

    it "a fresh file's write_log has the frozen shape" do
      with_test_db do |db|
        db.db.using_connection { |conn| Burl::SchemaKnowledge.log_frozen?(conn).should be_true }
      end
    end
  end
end

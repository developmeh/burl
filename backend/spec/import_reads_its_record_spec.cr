require "./spec_helper"

# Plan 2542: an import holds a copy's rows to the copy's own record of
# them before it reads a row. A notebook records its notes as a tree of
# hashes with one root (`Merkle`), and every write through burl moves the
# rows and that record together. The import chooses what to merge from
# the record and reads the text from the rows, so the two have to say the
# same thing. When they do not, the import stops with one sentence and
# home is as it was.
#
# Each example builds a home, publishes a copy, changes the copy, and
# imports it. A copy changed through burl's own writers passes. A copy
# whose rows were changed on a plain SQLite connection, with its record
# left alone, is stopped: at the preview, at the import, and on
# `POST /receive`.

IRR_SENTENCE = "This copy does not match its own record of its notes. Nothing was merged."

IRR_SCHEMA_V0_SQL  = {{ read_file("#{__DIR__}/fixtures/schema_v0.sql") }}
IRR_SCHEMA_V36_SQL = {{ read_file("#{__DIR__}/fixtures/schema_v36.sql") }}

# A home with two notes, guidance and a remark on the first, and one file
# setting, published as a copy. `raw_sql` runs on the copy at rest, on a
# plain connection, the way another program would write it.
private def irr_pair(raw_sql : String? = nil, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    alpha = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
    beta = notes.create(nil, "Beta", body: "four")
    notes.attachments.add_chunked(beta.id, "talk.pdf", "pdf bytes".to_slice)
    Burl::Guidance.new(home.db).set(alpha.id, ["rule one"])
    line = home.db.query_one("SELECT stable_id FROM blocks WHERE note_id = ? ORDER BY ordinal LIMIT 1",
      alpha.id, as: String)
    Burl::Annotations.new(home.db).annotate(alpha.id, line, "a remark")
    Burl::FileSettings.new(home.db, home.merkle).set!("wrap_at", "80")
    home.save
    copy_path = File.join(File.dirname(home.path), "irr-copy-#{Random::Secure.hex(4)}.burl")
    begin
      home.publish_copy_to(copy_path)
      irr_raw(copy_path, raw_sql) if raw_sql
      yield home, copy_path
    ensure
      {copy_path, "#{copy_path}-wal", "#{copy_path}-shm"}.each { |path| File.delete(path) if File.exists?(path) }
    end
  end
end

private def irr_raw(path : String, sql : String) : Nil
  DB.open("sqlite3://#{URI.encode_path(path)}?initial_pool_size=1&max_pool_size=1") do |raw|
    raw.using_connection do |conn|
      handle = conn.as(SQLite3::Connection).to_unsafe
      code = LibSQLite3.exec(handle, sql, nil, nil, nil)
      raise SQLite3::Exception.new(handle) unless code.zero?
    end
  end
end

# What an import that wrote anything to home would move: its import rows,
# its objects, and the text of its lines, guidance and remarks.
private def irr_state(home : Burl::Database) : Array(String)
  counts = %w[imports objects object_edges merge_conflicts].map do |table|
    "#{table}=#{home.db.scalar("SELECT COUNT(*) FROM #{table}")}"
  end
  text = home.db.query_all("SELECT text FROM blocks ORDER BY note_id, ordinal", as: String) +
         home.db.query_all("SELECT text FROM guidance_blocks ORDER BY note_id, ordinal", as: String) +
         home.db.query_all("SELECT text FROM annotations ORDER BY stable_id", as: String) +
         home.db.query_all("SELECT title FROM notes ORDER BY id", as: String) +
         home.db.query_all("SELECT key || '=' || value FROM file_settings ORDER BY key", as: String)
  counts + text
end

# The copy is stopped at the preview and at the import, with the
# sentence, and home is as it was.
private def irr_stopped(raw_sql : String) : Nil
  irr_pair(raw_sql) do |home, copy|
    before = irr_state(home)
    previewed = expect_raises(Burl::Import::Refused) { home.import_report(copy) }
    previewed.message.should eq(IRR_SENTENCE)
    imported = expect_raises(Burl::Import::Refused) { home.import_from!(copy) }
    imported.message.should eq(IRR_SENTENCE)
    irr_state(home).should eq(before)
  end
end

private def irr_receive(home : Burl::Database, copy_path : String) : HTTP::Client::Response
  bytes = File.open(copy_path, "rb", &.gets_to_end).to_slice
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
      headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: bytes)
  ensure
    host.close
  end
end

# The copy, opened and written through burl's own writers, then saved.
private def irr_edit(copy_path : String, &) : Nil
  copy = Burl::Database.open(copy_path)
  begin
    yield copy
  ensure
    copy.save
    copy.close
  end
end

private def irr_note(copy : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(copy.db).all.find! { |note| note.title == title }
end

# Home after such an arrival: Alpha reads `lines`, its second line names
# no writer, and the one sender is the copy's id, which is not a key, not
# trusted and guarded.
private def irr_arrived_as_a_copy(home : Burl::Database, lines : Array(String)) : Nil
  alpha = Burl::Blocks.new(home.db).of(irr_note(home, "Alpha").id)
  alpha.map(&.text).should eq(lines)
  Burl::Attribution.line_author(home.db, alpha[1].stable_id, alpha[1].text, alpha[1].rich_spans).should be_nil
  copy_id = home.db.query_one("SELECT copy_id FROM published_copies", as: String)
  senders = Burl::Senders.all(home.db)
  senders.map(&.token).should eq([copy_id])
  Burl::Senders.key_named?(home.db, copy_id).should be_false
  Burl::Senders.in_force(home.db, senders.first).should eq({false, "guarded", false})
end

# A frozen schema, replayed into a file and opened by this build.
private def irr_opened_fixture(sql : String, &)
  with_scratch_path do |path|
    replay_sql_script(sql, into: path)
    db = Burl::Database.open(path)
    begin
      yield db
    ensure
      db.close
    end
  end
end

describe "an import reads what the copy's record holds (plan 2542)" do
  it "merges a copy as published" do
    irr_pair do |home, copy|
      home.import_report(copy)
      home.import_from!(copy)
    end
  end

  it "merges a copy whose lines, title, guidance, remark and setting were written through burl" do
    irr_pair do |home, copy|
      irr_edit(copy) do |theirs|
        notes = Burl::Notes.new(theirs.db)
        alpha = irr_note(theirs, "Alpha")
        beta = irr_note(theirs, "Beta")
        notes.set_body(alpha.id, "one\ntwo edited\nthree\nfour added")
        notes.rename(beta.id, "Beta renamed")
        Burl::Guidance.new(theirs.db).set(alpha.id, ["rule one", "rule two"])
        line = theirs.db.query_one("SELECT stable_id FROM blocks WHERE note_id = ? ORDER BY ordinal LIMIT 1",
          beta.id, as: String)
        Burl::Annotations.new(theirs.db).annotate(beta.id, line, "a second remark")
        Burl::FileSettings.new(theirs.db, theirs.merkle).set!("wrap_at", "100")
      end
      home.import_report(copy)
      home.import_from!(copy)
      home.db.query_all("SELECT text FROM blocks ORDER BY note_id, ordinal", as: String)
        .should contain("two edited")
    end
  end

  it "stops a copy whose line differs from its record" do
    irr_stopped("UPDATE blocks SET text = 'changed' WHERE text = 'two'")
  end

  it "stops a copy with a line its record does not hold" do
    irr_stopped(<<-SQL)
      INSERT INTO blocks (note_id, ordinal, text, stable_id)
      SELECT note_id, ordinal || 'z', 'added', 'irr0000000000000000000000000001' FROM blocks WHERE text = 'three'
      SQL
  end

  it "stops a copy whose title differs from its record" do
    irr_stopped("UPDATE notes SET title = 'Changed' WHERE title = 'Beta'")
  end

  it "stops a copy whose guidance differs from its record" do
    irr_stopped("UPDATE guidance_blocks SET text = 'changed'")
  end

  it "stops a copy whose remark differs from its record" do
    irr_stopped("UPDATE annotations SET text = 'changed'")
  end

  it "stops a copy whose attachment's name differs from its record" do
    irr_stopped("UPDATE note_files SET filename = 'other.pdf'")
  end

  # Two siblings may share a sort key (two copies of one device each
  # write the first key), and the tree is hashed over the children in key
  # order. A copy that holds such twins and was written by burl passes.
  it "merges a copy whose two notes share a sort key" do
    irr_pair("UPDATE notes SET sort_key = (SELECT sort_key FROM notes WHERE title = 'Alpha') WHERE title = 'Beta'") do |home, copy|
      irr_edit(copy, &.merkle.rebuild!)
      home.import_report(copy)
      home.import_from!(copy)
    end
  end

  # A copy that also holds objects home lacks: none of them is at home
  # after the import is stopped.
  it "takes no object from a stopped copy that holds notes home lacks" do
    irr_pair do |home, copy|
      irr_edit(copy) { |theirs| Burl::Notes.new(theirs.db).create(nil, "Planted", body: "after the copy") }
      irr_raw(copy, "UPDATE blocks SET text = 'changed' WHERE text = 'two'")
      before = irr_state(home)
      imported = expect_raises(Burl::Import::Refused) { home.import_from!(copy) }
      imported.message.should eq(IRR_SENTENCE)
      irr_state(home).should eq(before)
    end
  end

  # The order of the gates: a copy whose object store is damaged is told
  # so, in that gate's words, even when its rows differ from its record
  # as well.
  it "names a damaged object store first, on a copy whose rows also differ" do
    irr_pair do |home, copy|
      irr_edit(copy) { |theirs| Burl::Notes.new(theirs.db).create(nil, "Planted", body: "after the copy") }
      irr_raw(copy, "DELETE FROM objects WHERE kind = 'block' AND body LIKE '%after the copy%'; " \
                    "UPDATE blocks SET text = 'changed' WHERE text = 'two'")
      before = irr_state(home)
      expect_raises(Burl::Import::Refused, /which neither file holds/) { home.import_report(copy) }
      expect_raises(Burl::Import::Refused, /which neither file holds/) { home.import_from!(copy) }
      irr_state(home).should eq(before)
    end
  end

  it "stops a copy whose file setting differs from its record" do
    irr_stopped("UPDATE file_settings SET value = '120' WHERE key = 'wrap_at'")
  end

  it "stops a copy with a file setting its record does not hold" do
    irr_stopped("INSERT INTO file_settings (key, value, device) VALUES ('font_size', '14', 'another-device')")
  end

  it "answers POST /receive the same for a copy that holds notes home lacks, and takes no object" do
    irr_pair do |home, copy|
      irr_edit(copy) { |theirs| Burl::Notes.new(theirs.db).create(nil, "Planted", body: "after the copy") }
      irr_raw(copy, "UPDATE blocks SET text = 'changed' WHERE text = 'two'")
      before = irr_state(home)
      response = irr_receive(home, copy)
      response.status_code.should eq(409)
      response.body.should contain(IRR_SENTENCE)
      irr_state(home).should eq(before)
    end
  end

  it "answers POST /receive with the sentence and takes nothing" do
    irr_pair("UPDATE blocks SET text = 'changed' WHERE text = 'two'") do |home, copy|
      before = irr_state(home)
      response = irr_receive(home, copy)
      response.status_code.should eq(409)
      response.body.should contain(IRR_SENTENCE)
      irr_state(home).should eq(before)
    end
  end

  # A copy with no `live` row in `merkle_roots` gets its record built from
  # its rows when the import opens it, the step that lets a copy in an
  # older format be imported. A write through burl records the note's
  # rows as they stand. Each such copy is named by its copy id, not
  # trusted and guarded, and a line no write through burl made names no
  # writer.
  #
  # The fixture changes the second line of Alpha on a plain connection
  # and removes the copy's `live` row.
  it "previews and merges a copy that has no live root, as a copy named by its id" do
    irr_pair("UPDATE blocks SET text = 'changed' WHERE text = 'two'; DELETE FROM merkle_roots WHERE name = 'live'") do |home, copy|
      home.import_report(copy)
      home.import_from!(copy).conflict_count.should eq(0)
      irr_arrived_as_a_copy(home, ["one", "changed", "three"])
    end
  end

  it "answers POST /receive with 200 for such a copy and takes it, as a copy named by its id" do
    irr_pair("UPDATE blocks SET text = 'changed' WHERE text = 'two'; DELETE FROM merkle_roots WHERE name = 'live'") do |home, copy|
      irr_receive(home, copy).status_code.should eq(200)
      irr_arrived_as_a_copy(home, ["one", "changed", "three"])
    end
  end

  # The fixture changes the second line of Alpha on a plain connection,
  # then sets the third line of the same note through burl.
  it "merges a copy once burl has written another line of that note, as a copy named by its id" do
    irr_pair("UPDATE blocks SET text = 'changed' WHERE text = 'two'") do |home, copy|
      irr_edit(copy) do |theirs|
        blocks = Burl::Blocks.new(theirs.db)
        blocks.set_text(blocks.of(irr_note(theirs, "Alpha").id)[2].stable_id, "three, through burl")
      end
      home.import_report(copy)
      home.import_from!(copy).conflict_count.should eq(0)
      irr_arrived_as_a_copy(home, ["one", "changed", "three, through burl"])
    end
  end

  # What the record does not cover is not this check's to judge: a file
  # setting's time and device are outside the tree (ADR-0040, section 3).
  it "does not stop a copy that differs only in a setting's time" do
    irr_pair("UPDATE file_settings SET updated_at = '2001-01-01T00:00:00.000Z'") do |home, copy|
      home.import_report(copy)
      home.import_from!(copy)
    end
  end

  it "holds for a notebook opened from each frozen schema" do
    {IRR_SCHEMA_V0_SQL, IRR_SCHEMA_V36_SQL}.each do |sql|
      irr_opened_fixture(sql) do |db|
        recorded = db.merkle.stored_root_hash.should_not be_nil
        db.merkle.compute.root_hash.should eq(recorded)
      end
    end
  end

  it "holds for a home after an import" do
    irr_pair do |home, copy|
      irr_edit(copy) { |theirs| Burl::Notes.new(theirs.db).set_body(irr_note(theirs, "Alpha").id, "one\nnew") }
      home.import_from!(copy)
      home.merkle.compute.root_hash.should eq(home.merkle.stored_root_hash)
    end
  end
end

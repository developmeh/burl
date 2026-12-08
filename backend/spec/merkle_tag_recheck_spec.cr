require "./spec_helper"
require "../src/burl/mcp"

# Plan 284's backlog (lane-mcpwrite, 2026-11-04): a merkle tag bump under
# a running server was not caught per write. MCPFORMATCHECK's recheck
# reads `user_version` and the schema cookie, and a tag bump moves
# neither, so a server that opened the file before a newer build rehashed
# it kept writing old-tag objects beside the new ones. Now every write
# also reads the tags of the objects written since it last looked.

private def with_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Written by this build")
    yield Burl::MCP::Tools.new(notes, db), notes, db
  end
end

# One `tools/call` through the protocol, where a raise becomes the answer
# the client is given.
private def call(tools : Burl::MCP::Tools, name : String, arguments : String) : JSON::Any
  line = %({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
         %("params":{"name":#{name.to_json},"arguments":#{arguments}}})
  JSON.parse(Burl::MCP::Protocol.new(tools).handle_line(line).not_nil!)["result"]
end

private def titled(notes : Burl::Notes, title : String) : Int32
  notes.all.count { |note| note.title == title }
end

# A second connection on the file, outside this `Database`'s pool, for
# the newer burl in another process.
private def from_another_writer(db : Burl::Database, &)
  DB.open("sqlite3://#{URI.encode_path(db.path)}") { |other| yield other }
end

# What a newer build's rehash leaves: an object under a note tag this
# build has never heard of. A real note object copied with its tag moved
# past every one this build knows, under a fresh hash of the same type.
private def write_future_object(db : Burl::Database) : Nil
  from_another_writer(db) do |other|
    tag = other.query_one(<<-SQL, as: String)
      SELECT substr(body, instr(body, ':') + 1, instr(body, ',') - instr(body, ':') - 1)
        FROM objects WHERE kind = 'note' LIMIT 1
      SQL
    other.exec(<<-SQL, tag, "burl-note-v99")
      INSERT INTO objects (hash, kind, size, body)
      SELECT CASE typeof(hash) WHEN 'blob' THEN randomblob(length(hash))
                               ELSE lower(hex(randomblob(length(hash) / 2))) END,
             kind, size, replace(body, :old, :new)
        FROM objects WHERE kind = 'note' LIMIT 1
      SQL
  end
end

# A note of a copy rewritten one note tag past this build's, as a newer
# build's rehash leaves it (`drain_newer_source_spec.cr`'s `dns_forward`).
private def move_note_a_tag_ahead(db : DB::Database, sid : String) : Nil
  future = "burl-note-v#{Burl::Merkle.note_tags.max_of { |t| Burl::Merkle.split_tag(t).not_nil![1] } + 1}"
  db.query_all("SELECT hex(o.hash), o.body FROM objects o JOIN note_hashes h ON h.hash = o.hash " \
               "JOIN notes n ON n.id = h.note_id WHERE n.stable_id = ?", sid, as: {String, String}).each do |(hex, body)|
    ahead = "#{future.bytesize}:#{future}," + body.byte_slice(body.index(',').not_nil! + 1)
    hash = Burl::Merkle.digest(ahead)
    db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
      Burl::Merkle.bin(hash), ahead.bytesize, ahead
    db.exec "UPDATE note_hashes SET hash = ? WHERE hex(hash) = ?", Burl::Merkle.bin(hash), hex
  end
end

describe "a merkle tag bump under a running writer (plan 284's backlog)" do
  it "is what the fixture makes: an object under a tag this build calls from the future" do
    Burl::Merkle.tag_from_the_future?("burl-note-v99").should be_true
    with_tools do |_, _, db|
      write_future_object(db)
      from_another_writer(db) do |other|
        other.scalar("SELECT COUNT(*) FROM objects WHERE body LIKE '%burl-note-v99%'").as(Int64).should eq(1)
      end
    end
  end

  # The probe is a remark, which the write log never keeps: a note
  # create is kept and answered as kept since WLOG-6 (ADR-0070).
  it "refuses the next write and writes nothing, and keeps refusing" do
    with_tools do |tools, notes, db|
      note = notes.all.first
      line = notes.blocks.of(note.id).first.stable_id
      write_future_object(db)
      2.times do
        result = call(tools, "burl_annotation_add", %({"id":#{note.id},"line_stable_id":#{line.to_json},"text":"after the bump"}))
        result["isError"].as_bool.should be_true
        result["content"][0]["text"].as_s.should contain("a newer burl rewrote this file's notes")
      end
      db.db.scalar("SELECT COUNT(*) FROM annotations WHERE text = 'after the bump'").as(Int64).should eq(0)
    end
  end

  it "keeps writing after another process writes notes in the tags this build knows" do
    with_tools do |tools, notes, db|
      other = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(other.db).create(nil, "From another writer of this build")
      ensure
        other.close
      end
      result = call(tools, "burl_note_create", %({"title":"after an ordinary write"}))
      result["isError"]?.try(&.as_bool).should_not be_true
      titled(notes, "after an ordinary write").should eq(1)
    end
  end

  # burl-support2's Low 2: the mark is taken just before this process's
  # own COMMIT, so the next write starts past its own objects and reads
  # none of them back -- only rows another process added.
  it "moves the mark past its own write, so the next write reads none of that write's objects" do
    with_tools do |_, notes, db|
      notes.create(nil, "One more, with its own objects")
      high = db.db.scalar("SELECT MAX(rowid) FROM objects").as(Int64)
      Burl::SchemaKnowledge.objects_seen_mark(db.db).should eq(high)
      # So the rows the next write would read are another process's only:
      # none here.
      db.db.query_all(Burl::SchemaKnowledge::TAGS_SINCE, high, as: String).should be_empty
    end
  end

  # The flow a sync takes: a drain from a copy a newer build wrote. The
  # drain refuses it before adopting anything (the scratch's open sweeps
  # or refuses future tags, and `Import.check_file_objects!` refuses one),
  # so no future-tagged row reaches home and home's writes go on.
  it "lets a drain refuse a copy a newer burl wrote, and home keeps writing" do
    with_tools do |_, notes, db|
      big = notes.create(nil, "Big", body: "one")
      db.save
      with_scratch_path do |copy_path|
        db.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          Burl::Notes.new(copy.db).append_body(big.id, "two")
          copy.save
          move_note_a_tag_ahead(copy.db, big.stable_id)
        ensure
          copy.close
        end
        expect_raises(Burl::Import::Refused, /NEWER burl/) { Burl::Import.apply!(db, copy_path) }
      end
      notes.create(nil, "After the refused drain")
      titled(notes, "After the refused drain").should eq(1)
    end
  end

  # The cost the fix reports: the query reads only the rows past the
  # remembered rowid, a range search on the rowid, not the table.
  it "reads only the objects written since it last looked, by a rowid range" do
    with_tools do |_, _, db|
      plan = [] of String
      db.db.query("EXPLAIN QUERY PLAN #{Burl::SchemaKnowledge::TAGS_SINCE}", 0_i64) do |rs|
        rs.each do
          rs.read(Int64)
          rs.read(Int64)
          rs.read(Int64)
          plan << rs.read(String)
        end
      end
      plan.join(" ").should match(/SEARCH objects USING INTEGER PRIMARY KEY \(rowid>\?\)/)
    end
  end
end

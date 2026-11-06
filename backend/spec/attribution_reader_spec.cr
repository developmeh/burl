require "./spec_helper"

# Plan 411, ID1-NAMES: the hover card's reader. It takes a line as it
# reads now, finds that text's rows through their write, and keeps the
# highest `seq`, the latest `at` breaking a tie (1104, "The hover card's
# reader and its states").

private def with_host(host : String, &)
  saved = ENV[Burl::Attribution::HOST_ENV_VAR]?
  ENV[Burl::Attribution::HOST_ENV_VAR] = host
  begin
    yield
  ensure
    if saved
      ENV[Burl::Attribution::HOST_ENV_VAR] = saved
    else
      ENV.delete(Burl::Attribution::HOST_ENV_VAR)
    end
  end
end

# A note with one line, written by nobody, and that line's block.
private def one_line(db : Burl::Database, text : String) : Burl::Blocks::Block
  note = Burl::Notes.new(db.db, writer: nil).create(nil, "A", body: text)
  Burl::Blocks.new(db.db).of(note.id).first
end

private def write_as(db : Burl::Database, block : Burl::Blocks::Block, author : String,
                     client : String, host : String, write_id : String = Burl::Notes.new_stable_id) : Nil
  db.db.using_connection do |conn|
    Burl::Attribution.record_lines!(conn, Burl::Attribution::Writer.new(author, client, host),
      write_id, [{block.stable_id, block.text, block.rich_spans}])
  end
end

# A write row with its `at` set, and one line row at `seq` under it. Rows
# land in the order this is called, which is the order they arrived in
# this file, as a drain's `INSERT`s land in the order it makes them.
private def seed(db : Burl::Database, block : Burl::Blocks::Block, author : String, seq : Int32,
                 at : String, client : String = "mcp", host : String = "lenovo") : Nil
  write_id = Burl::Notes.new_stable_id
  db.db.exec("INSERT INTO attribution_writes (write_id, author, client, host, at) VALUES (?, ?, ?, ?, ?)",
    write_id, author, client, host, at)
  db.db.exec("INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES (?, ?, ?, ?)",
    block.stable_id, Burl::Attribution.content_hash(block.stable_id, block.text, block.rich_spans), seq, write_id)
end

private def author_of(db : Burl::Database, block : Burl::Blocks::Block) : Burl::Attribution::LineAuthor?
  Burl::Attribution.line_author(db.db, block.stable_id, block.text, block.rich_spans)
end

describe "Burl::Attribution.line_author" do
  it "answers nil for a line nothing recorded" do
    with_test_db do |db|
      author_of(db, one_line(db, "old")).should be_nil
    end
  end

  it "names a person's write on this machine as you" do
    with_host("lenovo") do
      with_test_db do |db|
        block = one_line(db, "mine")
        write_as(db, block, "lenovo", "ui", "lenovo")
        found = author_of(db, block).not_nil!
        found.kind.should eq(Burl::Attribution::Kind::You)
        found.name.should eq("lenovo")
        found.signed.should be_false
      end
    end
  end

  it "names the CLI on this machine as you too" do
    with_host("lenovo") do
      with_test_db do |db|
        block = one_line(db, "mine")
        write_as(db, block, "lenovo", "cli", "lenovo")
        author_of(db, block).not_nil!.kind.should eq(Burl::Attribution::Kind::You)
      end
    end
  end

  it "names a person's write from another machine by that machine" do
    with_host("lenovo") do
      with_test_db do |db|
        block = one_line(db, "theirs")
        write_as(db, block, "pauls-mbp", "ui", "pauls-mbp")
        found = author_of(db, block).not_nil!
        found.kind.should eq(Burl::Attribution::Kind::OtherHost)
        found.name.should eq("pauls-mbp")
      end
    end
  end

  it "names an agent by its author, even on this machine" do
    with_host("lenovo") do
      with_test_db do |db|
        block = one_line(db, "agent's")
        write_as(db, block, "burl-44", "mcp", "lenovo")
        found = author_of(db, block).not_nil!
        found.kind.should eq(Burl::Attribution::Kind::Agent)
        found.name.should eq("burl-44")
        found.host.should eq("lenovo")
      end
    end
  end

  it "reads the line's current text, not a text it held before" do
    with_test_db do |db|
      block = one_line(db, "before")
      write_as(db, block, "burl-44", "mcp", "lenovo")
      db.db.exec("UPDATE blocks SET text = 'after' WHERE stable_id = ?", block.stable_id)
      Burl::Attribution.line_author(db.db, block.stable_id, "after", nil).should be_nil
    end
  end

  # The rule (Paul, 2026-11-06: "You first, else last arrived"): your own
  # write of the line's current text wins at any seq; otherwise the row that
  # arrived in this file last, never by `at`. `seq` counts on one machine,
  # so it cannot be compared across machines after a drain.
  it "names you when this machine wrote the text, however often another did (P1)" do
    with_host("lenovo") do
      with_test_db do |db|
        block = one_line(db, "A")
        # The Mac set A, B, A, B, A: its A rows at seq 0, 1 and 2, drained in.
        seed(db, block, "pauls-mbp", 0, "2026-11-06T09:00:00.000Z", "ui", "pauls-mbp")
        seed(db, block, "pauls-mbp", 1, "2026-11-06T09:01:00.000Z", "ui", "pauls-mbp")
        seed(db, block, "pauls-mbp", 2, "2026-11-06T09:02:00.000Z", "ui", "pauls-mbp")
        # lenovo set A once, later.
        seed(db, block, "lenovo", 0, "2026-11-06T10:00:00.000Z", "ui", "lenovo")
        author_of(db, block).not_nil!.kind.should eq(Burl::Attribution::Kind::You)
      end
    end
  end

  it "names you even when your row arrived first and another's arrived after (P1b)" do
    with_host("lenovo") do
      with_test_db do |db|
        block = one_line(db, "A")
        seed(db, block, "lenovo", 0, "2026-11-06T09:00:00.000Z", "cli", "lenovo")
        seed(db, block, "pauls-mbp", 0, "2026-11-06T10:00:00.000Z", "ui", "pauls-mbp")
        seed(db, block, "pauls-mbp", 1, "2026-11-06T10:01:00.000Z", "ui", "pauls-mbp")
        author_of(db, block).not_nil!.kind.should eq(Burl::Attribution::Kind::You)
      end
    end
  end

  it "names the writer whose row arrived last when this machine wrote none of it" do
    with_host("lenovo") do
      with_test_db do |db|
        block = one_line(db, "A")
        # A first drain brings an agent's A, written three times; a later drain
        # brings pauls-air's A, written once and stamped earlier by its clock.
        seed(db, block, "burl-44", 0, "2026-11-06T11:00:00.000Z")
        seed(db, block, "burl-44", 1, "2026-11-06T11:01:00.000Z")
        seed(db, block, "burl-44", 2, "2026-11-06T11:02:00.000Z")
        seed(db, block, "pauls-air", 0, "2026-11-01T08:00:00.000Z", "ui", "pauls-air")
        found = author_of(db, block).not_nil!
        found.kind.should eq(Burl::Attribution::Kind::OtherHost)
        found.name.should eq("pauls-air")
      end
    end
  end

  it "orders three machines' rows by arrival, never by at" do
    with_host("lenovo") do
      with_test_db do |db|
        block = one_line(db, "A")
        seed(db, block, "pauls-mbp", 0, "2026-11-06T12:00:00.000Z", "ui", "pauls-mbp")
        seed(db, block, "pauls-air", 0, "2026-11-01T08:00:00.000Z", "ui", "pauls-air")
        author_of(db, block).not_nil!.name.should eq("pauls-air")
      end
    end
  end

  it "does not count an agent on this machine as you" do
    with_host("lenovo") do
      with_test_db do |db|
        block = one_line(db, "A")
        seed(db, block, "pauls-mbp", 0, "2026-11-06T09:00:00.000Z", "ui", "pauls-mbp")
        seed(db, block, "burl-44", 0, "2026-11-06T08:00:00.000Z", "mcp", "lenovo")
        author_of(db, block).not_nil!.name.should eq("burl-44")
        seed(db, block, "pauls-air", 0, "2026-11-06T07:00:00.000Z", "ui", "pauls-air")
        author_of(db, block).not_nil!.name.should eq("pauls-air")
      end
    end
  end

  it "does not count your row for a text the line no longer holds" do
    with_host("lenovo") do
      with_test_db do |db|
        block = one_line(db, "A")
        seed(db, block, "lenovo", 0, "2026-11-06T09:00:00.000Z", "ui", "lenovo")
        db.db.exec("UPDATE blocks SET text = 'C' WHERE stable_id = ?", block.stable_id)
        now = Burl::Blocks.new(db.db).of(db.db.query_one("SELECT note_id FROM blocks WHERE stable_id = ?", block.stable_id, as: Int64)).first
        seed(db, now, "pauls-mbp", 0, "2026-11-06T08:00:00.000Z", "ui", "pauls-mbp")
        author_of(db, now).not_nil!.name.should eq("pauls-mbp")
      end
    end
  end

  it "names a drain's merged line by its copy, with the copy's short id" do
    with_host("lenovo") do
      with_test_db do |db|
        block = one_line(db, "joined")
        db.db.exec(<<-SQL, "imp-1", "3f9a2c1b77e0d4a5", Bytes[1], Bytes[2], Bytes[3])
          INSERT INTO imports (import_id, source_kind, copy_id, fork_root, theirs_root, pre_import_root)
          VALUES (?, 'copy', ?, ?, ?, ?)
          SQL
        write_as(db, block, "Mac copy", "import", "lenovo", write_id: "imp-1")
        found = author_of(db, block).not_nil!
        found.kind.should eq(Burl::Attribution::Kind::Merged)
        found.name.should eq("Mac copy")
        found.host.should eq("lenovo")
        found.copy.should eq("3f9a2c1b")
      end
    end
  end

  it "falls back to the drained root's short id for a drain with no copy id" do
    with_test_db do |db|
      block = one_line(db, "joined")
      db.db.exec(<<-SQL, "imp-2", Bytes[1], Bytes[0xab, 0xcd, 0xef, 0x01, 0x23], Bytes[3])
        INSERT INTO imports (import_id, source_kind, copy_id, fork_root, theirs_root, pre_import_root)
        VALUES (?, 'git', NULL, ?, ?, ?)
        SQL
      write_as(db, block, "copy abcdef01", "import", "lenovo", write_id: "imp-2")
      author_of(db, block).not_nil!.copy.should eq("abcdef01")
    end
  end
end

describe "Burl::Attribution.line_author, a line a \"Theirs\" answer kept" do
  # A drain whose line conflicted, answered `resolution`, with theirs'
  # line recorded under the import as `Conflicts#write_line!` records it.
  it_kept = ->(db : Burl::Database, block : Burl::Blocks::Block, resolution : String) do
    db.db.exec(<<-SQL, "imp-3", "3f9a2c1b77e0d4a5", Bytes[1], Bytes[2], Bytes[3])
      INSERT INTO imports (import_id, source_kind, copy_id, fork_root, theirs_root, pre_import_root)
      VALUES (?, 'copy', ?, ?, ?, ?)
      SQL
    note_sid = db.db.query_one("SELECT n.stable_id FROM notes n JOIN blocks b ON b.note_id = n.id WHERE b.stable_id = ?",
      block.stable_id, as: String)
    db.db.exec(<<-SQL, "imp-3", note_sid, block.stable_id, Bytes[9], resolution)
      INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash, resolved_at, resolution)
      VALUES (?, ?, ?, ?, '2026-11-06T10:00:00.000Z', ?)
      SQL
    write_as(db, block, "Mac copy", "import", "lenovo", write_id: "imp-3")
    nil
  end

  it "is its own kind, with the copy's alias and short id" do
    with_test_db do |db|
      block = one_line(db, "THEIRS on the train")
      it_kept.call(db, block, "theirs")
      found = author_of(db, block).not_nil!
      found.kind.should eq(Burl::Attribution::Kind::Theirs)
      found.name.should eq("Mac copy")
      found.copy.should eq("3f9a2c1b")
    end
  end

  it "stays a merged line when the conflict on it was answered otherwise" do
    with_test_db do |db|
      block = one_line(db, "joined")
      it_kept.call(db, block, "mine")
      author_of(db, block).not_nil!.kind.should eq(Burl::Attribution::Kind::Merged)
    end
  end

  it "stays a merged line when the theirs answer was another line's" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db, writer: nil).create(nil, "B", body: "one\ntwo")
      one, two = Burl::Blocks.new(db.db).of(note.id)
      it_kept.call(db, one, "theirs")
      write_as(db, two, "Mac copy", "import", "lenovo", write_id: "imp-3")
      author_of(db, two).not_nil!.kind.should eq(Burl::Attribution::Kind::Merged)
    end
  end
end

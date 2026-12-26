require "./spec_helper"
require "../src/burl/mcp"
require "../src/burl/phone_engine"

# A line key from outside this file is taken up to `SortKey::LINE_LIMIT`
# characters. A note with a longer one gets fresh keys for all its lines, in
# the order they came in. Helpers are prefixed `kl_`, since every backend
# spec shares one binary.

private KL_OVER = "z" * Burl::SortKey::LINE_LIMIT + "V"
private KL_AT   = "z" * (Burl::SortKey::LINE_LIMIT - 1) + "V"

# A home holding the note "Work" with lines a, b, c, and a copy of it.
private def kl_pair(&)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "Work", body: "a\nb\nc")
    home.save
    with_scratch_path do |path|
      home.publish_snapshot_to(path)
      copy = Burl::Database.open(path)
      begin
        yield home, copy
      ensure
        copy.close
      end
    end
  end
end

private def kl_work(db : Burl::Database) : Int64
  db.db.query_one("SELECT id FROM notes WHERE title = 'Work'", as: Int64)
end

private def kl_append(db : Burl::Database, line : String) : Nil
  Burl::Notes.new(db.db).append_body(kl_work(db), line)
  db.save
end

# Writes `key` over the key of `table`'s line `text`, as a writer other than
# burl could.
private def kl_key(db : Burl::Database, text : String, key : String, table : String = "blocks") : Nil
  db.db.exec("UPDATE #{table} SET ordinal = ? WHERE text = ?", key, text)
  db.merkle.rebuild!
  db.save
end

# The lines of "Work" as `{text, key length}`, in order.
private def kl_lines(db : Burl::Database, table : String = "blocks") : Array({String, Int32})
  db.db.query_all("SELECT text, length(ordinal) FROM #{table} WHERE note_id = ? ORDER BY ordinal",
    kl_work(db), as: {String, Int32})
end

private def kl_texts(db : Burl::Database, table : String = "blocks") : Array(String)
  kl_lines(db, table).map(&.[0]).reject(&.empty?) # an append leaves a blank line
end

private def kl_longest(db : Burl::Database, table : String = "blocks") : Int32
  kl_lines(db, table).max_of(&.[1])
end

private def kl_keys(db : Burl::Database) : Array(String)
  db.db.query_all("SELECT ordinal FROM blocks WHERE note_id = ? ORDER BY ordinal", kl_work(db), as: String)
end

private def kl_merge(into : Burl::Database, from : Burl::Database) : Nil
  from.save
  with_scratch_path do |snapshot|
    from.publish_snapshot_to(snapshot)
    into.import_from!(snapshot)
  end
  into.save
end

# `sender`'s changes, sent by objects as `/sync/up` takes them.
private def kl_up(sender : Burl::Database, home : Burl::Database) : Nil
  held = home.merkle.roots.map(&.hash)
  up = Burl::SyncExchange.up(sender, held, true)
  Burl::SyncExchange.lacking(home, up).should eq([] of String)
  pin = Burl::SyncExchange.ingest_up!(home, up)
  begin
    Burl::Import.apply_objects!(home, up, "sender")
  ensure
    Burl::SyncExchange.release_up!(home, pin)
  end
  home.save
end

describe "a line key over the limit from outside the file" do
  {"a file", "/sync/up"}.each do |road|
    it "is replaced when it arrives by #{road}" do
      kl_pair do |home, copy|
        kl_append(copy, "d")
        kl_key(copy, "d", KL_OVER)
        road == "a file" ? kl_merge(home, copy) : kl_up(copy, home)
        kl_texts(home).should eq(%w(a b c d))
        kl_longest(home).should be < 100
        kl_append(home, "e")
        kl_texts(home).should eq(%w(a b c d e))
        kl_longest(home).should be < 100
      end
    end

    it "is kept at exactly the limit, by #{road}" do
      kl_pair do |home, copy|
        kl_append(copy, "d")
        kl_key(copy, "d", KL_AT)
        road == "a file" ? kl_merge(home, copy) : kl_up(copy, home)
        kl_longest(home).should eq(Burl::SortKey::LINE_LIMIT)
      end
    end
  end

  it "keys home's own lines short when the sender's order is taken" do
    kl_pair do |home, copy|
      keys = copy.db.query_all("SELECT ordinal FROM blocks WHERE note_id = ? ORDER BY ordinal",
        kl_work(copy), as: String)
      # c, a, b, with a long key on the last.
      kl_key(copy, "b", KL_OVER)
      kl_key(copy, "c", keys[0][0, 1] + "1")
      kl_key(copy, "a", keys[1])
      kl_texts(copy).should eq(%w(c a b))
      kl_append(home, "d")
      kl_merge(home, copy)
      kl_texts(home).should eq(%w(c a b d))
      kl_longest(home).should be < 100
    end
  end

  it "is replaced in guidance too" do
    kl_pair do |home, copy|
      Burl::Guidance.new(copy.db).set(kl_work(copy), ["rule one", "rule two"])
      kl_key(copy, "rule two", KL_OVER, "guidance_blocks")
      kl_merge(home, copy)
      kl_texts(home, "guidance_blocks").should eq(["rule one", "rule two"])
      kl_longest(home, "guidance_blocks").should be < 100
    end
  end

  {1557, Burl::SortKey::LINE_LIMIT + 1}.each do |length|
    it "merges quietly between two copies that share a key of #{length}" do
      with_test_db do |home|
        Burl::Notes.new(home.db).create(nil, "Work", body: "a\nb\nc")
        home.save
        kl_key(home, "c", "z" * (length - 1) + "V")
        with_scratch_path do |path|
          home.publish_snapshot_to(path)
          copy = Burl::Database.open(path)
          begin
            kl_append(copy, "d")
            before = kl_keys(home)
            kl_merge(home, copy)
            kl_texts(home).should eq(%w(a b c d))
            home.merkle.root_hash.should eq(copy.merkle.root_hash)
            home.db.scalar("SELECT count(*) FROM merge_conflicts").should eq(0)
            # Under the limit every key stays as it was.
            kl_keys(home)[0, 3].should eq(before) if length <= Burl::SortKey::LINE_LIMIT
          ensure
            copy.close
          end
        end
      end
    end
  end

  it "is replaced in a payload burl_note_restore is given" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      tools = Burl::MCP::Tools.new(notes, db)
      note = Burl::Notes.new_stable_id
      tools.call("burl_note_restore", JSON.parse({
        notes:  [{id: 900, title: "Work", body: "one\ntwo", stable_id: note}],
        blocks: [{note_id: 900, ordinal: KL_OVER, text: "two", stable_id: "b" * 32},
                 {note_id: 900, ordinal: "V", text: "one", stable_id: "a" * 32}],
      }.to_json))
      kl_texts(db).should eq(%w(one two))
      kl_longest(db).should be < 100
      notes.blocks.of(kl_work(db)).map(&.stable_id).should eq(["a" * 32, "b" * 32])
    end
  end
end

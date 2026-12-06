require "./spec_helper"

# #432: a drain checks the source's objects before it adopts any of
# them. `Import.read_source` used to copy every row of `theirs.objects`
# and `theirs.object_edges` into home in a committed transaction of its
# own, before anything had looked at them, so a source whose bytes were
# wrong put those bytes into home under a hash that did not name them.
#
# Every example here builds an honest fork, lets the copy write a note
# of its own (so the copy holds objects home does not), tampers with the
# copy's store through a raw connection, and drains it. The refusal is
# the small half. The half with teeth is `fingerprint`: home's main file
# and WAL, and the copy, must be byte-for-byte what they were before the
# drain was asked.

private def with_tampered_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        Burl::Notes.new(copy.db).create(nil, "Planted", body: "after the fork")
      ensure
        copy.save
        copy.close
      end
      yield home, copy_path
    end
  end
end

# Tamper with a file at rest, with no burl in the way: foreign keys off
# (a raw connection's default), and closing the last connection folds
# the WAL back so the drain's at-rest gate still passes.
private def tamper(path : String, &)
  DB.open("sqlite3:#{path}") { |raw| yield raw }
  wal = "#{path}-wal"
  (File.exists?(wal) ? File.size(wal) : 0).should eq(0)
end

# The one block object only the copy holds: the "after the fork" line.
private def planted_block(raw : DB::Database) : Bytes
  raw.query_one("SELECT hash FROM objects WHERE kind = 'block' AND body LIKE '%after the fork%'", as: Bytes)
end

# Home's main file, home's WAL and the copy, hashed as bytes. A drain
# that wrote anything to home appends WAL frames (`wal_autocheckpoint`
# is 0), and a drain that consumed the copy rewrote it.
private def fingerprint(home : Burl::Database, copy_path : String) : Array(String)
  [home.path, "#{home.path}-wal", copy_path].map do |path|
    File.exists?(path) ? Digest::SHA256.hexdigest(File.read(path)) : "absent"
  end
end

private def object_rows(home : Burl::Database) : Int64
  home.db.scalar("SELECT count(*) FROM objects").as(Int64) +
    home.db.scalar("SELECT count(*) FROM object_edges").as(Int64)
end

# One refusal, asserted the same way for every tamper: refused with a
# one-line message matching `reason`, and nothing written anywhere.
private def expect_refused_untouched(home : Burl::Database, copy_path : String, reason : Regex)
  before = fingerprint(home, copy_path)
  rows = object_rows(home)
  imports = home.db.scalar("SELECT count(*) FROM imports").as(Int64)
  refusal = expect_raises(Burl::Import::Refused) { home.import_from!(copy_path) }
  message = refusal.message.not_nil!
  message.should match(reason)
  message.should_not contain('\n')
  message.chars.select { |c| c.ord > 127 }.should eq([] of Char)
  object_rows(home).should eq(rows)
  home.db.scalar("SELECT count(*) FROM imports").as(Int64).should eq(imports)
  fingerprint(home, copy_path).should eq(before)
end

private def edges_of(raw : DB::Database, hash : Bytes) : Array(Bytes)
  out = [] of Bytes
  raw.query("SELECT child_hash FROM object_edges WHERE parent_hash = ? ORDER BY seq", hash) do |rs|
    rs.each { out << rs.read(Bytes) }
  end
  out
end

private def body_of(raw : DB::Database, hash : Bytes) : String
  raw.query_one("SELECT body FROM objects WHERE hash = ?", hash, as: String)
end

private def note_hash(raw : DB::Database, title : String) : Bytes
  raw.query_one("SELECT h.hash FROM note_hashes h JOIN notes n ON n.id = h.note_id WHERE n.title = ?", title, as: Bytes)
end

# Write an object honestly hashed over `body` and `edges`, so that only
# a check other than the digest can refuse it.
private def mint(raw : DB::Database, kind : String, body : String, edges : Array(Bytes)) : Bytes
  hash = hash_bin(Burl::Merkle.digest(Burl::Merkle.preimage(body, edges.map { |e| hash_hex(e) })))
  raw.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, ?, ?, ?)",
    hash, kind, body.bytesize.to_i64, body
  edges.each_with_index do |edge, seq|
    raw.exec "INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)",
      hash, seq.to_i64, edge
  end
  hash
end

# Point `live` at a root identical to it but for one edge, honestly
# hashed, so the swapped-in object is reachable from the tree drained.
private def reroot(raw : DB::Database, old : Bytes, new : Bytes) : Nil
  root = raw.query_one("SELECT hash FROM merkle_roots WHERE name = 'live'", as: Bytes)
  swapped = mint(raw, "root", body_of(raw, root), edges_of(raw, root).map { |e| e == old ? new : e })
  raw.exec "UPDATE merkle_roots SET hash = ? WHERE name = 'live'", swapped
end

# A note body with no attachments, ending in its block and child counts.
private def note_body(blocks : String, children : String) : String
  "12:burl-note-v7,1:a,-1:k,1:t,8:markdown,---1:0,-1:0,1:0,1:0,#{blocks.bytesize}:#{blocks},#{children.bytesize}:#{children},"
end

describe "Import source validation (#432)" do
  # The instrument's two controls, before any example leans on it.
  it "the fingerprint moves on an honest drain and stays on a refusal that never wrote" do
    with_tampered_fork do |home, copy_path|
      before = fingerprint(home, copy_path)
      home.import_from!(copy_path).nothing_to_do.should be_false
      fingerprint(home, copy_path).should_not eq(before)
    end
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) { |raw| raw.exec "CREATE TABLE zz_from_a_later_build (id INTEGER PRIMARY KEY)" }
      expect_refused_untouched(home, copy_path, /zz_from_a_later_build/)
    end
  end

  it "refuses a body altered under its hash" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) do |raw|
        hash = planted_block(raw)
        raw.exec "UPDATE objects SET body = replace(body, 'after the fork', 'forged text!!'), " \
                 "size = length(CAST(replace(body, 'after the fork', 'forged text!!') AS BLOB)) WHERE hash = ?", hash
      end
      expect_refused_untouched(home, copy_path, /is not the digest of its body/)
      home.db.scalar("SELECT count(*) FROM objects WHERE body LIKE '%forged text%'").as(Int64).should eq(0)
    end
  end

  it "refuses a block the copy minted under a hash that is not its digest" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) do |raw|
        body = "13:burl-block-v1,32:#{"c" * 32},13:forged text!!,-"
        raw.exec "INSERT INTO objects (hash, kind, size, body) VALUES (randomblob(32), 'block', ?, ?)",
          body.bytesize.to_i64, body
      end
      expect_refused_untouched(home, copy_path, /is not the digest of its body/)
      home.db.scalar("SELECT count(*) FROM objects WHERE body LIKE '%forged text%'").as(Int64).should eq(0)
    end
  end

  # Kind against tag is not checked by `.validate_file_objects!`, and these two say why
  # rather than assert it away. Opening the scratch runs `Migrate`, whose
  # superseded-tag sweep drops every object not in the current tag for
  # its kind, and every object above it, from the *scratch*, so neither
  # reaches home whether or not that check runs. They are guards on
  # the sweep: if it stops covering a drain, these fail.
  it "a block relabelled as settings never reaches home (Migrate drops it and the root above it)" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) { |raw| raw.exec "UPDATE objects SET kind = 'settings' WHERE hash = ?", planted_block(raw) }
      expect_refused_untouched(home, copy_path, /no live merkle root/)
    end
  end

  it "a note object in a tag no parser reads (a v2 body) never reaches home" do
    with_tampered_fork do |home, copy_path|
      sid = "b" * 32
      body = "12:burl-note-v2,#{sid.bytesize}:#{sid},"
      tamper(copy_path) do |raw|
        raw.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
          Digest::SHA256.digest(body), body.bytesize.to_i64, body
      end
      home.import_from!(copy_path).nothing_to_do.should be_false
      home.db.scalar("SELECT count(*) FROM objects WHERE body = ?", body).as(Int64).should eq(0)
    end
  end

  it "refuses an object that names a child the source does not hold" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) { |raw| raw.exec "DELETE FROM objects WHERE hash = ?", planted_block(raw) }
      expect_refused_untouched(home, copy_path, /names [0-9a-f]{12}\S* at edge \d+, which neither file holds/)
    end
  end

  # Caught by `Migrate`'s foreign-key check on the scratch, which on
  # master escaped as a `Migrate::Error` rather than a refusal. This was
  # an edge with no object behind it, until the check left the edge
  # tables out (`import_fk_scope_spec.cr`); a `note_hashes` row naming
  # no object is the same refusal from a table still checked.
  it "refuses a row with no object behind it" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) do |raw|
        raw.exec "UPDATE note_hashes SET hash = randomblob(32) WHERE note_id = (SELECT min(note_id) FROM note_hashes)"
      end
      expect_refused_untouched(home, copy_path, /cannot be opened.*dangling references \(note_hashes -> objects/)
    end
  end

  # Two files can store one hash in different forms (ADR-0063), so the
  # source's rows under an object home holds are never compared with
  # home's and never copied: home keeps its own. An extra edge there
  # cannot reach home, and the drain carries the copy's real change.
  it "ignores an edge added under a root home already holds, and home's root keeps its rows" do
    with_tampered_fork do |home, copy_path|
      held = hash_bin(home.merkle.root_hash)
      rows = edges_of(home.db, held)
      tamper(copy_path) do |raw|
        raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 99, ?)",
          held, planted_block(raw)
      end
      home.import_from!(copy_path)
      # The fixture fired: the drain carried the copy's note.
      home.db.scalar("SELECT count(*) FROM notes WHERE title = 'Planted'").as(Int64).should eq(1)
      edges_of(home.db, held).should eq(rows)
    end
  end

  # The worst of this set before the drain checked held objects: home's
  # own note object gained an edge its body does not count, and stopped
  # parsing. Now home never takes the source's rows for it.
  it "ignores an edge added under a note home already holds, and home's note still parses" do
    with_tampered_fork do |home, copy_path|
      alpha = hash_hex(home.db.scalar("SELECT h.hash FROM note_hashes h JOIN notes n ON n.id = h.note_id WHERE n.title = 'Alpha'").as(Bytes))
      rows = edges_of(home.db, hash_bin(alpha))
      tamper(copy_path) do |raw|
        raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 99, ?)",
          hash_bin(alpha), planted_block(raw)
      end
      home.import_from!(copy_path)
      home.db.scalar("SELECT count(*) FROM notes WHERE title = 'Planted'").as(Int64).should eq(1)
      edges_of(home.db, hash_bin(alpha)).should eq(rows)
      home.merkle.note_object(alpha).title.should eq("Alpha")
    end
  end

  it "refuses a body count larger than the body could hold, without allocating it" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) do |raw|
        body = "16:burl-settings-v1,10:2000000000,"
        raw.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'settings', ?, ?)",
          Digest::SHA256.digest(body), body.bytesize.to_i64, body
      end
      expect_refused_untouched(home, copy_path, /pair count 2000000000 is more than the 0 bytes after it can hold/)
    end
  end

  it "refuses an object whose size column is not its body's" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) { |raw| raw.exec "UPDATE objects SET size = size + 1 WHERE hash = ?", planted_block(raw) }
      expect_refused_untouched(home, copy_path, /says it is \d+ bytes and its body is \d+/)
    end
  end

  # The next two are hashed honestly over what they carry, so only the
  # check named in each catches them.
  it "refuses an object whose edges skip a number" do
    with_tampered_fork do |home, copy_path|
      body = "16:burl-guidance-v1,1:1,"
      tamper(copy_path) do |raw|
        child = hash_hex(planted_block(raw))
        hash = Burl::Merkle.digest(Burl::Merkle.preimage(body, [child]))
        raw.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'guidance', ?, ?)",
          hash_bin(hash), body.bytesize.to_i64, body
        raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 5, ?)",
          hash_bin(hash), hash_bin(child)
      end
      expect_refused_untouched(home, copy_path, /edges are numbered 5 where 0 belongs/)
    end
  end

  it "refuses an object whose body counts fewer edges than it has" do
    with_tampered_fork do |home, copy_path|
      body = "16:burl-guidance-v1,1:0,"
      tamper(copy_path) do |raw|
        child = hash_hex(planted_block(raw))
        hash = Burl::Merkle.digest(Burl::Merkle.preimage(body, [child]))
        raw.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'guidance', ?, ?)",
          hash_bin(hash), body.bytesize.to_i64, body
        raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 0, ?)",
          hash_bin(hash), hash_bin(child)
      end
      expect_refused_untouched(home, copy_path, /names 0 block\(s\) but has 1 edge\(s\)/)
    end
  end

  # Hashed honestly all the way to the root, so only the kind of what
  # each edge names can refuse it. Without that check the drain succeeds,
  # the import keeps the root, and home's `#block_object` refuses the
  # note on every later read.
  it "refuses a note whose block slot names a note object" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) do |raw|
        planted = note_hash(raw, "Planted")
        alpha = note_hash(raw, "Alpha")
        forged = mint(raw, "note", body_of(raw, planted), edges_of(raw, planted).map { alpha })
        reroot(raw, planted, forged)
        raw.exec "UPDATE note_hashes SET hash = ? WHERE hash = ?", forged, planted
      end
      expect_refused_untouched(home, copy_path, /edge 0 names a note object where a block object belongs/)
    end
  end

  it "refuses a root whose child slot names a block object" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) { |raw| reroot(raw, note_hash(raw, "Planted"), planted_block(raw)) }
      expect_refused_untouched(home, copy_path, /names a block object where a note object belongs/)
    end
  end

  # The positive control for the edge kinds: a copy that no longer holds
  # objects home holds. Its new note names two blocks only home has, so
  # their kinds come from home's store, and the drain goes through.
  # The kind behind an edge is home's whenever home holds the child:
  # adoption keeps home's row and ignores the source's, which is never
  # checked (burl-support, #432 break pass). The copy drops Alpha, then
  # rewrites its own row for Alpha's note as a block that agrees with its
  # tag, and names that hash from a block slot.
  it "reads an edge's kind from home's row when both files hold the child" do
    with_tampered_fork do |home, copy_path|
      copy = Burl::Database.open(copy_path)
      begin
        notes = Burl::Notes.new(copy.db)
        notes.delete(notes.all.find! { |note| note.title == "Alpha" }.id)
      ensure
        copy.save
        copy.close
      end
      alpha = home.db.scalar(
        "SELECT h.hash FROM note_hashes h JOIN notes n ON n.id = h.note_id WHERE n.title = 'Alpha'").as(Bytes)
      tamper(copy_path) do |raw|
        disguise = "13:burl-block-v1,32:#{"e" * 32},8:disguise,-"
        # The copy's checkpoints between the fork and the delete still name
        # Alpha as a child note, and they are objects home lacks; drop them
        # so the block slot below is the only new edge naming that hash.
        fork = raw.query_one("SELECT hash FROM merkle_roots WHERE name LIKE 'fork:%'", as: Bytes)
        raw.query_all("SELECT parent_hash FROM object_edges WHERE child_hash = ?", alpha, as: Bytes).each do |root|
          next if root == fork
          raw.exec "DELETE FROM merkle_roots WHERE hash = ?", root
          raw.exec "DELETE FROM object_edges WHERE parent_hash = ?", root
          raw.exec "DELETE FROM objects WHERE hash = ?", root
        end
        raw.exec "DELETE FROM object_edges WHERE parent_hash = ?", alpha
        raw.exec "UPDATE objects SET kind = 'block', body = ?, size = ? WHERE hash = ?",
          disguise, disguise.bytesize.to_i64, alpha
        raw.scalar("SELECT changes()").as(Int64).should eq(1)
        planted = note_hash(raw, "Planted")
        forged = mint(raw, "note", body_of(raw, planted), edges_of(raw, planted).map { alpha })
        reroot(raw, planted, forged)
        raw.exec "UPDATE note_hashes SET hash = ? WHERE hash = ?", forged, planted
      end
      expect_refused_untouched(home, copy_path, /edge 0 names a note object where a block object belongs/)
    end
  end

  it "drains a copy whose new note names blocks only home holds" do
    with_tampered_fork do |home, copy_path|
      copy = Burl::Database.open(copy_path)
      begin
        blocks = Burl::Blocks.new(copy.db)
        alpha = Burl::Notes.new(copy.db).all.find! { |note| note.title == "Alpha" }
        blocks.set_text(blocks.of(alpha.id)[2].stable_id, "three, edited on the copy")
      ensure
        copy.save
        copy.close
      end
      tamper(copy_path) do |raw|
        raw.exec "DELETE FROM objects WHERE kind = 'block' AND (body LIKE '%,3:one,%' OR body LIKE '%,3:two,%')"
        raw.scalar("SELECT changes()").as(Int64).should eq(2)
      end
      home.import_from!(copy_path).nothing_to_do.should be_false
      Burl::Blocks.new(home.db).of(Burl::Notes.new(home.db).all.find! { |note| note.title == "Alpha" }.id).map(&.text)
        .should eq(["one", "two", "three, edited on the copy"])
    end
  end

  # Edge counts out of range used to raise ArgumentError, OverflowError
  # or Enumerable::EmptyError from the parser rather than a refusal
  # (burl-support, #432 break pass).
  it "refuses a note counting -1 blocks and one child too many" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) { |raw| mint(raw, "note", note_body("-1", "2"), [planted_block(raw)]) }
      expect_refused_untouched(home, copy_path, /block count -1 is not between 0 and the 1 edge\(s\) there are/)
    end
  end

  it "refuses a note counting Int32::MAX blocks" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) { |raw| mint(raw, "note", note_body(Int32::MAX.to_s, "1"), [planted_block(raw)]) }
      expect_refused_untouched(home, copy_path, /block count 2147483647 is not between 0 and/)
    end
  end

  it "refuses a root with a settings object and -1 children" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) { |raw| mint(raw, "root", "12:burl-tree-v3,+2:-1,", [] of Bytes) }
      expect_refused_untouched(home, copy_path, /child count -1 is not between 0 and the 0 edge\(s\) there are/)
    end
  end

  it "refuses a block that carries an edge" do
    with_tampered_fork do |home, copy_path|
      body = "13:burl-block-v1,32:#{"d" * 32},4:leaf,-"
      tamper(copy_path) do |raw|
        child = hash_hex(planted_block(raw))
        hash = Burl::Merkle.digest(Burl::Merkle.preimage(body, [child]))
        raw.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'block', ?, ?)",
          hash_bin(hash), body.bytesize.to_i64, body
        raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 0, ?)",
          hash_bin(hash), hash_bin(child)
      end
      expect_refused_untouched(home, copy_path, /is a block object and has 1 edge/)
    end
  end

  it "refuses the dry run the same way" do
    with_tampered_fork do |home, copy_path|
      tamper(copy_path) { |raw| raw.exec "DELETE FROM objects WHERE hash = ?", planted_block(raw) }
      before = fingerprint(home, copy_path)
      expect_raises(Burl::Import::Refused, /which neither file holds/) { home.import_report(copy_path) }
      fingerprint(home, copy_path).should eq(before)
    end
  end

  # The bound on its own, below the drain: a count is held to the bytes
  # left in the body, so nothing is sized by a number the body cannot
  # back. The 2,000,000,000 pairs fit an `Int32`, which is what made the
  # allocation reachable; thirteen digits already failed `to_i?`.
  it "holds a settings body's pair count to the bytes after it" do
    expect_raises(Burl::Merkle::Error, /pair count 2000000000 is more than the 8 bytes after it can hold/) do
      Burl::Merkle.parse_settings("x", "16:burl-settings-v1,10:2000000000,1:k,1:v,")
    end
    Burl::Merkle.parse_settings("x", "16:burl-settings-v1,1:1,1:k,1:v,").pairs.should eq([{"k", "v"}])
  end

  it "holds a note body's attachment counts to the bytes after them" do
    head = "12:burl-note-v7,1:a,-1:k,1:t,8:markdown,---1:0,-"
    expect_raises(Burl::Merkle::Error, /file count 2000000000 is more than/) do
      Burl::Merkle.parse_note("x", "#{head}10:2000000000,1:0,1:0,1:0,1:0,", [] of String)
    end
    expect_raises(Burl::Merkle::Error, /linked file count 9 is more than/) do
      Burl::Merkle.parse_note("x", "#{head}1:0,1:9,1:0,1:0,1:0,", [] of String)
    end
    expect_raises(Burl::Merkle::Error, /shortcut count 9 is more than/) do
      Burl::Merkle.parse_note("x", "#{head}1:0,1:0,1:9,1:0,1:0,", [] of String)
    end
    Burl::Merkle.parse_note("x", "#{head}1:0,1:0,1:0,1:0,1:0,", [] of String).title.should eq("t")
  end
end

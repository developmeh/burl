require "./spec_helper"

# Plan 281, the dense pass's survivor (Paul, 2026-11-19: "Time-ordered
# names"). `#prune_checkpoints!` keeps each bucket's newest by
# `created_at DESC, name DESC`, and `created_at` has millisecond
# precision, so in a tie the name decides. Names were random, so the
# survivor was a coin toss (seen_spec's dense pass, 13 of 40 with the tie
# forced). `Merkle.checkpoint_name` orders by when the checkpoint was made.

# Saves `count` different trees, each of which names a checkpoint, and
# returns their hashes in the order they were made.
private def checkpoints(db : Burl::Database, count : Int32) : Array(String)
  notes = Burl::Notes.new(db.db)
  note = notes.create(nil, "A", body: "0")
  db.save
  db.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
  Array.new(count) do |i|
    notes.set_body(note.id, "body #{i + 1}")
    db.save
    db.merkle.root_hash
  end
end

# Every checkpoint in one millisecond, as a fast machine writes them.
private def tie_checkpoints!(db : Burl::Database) : Nil
  db.db.exec("UPDATE merkle_roots SET created_at = (SELECT max(created_at) FROM merkle_roots WHERE kind = 'checkpoint') WHERE kind = 'checkpoint'")
  db.db.scalar("SELECT COUNT(DISTINCT created_at) FROM merkle_roots WHERE kind = 'checkpoint'").as(Int64)
    .should eq(1) # the fixture fired: they all tie
end

private def survivors(db : Burl::Database) : Array({String, String})
  rows = [] of {String, String}
  db.db.query("SELECT name, lower(hex(hash)) FROM merkle_roots WHERE kind = 'checkpoint' ORDER BY name") do |rs|
    rs.each { rows << {rs.read(String), rs.read(String)} }
  end
  rows
end

describe "Merkle.checkpoint_name" do
  it "keeps the newest checkpoint when every one of them is in one millisecond" do
    with_test_db do |db|
      made = checkpoints(db, 8)
      tie_checkpoints!(db)
      # The order every reader uses is the order they were made in.
      db.db.query_all("SELECT lower(hex(hash)) FROM merkle_roots WHERE kind = 'checkpoint' ORDER BY created_at DESC, name DESC", as: String)
        .should eq(made.reverse)
      db.merkle.prune_checkpoints!(0, 3650, 3650)
      survivors(db).map(&.[1]).should eq([made.last])
    end
  end

  # The prune's promise: two copies that hold the same rows keep the same
  # survivor. The copy's rows are written back in reverse, so its rowids
  # run the other way; a tie broken on rowid would split the two.
  it "keeps the same survivor in two copies holding the same rows" do
    with_test_db do |home|
      made = checkpoints(home, 4)
      tie_checkpoints!(home)
      with_scratch_path do |copy_path|
        home.publish_snapshot_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          rows = [] of {String, Bytes, String, String}
          copy.db.query("SELECT name, hash, kind, created_at FROM merkle_roots WHERE kind = 'checkpoint' ORDER BY rowid") do |rs|
            rs.each { rows << {rs.read(String), rs.read(Bytes), rs.read(String), rs.read(String)} }
          end
          copy.db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
          rows.reverse_each do |name, hash, kind, at|
            copy.db.exec("INSERT INTO merkle_roots (name, hash, kind, created_at) VALUES (?, ?, ?, ?)", name, hash, kind, at)
          end
          # The fixture fired: the copy's rowid order is home's reversed.
          home_order = home.db.query_all("SELECT name FROM merkle_roots WHERE kind = 'checkpoint' ORDER BY rowid", as: String)
          copy.db.query_all("SELECT name FROM merkle_roots WHERE kind = 'checkpoint' ORDER BY rowid", as: String)
            .should eq(home_order.reverse)

          home.merkle.prune_checkpoints!(0, 3650, 3650)
          copy.merkle.prune_checkpoints!(0, 3650, 3650)
          survivors(copy).should eq(survivors(home))
          survivors(home).map(&.[1]).should eq([made.last])
        ensure
          copy.close
        end
      end
    end
  end

  it "is 32 hex digits after `checkpoint:`, as the random names were" do
    name = Burl::Merkle.checkpoint_name
    name.should match(/\Acheckpoint:[0-9a-f]{32}\z/)
  end

  it "orders names made in one nanosecond as they were made" do
    at = Time.utc
    names = Array.new(5) { Burl::Merkle.checkpoint_name(at) }
    names.sort.should eq(names)
    names.uniq.size.should eq(5)
  end
end

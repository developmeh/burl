require "./spec_helper"

# Two sibling notes under one sort key (SYNC-TWINS). The tree hash orders
# children by the key alone, so twins come in rowid order, which differs from
# file to file. No write leaves two, and a file that holds two is repaired
# when it is opened to be written: the smallest stable id keeps the key, and
# every other takes the key with its own suffix. Helpers are prefixed `tw_`,
# since every backend spec shares one binary.

private def tw_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Work", body: "w")
      yield db, path
    ensure
      db.close
    end
  end
end

private def tw_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |note| note.title == title }
end

private def tw_child(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).create(tw_note(db, "Work").id, title)
end

private def tw_key(db : Burl::Database, title : String) : String
  db.db.query_one("SELECT sort_key FROM notes WHERE title = ?", title, as: String)
end

# Gives `others` the key of `first`, as an older burl could leave them.
private def tw_twin(db : Burl::Database, first : String, *others : String) : Nil
  others.each do |other|
    db.db.exec("UPDATE notes SET sort_key = (SELECT sort_key FROM notes WHERE title = ?) WHERE title = ?", first, other)
  end
  db.merkle.rebuild!
  db.save
end

private def tw_twins(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM (SELECT 1 FROM notes GROUP BY parent_id, sort_key HAVING count(*) > 1)").as(Int64)
end

# What each of `titles`, all under `key`, is to hold after the repair.
private def tw_repaired(db : Burl::Database, key : String, titles : Array(String)) : Hash(String, String)
  notes = titles.map { |title| tw_note(db, title) }
  keeps = notes.min_by(&.stable_id)
  notes.to_h do |note|
    {note.title, note == keeps ? key : key + Burl::SortKey.suffix_for(note.stable_id)}
  end
end

private def tw_keys(db : Burl::Database, titles : Array(String)) : Hash(String, String)
  titles.to_h { |title| {title, tw_key(db, title)} }
end

private def tw_reopen(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

# Rewrites the note objects under a tag a later build would use.
private def tw_wind_forward(db : DB::Database) : Nil
  future = "burl-note-v#{Burl::Merkle.note_tags.max_of { |t| Burl::Merkle.split_tag(t).not_nil![1] } + 1}"
  db.query_all("SELECT hex(hash), body FROM objects WHERE kind = 'note'", as: {String, String}).each do |(hex, body)|
    ahead = "#{future.bytesize}:#{future}," + body.byte_slice(body.index!(',') + 1)
    hash = Burl::Merkle.digest(ahead)
    db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
      Burl::Merkle.bin(hash), ahead.bytesize, ahead
    db.exec "UPDATE note_hashes SET hash = ? WHERE hex(hash) = ?", Burl::Merkle.bin(hash), hex
  end
end

# A file holding a pair, and two snapshots of it, none of them opened since.
private def tw_two_copies(&)
  tw_file do |db, _path|
    tw_child(db, "A")
    tw_child(db, "B")
    tw_twin(db, "A", "B")
    # An older burl's write is a tree both copies name; without one a merge
    # parts from before the pair, when B had a key of its own.
    db.merkle.retain!("twins")
    db.save
    with_scratch_path do |one|
      with_scratch_path do |two|
        db.publish_snapshot_to(one)
        db.publish_snapshot_to(two)
        yield one, two
      end
    end
  end
end

# Two snapshots that hold a pair no tree they share has: put in as rows, so
# that neither note is in any recorded root.
private def tw_unparted_copies(&)
  tw_file do |db, _path|
    work = tw_note(db, "Work")
    key = Burl::Notes.new(db.db).next_sort_key(work.id)
    %w(A B).each do |title|
      db.db.exec("INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (?, ?, ?, ?)",
        work.id, key, title, Random::Secure.hex(16))
    end
    db.merkle.rebuild!
    db.save
    with_scratch_path do |one|
      with_scratch_path do |two|
        db.publish_snapshot_to(one)
        db.publish_snapshot_to(two)
        yield one, two
      end
    end
  end
end

private def tw_merge(into : Burl::Database, from : Burl::Database) : Nil
  from.save
  with_scratch_path do |snapshot|
    from.publish_snapshot_to(snapshot)
    into.import_from!(snapshot)
  end
end

private def tw_conflicts(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM merge_conflicts").as(Int64)
end

describe "two sibling notes under one sort key (SYNC-TWINS)" do
  {["A", "B"], ["A", "B", "C"]}.each do |titles|
    it "moves all but the first of #{titles.size} when the file is opened" do
      tw_file do |db, path|
        titles.each { |title| tw_child(db, title) }
        tw_twin(db, titles.first, *{titles[1], titles.last})
        expected = tw_repaired(db, tw_key(db, "A"), titles)
        db.close
        tw_reopen(path) do |again|
          tw_keys(again, titles).should eq(expected)
          again.merkle.consistent?.should be_true
        end
      end
    end
  end

  it "leaves a file opened defensively, and one opened to read, as it found them" do
    tw_two_copies do |one, two|
      defensive = Burl::Database.open(one, defensive: true)
      tw_twins(defensive).should eq(1)
      defensive.close
      reader = Burl::Database.open_reader(two)
      tw_twins(reader).should eq(1)
      reader.close
    end
  end

  it "leaves a file locked down on disk as it found it" do
    tw_two_copies do |one, _two|
      File.chmod(one, 0o444)
      begin
        tw_reopen(one) { |db| tw_twins(db).should eq(1) }
      ensure
        File.chmod(one, 0o644)
      end
    end
  end

  it "gives a new note another key than the one it is asked to take" do
    tw_file do |db, _path|
      a = tw_child(db, "A")
      Burl::Notes.new(db.db).create(tw_note(db, "Work").id, "B", sort_key: a.sort_key)
      tw_twins(db).should eq(0)
      tw_key(db, "A").should eq(a.sort_key)
    end
  end

  it "makes none when a note is restored after its key was given again" do
    tw_file do |db, _path|
      notes = Burl::Notes.new(db.db)
      first = tw_child(db, "A")
      Burl::Deleted.trash!(notes, first.id)
      tw_child(db, "B").sort_key.should eq(first.sort_key)
      Burl::Deleted.restore!(notes, first.id)
      tw_twins(db).should eq(0)
    end
  end

  it "makes none when the undo of a delete puts a note back" do
    tw_file do |db, _path|
      notes = Burl::Notes.new(db.db)
      first = tw_child(db, "A")
      # Keeps A's row id from being given again, which the undo asks for.
      notes.create(nil, "Elsewhere")
      notes.delete(first.id)
      tw_child(db, "B").sort_key.should eq(first.sort_key)
      notes.restore(first)
      tw_twins(db).should eq(0)
    end
  end

  it "makes none when a note moves back to a key given since" do
    tw_file do |db, _path|
      notes = Burl::Notes.new(db.db)
      first = tw_child(db, "A")
      work = tw_note(db, "Work")
      notes.move(first.id, nil, notes.next_sort_key(nil))
      tw_child(db, "B").sort_key.should eq(first.sort_key)
      notes.move(first.id, work.id, first.sort_key)
      tw_twins(db).should eq(0)
    end
  end

  it "reverts to a root that holds a pair, and leaves none" do
    tw_file do |db, path|
      tw_child(db, "A")
      tw_child(db, "B")
      tw_twin(db, "A", "B")
      name = db.merkle.retain!("twins")
      db.save
      db.close
      tw_reopen(path) do |again|
        Burl::Checkout.revert!(again, name)
        tw_twins(again).should eq(0)
        again.merkle.consistent?.should be_true
      end
    end
  end

  it "leaves a file in a newer format as it found it" do
    tw_two_copies do |one, _two|
      DB.open("sqlite3://#{one}") { |raw| tw_wind_forward(raw) }
      tw_reopen(one) { |db| tw_twins(db).should eq(1) }
    end
  end

  # An older burl's copy holds the pair; this file has neither note yet.
  it "moves a pair apart that a merge brings in" do
    tw_file do |db, _path|
      with_scratch_path do |copy_path|
        db.publish_snapshot_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          tw_child(copy, "A")
          tw_child(copy, "B")
          tw_twin(copy, "A", "B")
          expected = tw_repaired(copy, tw_key(copy, "A"), ["A", "B"])
          db.import_from!(copy_path)
          tw_keys(db, ["A", "B"]).should eq(expected)
          db.merkle.consistent?.should be_true
          moved = {"A", "B"}.map { |title| tw_note(db, title) }.max_by(&.stable_id)
          rows = Burl::NoteHistory.list(db.db, db.merkle, moved.stable_id)
          rows.select { |row| row.entry.kind == "move" }.map(&.detail)
            .should eq(["had the same place as \"#{moved.title == "A" ? "B" : "A"}\""])
        ensure
          copy.close
        end
      end
    end
  end

  it "gives a fork no pair" do
    tw_file do |db, _path|
      tw_child(db, "A")
      tw_child(db, "B")
      tw_twin(db, "A", "B")
      with_scratch_path do |fork_path|
        Burl::Fork.write!(db, tw_note(db, "Work").id, fork_path)
        fork = Burl::Database.open_reader(fork_path)
        begin
          tw_twins(fork).should eq(0)
        ensure
          fork.close
        end
      end
    end
  end
  it "says in the moved note's history why it moved" do
    tw_two_copies do |one, _two|
      tw_reopen(one) do |db|
        moved = {"A", "B"}.map { |title| tw_note(db, title) }.max_by(&.stable_id)
        keeper = moved.title == "A" ? "B" : "A"
        entry = Burl::NoteHistory.list(db.db, db.merkle, moved.stable_id).first
        {entry.title, entry.detail}.should eq({"#{moved.title} moved", "had the same place as \"#{keeper}\""})
      end
    end
  end
  # Two computers open the same pair and sync.
  it "repairs two copies alike, so that a merge asks nothing" do
    tw_two_copies do |one, two|
      tw_reopen(one) do |home|
        tw_reopen(two) do |other|
          home.merkle.root_hash.should eq(other.merkle.root_hash)
          home.import_from!(two)
          tw_conflicts(home).should eq(0)
          tw_twins(home).should eq(0)
          home.merkle.root_hash.should eq(other.merkle.root_hash)
        end
      end
    end
  end

  # One side repaired; the other, an older burl, moved the same note.
  it "lets a move on the other side win over a repair" do
    tw_two_copies do |one, two|
      tw_reopen(one) do |home|
        # An older burl, which repairs nothing.
        other = Burl::Database.open(two, repair: false)
        begin
          title = {"A", "B"}.map { |each| tw_note(other, each) }.max_by(&.stable_id).title
          notes = Burl::Notes.new(other.db)
          work = tw_note(other, "Work").id
          notes.move(tw_note(other, title).id, work, notes.next_sort_key(work))
          other.save
          with_scratch_path do |snapshot|
            other.publish_snapshot_to(snapshot)
            home.import_from!(snapshot)
          end
          tw_conflicts(home).should eq(0)
          tw_key(home, title).should eq(tw_key(other, title))
        ensure
          other.close
        end
      end
    end
  end
  # The older side only writes in the note: nobody moved it.
  it "keeps a repair when the other side changed the note and not its place" do
    tw_two_copies do |one, two|
      tw_reopen(one) do |home|
        moved = {"A", "B"}.map { |title| tw_note(home, title) }.max_by(&.stable_id)
        other = Burl::Database.open(two, repair: false)
        begin
          Burl::Notes.new(other.db).set_body(tw_note(other, moved.title).id, "from the older side")
          other.save
          with_scratch_path do |snapshot|
            other.publish_snapshot_to(snapshot)
            home.import_from!(snapshot)
          end
          tw_note(home, moved.title).body.should eq("from the older side")
          tw_key(home, moved.title).should eq(moved.sort_key)
          tw_conflicts(home).should eq(0)
          rows = Burl::NoteHistory.list(home.db, home.merkle, moved.stable_id)
          rows.count { |row| row.entry.kind == "move" }.should eq(1)
        ensure
          other.close
        end
      end
    end
  end
  # The pair is newer than any tree the two share, and one side has moved one
  # of the two apart. Nobody moved anything, so nothing is asked.
  {true, false}.each do |home_repaired|
    it "asks nothing of a pair neither shared tree has, #{home_repaired ? "home" : "the other side"} repaired" do
      tw_unparted_copies do |one, two|
        home = Burl::Database.open(one, repair: home_repaired)
        other = Burl::Database.open(two, repair: !home_repaired)
        begin
          tw_merge(home, other)
          tw_conflicts(home).should eq(0)
          tw_twins(home).should eq(0)
          tw_merge(other, home)
          tw_conflicts(other).should eq(0)
          other.merkle.root_hash.should eq(home.merkle.root_hash)
        ensure
          home.close
          other.close
        end
      end
    end
  end
  it "lengthens a repaired key again when a sibling holds it already" do
    tw_file do |db, path|
      %w(A B C).each { |title| tw_child(db, title) }
      tw_twin(db, "A", "B")
      key = tw_key(db, "A")
      moved = {"A", "B"}.map { |title| tw_note(db, title) }.max_by(&.stable_id)
      suffix = Burl::SortKey.suffix_for(moved.stable_id)
      db.db.exec("UPDATE notes SET sort_key = ? WHERE title = 'C'", key + suffix)
      db.merkle.rebuild!
      db.save
      db.close
      tw_reopen(path) do |again|
        tw_key(again, moved.title).should eq(key + suffix + suffix)
        tw_key(again, "C").should eq(key + suffix)
        tw_twins(again).should eq(0)
      end
    end
  end

  # A twin under a twin: both parents are rehashed, and the one above twice.
  it "repairs pairs at two depths and leaves the tree consistent" do
    tw_file do |db, path|
      tw_child(db, "A")
      tw_child(db, "B")
      notes = Burl::Notes.new(db.db)
      %w(C D).each { |title| notes.create(tw_note(db, "B").id, title) }
      tw_twin(db, "A", "B")
      tw_twin(db, "C", "D")
      db.close
      tw_reopen(path) do |again|
        tw_twins(again).should eq(0)
        again.merkle.consistent?.should be_true
      end
    end
  end

  # Signed rows are for lines of text, and a repair changes none, so it has
  # no signature, and a phone does not count it as waiting to be sent.
  it "records no write of its own" do
    tw_two_copies do |one, _two|
      before = DB.open("sqlite3://#{one}") { |raw| Burl::Attribution.last_write(raw) }
      was = Burl::Attribution.process
      begin
        Burl::Attribution.process = Burl::Attribution.person("ui")
        tw_reopen(one) do |db|
          tw_twins(db).should eq(0)
          Burl::Attribution.last_write(db.db).should eq(before)
        end
      ensure
        Burl::Attribution.process = was
      end
    end
  end

  it "starts no triggered recipe" do
    tw_two_copies do |one, _two|
      reader = Burl::Database.open_reader(one)
      entry = begin
        notes = Burl::Notes.new(reader.db)
        Burl::Recipe::Trigger.look(notes, notes.all.find! { |note| note.title == "Work" })
      ensure
        reader.close
      end
      tw_reopen(one) do |db|
        tw_twins(db).should eq(0)
        Burl::Recipe::Trigger.changes(Burl::Notes.new(db.db), entry).should be_empty
      end
    end
  end

  it "leaves a copy's notes where they are when an import records itself on it" do
    tw_file do |db, _path|
      with_scratch_path do |copy_path|
        db.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          tw_child(copy, "A")
          tw_child(copy, "B")
          tw_twin(copy, "A", "B")
        ensure
          copy.close
        end
        db.import_from!(copy_path)
        tw_twins(db).should eq(0)
        theirs = Burl::Database.open_reader(copy_path)
        begin
          tw_twins(theirs).should eq(1)
        ensure
          theirs.close
        end
      end
    end
  end
end

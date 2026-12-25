require "./spec_helper"

# What each held fork holds is read for all forks at once. The oracle is the
# query one fork was asked by itself before, kept here word for word.

private def fhs_one(db : Burl::Database, name : String) : Int64
  db.db.scalar(<<-SQL, name, name).as(Int64)
    WITH RECURSIVE
    others(hash) AS (
        SELECT hash FROM merkle_roots WHERE name <> ?
        UNION SELECT base_hash FROM merge_conflicts WHERE (resolved_at IS NULL OR resolution = 'superseded') AND base_hash IS NOT NULL
        UNION SELECT mine_hash FROM merge_conflicts WHERE (resolved_at IS NULL OR resolution = 'superseded') AND mine_hash IS NOT NULL
        UNION SELECT theirs_hash FROM merge_conflicts WHERE (resolved_at IS NULL OR resolution = 'superseded')
        UNION SELECT version FROM note_log WHERE version IS NOT NULL
        UNION SELECT guidance_hash FROM guidance_acceptance
        UNION SELECT guidance_hash FROM guidance_writes
        UNION SELECT merged_root FROM (#{Burl::Merkle::RESULT_ROOTS})
        UNION SELECT e.child_hash FROM object_edges e JOIN others r ON e.parent_hash = r.hash
    ),
    mine(hash) AS (
        SELECT hash FROM merkle_roots WHERE name = ?
        UNION SELECT e.child_hash FROM object_edges e JOIN mine r ON e.parent_hash = r.hash
    )
    SELECT coalesce(sum(o.size), 0) FROM mine m JOIN objects o ON o.hash = m.hash
    WHERE m.hash NOT IN (SELECT hash FROM others)
    SQL
end

private def fhs_serve(db : Burl::Database, note_id : Int64) : String
  Burl::PrivateTemp.within(Dir.tempdir, "fork.burl", "burl-spec-fork") do |path|
    Burl::Fork.write!(db, note_id, path, reason: Burl::Fork::SERVED_REASON).copy_id
  end
end

# Three forks: two of one note with nothing changed between, so they share
# what they keep, and one of another note; then both notes are edited.
private def fhs_forks(& : Burl::Database, Array(String) ->)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      first = notes.create(nil, "First", body: "one two three")
      notes.create(first.id, "Child", body: "a child of the first")
      second = notes.create(nil, "Second", body: "four five six")
      db.save
      ids = [fhs_serve(db, first.id), fhs_serve(db, first.id), fhs_serve(db, second.id)]
      notes.append_body(first.id, "after the fork")
      notes.append_body(second.id, "after the fork, too")
      db.save
      yield db, ids
    ensure
      db.close
    end
  end
end

describe "what each held fork holds, read for all of them at once" do
  it "gives every fork the bytes it was given by itself, shared ones counted for none" do
    fhs_forks do |db, ids|
      sizes = Burl::Fork.held_sizes(db, ids)
      sizes.should eq(ids.to_h { |id| {id, fhs_one(db, "fork:#{id}")} })
      sizes.values.count(&.> 0).should be > 0
      Burl::Fork.held(db, ids.last)[1].should eq(sizes[ids.last])
    end
  end

  it "has no entry for a fork that was forgotten" do
    fhs_forks do |db, ids|
      db.forget_copy!(ids[0]).should be_true
      Burl::Fork.held_sizes(db, ids).keys.sort.should eq(ids[1..].sort)
    end
  end

  it "lists the forks without their sizes, in the order the full list has" do
    fhs_forks do |db, ids|
      listed = Burl::Fork.listed_forks(db)
      listed.map(&.copy_id).sort.should eq(ids.sort)
      held = Burl::Fork.held_forks(db)
      held.map { |f| {f.copy_id, f.note, f.created_at, f.consumed_at} }
        .should eq(listed.map { |f| {f.copy_id, f.note, f.created_at, f.consumed_at} })
      held.map(&.bytes).should eq(listed.map { |f| fhs_one(db, "fork:#{f.copy_id}") })
    end
  end

  it "stops a read on a reader told to, and only then" do
    fhs_forks do |db, ids|
      reader = Burl::Database.open_reader(db.path, read_only: true)
      begin
        stale = false
        reader.stop_reads_when { stale }
        Burl::Fork.held_sizes(reader, ids).size.should eq(3)
        stale = true
        expect_raises(SQLite3::Exception, /interrupted/) { Burl::Fork.held_sizes(reader, ids) }
      ensure
        reader.close
      end
    end
  end
end

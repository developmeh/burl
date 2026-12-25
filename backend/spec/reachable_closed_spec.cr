require "./spec_helper"

# SENDINGEST (plan 411): a drain whose copy's root is one of home's roots
# adopts nothing and skips the walk of the copy's tree
# (`Import.file_scope`). That is only sound if everything reachable from
# home's roots is held with every object under it. These examples hold
# that after each operation that deletes or rewrites objects or edges,
# show that it does **not** hold for an object nothing reaches (the
# reason the fast path asks for a root, never for any held object), and
# answer which no-change drains take the fast path. Helpers are prefixed
# `rcs_`, since every backend spec shares one binary.

# Edges from a reachable object to an object the store lacks, plus
# reachable hashes the store lacks. Zero is "reachable is closed".
private def rcs_dangling_reachable(db : Burl::Database) : Int64
  db.db.query_one(<<-SQL, as: Int64)
    #{Burl::Merkle::REACHABLE_CTE}
    SELECT (SELECT count(*) FROM reachable r CROSS JOIN object_edges e ON e.parent_hash = r.hash
             WHERE NOT EXISTS (SELECT 1 FROM objects o WHERE o.hash = e.child_hash))
         + (SELECT count(*) FROM reachable r
             WHERE NOT EXISTS (SELECT 1 FROM objects o WHERE o.hash = r.hash))
    SQL
end

# Edges from any held object to an object the store lacks: the control
# that shows the check above can see a dangling edge at all.
private def rcs_dangling_held(db : Burl::Database) : Int64
  db.db.query_one(<<-SQL, as: Int64)
    SELECT count(*) FROM object_edges e
     WHERE NOT EXISTS (SELECT 1 FROM objects o WHERE o.hash = e.child_hash)
    SQL
end

# A notebook with history: a parent with two children, edited across
# several saves, one child deleted, so there are older trees, older note
# versions and log rows for every operation to work on.
private def rcs_with_history(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    parent = notes.create(nil, "Parent", body: "top")
    kept = notes.create(parent.id, "Kept", body: "one\ntwo")
    gone = notes.create(parent.id, "Gone", body: "three")
    db.save
    4.times do |i|
      notes.set_body(kept.id, "one\ntwo\nedit #{i}")
      notes.set_body(parent.id, "top #{i}")
      db.save
    end
    notes.delete(gone.id)
    db.save
    rcs_dangling_reachable(db).should eq(0)
    yield db, notes
  end
end

private def rcs_live_root(path : String) : String
  DB.open("sqlite3:#{path}") do |raw|
    Burl::Merkle.hex(raw.query_one("SELECT hash FROM merkle_roots WHERE name = 'live'", as: Bytes))
  end
end

# Home's and the copy's stores, the copy opened read-only as a drain
# opens it.
private def rcs_stores(home : Burl::Database, copy_path : String, & : DB::Connection, Burl::Merkle, Burl::Merkle ->) : Nil
  copy = Burl::Database.open_reader(copy_path, read_only: true)
  begin
    home.db.using_connection do |conn|
      copy.db.using_connection do |tconn|
        yield conn, Burl::Merkle.new(conn), Burl::Merkle.new(tconn)
      end
    end
  ensure
    copy.close
  end
end

# Deletes the objects of one note that nothing reaches, and no one else's,
# so an older object is left naming what is gone.
private def rcs_drop_unreached(db : Burl::Database, stable_id : String) : Int32
  kept = db.db.query_all("#{Burl::Merkle::REACHABLE_CTE} SELECT hash FROM reachable", as: Bytes).map(&.hexstring).to_set
  gone = db.merkle.note_object_hashes(stable_id).reject { |hash| kept.includes?(hash) }
  db.db.exec "INSERT INTO object_delete_allowed DEFAULT VALUES"
  gone.each { |hash| db.db.exec "DELETE FROM objects WHERE hash = ?", hash.hexbytes }
  db.db.exec "DELETE FROM object_delete_allowed"
  gone.size
end

describe "Reachable objects stay closed (SENDINGEST, plan 411)" do
  it "after gc!, and after each of its batches" do
    rcs_with_history do |db, _|
      db.db.exec "DELETE FROM merkle_roots WHERE name <> 'live'"
      after_batches = [] of Int64
      db.merkle.gc!(batch: 2, on_batch: ->(_s : Float64) { after_batches << rcs_dangling_reachable(db); nil }).should be > 0
      after_batches.size.should be > 1
      after_batches.uniq.should eq([0_i64])
      rcs_dangling_reachable(db).should eq(0)
    end
  end

  it "after gc! of an archived note" do
    rcs_with_history do |db, notes|
      kept = notes.all.find! { |n| n.title == "Kept" }
      Burl::Archive.archive!(notes, kept.id)
      db.merkle.gc!
      rcs_dangling_reachable(db).should eq(0)
    end
  end

  it "after compact!, every kind of root thinned to nothing" do
    rcs_with_history do |db, _|
      db.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
        checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0)
      rcs_dangling_reachable(db).should eq(0)
    end
  end

  it "after Checkout.revert! to an older tree, then a compaction" do
    rcs_with_history do |db, _|
      older = db.merkle.roots.reject(&.name.==(Burl::Merkle::LIVE_ROOT)).first
      Burl::Checkout.revert!(db, older.name)
      rcs_dangling_reachable(db).should eq(0)
      db.compact!(history_keep: 0, history_max_age_days: 0)
      rcs_dangling_reachable(db).should eq(0)
    end
  end

  it "after EdgeLists.flatten! of every delta" do
    rcs_with_history do |db, _|
      db.db.using_connection { |conn| Burl::EdgeLists.flatten!(conn) }
      rcs_dangling_reachable(db).should eq(0)
    end
  end

  it "after a drain, then prune_undo! of it" do
    rcs_with_history do |home, notes|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          copy_notes = Burl::Notes.new(copy.db)
          kept = copy_notes.all.find! { |n| n.title == "Kept" }
          copy_notes.set_body(kept.id, "from the copy")
        ensure
          copy.save
          copy.close
        end
        Burl::Import.apply!(home, copy_path).nothing_to_do.should be_false
        rcs_dangling_reachable(home).should eq(0)
        Burl::Conflicts.prune_undo!(home, 0)
        home.compact!(history_keep: 0, history_max_age_days: 0, consumed_keep_days: 0)
        rcs_dangling_reachable(home).should eq(0)
      end
    end
  end

  it "after strip_copy! on a copy" do
    rcs_with_history do |home, _|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        Burl::NoteLog.strip_copy!(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          rcs_dangling_reachable(copy).should eq(0)
        ensure
          copy.close
        end
      end
    end
  end

  it "after an adoption that raised halfway, rolled back whole" do
    rcs_with_history do |home, _|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          copy_notes = Burl::Notes.new(copy.db)
          copy_notes.create(nil, "Planted", body: "after the fork\nand a second line")
        ensure
          copy.save
          copy.close
        end
        root = rcs_live_root(copy_path)
        held = home.db.query_one("SELECT count(*) FROM objects", as: Int64)
        rcs_stores(home, copy_path) do |conn, home_store, store|
          checked = Burl::Import.validate_file_objects!(home_store, store, root)
          checked.size.should be > 1
          # The objects go in first, then their edges: fail on the
          # first edge, so every object is in and no edge is.
          conn.exec <<-SQL
            CREATE TEMP TRIGGER rcs_fail BEFORE INSERT ON main.object_edges
            BEGIN SELECT RAISE(ABORT, 'rcs: halfway'); END
            SQL
          begin
            expect_raises(Exception, /rcs: halfway/) do
              Burl::Import.adopt_file!(conn, home_store, store, root, checked)
            end
          ensure
            conn.exec "DROP TRIGGER IF EXISTS temp.rcs_fail"
          end
        end
        home.db.query_one("SELECT count(*) FROM objects", as: Int64).should eq(held)
        rcs_dangling_reachable(home).should eq(0)
        rcs_dangling_held(home).should eq(0)
      end
    end
  end

  # The counterexample. A held object nothing reaches can name a child
  # the store lacks, so a walk that stopped at any held object would be
  # unsound: only a root (or what a root reaches) vouches for its tree.
  it "does not hold for an object nothing reaches: dropping one note's garbage leaves an older parent naming a deleted child" do
    rcs_with_history do |db, notes|
      parent = notes.all.find! { |n| n.title == "Parent" }
      kept = notes.all.find! { |n| n.title == "Kept" }
      db.db.exec "DELETE FROM merkle_roots WHERE name <> 'live'"
      db.db.exec "UPDATE note_log SET version = NULL"
      rcs_dangling_held(db).should eq(0)
      rcs_drop_unreached(db, kept.stable_id).should be > 0
      rcs_dangling_reachable(db).should eq(0)
      # An older version of Parent survives (only Kept's went),
      # and still names a version of Kept that is gone.
      rcs_dangling_held(db).should be > 0
      older_parents = db.db.query_all(<<-SQL, as: Bytes)
        SELECT DISTINCT e.parent_hash FROM object_edges e
         WHERE NOT EXISTS (SELECT 1 FROM objects o WHERE o.hash = e.child_hash)
        SQL
      prefix = Burl::Merkle.note_prefixes(parent.stable_id)
      older_parents.any? { |hash| (body = db.merkle.object(Burl::Merkle.hex(hash))) && prefix.any? { |p| body.starts_with?(p) } }.should be_true
    end
  end
end

describe "Import.file_scope (SENDINGEST, plan 411)" do
  it "walks past a held object nothing reaches, and adopts the child it lacks" do
    rcs_with_history do |home, notes|
      with_scratch_path do |copy_path|
        # The copy is a plain file copy, so its live tree is home's as it
        # stands now; then home moves on and drops Kept's garbage, and the tree
        # the copy holds becomes garbage at home with a child gone.
        home.db.exec "PRAGMA wal_checkpoint(TRUNCATE)"
        File.copy(home.path, copy_path)
        root = rcs_live_root(copy_path)
        kept = notes.all.find! { |n| n.title == "Kept" }
        notes.set_body(kept.id, "home moved on")
        home.save
        home.db.exec "DELETE FROM merkle_roots WHERE name <> 'live'"
        home.db.exec "UPDATE note_log SET version = NULL"
        rcs_drop_unreached(home, kept.stable_id).should be > 0
        rcs_stores(home, copy_path) do |_, home_store, store|
          home_store.holds?(Burl::Merkle.bin(root)).should be_true
          home_store.rooted?(Burl::Merkle.bin(root)).should be_false
          lacking = store.closure(root).reject { |hash| home_store.holds?(hash) }
          lacking.should_not be_empty
          Burl::Import.file_scope(home_store, store, root).should eq(lacking.to_set)
        end
      end
    end
  end

  it "takes one changed note's objects and no more" do
    rcs_with_history do |home, _|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          copy_notes = Burl::Notes.new(copy.db)
          kept = copy_notes.all.find! { |n| n.title == "Kept" }
          copy_notes.set_body(kept.id, "one\ntwo\nchanged in the copy")
        ensure
          copy.save
          copy.close
        end
        root = rcs_live_root(copy_path)
        rcs_stores(home, copy_path) do |_, home_store, store|
          scope = Burl::Import.file_scope(home_store, store, root)
          scope.should eq(store.closure(root).reject { |hash| home_store.holds?(hash) }.to_set)
          kinds = scope.map { |hash| store.kind_of(hash) }.tally
          # The new root, the new Parent (its child changed), the new Kept
          # and its new line: nothing of Gone, nothing unchanged.
          kinds["note"]?.should eq(2)
          scope.size.should be < store.closure(root).size
        end
        Burl::Import.apply!(home, copy_path).nothing_to_do.should be_false
        rcs_dangling_reachable(home).should eq(0)
      end
    end
  end

  # The gap the fast path leaves: which drains with nothing to do find
  # their root among home's: all of them. "Nothing to do" is "their root
  # is the base" (`.prepare_file`), and every base is a root home names.
  # A stamped copy's base is the tree home's `fork:<copy_id>` pin names,
  # or `.stamped_base` refuses; while the copy has a proposal open it is
  # that proposal's base, pinned `import:<id>:base`. An unstamped file's
  # is a tree both sides name: `.discover_base` picks only from home's
  # named trees.
  describe "a drain with nothing to do" do
    it "of a published copy sent back unchanged: the fork pin" do
      rcs_with_history do |home, _|
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          rcs_stores(home, copy_path) do |_, home_store, store|
            root = rcs_live_root(copy_path)
            home_store.rooted?(Burl::Merkle.bin(root)).should be_true
            Burl::Import.file_scope(home_store, store, root).should be_empty
          end
          Burl::Import.apply!(home, copy_path).nothing_to_do.should be_true
        end
      end
    end

    it "of a copy drained once and sent again unchanged: the base the drain recorded" do
      rcs_with_history do |home, _|
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            copy_notes = Burl::Notes.new(copy.db)
            kept = copy_notes.all.find! { |n| n.title == "Kept" }
            copy_notes.set_body(kept.id, "from the copy")
          ensure
            copy.save
            copy.close
          end
          Burl::Import.apply!(home, copy_path).nothing_to_do.should be_false
          root = rcs_live_root(copy_path)
          rcs_stores(home, copy_path) do |_, home_store, _|
            home_store.rooted?(Burl::Merkle.bin(root)).should be_true
          end
          Burl::Import.apply!(home, copy_path).nothing_to_do.should be_true
        end
      end
    end

    it "of an unstamped file copy: a tree both sides name" do
      rcs_with_history do |home, _|
        with_scratch_path do |copy_path|
          home.db.exec "PRAGMA wal_checkpoint(TRUNCATE)"
          File.copy(home.path, copy_path)
          rcs_stores(home, copy_path) do |_, home_store, store|
            root = rcs_live_root(copy_path)
            home_store.rooted?(Burl::Merkle.bin(root)).should be_true
            Burl::Import.file_scope(home_store, store, root).should be_empty
          end
          Burl::Import.apply!(home, copy_path).nothing_to_do.should be_true
        end
      end
    end

    # `.stamped_base` refuses unless home's `fork:<copy_id>` pin names the
    # base, so for a stamped copy that pin is the root, however far home
    # has moved and whatever compaction dropped.
    it "of a copy drained once, after home moves on and compacts every root it can: the fork pin" do
      rcs_with_history do |home, notes|
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            copy_notes = Burl::Notes.new(copy.db)
            kept = copy_notes.all.find! { |n| n.title == "Kept" }
            copy_notes.set_body(kept.id, "from the copy")
          ensure
            copy.save
            copy.close
          end
          Burl::Import.apply!(home, copy_path).nothing_to_do.should be_false
          parent = notes.all.find! { |n| n.title == "Parent" }
          notes.set_body(parent.id, "home moved on")
          home.save
          home.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
            checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0)
          root = rcs_live_root(copy_path)
          rcs_stores(home, copy_path) do |_, home_store, store|
            home_store.root_names_for(root).any?(&.starts_with?("fork:")).should be_true
            Burl::Import.file_scope(home_store, store, root).should be_empty
          end
          Burl::Import.apply!(home, copy_path).nothing_to_do.should be_true
        end
      end
    end
  end
end

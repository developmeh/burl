require "./spec_helper"

# ADR-0052's delete guard (burl-ff's A1, measured real against 1.59.0).
#
# An older build cannot read a `burl-note-v8` note or an annotation
# object, and on a bare open its `drop_superseded_objects!` sweeps them
# together with every checkpoint and history root that names them. That
# was measured on a `.backup` of burl.burl whose live tree was all v7 and
# whose history held v8: 4 objects, a checkpoint and a history root gone,
# with no tool call. `objects_keep_annotated` aborts that delete, and the
# older build's migration rolls back.
#
# The older build's own SQL is replayed here VERBATIM from v1.59.0's
# `migrate.cr`, with that build's v7-only prefixes -- a spec cannot run
# the old binary, but it can run the old statements, and the statements
# are what the trigger has to stop.
private AUTHOR = "ann-guard-device"

private OLD_PREDICATE = <<-SQL
  substr(body, 1, instr(body, ',')) <> (
    CASE kind
      WHEN 'note'     THEN ?
      WHEN 'root'     THEN ?
      WHEN 'block'    THEN ?
      WHEN 'settings' THEN ?
      WHEN 'guidance' THEN ?
      ELSE ''
    END)
  OR instr(body, ',') = 0
  SQL

private OLD_PREFIXES = {"12:burl-note-v7,", "12:burl-tree-v3,", "13:burl-block-v1,",
                        "16:burl-settings-v1,", "16:burl-guidance-v1,"}

# v1.59.0's `drop_superseded_objects!`, statement for statement, inside
# one transaction as its `Migrate.run` holds one.
private def replay_old_drop(conn : DB::Connection) : Int64
  conn.exec "DROP TABLE IF EXISTS temp.burl_doomed"
  conn.exec(<<-SQL, *OLD_PREFIXES)
    CREATE TEMP TABLE burl_doomed AS
    WITH RECURSIVE doomed(hash) AS (
        SELECT hash FROM objects WHERE #{OLD_PREDICATE}
      UNION
        SELECT e.parent_hash
          FROM object_edges e
          JOIN doomed d ON e.child_hash = d.hash
    )
    SELECT hash FROM doomed
    SQL
  doomed = conn.scalar("SELECT COUNT(*) FROM temp.burl_doomed").as(Int64)
  conn.exec "DELETE FROM merge_conflicts WHERE base_hash IN (SELECT hash FROM temp.burl_doomed) " \
            "OR mine_hash IN (SELECT hash FROM temp.burl_doomed) " \
            "OR theirs_hash IN (SELECT hash FROM temp.burl_doomed)"
  conn.exec "DELETE FROM merkle_roots WHERE hash IN (SELECT hash FROM temp.burl_doomed)"
  conn.exec "DELETE FROM note_hashes WHERE hash IN (SELECT hash FROM temp.burl_doomed)"
  conn.exec "DELETE FROM object_edges WHERE parent_hash IN (SELECT hash FROM temp.burl_doomed) " \
            "OR child_hash IN (SELECT hash FROM temp.burl_doomed)"
  conn.exec "DELETE FROM objects WHERE hash IN (SELECT hash FROM temp.burl_doomed)"
  conn.exec "DROP TABLE temp.burl_doomed"
  doomed
end

private def counts(db : Burl::Database) : Array(Int64)
  %w[objects object_edges merkle_roots note_hashes].map do |table|
    db.db.scalar("SELECT count(*) FROM #{table}").as(Int64)
  end
end

private def v8_objects(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM objects WHERE substr(body, 1, 16) = '12:burl-note-v8,'").as(Int64)
end

# A1's shape: annotated, checkpointed, then the note deleted, so the live
# tree is all v7 and only history holds v8.
private def with_v8_only_in_history(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Plain", body: "a")
      probe = notes.create(nil, "Probe", body: "one\ntwo")
      notes.annotate(probe.id, notes.blocks.of(probe.id)[1].stable_id, "remark", AUTHOR)
      db.save
      notes.delete(probe.id)
      db.save
      yield db, path
    ensure
      db.close
    end
  end
end

describe "ADR-0052's delete guard" do
  it "builds the A1 fixture: v8 in history, an all-v7 live tree an older build calls current" do
    with_v8_only_in_history do |db, _|
      v8_objects(db).should be > 0
      db.merkle.live_tree_from_the_future?({"burl-note-v7", "burl-tree-v3", "burl-block-v1",
                                            "burl-settings-v1", "burl-guidance-v1"}).should be_false
    end
  end

  # The positive control for the arm below: without the guard, 1.59.0's
  # own drop really does take the v8 history out. A guard tested only
  # against a statement that deletes nothing would pass for free.
  it "loses the v8 history to 1.59.0's drop when the guard is absent" do
    with_v8_only_in_history do |db, _|
      db.db.exec "DROP TRIGGER objects_keep_annotated"
      before = counts(db)
      db.db.using_connection do |conn|
        conn.transaction { replay_old_drop(conn).should be > 0 }
      end
      v8_objects(db).should eq(0)
      counts(db).zip(before).any? { |(after, was)| after < was }.should be_true
    end
  end

  it "aborts 1.59.0's drop and leaves every table as it was" do
    with_v8_only_in_history do |db, _|
      before = counts(db)
      v8 = v8_objects(db)

      expect_raises(SQLite3::Exception, /NEWER burl/) do
        db.db.using_connection do |conn|
          conn.transaction { replay_old_drop(conn) }
        end
      end

      counts(db).should eq(before)
      v8_objects(db).should eq(v8)
    end
  end

  # The bypass arm: this build's own collector still frees what nothing
  # reaches, v8 included.
  it "lets Merkle#gc! collect an unreachable v8 object" do
    with_v8_only_in_history do |db, _|
      before = v8_objects(db)
      db.merkle.prune_checkpoints!(0, 0, 0)
      db.db.exec "DELETE FROM merkle_roots WHERE kind = 'history'"
      db.merkle.gc!.should be > 0
      v8_objects(db).should be < before
      db.db.scalar("SELECT count(*) FROM object_delete_allowed").as(Int64).should eq(0)
    end
  end

  # burl-ff's case: `gc!` running inside a caller's transaction, the
  # delete raising after the allow row went in, the caller rescuing and
  # COMMITTING. Without the `ensure` in `#deleting_objects` the row commits
  # with it and the guard is off for good.
  it "re-arms the guard when a nested collect raises and the caller commits anyway" do
    with_v8_only_in_history do |db, _|
      db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (randomblob(32), 'block', 3, '13:burl-block-v1,0:,0:,-')"
      db.db.using_connection do |conn|
        # TEMP, so it lives on this connection only and never in the file.
        conn.exec "CREATE TEMP TRIGGER boom BEFORE DELETE ON objects BEGIN SELECT RAISE(ABORT, 'boom'); END"
        conn.exec "BEGIN IMMEDIATE"
        raised = false
        db.merkle.on_connection(conn) do
          begin
            db.merkle.gc!
          rescue SQLite3::Exception
            raised = true
          end
        end
        conn.exec "COMMIT"
        conn.exec "DROP TRIGGER temp.boom"
        # The fixture fired: the collect really did raise mid-window.
        raised.should be_true
      end
      db.db.scalar("SELECT count(*) FROM object_delete_allowed").as(Int64).should eq(0)
      expect_raises(SQLite3::Exception, /NEWER burl/) do
        db.db.exec "DELETE FROM objects WHERE substr(body, 1, 16) = '12:burl-note-v8,'"
      end
    end
  end

  it "guards only v8 notes and annotation objects: an unreachable v7 object deletes freely" do
    with_v8_only_in_history do |db, _|
      db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (randomblob(32), 'block', 3, '13:burl-block-v1,0:,0:,-')"
      db.db.exec("DELETE FROM objects WHERE kind = 'block' AND body = '13:burl-block-v1,0:,0:,-'")
        .rows_affected.should eq(1)
    end
  end

  # The coordinator's crash case: a process killed between allowing and
  # disallowing leaves a WAL with no commit, so the reopened file is
  # guarded. A real `sqlite3` process, SIGKILLed while it holds the
  # transaction open with the row inserted -- not a rollback, which would
  # prove something weaker.
  it "rolls back to guarded when a process dies between allow and disallow" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      notes = Burl::Notes.new(db.db)
      probe = notes.create(nil, "Probe", body: "one")
      notes.annotate(probe.id, notes.blocks.of(probe.id)[0].stable_id, "remark", AUTHOR)
      db.save
      db.close
      process = Process.new("sqlite3", [path], input: :pipe, output: :pipe, error: :pipe)
      process.input.print ".timeout 5000\nBEGIN IMMEDIATE;\n" \
                          "INSERT INTO object_delete_allowed DEFAULT VALUES;\n" \
                          "SELECT 'held:' || count(*) FROM object_delete_allowed;\n"
      process.input.flush
      # Proof the row is in, inside the open transaction, before the kill.
      process.output.gets.should eq("held:1")
      process.signal(Signal::KILL)
      process.wait

      reopened = Burl::Database.open(path)
      begin
        reopened.db.scalar("SELECT count(*) FROM object_delete_allowed").as(Int64).should eq(0)
        expect_raises(SQLite3::Exception, /NEWER burl/) do
          reopened.db.exec "DELETE FROM objects WHERE substr(body, 1, 16) = '12:burl-note-v8,'"
        end
      ensure
        reopened.close
      end
    end
  end
end

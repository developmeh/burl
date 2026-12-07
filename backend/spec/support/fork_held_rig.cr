require "../../src/burl/fork"

# FORK-HELD-PARITY (plan 2184): what a served fork "holds" is what
# forgetting it lets compaction free, and compaction keeps the versions
# the note log names (ADR-0067). Shared by the three places the number
# shows: `burl-backend forks` and Held forks (`cli_forks_spec.cr`), and
# the router's listing (`router_hosts_spec.cr`).
module ForkHeldRig
  # The count as it stood before FORK-HELD-PARITY: every other root and
  # the open conflicts' trees, but not the note log's versions. Only so a
  # spec can show the old number was too high where it was.
  OLD_HELD_SQL = <<-SQL
    WITH RECURSIVE
    others(hash) AS (
        SELECT hash FROM merkle_roots WHERE name <> ?
        UNION
        SELECT base_hash FROM merge_conflicts WHERE resolved_at IS NULL AND base_hash IS NOT NULL
        UNION
        SELECT mine_hash FROM merge_conflicts WHERE resolved_at IS NULL AND mine_hash IS NOT NULL
        UNION
        SELECT theirs_hash FROM merge_conflicts WHERE resolved_at IS NULL
        UNION
        SELECT e.child_hash FROM object_edges e JOIN others r ON e.parent_hash = r.hash
    ),
    mine(hash) AS (
        SELECT hash FROM merkle_roots WHERE name = ?
        UNION
        SELECT e.child_hash FROM object_edges e JOIN mine r ON e.parent_hash = r.hash
    )
    SELECT count(*), coalesce(sum(o.size), 0)
    FROM mine m JOIN objects o ON o.hash = m.hash
    WHERE m.hash NOT IN (SELECT hash FROM others)
    SQL

  # A closed home at `path` with one note, "Active", served to a phone as
  # a fork and edited after it. The compaction after the edit thins the
  # checkpoints to the newest, which holds only the edited version, so
  # the version the fork has is kept by its pin and by the note log's
  # `create` row alone. Returns the fork's copy id and the `checkpoint_now`
  # every compaction here uses, just past the newest checkpoint.
  def self.edited_after_fork(path : String, fork_path : String) : {String, String}
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      active = notes.create(nil, "Active", body: "The subtree the phone holds.")
      db.save
      copy = Burl::Fork.write!(db, active.id, fork_path, reason: Burl::Fork::SERVED_REASON).copy_id
      db.save
      notes.set_body(active.id, "The subtree, edited at home since.")
      db.save
      now = db.db.scalar(<<-SQL).as(String)
        SELECT strftime('%Y-%m-%dT%H:%M:%fZ', MAX(created_at), '+0.001 seconds')
        FROM merkle_roots WHERE kind = 'checkpoint'
        SQL
      compact(db, now)
      {copy, now}
    ensure
      db.close
    end
  end

  def self.compact(db : Burl::Database, now : String) : Nil
    db.compact!(checkpoint_dense_hours: 0, checkpoint_now: now)
  end

  # The objects and bytes the store holds.
  def self.store(db : Burl::Database) : {Int64, Int64}
    db.db.query_one("SELECT count(*), coalesce(sum(size), 0) FROM objects", as: {Int64, Int64})
  end

  # The old count for `copy` in the closed file at `path`.
  def self.old_held(path : String, copy : String) : {Int64, Int64}
    db = Burl::Database.open(path)
    begin
      name = "fork:#{copy}"
      db.db.query_one(OLD_HELD_SQL, name, name, as: {Int64, Int64})
    ensure
      db.close
    end
  end

  # What forgetting `copy` and compacting actually frees in the closed
  # file at `path`: the objects and bytes the store held before, less
  # after. Writes the file.
  def self.freed_by_forget(path : String, copy : String, now : String) : {Int64, Int64}
    db = Burl::Database.open(path)
    begin
      compact(db, now)
      before = store(db)
      raise "#{copy} was not forgotten" unless db.forget_copy!(copy)
      compact(db, now)
      after = store(db)
      {before[0] - after[0], before[1] - after[1]}
    ensure
      db.close
    end
  end
end

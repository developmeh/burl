require "db"
require "./merkle"

module Burl
  # The queue a drain writes and a revert drops, as its callers reach it
  # (plan 2184 RECORDS-3, ADR-0069 R1). Beside `conflicts.cr`, which
  # reads and answers the same rows.
  module Conflicts
    # Queues a drain's `rows` under `import_id` (plan 2184 RECORDS-3,
    # ADR-0069 R1). `OR IGNORE` against `merge_conflicts_one_per_cell`: one
    # import queues one row per block, or per cell of a table row, and a
    # note that hit both the scalar and the cycle path must not abort the
    # apply over saying so twice.
    def self.queue!(conn : DB::Connection, import_id : String, rows : Enumerable(Import::Conflict)) : Nil
      sql = <<-SQL
        INSERT OR IGNORE INTO merge_conflicts
          (import_id, note_stable_id, block_stable_id, base_hash, mine_hash, theirs_hash,
           block_set, kind, attachment, cell)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        SQL
      rows.each do |row|
        conn.exec(sql, import_id, row.note_stable_id, row.block_stable_id,
          Merkle.bin?(row.base_hash), Merkle.bin?(row.mine_hash),
          Merkle.bin(row.theirs_hash), row.block_set, row.kind, row.attachment, row.cell)
      end
    end

    # Whether drain `import_id` has a row not yet answered.
    def self.unresolved_for?(session : DB::Database | DB::Connection, import_id : String) : Bool
      !session.query_one?("SELECT 1 FROM merge_conflicts WHERE import_id = ? AND resolved_at IS NULL LIMIT 1",
        import_id, as: Int64).nil?
    end

    # Whether drain `import_id` queued a conflict on line `stable_id` that
    # was answered by keeping theirs: the author card then says theirs, not
    # merged (`Attribution.line_author`).
    def self.kept_theirs?(session : DB::Database | DB::Connection, import_id : String, stable_id : String) : Bool
      session.query_one(<<-SQL, import_id, stable_id, as: Bool)
        SELECT EXISTS (SELECT 1 FROM merge_conflicts c WHERE c.import_id = ?
                       AND c.block_stable_id = ? AND c.resolution = 'theirs')
        SQL
    end

    # When drain `import_id`'s last answer was given, or nil for none (a
    # closed row is not an answer). For the pane's list of closed proposals.
    def self.last_answered_at(session : DB::Database | DB::Connection, import_id : String) : String?
      session.query_one(<<-SQL, import_id, SUPERSEDED, as: String?)
        SELECT MAX(resolved_at) FROM merge_conflicts WHERE import_id = ? AND resolution <> ?
        SQL
    end

    # How many of drain `import_id`'s rows wait.
    def self.waiting_for(session : DB::Database | DB::Connection, import_id : String) : Int32
      session.scalar("SELECT COUNT(*) FROM merge_conflicts WHERE import_id = ? AND resolved_at IS NULL",
        import_id).as(Int64).to_i
    end

    # The other drains with a waiting row on a line drain `import_id` also
    # waits on (ADR-0054, *Several open proposals*), in the order they
    # arrived.
    def self.overlapping(session : DB::Database | DB::Connection, import_id : String) : Array(String)
      session.query_all(<<-SQL, import_id, import_id, as: String)
        SELECT o.import_id FROM merge_conflicts o
          JOIN merge_conflicts m ON m.block_stable_id = o.block_stable_id
                                AND IFNULL(m.cell, -1) = IFNULL(o.cell, -1)
         WHERE m.import_id = ? AND o.import_id <> ?
           AND m.resolved_at IS NULL AND o.resolved_at IS NULL
         GROUP BY o.import_id ORDER BY MIN(o.id)
        SQL
    end

    # Carries drain `from`'s rows to drain `to`, which supersedes it, keyed
    # by where each asked (block and cell), and closes `from`.
    #
    # An answered row is copied to `to`, and a row `to` queued at the same
    # place gives way to it, so nothing is asked twice. A waiting row gives
    # way to the row `to` queued at the same place, which asks with the
    # newer text; one `to` did not queue is copied across waiting, since a
    # drain does not ask again about what a waiting row already asks (an
    # attachment's pair of files).
    #
    # `from` keeps its own rows (Paul, REVIEW 2332 Q1: the earlier arrival
    # stays listed, closed, and opens read-only): its answers as they were,
    # and its waiting rows closed as `SUPERSEDED` at the moment `to`
    # started, which takes them out of every waiting read.
    def self.carry_decided!(conn : DB::Connection, from : String, to : String) : Nil
      conn.exec(<<-SQL, to, from)
        DELETE FROM merge_conflicts
         WHERE import_id = ? AND resolved_at IS NULL
           AND EXISTS (SELECT 1 FROM merge_conflicts d
                        WHERE d.import_id = ? AND d.resolved_at IS NOT NULL
                          AND d.block_stable_id = merge_conflicts.block_stable_id
                          AND IFNULL(d.cell, -1) = IFNULL(merge_conflicts.cell, -1))
        SQL
      conn.exec(<<-SQL, to, from, to)
        INSERT INTO merge_conflicts
          (import_id, note_stable_id, block_stable_id, base_hash, mine_hash, theirs_hash, resolved_at,
           resolution, created_at, block_set, cell, kind, decided_by, undo_root, attachment)
        SELECT ?, f.note_stable_id, f.block_stable_id, f.base_hash, f.mine_hash, f.theirs_hash, f.resolved_at,
               f.resolution, f.created_at, f.block_set, f.cell, f.kind, f.decided_by, f.undo_root, f.attachment
          FROM merge_conflicts f
         WHERE f.import_id = ?
           AND (f.resolved_at IS NOT NULL
                OR NOT EXISTS (SELECT 1 FROM merge_conflicts n
                                WHERE n.import_id = ?
                                  AND n.block_stable_id = f.block_stable_id
                                  AND IFNULL(n.cell, -1) = IFNULL(f.cell, -1)))
         ORDER BY f.id
        SQL
      conn.exec(<<-SQL, SUPERSEDED, to, from)
        UPDATE merge_conflicts
           SET resolution = ?, resolved_at = (SELECT started_at FROM imports WHERE import_id = ?)
         WHERE import_id = ? AND resolved_at IS NULL
        SQL
    end

    # The waiting rows of drain `import_id` that were already waiting, with
    # the same text from the copy, on one of the `earlier` arrivals it
    # superseded: the copy did not change them again. A policy leaves them
    # waiting (Paul, REVIEW 2367, the settings frame: "Items already
    # waiting stay waiting: a policy never answers them after the fact").
    def self.waiting_unchanged(session : DB::Database | DB::Connection, import_id : String,
                               earlier : Array(String)) : Set(Int64)
      ids = Set(Int64).new
      earlier.each do |old|
        session.query_all(<<-SQL, import_id, old, SUPERSEDED, as: Int64).each { |id| ids << id }
          SELECT n.id FROM merge_conflicts n
           WHERE n.import_id = ? AND n.resolved_at IS NULL
             AND EXISTS (SELECT 1 FROM merge_conflicts o
                          WHERE o.import_id = ? AND o.resolution = ?
                            AND o.block_stable_id = n.block_stable_id
                            AND IFNULL(o.cell, -1) = IFNULL(n.cell, -1)
                            AND o.theirs_hash IS n.theirs_hash)
          SQL
      end
      ids
    end

    # Drops every row drain `import_id` queued, answered or not: a revert
    # undoes the drain (`Checkout.unwind_imports`).
    def self.drop_for_import!(conn : DB::Connection, import_id : String) : Nil
      conn.exec "DELETE FROM merge_conflicts WHERE import_id = ?", import_id
    end

    # The mine and theirs trees of every attachment row queued for
    # `filename` on note `note_sid`, answered or not, so a drain does not
    # ask about the same pair of files twice (Paul, 2026-11-05).
    def self.attachment_rows(conn : DB::Connection, note_sid : String, filename : String) : Array({String?, String})
      conn.query_all(<<-SQL, note_sid, filename, as: {Bytes?, Bytes}).map { |(m, t)| {m.try { |b| Merkle.hex(b) }, Merkle.hex(t)} }
        SELECT mine_hash, theirs_hash FROM merge_conflicts
         WHERE kind = 'attachment' AND note_stable_id = ? AND attachment = ?
        SQL
    end
  end
end

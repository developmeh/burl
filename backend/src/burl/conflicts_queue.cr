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

    # Moves drain `from`'s rows to drain `to`, which supersedes it, keyed
    # by where each asked (block and cell). An answered row is kept, and a
    # row `to` queued at the same place gives way to it, so nothing is
    # asked twice. A waiting row gives way to the row `to` queued at the
    # same place, which asks with the newer text; one `to` did not queue
    # moves across, since a drain does not ask again about what a waiting
    # row already asks (an attachment's pair of files).
    def self.carry_decided!(conn : DB::Connection, from : String, to : String) : Nil
      conn.exec(<<-SQL, to, from)
        DELETE FROM merge_conflicts
         WHERE import_id = ? AND resolved_at IS NULL
           AND EXISTS (SELECT 1 FROM merge_conflicts d
                        WHERE d.import_id = ? AND d.resolved_at IS NOT NULL
                          AND d.block_stable_id = merge_conflicts.block_stable_id
                          AND IFNULL(d.cell, -1) = IFNULL(merge_conflicts.cell, -1))
        SQL
      conn.exec(<<-SQL, from, to)
        DELETE FROM merge_conflicts
         WHERE import_id = ? AND resolved_at IS NULL
           AND EXISTS (SELECT 1 FROM merge_conflicts n
                        WHERE n.import_id = ?
                          AND n.block_stable_id = merge_conflicts.block_stable_id
                          AND IFNULL(n.cell, -1) = IFNULL(merge_conflicts.cell, -1))
        SQL
      conn.exec "UPDATE merge_conflicts SET import_id = ? WHERE import_id = ?", to, from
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

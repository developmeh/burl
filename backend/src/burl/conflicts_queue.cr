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

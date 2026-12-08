require "./merkle"

module Burl
  # An `order` row (MR-HOLD, note 1065), read and answered: whose order a
  # note's lines take. Beside `conflicts.cr`, which dispatches to it.
  # No drain queues one until MR-PANE draws its card.
  module Conflicts
    # An `order` row (MR-HOLD): each side's lines in its order, one per
    # line; mine is the note as it stands, or with `live` false (a closed
    # arrival's row, `Conflicts.closed`) as it stood when the row was queued.
    private def self.order_pending(db : Database, id : Int64, import_id : String, note_sid : String,
                                   title : String?, block_sid : String, base_h : String?, mine_h : String?,
                                   theirs_h : String, created : String, live : Bool = true) : Pending
      in_order = ->(hash : String) { db.merkle.note_object(hash).blocks.map { |h| db.merkle.block_object(h).text }.join("\n") }
      now = if live
              Notes.new(db.db, bypass: ReadOnly::Bypass::ConflictResolver).resolve_stable_id(note_sid)
                .try { |note_id| Blocks.new(db.db).of(note_id).map(&.text).join("\n") }
            end
      Pending.new(id, import_id, note_sid, title, block_sid, false, false,
        base_h.try { |h| in_order.call(h) }, now || mine_h.try { |h| in_order.call(h) },
        in_order.call(theirs_h), [] of String, [] of String, created, kind: ORDER_KIND)
    end

    # Takes theirs' order for an `order` row: the lines of theirs' note
    # object, by stable id, and any line only home has after the line it
    # followed (`Blocks#order!`).
    private def self.apply_order!(db : Database, conn : DB::Connection, row : Pending) : Nil
      theirs_hash = conn.query_one("SELECT theirs_hash FROM merge_conflicts WHERE id = ?", row.id, as: Bytes)
      theirs = db.merkle.note_object(Merkle.hex(theirs_hash)).blocks.map { |h| db.merkle.block_object(h).stable_id }
      note_id = Notes.new(conn, bypass: ReadOnly::Bypass::ConflictResolver).resolve_stable_id(row.note_stable_id) ||
                raise Error.new("no note #{row.note_stable_id}")
      Blocks.new(conn).order!(note_id, theirs)
    end
  end
end

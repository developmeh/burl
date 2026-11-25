module Burl
  # An added row's cell in a column the other copy removed (plan 1009,
  # TABLE-REMAP-REMOVED; review 1823, frames N1 and N2): how the pending
  # row is read and what each answer writes. Kept beside `conflicts.cr`
  # rather than in it, for the file-size rule.
  module Conflicts
    # The cell conflict for an added row with text in a removed column
    # (`TableCells::Held`): nil when neither side decodes as one.
    private def self.held_pending(db : Database, tables : Hash(String, Hash(String, TableCells::Row)),
                                  id : Int64, import_id : String, note_sid : String, title : String?,
                                  block_sid : String, view : Bool, mine_h : String?, theirs_h : String,
                                  created : String, set : String, cell : Int32) : Pending?
      mine_line = mine_h.try { |h| db.merkle.block_object(h).text }
      theirs_line = db.merkle.block_object(theirs_h).text
      side = "mine"
      held = TableCells::Held.decode(mine_line)
      unless held
        side = "theirs"
        held = TableCells::Held.decode(theirs_line)
      end
      return nil unless held
      column, text = held
      laid = side == "mine" ? theirs_line : mine_line
      label = (set == "body" ? (tables[note_sid] ||= live_table_rows(db, note_sid))[block_sid]?.try(&.label) : nil) ||
              laid.try { |l| BurlMd::TableSource.cell(l, 0) }
      none = "(no #{column} column)"
      Pending.new(id, import_id, note_sid, title, block_sid, false, view,
        "(the row is new)", side == "mine" ? text : none, side == "theirs" ? text : none,
        [] of String, [] of String, created, nil, set,
        cell: cell, column: column, row_label: label, held_side: side)
    end

    # An added row's cell in a column the other copy removed (review 1823,
    # Paul's answer A): choosing the side that holds the text writes it as
    # one more cell at the end of the row, which the table draws unnamed;
    # choosing the other side drops it, and the row stays as the drain laid
    # it out. Edit... writes what is typed in the same place, and nothing
    # for a blank.
    private def self.apply_held!(conn : DB::Connection, row : Pending, resolution : Resolution,
                                 edited_text : String?) : Nil
      holds = (resolution.mine? && row.held_side == "mine") || (resolution.theirs? && row.held_side == "theirs")
      text = if resolution.edited?
               BurlMd::TableSource.escape(edited_text.not_nil!.strip)
             elsif holds
               (row.held_side == "mine" ? row.mine_text : row.theirs_text).not_nil!
             end
      return if text.nil? || text.empty?
      live = conn.query_one?("SELECT text FROM blocks WHERE stable_id = :sid", row.block_stable_id, as: String)
      raise Error.new("conflict #{row.id} is about a table row this note no longer holds") unless live
      picks = (0...BurlMd::TableSource.cell_count(live)).map { |i| i.as(Int32 | String) } << text
      line = BurlMd::TableSource.layout(live, picks)
      unless line
        raise Error.new("this row has no closing pipe, so a cell cannot be added to it. " \
                        "Edit the row by hand, then keep mine to retire this conflict")
      end
      write_line!(conn, row, line, nil, typed: resolution.edited?)
    end
  end
end

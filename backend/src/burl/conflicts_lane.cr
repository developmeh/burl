require "burl-md"

module Burl
  # A card both copies moved to different lanes of a headings board (plan
  # 1009, BOARD-MOVE-MERGE), and what choosing a lane does. `Import`
  # queues the row (`Pass#merge_boards`); this reads it back and answers it.
  module Conflicts
    # The three lanes a lane row is about: where the card was at the fork,
    # where home holds it, and where the copy put it. A lane is its
    # heading line's stable id and its name as written.
    record LaneSides, base : String?, mine : String?, theirs : String, theirs_id : String, mine_id : String?

    # A row is a lane row when its three hashes are one hash AND the line
    # is a card of a headings board on the copy's side of the import.
    #
    # A move edits no text, so a lane row stores the card's own line three
    # times: a build that does not know lane rows then reads an ordinary
    # conflict whose three sides agree, and taking either one writes the
    # text back as it was. Equal hashes are what makes that harmless, so
    # they are what marks the row, and they cannot mark it alone: an
    # equal-hash row on a line that is no card (an older build's, or a
    # degenerate import) stays an ordinary row and is shown and answered
    # as one. The lanes themselves are not stored. They are read from the
    # import's trees when the row is shown, so the copy's lane is its own
    # and not a copy of home's.
    #
    # Nil when the row is not a lane row, or when the copy's tree has been
    # collected and the lanes cannot be read.
    private def self.lane_sides(db : Database, import_id : String, note_sid : String, card_sid : String,
                                base_h : String?, mine_h : String?, theirs_h : String) : LaneSides?
      return nil unless base_h && mine_h && base_h == mine_h && mine_h == theirs_h
      theirs = lane_of(import_lines(db, import_id, note_sid, "theirs_root"), card_sid) || return nil
      # What home held right after the import: the card stays in home's
      # lane until the row is answered, and a move home makes later is not
      # this conflict's to undo (`#lane_move`).
      mine = lane_of(import_lines(db, import_id, note_sid, "merged_root"), card_sid)
      base = lane_of(import_lines(db, import_id, note_sid, "fork_root"), card_sid)
      LaneSides.new(base.try(&.[1]), mine.try(&.[1]), theirs[1], theirs[0], mine.try(&.[0]))
    end

    # The lines of the note as the tree in *column* of the import held
    # them, nil when that tree or an object on the way to the note is no
    # longer kept.
    private def self.import_lines(db : Database, import_id : String, note_sid : String,
                                  column : String) : Array({String, String})?
      root = db.db.query_one?("SELECT #{column} FROM imports WHERE import_id = :id", import_id, as: Bytes?)
      return nil unless root
      store = db.merkle
      hex = Merkle.hex(root)
      return nil unless store.object(hex)
      queue = store.root_children(hex)
      while hash = queue.pop?
        note = store.note_object?(hash) || return nil
        if note.stable_id == note_sid
          blocks = store.block_objects?(note) || return nil
          return blocks.map { |b| {b.stable_id, b.text} }
        end
        queue.concat(note.children)
      end
      nil
    rescue Merkle::Error
      nil
    end

    # The lane, as {heading stable id, name}, the card *card_sid* sits in
    # on a headings board of *lines*; nil when it is no card of one.
    private def self.lane_of(lines : Array({String, String})?, card_sid : String) : {String, String}?
      return nil unless lines
      ids = lines.map(&.[0])
      at = ids.index(card_sid) || return nil
      BurlMd.boards(lines.map(&.[1]).join('\n')).each do |board|
        next unless board.headings?
        board.columns.each do |lane|
          next unless lane.cards.any? { |c| c.line == at }
          heading = lane.line || next
          return {ids[heading], lane.name}
        end
      end
      nil
    end

    # Puts the card of a lane row at the end of the copy's lane in the
    # live note, every line keeping its stable id (a remark on the card
    # goes with it), and returns nothing. Raises `Refused` when the card or
    # the lanes are not as the import left them: the resolver draws a
    # `Refused` reason on the dialog, under the row, where an `Error` would
    # be a toast that expires while the row stays unanswerable. Each reason
    # is a whole sentence ending in the way out.
    private def self.lane_move!(conn : DB::Connection, row : Pending) : Nil
      lane = row.lane.not_nil!
      note_id = conn.query_one?("SELECT id FROM notes WHERE stable_id = :sid", row.note_stable_id, as: Int64) ||
                raise Error.new("conflict #{row.id} is about a note that is no longer here")
      blocks = Blocks.new(conn)
      lines = blocks.of(note_id).map { |b| {b.stable_id, b.text} }
      here = lane_of(lines, row.block_stable_id)
      raise Refused.new(row.id, "This card is no longer on a board, so it cannot be put in #{lane.theirs}. " \
                                "Keep home's to retire this conflict.") unless here
      if lane.mine_id.nil?
        raise Refused.new(row.id, "The import's own copy of this board is no longer kept, so where the card was " \
                                  "cannot be checked. Move the card by hand, then keep home's to retire this conflict.")
      end
      if here[0] != lane.mine_id
        raise Refused.new(row.id, "This card is now in #{here[1]}, not #{lane.mine} as the import left it: " \
                                  "home has moved it since. Move it by hand, then keep home's to retire this conflict.")
      end
      body = lines.map(&.[1]).join('\n')
      ids = lines.map(&.[0])
      at = ids.index!(row.block_stable_id)
      board = BurlMd.boards(body).find! { |b| b.headings? && b.columns.any? { |l| l.cards.any? { |c| c.line == at } } }
      target = board.columns.find { |l| l.line.try { |h| ids[h] } == lane.theirs_id } ||
               raise Refused.new(row.id, "#{lane.theirs} is no longer a lane of this board. " \
                                         "Move the card by hand, then keep home's to retire this conflict.")
      card = board.columns.flat_map(&.cards).find! { |c| c.line == at }
      begin
        shift = BurlMd.move_to_lane(body, board, card, target, nil)
      rescue ex : BurlMd::Error
        raise Refused.new(row.id, "#{ex.message}. Move the card by hand, then keep home's to retire this conflict.")
      end
      return unless shift
      moved = BurlMd::Boards.shift(lines.map { |(id, text)| {id.as(String?), text} }, shift)
      blocks.reconcile(note_id, moved)
    end

    # The pending row for a lane conflict, nil when *id*'s row is not one.
    # Its three texts are the card's own line, shown as they are.
    private def self.lane_pending(db : Database, id : Int64, import_id : String, note_sid : String, title : String?,
                                  block_sid : String, view : Bool, base_h : String?, mine_h : String?, theirs_h : String,
                                  base_line : String?, mine_line : String?, theirs : Merkle::BlockObject,
                                  created : String, set : String, cell : Int32?) : Pending?
      return nil if cell || set != "body"
      lane = lane_sides(db, import_id, note_sid, block_sid, base_h, mine_h, theirs_h) || return nil
      Pending.new(id, import_id, note_sid, title, block_sid, false, view, base_line, mine_line, theirs.text,
        [] of String, [] of String, created, theirs.rich_spans, set, lane: lane)
    end

    # A card is moved, not typed, so Edited is refused on a lane row.
    private def self.refuse_typed_lane!(id : Int64, row : Pending) : Nil
      return unless row.lane
      raise Error.new("Edited does not apply to lane conflict #{id} -- a card is moved, not typed; " \
                      "resolve with Mine or Theirs instead")
    end
  end
end

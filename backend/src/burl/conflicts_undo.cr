require "./merkle"

module Burl
  # Undo one answered item (plan 280, SLICE MR-UNDO, note 1066; Paul,
  # REVIEW 2339 Q1, 2026-12-07): the item goes back to how it was just
  # before the answer and waits again, and nothing else in the notebook
  # moves. Beside `conflicts.cr`, which answers the rows this takes back.
  #
  # Each answer pins the live tree just before it and just after it,
  # as `undo:<row id>:before` and `undo:<row id>:after` (burl-coordinator,
  # 2026-12-07). They are pins, not `history:` roots, so they stay out of
  # History and its 200-row count. `.prune_undo!` drops them on history's
  # age rule, with the attachment bytes they keep. An undo compares the
  # note as it is now against the after-object, at the places the answer
  # changed, and writes those places back from the before-object.
  #
  # Two reasons an undo is not allowed, each one sentence a person reads
  # as written: the place changed after the answer, or the pins are gone.
  module Conflicts
    UNDO_PREFIX = "undo:"

    # An undo that cannot run, and the sentence that says why.
    class UndoNotAllowed < Error
      getter reason : String

      def initialize(@reason : String)
        super(@reason)
      end
    end

    UNDO_GONE = "This answer's history is no longer kept. Undo is not allowed."

    private def self.undo_pin(id : Int64, side : String) : String
      "#{UNDO_PREFIX}#{id}:#{side}"
    end

    # The live object of note `note_sid`, or nil for a note no longer here.
    private def self.live_note_hash(conn : DB::Connection, note_sid : String) : String?
      Merkle.settle(conn)
      conn.query_one?(<<-SQL, note_sid, as: Bytes).try { |b| Merkle.hex(b) }
        SELECT nh.hash FROM note_hashes nh JOIN notes n ON n.id = nh.note_id WHERE n.stable_id = ?
        SQL
    end

    # Pins the live tree as it is now, as the `side` of row `row`'s answer,
    # and names the pair on the row. A tree, not the note's object: every
    # named root is a tree to its readers (a drain's base search walks
    # them). Inside the answer's window, on its connection (`#resolve!`),
    # so a lost race pins nothing.
    private def self.pin_for_undo!(db : Database, conn : DB::Connection, row : Pending, side : String) : Nil
      db.merkle.pin!(undo_pin(row.id, side), db.merkle.root_hash)
      conn.exec "UPDATE merge_conflicts SET undo_root = ? WHERE id = ?", "#{UNDO_PREFIX}#{row.id}", row.id
    end

    # Takes back the answer to row `id`. Raises `UndoNotAllowed` with the
    # sentence to show, and `Error` for a row that is not an answer.
    def self.undo!(db : Database, id : Int64) : Nil
      WriteTransaction.waiting do
        found = db.db.query_one?(<<-SQL, id, as: {String, String, String?, String?})
          SELECT import_id, note_stable_id, resolution, undo_root FROM merge_conflicts
           WHERE id = ? AND resolved_at IS NOT NULL
          SQL
        raise Error.new("no answered conflict #{id}") unless found
        import_id, note_sid, resolution, marker = found
        unless Resolution.parse?(resolution || "")
          raise Error.new("conflict #{id} was not answered, so there is no answer to undo")
        end
        # By the row's marker, not its id: an answer carried to a newer
        # arrival is a copied row that keeps the original's marker and pins
        # (`.carry_decided!`; MR-PANE part 2).
        before = marker && db.merkle.root_hash_named("#{marker}:before")
        after = marker && db.merkle.root_hash_named("#{marker}:after")
        raise UndoNotAllowed.new(UNDO_GONE) unless before && after
        WriteTransaction.open(db.db) do |conn|
          db.merkle.on_connection(conn) do
            b = note_in_tree(db, before, note_sid)
            a = note_in_tree(db, after, note_sid)
            put_back!(db, conn, note_sid, b.hash, a.hash) if b && a
            conn.exec(<<-SQL, id)
              UPDATE merge_conflicts SET resolved_at = NULL, resolution = NULL, decided_by = NULL, undo_root = NULL
               WHERE id = ?
              SQL
            db.merkle.unpin!("#{marker}:before")
            db.merkle.unpin!("#{marker}:after")
            reopen_proposal!(db, conn, import_id)
          end
        end
      end
    end

    # Opens again the proposal the answer closed, with the two pins its
    # last answer dropped (`#retire_pins_if_drained`): the next arrival
    # from its copy is planned from that base. Not allowed when either
    # tree has since been collected.
    private def self.reopen_proposal!(db : Database, conn : DB::Connection, import_id : String) : Nil
      return unless Drains.state_of(conn, import_id) == "accepted"
      base, theirs = Drains.trees_of(conn, import_id) || raise UndoNotAllowed.new(UNDO_GONE)
      raise UndoNotAllowed.new(UNDO_GONE) unless db.merkle.object(base) && db.merkle.object(theirs)
      db.merkle.pin!("import:#{import_id}:base", base)
      db.merkle.pin!("import:#{import_id}:theirs", theirs)
      Drains.reopen!(conn, import_id)
    end

    # Note `note_sid`'s object in tree `root`, or nil when it holds none.
    private def self.note_in_tree(db : Database, root : String, note_sid : String) : Merkle::NoteObject?
      pending = db.merkle.root_children(root).dup
      while hash = pending.pop?
        note = db.merkle.note_object(hash)
        return note if note.stable_id == note_sid
        pending.concat(note.children)
      end
    end

    # Writes back every place the answer changed in the note, after
    # checking each still holds what the answer left.
    private def self.put_back!(db : Database, conn : DB::Connection, note_sid : String,
                               before_h : String, after_h : String) : Nil
      return if before_h == after_h
      before = db.merkle.note_object(before_h)
      after = db.merkle.note_object(after_h)
      changed = -> { UndoNotAllowed.new("#{before.title} changed after your answer. Undo is not allowed.") }
      live_h = live_note_hash(conn, note_sid) || raise changed.call
      live = db.merkle.note_object(live_h)
      notes = Notes.new(conn, bypass: ReadOnly::Bypass::ConflictResolver)
      note_id = notes.resolve_stable_id(note_sid) || raise changed.call
      lines = undo_lines(db, before, after, live) || raise changed.call
      fields = undo_fields(before, after, live) || raise changed.call
      files = undo_files(before, after, live) || raise changed.call
      guidance = undo_guidance(db, before, after, live) || raise changed.call
      blocks = Blocks.new(conn)
      lines[0].each { |b| blocks.set_text(b.stable_id, b.text, b.rich_spans) }
      lines[1].try { |order| blocks.order!(note_id, order) }
      guidance.each { |b| Guidance.new(conn).set_line(b.stable_id, b.text, b.rich_spans) }
      restore_fields!(db, conn, notes, note_id, before, fields)
      files.each do |(name, now_name, digest, over)|
        restore_file!(db, conn, notes, note_id, note_sid, name, now_name, digest, over)
      end
    end

    # The body lines to write back, and the order to put back when the
    # answer moved lines: nil when a line the answer changed, or the
    # order it set, has changed since.
    private def self.undo_lines(db : Database, before : Merkle::NoteObject, after : Merkle::NoteObject,
                                live : Merkle::NoteObject) : {Array(Merkle::BlockObject), Array(String)?}?
      b = before.blocks.map { |h| db.merkle.block_object(h) }
      a = after.blocks.map { |h| db.merkle.block_object(h) }
      l = live.blocks.map { |h| db.merkle.block_object(h) }
      return nil unless b.map(&.stable_id).sort! == a.map(&.stable_id).sort!
      by_a = a.to_h { |o| {o.stable_id, o.hash} }
      by_l = l.to_h { |o| {o.stable_id, o.hash} }
      written = b.reject { |o| by_a[o.stable_id] == o.hash }
      return nil unless written.all? { |o| by_l[o.stable_id]? == by_a[o.stable_id] }
      order = b.map(&.stable_id)
      return {written, nil} if order == a.map(&.stable_id)
      return nil unless l.map(&.stable_id) == a.map(&.stable_id)
      {written, order}
    end

    # The guidance lines to write back, or nil when one changed since.
    private def self.undo_guidance(db : Database, before : Merkle::NoteObject, after : Merkle::NoteObject,
                                   live : Merkle::NoteObject) : Array(Merkle::BlockObject)?
      return [] of Merkle::BlockObject if before.guidance == after.guidance
      lines = ->(n : Merkle::NoteObject) {
        n.guidance.try { |h| db.merkle.guidance_object(h).blocks.map { |b| db.merkle.block_object(b) } } || [] of Merkle::BlockObject
      }
      b, a, l = lines.call(before), lines.call(after), lines.call(live)
      by_a = a.to_h { |o| {o.stable_id, o.hash} }
      by_l = l.to_h { |o| {o.stable_id, o.hash} }
      written = b.reject { |o| by_a[o.stable_id]? == o.hash }
      return nil unless written.all? { |o| by_a.has_key?(o.stable_id) && by_l[o.stable_id]? == by_a[o.stable_id] }
      written
    end

    UNDO_FIELDS = %w[title format extension icon rich_spans parent sort_key]

    private def self.field_value(note : Merkle::NoteObject, field : String) : String?
      case field
      when "title"      then note.title
      when "format"     then note.format
      when "extension"  then note.extension
      when "icon"       then note.icon
      when "rich_spans" then note.rich_spans
      when "parent"     then "#{note.parent_stable_id}|#{note.deleted}"
      when "sort_key"   then note.sort_key
      end
    end

    # The note's fields the answer changed, or nil when one changed since.
    private def self.undo_fields(before : Merkle::NoteObject, after : Merkle::NoteObject,
                                 live : Merkle::NoteObject) : Array(String)?
      fields = UNDO_FIELDS.reject { |f| field_value(before, f) == field_value(after, f) }
      fields.all? { |f| field_value(live, f) == field_value(after, f) } ? fields : nil
    end

    private def self.restore_fields!(db : Database, conn : DB::Connection, notes : Notes, note_id : Int64,
                                     before : Merkle::NoteObject, fields : Array(String)) : Nil
      fields.each do |field|
        case field
        when "title"      then notes.rename(note_id, before.title)
        when "format"     then notes.set_format(note_id, before.format)
        when "extension"  then notes.set_extension(note_id, before.extension)
        when "icon"       then notes.set_icon(note_id, before.icon)
        when "rich_spans" then notes.set_rich_spans(note_id, before.rich_spans)
        end
      end
      return unless fields.includes?("parent") || fields.includes?("sort_key")
      parent_id = before.parent_stable_id.try { |sid| notes.resolve_stable_id(sid) }
      live_deleted = notes.find(note_id).try(&.deleted?) || false
      if before.deleted && !live_deleted && parent_id
        notes.delete_into!(note_id, parent_id, before.sort_key)
        notes.mark_deleted!(note_id)
      else
        notes.clear_deleted!([note_id] + notes.subtree(note_id, Int32::MAX).map(&.id)) if live_deleted && !before.deleted
        notes.move(note_id, parent_id, before.sort_key)
      end
      Archive.misplaced(conn, note_id).each { |(id, archived)| notes.set_archived(id, archived) }
    end

    # Each file the answer changed: the name to put back, the name it has
    # now, the bytes it held, and, where the name has two files, the bytes
    # of the one to put them in place of. nil when one changed since.
    private def self.undo_files(before : Merkle::NoteObject, after : Merkle::NoteObject,
                                live : Merkle::NoteObject) : Array({String, String, String, String?})?
      b_all, a_all, l_all = digests_by_name(before), digests_by_name(after), digests_by_name(live)
      paired = (b_all.keys + a_all.keys + l_all.keys).uniq!.select do |name|
        {b_all, a_all, l_all}.any? { |side| side[name].size > 1 }
      end
      changes = [] of {String, String, String, String?}
      paired.each do |name|
        removed, added = b_all[name] - a_all[name], a_all[name] - b_all[name]
        next if removed.empty?
        return nil unless added.all? { |d| l_all[name].includes?(d) } && removed.none? { |d| l_all[name].includes?(d) }
        removed.each_with_index { |digest, i| changes << {name, name, digest, added[i]?} }
      end
      b, a, l = {before, after, live}.map { |note| named_files(note).reject { |name, _| paired.includes?(name) } }
      return changes if b == a
      b.each do |name, digest|
        next if a[name]? == digest
        # Taking the copy's name for the same bytes (ADR-0056 NH-2) moved
        # them to another name; otherwise the bytes under this name changed.
        now_name = a.find { |(n, d)| d == digest && !b.has_key?(n) }.try(&.[0]) || name
        return nil unless l[now_name]? == a[now_name]?
        changes << {name, now_name, digest, nil.as(String?)}
      end
      changes
    end

    private def self.named_files(note : Merkle::NoteObject) : Hash(String, String)
      files = note.attached.files.to_h { |f| {f.filename, f.content_hash} }
      note.attached.linked.each { |l| (name = l.name) && (files[name] = l.content_hash) }
      files
    end

    # Every digest `note` gives each name.
    private def self.digests_by_name(note : Merkle::NoteObject) : Hash(String, Array(String))
      names = Hash(String, Array(String)).new { |h, k| h[k] = [] of String }
      note.attached.files.each { |f| names[f.filename] = names[f.filename] << f.content_hash }
      note.attached.linked.each { |l| (name = l.name) && (names[name] = names[name] << l.content_hash) }
      names
    end

    # Puts `digest`'s bytes back under `name`: by renaming them back when
    # the answer only renamed them, else from the bytes kept parked.
    private def self.restore_file!(db : Database, conn : DB::Connection, notes : Notes, note_id : Int64,
                                   note_sid : String, name : String, now_name : String, digest : String,
                                   over : String?) : Nil
      if now_name != name
        args = Verbs::Args.new(JSON.parse({"note" => note_id, "file" => now_name, "name" => name}.to_json))
        Verbs.find("attachment.rename").not_nil!.run(notes, args)
        return
      end
      bytes = Attachments.local_bytes(conn, digest) || raise UndoNotAllowed.new(UNDO_GONE)
      mime = Attachments.file_id_for(conn, digest).try { |id| Attachments.mime_of_file(conn, id) }
      swap_file!(db, conn, note_id, note_sid, name, bytes, mime, over)
    end

    # Puts `bytes` under `name` in note `note_id`, and keeps the bytes it
    # held there as a parked `files` row: the `note_files` trigger would
    # drop them with their last link, and an undo, or answering again
    # after one, needs them (burl-coordinator, 2026-12-07: kept while the
    # answer's undo pins are, `.prune_undo!`). Where the note has two files
    # of the name, only the one holding `over` is replaced.
    private def self.swap_file!(db : Database, conn : DB::Connection, note_id : Int64, note_sid : String,
                                name : String, bytes : Bytes, mime : String?, over : String?) : Nil
      rows = (Import.attachment_rows(conn, "main", note_sid)[note_sid]? || [] of Import::AttachmentRow)
        .select { |r| r.filename == name && !r.kind.shortcut? }
      paired = rows.size > 1
      held = paired ? (rows.find { |r| r.digest == over } || Import.shown_mine(rows, [] of String)) : rows.find(&.present)
      outgoing = held.try { |r| r.digest if r.present }.try { |d| Attachments.outgoing_bytes(conn, d) }
      if paired && held
        if held.kind.sqlar?
          Attachments.drop_sqlar!(conn, held.key)
        else
          Attachments.unlink_file!(conn, note_id, held.key.to_i64, held.role)
        end
      else
        Attachments.drop_named!(conn, note_id, name)
      end
      outgoing.try { |b| Attachments.store_file(conn, name, b, held.try(&.mime)) }
      # One embedded file of a name at most: a second goes to `files`.
      taken = paired && rows.any? { |r| r != held && r.kind.sqlar? }
      if bytes.size <= Attachments::SQLAR_MAX_BYTES && !taken
        Attachments.insert_sqlar(conn, note_id, name, bytes, mime)
      else
        file_id = Attachments.store_file(conn, name, bytes, mime)[0]
        Attachments.attach_file!(conn, note_id, file_id, name)
      end
      Merkle.new(conn).touch!(note_id)
    end

    # Drops the undo pins of answers older than `max_age_days`, history's
    # age rule, and of rows no longer answered or no longer here; then the
    # parked attachment bytes only those answers kept. Answers how many
    # answers lost their undo. `Database#compact!` runs it before the GC.
    def self.prune_undo!(db : Database, max_age_days : Int32) : Int32
      WriteTransaction.open(db.db) do |conn|
        db.merkle.on_connection(conn) do
          cutoff = Time.utc - max_age_days.days
          pins = db.merkle.roots("pin").select(&.name.starts_with?(UNDO_PREFIX)).map do |root|
            {root.name, Time.parse_utc(root.created_at, "%Y-%m-%dT%H:%M:%S.%LZ") < cutoff}
          end
          ids = pins.compact_map { |(name, _)| name.split(':')[1]?.try(&.to_i64?) }.uniq!
          old = pins.select(&.[1]).compact_map { |(name, _)| name.split(':')[1]?.try(&.to_i64?) }.to_set
          expiring = ids.select { |id| old.includes?(id) || !answered?(conn, id) }
          keeping = ids - expiring
          candidates = expiring.flat_map { |id| kept_digests(db, conn, id) }.uniq!
          expiring.each do |id|
            db.merkle.unpin!(undo_pin(id, "before"))
            db.merkle.unpin!(undo_pin(id, "after"))
            conn.exec "UPDATE merge_conflicts SET undo_root = NULL WHERE undo_root = ?", "#{UNDO_PREFIX}#{id}"
          end
          needed = keeping.flat_map { |id| kept_digests(db, conn, id) }.to_set
          candidates.each do |digest|
            next if needed.includes?(digest) || parked_for_another_row?(db, conn, digest)
            Attachments.file_id_for(conn, digest).try { |file_id| Attachments.drop_unlinked_file!(conn, file_id) }
          end
          expiring.size
        end
      end
    end

    private def self.answered?(conn : DB::Connection, id : Int64) : Bool
      !conn.query_one?(<<-SQL, "#{UNDO_PREFIX}#{id}", as: Int64).nil?
        SELECT 1 FROM merge_conflicts
         WHERE undo_root = ? AND resolved_at IS NOT NULL AND resolution IN ('mine', 'theirs', 'edited')
         LIMIT 1
        SQL
    end

    # The bytes an attachment row's answer keeps for its undo: the copy's,
    # and what home held under the name just before the answer. Empty for
    # any other row.
    private def self.kept_digests(db : Database, conn : DB::Connection, id : Int64) : Array(String)
      found = conn.query_one?("SELECT attachment, theirs_hash, note_stable_id FROM merge_conflicts WHERE undo_root = ? LIMIT 1",
        "#{UNDO_PREFIX}#{id}", as: {String?, Bytes, String})
      return [] of String unless found
      name, theirs_bin, note_sid = found
      return [] of String unless name
      theirs = Import.object_digest(conn, db.merkle.note_object(Merkle.hex(theirs_bin)), name)
      before = db.merkle.root_hash_named(undo_pin(id, "before"))
        .try { |root| note_in_tree(db, root, note_sid) }.try { |note| named_files(note).values }
      ([theirs] + (before || [] of String)).compact
    end
  end
end

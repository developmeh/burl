require "./outside_ids"

# Note and line rows as code outside `Notes` and `Blocks` reaches them
# (plan 2184 RECORDS-9, ADR-0069 R1): a fork's copy of home's notes, a
# drain's pass, a checkout and the sync. Raw reads and writes, as those
# callers' own were: no rehash, no link sync, no transaction. Each caller
# is inside a pass that rebuilds or republishes the tree itself. A
# person's own edits go through `Notes` and `Blocks` as before.
module Burl
  class Notes
    # The id of the note with stable id `stable_id`, or nil.
    def self.id_by_stable_id(session : DB::Database | DB::Connection, stable_id : String) : Int64?
      session.query_one?("SELECT id FROM notes WHERE stable_id = :sid", stable_id, as: Int64)
    end

    # The title of the note with stable id `stable_id`, or nil.
    def self.title_by_stable_id(session : DB::Database | DB::Connection, stable_id : String) : String?
      session.query_one?("SELECT title FROM notes WHERE stable_id = :sid", stable_id, as: String)
    end

    # The id of the top-level note titled `title`, or nil.
    def self.root_titled(session : DB::Database | DB::Connection, title : String) : Int64?
      session.query_one?("SELECT id FROM notes WHERE parent_id IS NULL AND title = :t", title, as: Int64)
    end

    # Every child of note `parent_id`: its id and stable id.
    def self.child_ids(session : DB::Database | DB::Connection, parent_id : Int64) : Array({Int64, String})
      session.query_all("SELECT id, stable_id FROM notes WHERE parent_id = :f", parent_id, as: {Int64, String})
    end

    # Note `id`'s body, or nil.
    def self.body_of(session : DB::Database | DB::Connection, id : Int64) : String?
      session.query_one?("SELECT body FROM notes WHERE id = :id", id, as: String)
    end

    # The fields a note's digest covers: stable id, title, format,
    # extension, icon, rich spans, view, archived and deleted.
    alias DigestRow = {String, String, String, String?, String?, String?, String?, Int64, Int64}

    # Note `id`'s `DigestRow`, or nil.
    def self.digest_row(session : DB::Database | DB::Connection, id : Int64) : DigestRow?
      session.query_one?(<<-SQL, id, as: {String, String, String, String?, String?, String?, String?, Int64, Int64})
        SELECT stable_id, title, format, extension, icon, rich_spans, view, archived, deleted FROM notes WHERE id = :id
        SQL
    end

    # Sets note `id`'s times, as another file holds them.
    def self.set_times!(conn : DB::Connection, id : Int64, created_at : String, updated_at : String) : Nil
      conn.exec("UPDATE notes SET created_at = :created, updated_at = :updated WHERE id = :id",
        created_at, updated_at, id)
    end

    # Writes a note row as another file holds it, with an empty body (its
    # lines follow), and answers its id.
    def self.insert_copy!(conn : DB::Connection, parent_id : Int64?, sort_key : String, title : String,
                          icon : String?, format : String, extension : String?, rich_spans : String?,
                          view : String?, archived : Bool, deleted : Bool, stable_id : String) : Int64
      conn.exec(<<-SQL, parent_id, sort_key, title, icon, format, extension, rich_spans, view, archived ? 1 : 0, deleted ? 1 : 0, stable_id)
        INSERT INTO notes (parent_id, sort_key, title, body, icon, format, extension, rich_spans, view, archived, deleted, stable_id)
        VALUES (:parent_id, :sort_key, :title, '', :icon, :format, :extension, :rich_spans, :view, :archived, :deleted, :stable_id)
        SQL
      conn.scalar("SELECT last_insert_rowid()").as(Int64)
    end

    # RECORDS-9b: what a drain reads and writes.

    # Every note's stable id, in table order or by stable id, but note
    # `except`'s when given.
    def self.all_stable_ids(session : DB::Database | DB::Connection, ordered : Bool = false, except : Int64? = nil) : Array(String)
      if except
        session.query_all("SELECT stable_id FROM notes WHERE id <> ?#{ordered ? " ORDER BY stable_id" : ""}", except, as: String)
      else
        session.query_all("SELECT stable_id FROM notes#{ordered ? " ORDER BY stable_id" : ""}", as: String)
      end
    end

    # Every note's id, by stable id.
    def self.ids_by_stable_id(session : DB::Database | DB::Connection) : Hash(String, Int64)
      ids = {} of String => Int64
      session.query("SELECT stable_id, id FROM notes") { |rs| rs.each { ids[rs.read(String)] = rs.read(Int64) } }
      ids
    end

    # Every live note's stable id and title: not a view, not archived,
    # not deleted.
    def self.live_titles(session : DB::Database | DB::Connection) : Hash(String, String)
      titles = {} of String => String
      session.query("SELECT stable_id, title FROM notes WHERE #{NOT_A_VIEW} AND archived = 0 AND deleted = 0") do |rs|
        rs.each { titles[rs.read(String)] = rs.read(String) }
      end
      titles
    end

    # Where each note sits and what it shows, in id order: stable id,
    # parent's stable id, sort key, title, format, extension, icon, spans.
    alias Placement = {String, String?, String, String, String, String?, String?, String?}

    def self.placements(session : DB::Database | DB::Connection) : Array(Placement)
      session.query_all(<<-SQL, as: {String, String?, String, String, String, String?, String?, String?})
        SELECT n.stable_id, p.stable_id, n.sort_key, n.title, n.format,
               n.extension, n.icon, n.rich_spans
        FROM notes n LEFT JOIN notes p ON p.id = n.parent_id
        ORDER BY n.id
        SQL
    end

    # Each note's guidance as one string, by the note's stable id: its
    # lines in order, text and spans. A note with none has no entry.
    def self.guidance_texts(session : DB::Database | DB::Connection) : Hash(String, String)
      texts = {} of String => String
      session.query(<<-SQL) do |rs|
        SELECT n.stable_id, g.text, COALESCE(g.rich_spans, '')
        FROM guidance_blocks g JOIN notes n ON n.id = g.note_id
        ORDER BY g.note_id, g.ordinal
        SQL
        rs.each do
          sid = rs.read(String)
          texts[sid] = "#{texts[sid]?}#{rs.read(String)}\u0000#{rs.read(String)}\u0001"
        end
      end
      texts
    end

    # The remarks each note shows, by the note's stable id: the stable id
    # of every remark on it that is not removed.
    def self.remark_ids(session : DB::Database | DB::Connection) : Hash(String, Set(String))
      ids = {} of String => Set(String)
      session.query("SELECT note_stable_id, stable_id FROM annotations WHERE removed = 0") do |rs|
        rs.each { (ids[rs.read(String)] ||= Set(String).new) << rs.read(String) }
      end
      ids
    end

    # The stable id of every note whose own archived flag is set.
    def self.archived_sids(session : DB::Database | DB::Connection) : Set(String)
      session.query_all("SELECT stable_id FROM notes WHERE archived = 1", as: String).to_set
    end

    # A copy's notes on `schema` of `conn`'s file: `Placement` and then
    # archived and deleted.
    alias SourceNote = {String, String?, String, String, String, String?, String?, String?, Bool, Bool}

    def self.source_notes(conn : DB::Connection, schema : String) : Array(SourceNote)
      rows = [] of SourceNote
      conn.query(<<-SQL) do |rs|
        SELECT n.stable_id, p.stable_id, n.sort_key, n.title, n.format,
               n.extension, n.icon, n.rich_spans, n.archived, n.deleted
        FROM #{Sql.quote_identifier(schema)}.notes n LEFT JOIN #{Sql.quote_identifier(schema)}.notes p ON p.id = n.parent_id
        SQL
        rs.each do
          rows << {rs.read(String), rs.read(String?), rs.read(String), rs.read(String), rs.read(String),
                   rs.read(String?), rs.read(String?), rs.read(String?), rs.read(Int64) != 0, rs.read(Int64) != 0}
        end
      end
      rows
    end

    # Every note's sort key on `schema`, read through `typeof` as a copy
    # may hold a key of another type: parent's stable id, stable id, the
    # key's type and its text.
    def self.each_sort_key(conn : DB::Connection, schema : String, & : String?, String, String, String? ->) : Nil
      conn.query("SELECT p.stable_id, n.stable_id, typeof(n.sort_key), CAST(n.sort_key AS TEXT) " \
                 "FROM #{Sql.quote_identifier(schema)}.notes n LEFT JOIN #{Sql.quote_identifier(schema)}.notes p ON p.id = n.parent_id") do |rs|
        rs.each { yield rs.read(String?), rs.read(String), rs.read(String), rs.read(String?) }
      end
    end

    # The title of a note in this file that has, or whose line, guidance or
    # remark has, an id of another shape than burl makes (`OutsideIds`), or
    # nil. Asked in SQL as `OutsideIds.valid?` asks a string: `length` stops at
    # a NUL and the blob's does not, so both are asked. A table an older
    # format lacks holds none.
    def self.outside_id_title(conn : DB::Connection) : String?
      odd = ->(column : String) do
        "(typeof(#{column}) <> 'text' OR length(#{column}) <> #{OutsideIds::LENGTH} OR " \
        "length(CAST(#{column} AS BLOB)) <> #{OutsideIds::LENGTH} OR #{column} GLOB '*[^0-9a-f]*')"
      end
      line = "JOIN notes n ON n.id = b.note_id WHERE #{odd.call("b.stable_id")}"
      {
        "notes"           => "notes n WHERE #{odd.call("n.stable_id")}",
        "blocks"          => "blocks b #{line}",
        "guidance_blocks" => "guidance_blocks b #{line}",
        "annotations"     => "annotations a LEFT JOIN notes n ON n.stable_id = a.note_stable_id WHERE " +
          %w[a.stable_id a.note_stable_id a.line_stable_id].map { |c| odd.call(c) }.join(" OR "),
      }.each do |table, rest|
        next unless conn.query_one?("SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = ?", table, as: Int64)
        title = conn.query_one?("SELECT CAST(ifnull(n.title, '') AS TEXT) FROM #{rest} LIMIT 1", as: String)
        return title if title
      end
      nil
    end

    # Every note's stable id and its parent's.
    def self.parent_pairs(session : DB::Database | DB::Connection) : Array({String, String?})
      session.query_all("SELECT n.stable_id, p.stable_id FROM notes n LEFT JOIN notes p ON p.id = n.parent_id",
        as: {String, String?})
    end

    # The stable ids of note `id`'s children.
    def self.child_stable_ids(session : DB::Database | DB::Connection, id : Int64) : Array(String)
      session.query_all("SELECT stable_id FROM notes WHERE parent_id = :id", id, as: String)
    end

    # Note `id`'s format, or nil.
    def self.format_of(session : DB::Database | DB::Connection, id : Int64) : String?
      session.query_one?("SELECT format FROM notes WHERE id = :id", id, as: String)
    end

    # Whether note `id` is read-only here, archived or in Deleted: a
    # drain holds a copy's edit to it (MR-HOLD, #538) rather than applying.
    def self.held_at_home?(session : DB::Database | DB::Connection, id : Int64) : Bool
      session.query_one?("SELECT archived = 1 OR deleted = 1 FROM notes WHERE id = :id", id, as: Bool) || false
    end

    # The Merkle hash of each note of `ids` that is there, and of every note
    # above one of them, by id: one query for all.
    def self.hashes_up(session : DB::Database | DB::Connection, ids : Array(Int64)) : Hash(Int64, String)
      hashes = {} of Int64 => String
      return hashes if ids.empty?
      Merkle.settle_up(session, ids)
      session.query(<<-SQL, ids.to_json) do |rs|
        WITH RECURSIVE up(id) AS (
            SELECT value FROM json_each(:ids)
            UNION
            SELECT n.parent_id FROM notes n JOIN up ON n.id = up.id WHERE n.parent_id IS NOT NULL
        )
        SELECT h.note_id, h.hash FROM up JOIN note_hashes h ON h.note_id = up.id
        SQL
        rs.each do
          id = rs.read(Int64)
          Merkle.hex?(rs.read(Bytes?)).try { |hash| hashes[id] = hash }
        end
      end
      hashes
    end

    # Note `id`'s parent's id, or nil for a top-level note or none.
    def self.parent_of(session : DB::Database | DB::Connection, id : Int64) : Int64?
      session.query_one?("SELECT parent_id FROM notes WHERE id = :id", id, as: Int64?)
    end

    # Note `id`'s parent's stable id, or nil.
    def self.parent_stable_id(session : DB::Database | DB::Connection, id : Int64) : String?
      session.query_one?(<<-SQL, id, as: String?)
        SELECT p.stable_id FROM notes n LEFT JOIN notes p ON p.id = n.parent_id
        WHERE n.id = :id
        SQL
    end

    # Writes a note a drain brings, with an empty body (its lines follow),
    # and answers its id.
    def self.insert_drained!(conn : DB::Connection, parent_id : Int64?, sort_key : String, title : String,
                             icon : String?, format : String, extension : String?, rich_spans : String?,
                             stable_id : String, archived : Bool, deleted : Bool) : Int64
      conn.exec(<<-SQL, parent_id, sort_key, title, icon, format, extension, rich_spans, stable_id, archived ? 1 : 0, deleted ? 1 : 0)
        INSERT INTO notes (parent_id, sort_key, title, body, icon, format, extension, rich_spans, stable_id, archived, deleted)
        VALUES (:parent_id, :sort_key, :title, '', :icon, :format, :extension, :rich_spans, :stable_id, :archived, :deleted)
        SQL
      conn.scalar("SELECT last_insert_rowid()").as(Int64)
    end

    # Deletes note `id`'s row; its children go by the cascade.
    def self.delete_row!(conn : DB::Connection, id : Int64) : Nil
      conn.exec "DELETE FROM notes WHERE id = :id", id
    end

    # Puts note `id` under `parent_id`.
    def self.set_parent!(conn : DB::Connection, id : Int64, parent_id : Int64?) : Nil
      conn.exec "UPDATE notes SET parent_id = :parent_id WHERE id = :id", parent_id, id
    end

    # Sets note `id`'s archived flag.
    def self.set_archived_flag!(conn : DB::Connection, id : Int64, archived : Bool) : Nil
      conn.exec "UPDATE notes SET archived = :archived WHERE id = :id", archived ? 1 : 0, id
    end

    # Sets one of note `id`'s scalar columns. `column` is the caller's to
    # check against the fields it may write.
    def self.set_column!(conn : DB::Connection, id : Int64, column : String, value : DB::Any) : Nil
      conn.exec "UPDATE notes SET #{Sql.quote_identifier(column)} = :value WHERE id = :id", value, id
    end

    # RECORDS-9d: what the sync, the phone, the server, burl-mcp,
    # `Database` and the CLI read and write.

    # The newest `updated_at` in the file, by `notes_updated_at_idx`
    # (v36); `Database`'s tail entries carry it, and a spec reads this
    # query's plan.
    TAIL_TIMESTAMP_SQL = "SELECT MAX(updated_at) FROM notes"

    # How many notes the file holds.
    def self.count(session : DB::Database | DB::Connection) : Int64
      session.scalar("SELECT count(*) FROM notes").as(Int64)
    end

    # Whether a note with stable id `stable_id` exists.
    def self.exists?(session : DB::Database | DB::Connection, stable_id : String) : Bool
      !session.query_one?("SELECT 1 FROM notes WHERE stable_id = ?", stable_id, as: Int64).nil?
    end

    # Whether note `id` is deleted. Raises for no such note.
    def self.deleted?(session : DB::Database | DB::Connection, id : Int64) : Bool
      session.scalar("SELECT deleted FROM notes WHERE id = ?", id).as(Int64) != 0
    end

    # Note `id`'s title, archived and deleted flags and stable id, or nil.
    def self.brief(session : DB::Database | DB::Connection, id : Int64) : {String, Int64, Int64, String}?
      session.query_one?("SELECT title, archived, deleted, stable_id FROM notes WHERE id = :id", id,
        as: {String, Int64, Int64, String})
    end

    # The titles of at most `limit` live top-level notes.
    def self.live_root_titles(session : DB::Database | DB::Connection, limit : Int32 = 2) : Array(String)
      session.query_all("SELECT title FROM notes WHERE parent_id IS NULL AND archived = 0 AND deleted = 0 LIMIT #{limit.to_i}",
        as: String)
    end

    # Every note not deleted, in sort order: id, parent's id, stable id,
    # title.
    def self.outline(session : DB::Database | DB::Connection) : Array({Int64, Int64?, String, String})
      session.query_all("SELECT id, parent_id, stable_id, title FROM notes WHERE deleted = 0 ORDER BY sort_key, id",
        as: {Int64, Int64?, String, String})
    end

    # Every note's id, title, body and format, in id order.
    def self.markdown_rows(session : DB::Database | DB::Connection) : Array({Int64, String, String, String})
      session.query_all("SELECT id, title, body, format FROM notes ORDER BY id", as: {Int64, String, String, String})
    end

    # Every note's id, stable id, times and view, by stable id.
    def self.time_rows(session : DB::Database | DB::Connection) : Array({Int64, String, String, String, String?})
      session.query_all("SELECT id, stable_id, created_at, updated_at, view FROM notes ORDER BY stable_id",
        as: {Int64, String, String, String, String?})
    end

    # Sets the times and view of the note with stable id `stable_id`.
    def self.set_times_and_view!(conn : DB::Connection, stable_id : String, created_at : String,
                                 updated_at : String, view : String?) : Nil
      conn.exec "UPDATE notes SET created_at = ?, updated_at = ?, view = ? WHERE stable_id = ?",
        created_at, updated_at, view, stable_id
    end

    # The stable ids from a top-level note down to `stable_id`, by
    # today's parents; empty when there is no such note.
    def self.path_to(session : DB::Database | DB::Connection, stable_id : String) : Array(String)
      session.query_all(<<-SQL, stable_id, as: String)
        WITH RECURSIVE up(id, parent_id, stable_id, depth) AS (
          SELECT id, parent_id, stable_id, 0 FROM notes WHERE stable_id = :scope
          UNION ALL
          SELECT n.id, n.parent_id, n.stable_id, up.depth + 1 FROM notes n JOIN up ON n.id = up.parent_id)
        SELECT stable_id FROM up ORDER BY depth DESC
        SQL
    end

    # RECORDS-9c: what a checkout and the drain's helpers read and write.

    # Every note's id and its title's stored bytes, read as a blob so a
    # NUL in a title does not cut it short.
    def self.each_raw_title(conn : DB::Connection, & : Int64, Bytes ->) : Nil
      conn.query("SELECT id, CAST(title AS BLOB) FROM notes") { |rs| rs.each { yield rs.read(Int64), rs.read(Bytes) } }
    end

    # Sets note `id`'s title, as is.
    def self.set_title!(conn : DB::Connection, id : Int64, title : String) : Nil
      conn.exec "UPDATE notes SET title = :title WHERE id = :id", title, id
    end

    # Every note's id, stable id and stored hash (nil when not hashed yet).
    def self.ids_and_hashes(conn : DB::Connection) : Array({Int64, String, String?})
      Merkle.settle(conn)
      conn.query_all(<<-SQL, as: {Int64, String, Bytes?}).map { |(id, sid, hash)| {id, sid, Merkle.hex?(hash)} }
        SELECT n.id, n.stable_id, h.hash
        FROM notes n LEFT JOIN note_hashes h ON h.note_id = n.id
        SQL
    end

    # The id and title of the note stored as the object `hash`, or nil.
    def self.stored_as(session : DB::Database | DB::Connection, hash : String) : {Int64, String}?
      Merkle.settle(session)
      session.query_one?("SELECT n.id, n.title FROM note_hashes nh JOIN notes n ON n.id = nh.note_id " \
                         "WHERE nh.hash = ?", Merkle.bin(hash), as: {Int64, String})
    end

    # Rewrites note `id`'s row to a tree's: where it sits and what it shows.
    def self.update_from_tree!(conn : DB::Connection, id : Int64, parent_id : Int64?, sort_key : String,
                               title : String, icon : String?, format : String, extension : String?,
                               rich_spans : String?, archived : Bool, deleted : Bool) : Nil
      conn.exec(<<-SQL, parent_id, sort_key, title, icon, format, extension, rich_spans, archived ? 1 : 0, deleted ? 1 : 0, id)
        UPDATE notes
        SET parent_id = :parent_id, sort_key = :sort_key, title = :title,
            icon = :icon, format = :format, extension = :extension,
            rich_spans = :rich_spans, archived = :archived, deleted = :deleted
        WHERE id = :id
        SQL
    end
  end

  class Blocks
    # The text of the line with stable id `stable_id`, or nil.
    def self.text_of(session : DB::Database | DB::Connection, stable_id : String) : String?
      session.query_one?("SELECT text FROM blocks WHERE stable_id = :sid", stable_id, as: String)
    end

    # The note with stable id `sid`'s lines in order: stable id and text.
    def self.texts_of(session : DB::Database | DB::Connection, sid : String) : Array({String, String})
      session.query_all(<<-SQL, sid, as: {String, String})
          SELECT b.stable_id, b.text FROM blocks b JOIN notes n ON n.id = b.note_id
          WHERE n.stable_id = :sid ORDER BY b.ordinal
          SQL
    end

    # One line as stored: ordinal, text, rich spans and stable id.
    alias RawLine = {String, String, String?, String}

    # A line as a drain merges it: stable id, ordinal, text, rich spans.
    alias MergeLine = {String, String, String, String?}

    # Note `id`'s lines as a drain merges them, in order.
    def self.merge_lines(session : DB::Database | DB::Connection, id : Int64) : Array(MergeLine)
      session.query_all(<<-SQL, id, as: {String, String, String, String?})
        SELECT stable_id, ordinal, text, rich_spans FROM blocks
        WHERE note_id = :id ORDER BY ordinal
        SQL
    end

    # The note with stable id `sid`'s lines as a drain merges them, in
    # order.
    def self.merge_lines_of(session : DB::Database | DB::Connection, sid : String) : Array(MergeLine)
      session.query_all(<<-SQL, sid, as: {String, String, String, String?})
        SELECT b.stable_id, b.ordinal, b.text, b.rich_spans
        FROM blocks b JOIN notes n ON n.id = b.note_id
        WHERE n.stable_id = :sid ORDER BY b.ordinal
        SQL
    end

    # A copy's lines on `schema`: note's stable id, then `MergeLine`, by
    # note and ordinal.
    def self.source_lines(conn : DB::Connection, schema : String) : Array({String, String, String, String, String?})
      conn.query_all(<<-SQL, as: {String, String, String, String, String?})
        SELECT n.stable_id, b.stable_id, b.ordinal, b.text, b.rich_spans
        FROM #{Sql.quote_identifier(schema)}.blocks b JOIN #{Sql.quote_identifier(schema)}.notes n ON n.id = b.note_id
        ORDER BY b.note_id, b.ordinal
        SQL
    end

    # Every ordinal of `table` (`blocks` or `guidance_blocks`) on
    # `schema`, read through `typeof` as a copy may hold one of another
    # type: note's stable id, the ordinal's type and its text.
    def self.each_ordinal(conn : DB::Connection, schema : String, table : String,
                          & : String, String, String? ->) : Nil
      raise ArgumentError.new("no line table #{table}") unless {"blocks", "guidance_blocks"}.includes?(table)
      conn.query("SELECT n.stable_id, typeof(b.ordinal), CAST(b.ordinal AS TEXT) FROM #{Sql.quote_identifier(schema)}.#{Sql.quote_identifier(table)} b JOIN #{Sql.quote_identifier(schema)}.notes n ON n.id = b.note_id") do |rs|
        rs.each { yield rs.read(String), rs.read(String), rs.read(String?) }
      end
    end

    # Deletes every line of note `id`.
    def self.clear_note!(conn : DB::Connection, id : Int64) : Nil
      conn.exec "DELETE FROM blocks WHERE note_id = :id", id
    end

    # The note with stable id `sid`'s lines' stable ids and ordinals, in
    # order: what a send carries of them (RECORDS-9d).
    def self.ordinals_of(session : DB::Database | DB::Connection, sid : String) : Array({String, String})
      session.query_all(<<-SQL, sid, as: {String, String})
        SELECT b.stable_id, b.ordinal FROM blocks b JOIN notes n ON n.id = b.note_id
        WHERE n.stable_id = ? ORDER BY b.ordinal
        SQL
    end

    # Whether a line with stable id `stable_id` exists.
    def self.line?(session : DB::Database | DB::Connection, stable_id : String) : Bool
      !session.query_one?("SELECT 1 FROM blocks WHERE stable_id = ?", stable_id, as: Int64).nil?
    end

    # Note `note_id`'s lines as stored, in order.
    def self.raw_lines(session : DB::Database | DB::Connection, note_id : Int64) : Array(RawLine)
      session.query_all(<<-SQL, note_id, as: {String, String, String?, String})
        SELECT ordinal, text, rich_spans, stable_id FROM blocks WHERE note_id = :id ORDER BY ordinal
        SQL
    end

    # Writes one line of note `note_id` as stored.
    def self.insert_raw!(conn : DB::Connection, note_id : Int64, line : RawLine) : Nil
      ordinal, text, spans, sid = line
      conn.exec(<<-SQL, note_id, ordinal, text, spans, sid)
        INSERT INTO blocks (note_id, ordinal, text, rich_spans, stable_id)
        VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
        SQL
    end

    # Note `note_id`'s lines in order: stable id, text and rich spans.
    def self.text_rows(session : DB::Database | DB::Connection, note_id : Int64) : Array({String, String, String?})
      session.query_all("SELECT stable_id, text, rich_spans FROM blocks WHERE note_id = :id ORDER BY ordinal", note_id,
        as: {String, String, String?})
    end

    # Note `note_id`'s line ids, in table order.
    def self.line_ids(session : DB::Database | DB::Connection, note_id : Int64) : Array(String)
      session.query_all("SELECT stable_id FROM blocks WHERE note_id = :id", note_id, as: String)
    end

    # Every line id in the file, body and guidance lines alike, but note
    # `except`'s when given.
    def self.all_line_ids(session : DB::Database | DB::Connection, except : Int64? = nil) : Array(String)
      if except
        session.query_all(<<-SQL, except, as: String)
          SELECT stable_id FROM blocks WHERE note_id <> :f
          UNION SELECT stable_id FROM guidance_blocks WHERE note_id <> :f
          SQL
      else
        session.query_all("SELECT stable_id FROM blocks UNION SELECT stable_id FROM guidance_blocks", as: String)
      end
    end

    # Marks note `note_id`'s lines as written but not yet materialised.
    def self.defer!(conn : DB::Connection, note_id : Int64) : Nil
      conn.exec "INSERT OR IGNORE INTO blocks_deferred (note_id) VALUES (:id)", note_id
    end

    # Clears note `note_id`'s deferred mark.
    def self.undefer!(conn : DB::Connection, note_id : Int64) : Nil
      conn.exec "DELETE FROM blocks_deferred WHERE note_id = :id", note_id
    end
  end
end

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
  end

  class Blocks
    # One line as stored: ordinal, text, rich spans and stable id.
    alias RawLine = {String, String, String?, String}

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

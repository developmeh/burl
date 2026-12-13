# Guidance lines as code outside `Guidance` reaches them (plan 2184
# RECORDS-9, ADR-0069 R1): a fork's copy of home's guidance, a drain's
# pass and the sync. Raw reads and writes, as those callers' own were: no
# rehash and no transaction. Kept apart from `guidance.cr`, which is what a
# person's own edits and an agent's reads go through.
module Burl
  class Guidance
    # Note `note_id`'s guidance lines as stored: ordinal, text, rich spans
    # and stable id, in order.
    def self.raw_lines(session : DB::Database | DB::Connection, note_id : Int64) : Array(Blocks::RawLine)
      session.query_all(<<-SQL, note_id, as: {String, String, String?, String})
        SELECT ordinal, text, rich_spans, stable_id FROM guidance_blocks WHERE note_id = :id ORDER BY ordinal
        SQL
    end

    # Writes one guidance line of note `note_id` as stored.
    def self.insert_raw!(conn : DB::Connection, note_id : Int64, line : Blocks::RawLine) : Nil
      ordinal, text, spans, sid = line
      conn.exec(<<-SQL, note_id, ordinal, text, spans, sid)
        INSERT INTO guidance_blocks (note_id, ordinal, text, rich_spans, stable_id)
        VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
        SQL
    end

    # Writes one plain guidance line of note `note_id`.
    def self.insert_plain!(conn : DB::Connection, note_id : Int64, ordinal : String, text : String, stable_id : String) : Nil
      conn.exec(<<-SQL, note_id, ordinal, text, stable_id)
        INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id)
        VALUES (:note_id, :ordinal, :text, :stable_id)
        SQL
    end

    # Note `note_id`'s guidance lines in order: stable id, text and rich
    # spans.
    def self.text_rows(session : DB::Database | DB::Connection, note_id : Int64) : Array({String, String, String?})
      session.query_all("SELECT stable_id, text, rich_spans FROM guidance_blocks WHERE note_id = :id ORDER BY ordinal", note_id,
        as: {String, String, String?})
    end

    # Note `note_id`'s guidance texts, in order.
    def self.texts(session : DB::Database | DB::Connection, note_id : Int64?) : Array(String)
      session.query_all("SELECT text FROM guidance_blocks WHERE note_id = :id ORDER BY ordinal", note_id, as: String)
    end

    # Note `note_id`'s guidance line ids, in table order.
    def self.line_ids(session : DB::Database | DB::Connection, note_id : Int64) : Array(String)
      session.query_all("SELECT stable_id FROM guidance_blocks WHERE note_id = :id", note_id, as: String)
    end

    # RECORDS-9b: what a drain reads and writes.

    # Note `id`'s guidance lines as a drain merges them: stable id,
    # ordinal, text, rich spans, in order.
    def self.merge_lines(session : DB::Database | DB::Connection, id : Int64) : Array(Blocks::MergeLine)
      session.query_all(<<-SQL, id, as: {String, String, String, String?})
        SELECT stable_id, ordinal, text, rich_spans FROM guidance_blocks
        WHERE note_id = :id ORDER BY ordinal
        SQL
    end

    # A copy's guidance lines on `schema`: note's stable id, then the
    # line as a drain merges it, by note and ordinal.
    def self.source_lines(conn : DB::Connection, schema : String) : Array({String, String, String, String, String?})
      conn.query_all(<<-SQL, as: {String, String, String, String, String?})
        SELECT n.stable_id, g.stable_id, g.ordinal, g.text, g.rich_spans
        FROM #{Sql.quote_identifier(schema)}.guidance_blocks g JOIN #{Sql.quote_identifier(schema)}.notes n ON n.id = g.note_id
        ORDER BY g.note_id, g.ordinal
        SQL
    end

    # Deletes every guidance line of note `id`.
    def self.clear_note!(conn : DB::Connection, id : Int64) : Nil
      conn.exec "DELETE FROM guidance_blocks WHERE note_id = :id", id
    end

    # The note with stable id `sid`'s guidance lines' stable ids and
    # ordinals, in order: what a send carries of them (RECORDS-9d).
    def self.ordinals_of(session : DB::Database | DB::Connection, sid : String) : Array({String, String})
      session.query_all(<<-SQL, sid, as: {String, String})
        SELECT g.stable_id, g.ordinal FROM guidance_blocks g JOIN notes n ON n.id = g.note_id
        WHERE n.stable_id = ? ORDER BY g.ordinal
        SQL
    end

    # RECORDS-9c: what the guidance repair reads and writes.

    # Deletes the guidance line with stable id `stable_id`.
    def self.delete_line!(conn : DB::Connection, stable_id : String) : Nil
      conn.exec "DELETE FROM guidance_blocks WHERE stable_id = ?", stable_id
    end

    # Every note carrying guidance, in id order: id, stable id, title.
    def self.carriers(session : DB::Database | DB::Connection) : Array({Int64, String, String})
      session.query_all(<<-SQL, as: {Int64, String, String})
        SELECT id, stable_id, title FROM notes
        WHERE id IN (SELECT note_id FROM guidance_blocks) ORDER BY id
        SQL
    end
  end
end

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
  end
end

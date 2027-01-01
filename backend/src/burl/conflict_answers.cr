require "json"
require "./write_conflicts"

module Burl
  # Write conflicts answered on a copy and carried home (plan 2052
  # PHONEQUEUE P3; the design is its note "DESIGN 2026-12-02 --
  # PHONEQUEUE").
  #
  # A copy holds home's pending rows for its lines (P1, P2). When it
  # answers one, `WriteConflicts.resolve_line!` writes the answer there as
  # anywhere: the line's text for a version or an edit, and the row's
  # stamp. The text travels home as any edit does. The stamp did not, so
  # home went on asking about a line the copy had answered, and a "keep
  # mine", which changes no text, never reached home at all.
  #
  # So each answered row is sent as an `Answer`. Home finds its own row
  # by the line and the incoming text, which together name one version,
  # and stamps it with the copy's answer and time. Rows are never matched
  # by id: the copy's ids are its own.
  #
  # Only answered rows a person gave travel. `stranded` is no answer
  # (`WriteConflicts.sweep!` writes it about a deleted line, and the
  # deletion travels as the edit it is).
  module WriteConflicts
    # `text` is the line's text in the copy as it goes home: what the
    # copy's answer left on the line (DESIGN 2085). Home compares it with
    # its own answer, since a "keep mine" moves no text and is otherwise
    # invisible there. Nil from a phone built before 2085, and when the
    # copy no longer has the line.
    record Answer, block_stable_id : String, theirs_text : String, resolution : String,
      resolved_at : String, text : String? = nil do
      include JSON::Serializable
    end

    ANSWERED = "resolved_at IS NOT NULL AND resolution IS NOT NULL AND resolution <> 'stranded'"

    # The answered rows in `schema`'s `write_conflicts` ("main" for the
    # session's own file, "theirs" for an attached copy), oldest first,
    # each with its line's text in that file. A file without the table
    # answers none.
    def self.answers(session : DB::Database | DB::Connection, schema : String = "main") : Array(Answer)
      return [] of Answer unless session.query_one?(
                                   "SELECT 1 FROM #{Sql.quote_identifier(schema)}.sqlite_master WHERE type = 'table' AND name = 'write_conflicts'",
                                   as: Int32)
      session.query_all(<<-SQL, as: {String, String, String, String, String?}).map { |r| Answer.new(*r) }
        SELECT c.block_stable_id, c.theirs_text, c.resolution, c.resolved_at, b.text
        FROM #{Sql.quote_identifier(schema)}.write_conflicts c LEFT JOIN #{Sql.quote_identifier(schema)}.blocks b ON b.stable_id = c.block_stable_id
        WHERE c.resolved_at IS NOT NULL AND c.resolution IS NOT NULL AND c.resolution <> 'stranded'
        ORDER BY c.id
        SQL
    end

    # Home stamps each of `answers` on its own row for that line and
    # version, when the row is still pending, and answers how many it
    # stamped. Called inside the drain's transaction, after the merge,
    # so a version taken on the copy has already landed as the line's
    # text by then.
    #
    # A row home has already answered is not stamped again. When the
    # copy's answer to it differs, `.plan_conflicts` makes it a new
    # conflict instead, and the caller leaves that line out of `answers`.
    def self.stamp_answers!(conn : DB::Connection, answers : Array(Answer)) : Int32
      stamped = 0
      answers.each do |answer|
        Resolution.parse?(answer.resolution) || next
        conn.exec(<<-SQL, answer.resolved_at, answer.resolution, answer.block_stable_id, answer.theirs_text)
          UPDATE write_conflicts SET resolved_at = ?, resolution = ?
          WHERE block_stable_id = ? AND theirs_text = ? AND resolved_at IS NULL
          SQL
        stamped += conn.scalar("SELECT changes()").as(Int64).to_i32
      end
      stamped
    end

    # Whether home has a pending row any of `answers` would stamp.
    def self.stampable?(conn : DB::Connection, answers : Array(Answer)) : Bool
      answers.any? do |answer|
        !!conn.query_one?(<<-SQL, answer.block_stable_id, answer.theirs_text, as: Int32)
          SELECT 1 FROM write_conflicts
          WHERE block_stable_id = ? AND theirs_text = ? AND resolved_at IS NULL
          SQL
      end
    end

    # --- when both sides answered one line (DESIGN 2085) ------------
    #
    # The desk answers a line, and a phone holding a copy from before
    # that answers the same line differently. The first answer to reach
    # home stays in the note. The second is not lost and not merged: it
    # becomes a new pending write conflict at home, origin "sent", and the
    # same sync's pull carries it back to the phone (P2). Whichever side
    # answers that one decides, and the same rule applies again if both
    # do.

    # A line to make a conflict of: home's text stays (`home_text`), and
    # the copy's (`text`) waits as a version sent.
    record Planned, note_stable_id : String, block_stable_id : String, base_text : String?,
      home_text : String, text : String

    # Home's text on each line `answers` name, read before the drain's
    # edits land. A line home does not have is left out.
    def self.home_texts(conn : DB::Connection, answers : Array(Answer)) : Hash(String, String)
      texts = {} of String => String
      answers.each do |answer|
        next if texts.has_key?(answer.block_stable_id)
        if text = conn.query_one?("SELECT text FROM blocks WHERE stable_id = ?", answer.block_stable_id, as: String)
          texts[answer.block_stable_id] = text
        end
      end
      texts
    end

    # The lines where the copy answered what home had already answered,
    # and the two answers leave different text. Reads only.
    #
    # Home "had already answered" when every one of its rows that the
    # copy's answers name is resolved. An answer without `text` (a phone
    # from before 2085) is left to `.stamp_answers!`, as before. A line
    # already waiting on the very same text is not queued twice, so a
    # send repeated after a lost confirmation adds nothing.
    def self.plan_conflicts(conn : DB::Connection, answers : Array(Answer),
                            home_texts : Hash(String, String)) : Array(Planned)
      planned = [] of Planned
      answers.select(&.text).group_by(&.block_stable_id).each do |block, given|
        text = given.last.text.not_nil!
        home_text = home_texts[block]? || next
        next if home_text == text
        rows = conn.query_all(<<-SQL, block, as: {String?, String, String?, String?})
          SELECT base_text, theirs_text, resolved_at, resolution FROM write_conflicts
          WHERE block_stable_id = ? AND (resolution IS NULL OR resolution <> 'stranded')
          ORDER BY id
          SQL
        # A pull's file is built from this one, so it holds this file's own
        # answers: one that is stamped here already says nothing.
        news = given.reject do |answer|
          rows.any? { |row| {row[1], row[2], row[3]} == {answer.theirs_text, answer.resolved_at, answer.resolution} }
        end
        named = rows.select { |row| news.any? { |answer| answer.theirs_text == row[1] } }
        next if named.empty? || named.any? { |row| row[2].nil? }
        next if rows.any? { |row| row[2].nil? && row[1] == text }
        note = conn.query_one(<<-SQL, block, as: String)
          SELECT n.stable_id FROM blocks b JOIN notes n ON n.id = b.note_id WHERE b.stable_id = ?
          SQL
        # The oldest row's base: the line before any version arrived.
        planned << Planned.new(note, block, rows.first[0], home_text, text)
      end
      planned
    end

    # Writes `planned`, inside the drain's transaction and before the
    # merged root is built: home's text goes back on each line (the
    # drain may have just landed the copy's), the drain conflict this
    # import queued for the line goes (the write conflict replaces it),
    # and the copy's text is queued. Answers the lines it queued.
    def self.queue_conflicts!(conn : DB::Connection, planned : Array(Planned), import_id : String?) : Set(String)
      planned.each do |line|
        conn.exec("UPDATE blocks SET text = ? WHERE stable_id = ? AND text <> ?",
          line.home_text, line.block_stable_id, line.home_text)
        if import_id
          conn.exec("DELETE FROM merge_conflicts WHERE import_id = ? AND block_stable_id = ?",
            import_id, line.block_stable_id)
        end
        queue!(conn, line.note_stable_id, line.block_stable_id, line.base_text, line.text, Origin::Submitted)
      end
      planned.map(&.block_stable_id).to_set
    end

    # --- the copy's side ---------------------------------------------

    # How many answers in the file at `path` wait to go home.
    def self.unsent_count(db : DB::Database) : Int32
      return 0 unless db.query_one?("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'write_conflicts'", as: Int32)
      db.query_one("SELECT count(*) FROM write_conflicts WHERE #{ANSWERED}", as: Int64).to_i32
    end

    # The newest answered row's id: what a send covers, captured before it.
    def self.last_answer(db : DB::Database) : Int64
      db.query_one("SELECT coalesce(max(id), 0) FROM write_conflicts WHERE #{ANSWERED}", as: Int64)
    end

    # Home has them: the answered rows up to `covered` go. A copy keeps
    # only what is still owed, which a pull refreshes (P2).
    #
    # A copy this build may not write keeps them: they are sent again with
    # the next send, and home leaves an answer it already has. The send
    # itself is done, so nothing is raised.
    def self.confirm_answers!(db : DB::Database, covered : Int64) : Nil
      WriteTransaction.open(db) do |conn|
        conn.exec "DELETE FROM write_conflicts WHERE #{ANSWERED} AND id <= ?", covered # rule:answerscheck
      end
    rescue NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | ReplacedRefused | PathEmptyRefused | QueueAhead | WriteRefused
    end
  end
end

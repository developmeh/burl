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
    record Answer, block_stable_id : String, theirs_text : String, resolution : String,
      resolved_at : String do
      include JSON::Serializable
    end

    ANSWERED = "resolved_at IS NOT NULL AND resolution IS NOT NULL AND resolution <> 'stranded'"

    # The answered rows in `schema`'s `write_conflicts` ("main" for the
    # session's own file, "theirs" for an attached copy), oldest first.
    # A file without the table answers none.
    def self.answers(session : DB::Database | DB::Connection, schema : String = "main") : Array(Answer)
      return [] of Answer unless session.query_one?(
                                   "SELECT 1 FROM #{schema}.sqlite_master WHERE type = 'table' AND name = 'write_conflicts'",
                                   as: Int32)
      session.query_all(<<-SQL, as: {String, String, String, String}).map { |r| Answer.new(*r) }
        SELECT block_stable_id, theirs_text, resolution, resolved_at
        FROM #{schema}.write_conflicts WHERE #{ANSWERED} ORDER BY id
        SQL
    end

    # Home stamps each of `answers` on its own row for that line and
    # version, when the row is still pending, and answers how many it
    # stamped. Called inside the drain's transaction, after the merge,
    # so a version taken on the copy has already landed as the line's
    # text by then.
    #
    # SEAM (REVIEW 2080 item 1, Paul to decide): a row home has already
    # answered is left as home answered it. The copy's text still landed
    # through the merge, as it did before this slice, so for now the
    # rule when both sides answer is the one there was: whichever answer
    # edited the line shows, and home's stamp stays. Paul's answer
    # replaces this branch, and only this branch.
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
    def self.confirm_answers!(db : DB::Database, covered : Int64) : Nil
      db.exec "DELETE FROM write_conflicts WHERE #{ANSWERED} AND id <= ?", covered
    end
  end
end

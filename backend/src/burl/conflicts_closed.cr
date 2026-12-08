require "./merkle"

module Burl
  # A closed arrival's rows, read only (plan 280, MR-PANE, note 1068;
  # Paul, REVIEW 2332 Q1): what it still had waiting when a newer arrival
  # from its copy replaced it, and what was answered on it. Beside
  # `conflicts.cr`, whose reader it shares.
  module Conflicts
    # The rows a superseded arrival `import_id` still had waiting when a
    # newer arrival from its copy replaced it (Paul, REVIEW 2332 Q1: kept
    # as a closed row that opens read-only). Mine is what home held when
    # the arrival was planned, not home now: the closed view shows what
    # that arrival asked about, as it asked it. `#pending` never returns
    # these, so nothing on screen changes until the pane draws them.
    def self.closed(db : Database, import_id : String) : Array(Pending)
      read_rows(db, "c.import_id = ? AND c.resolution = '#{SUPERSEDED}'", [import_id] of DB::Any, live: false)
    end

    # One answer given on an arrival, for its read-only record: the note,
    # the line, the answer, when, and by whom (`decided_by`, nil before
    # MR-HOLD recorded it).
    record Decided, id : Int64, note_title : String?, block_stable_id : String, kind : String?,
      resolution : String, resolved_at : String, decided_by : String?, note_stable_id : String

    # The answers given on arrival `import_id`, oldest first. A superseded
    # arrival keeps its own record of them, beside the copies its newer
    # arrival carries (`.carry_decided!`).
    def self.decided(db : Database, import_id : String) : Array(Decided)
      db.db.query_all(<<-SQL, import_id, as: {Int64, String?, String, String?, String, String, String?, String}).map { |r| Decided.new(*r) }
        SELECT c.id, n.title, c.block_stable_id, c.kind, c.resolution, c.resolved_at, c.decided_by, c.note_stable_id
          FROM merge_conflicts c LEFT JOIN notes n ON n.stable_id = c.note_stable_id
         WHERE c.import_id = ? AND c.resolved_at IS NOT NULL AND c.resolution <> '#{SUPERSEDED}'
         ORDER BY c.resolved_at, c.id
        SQL
    end
  end
end

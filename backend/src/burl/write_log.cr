require "json"
require "./write_transaction"
require "./note_log"
require "./version"

module Burl
  # The write log (ADR-0070, plan 2320): the one table an older burl may
  # append to on a file a newer burl upgraded. This module is its only
  # writer, and it writes one kind of row, a `save` (WLOG-2). Replay is
  # WLOG-4's.
  #
  # **Nothing else is allowed.** `.keep_save!` opens `WriteTransaction`'s
  # `log_only` window, which skips only the newer-file refusals, and
  # under the lock it checks the table still has the frozen v42 shape
  # (`SchemaKnowledge.log_frozen?`) before its one INSERT. A file that is
  # replaced, moved away, damaged, unwritable on disk or held elsewhere
  # still refuses, as section 5 rules.
  module WriteLog
    # Log format 1 is `write_log` (Paul, REVIEW 2322 Q1): its columns and
    # the JSON in `base` and `change`. A change to either is a new table.
    TABLE = "write_log"

    # `write_log`'s columns at v42, as `pragma_table_xinfo` reads them:
    # name, declared type, NOT NULL, primary-key position. Frozen: no
    # later format changes them (ADR-0070 section 3).
    FROZEN_COLUMNS = [
      {"seq", "INTEGER", false, 1_i64},
      {"at", "TEXT", true, 0_i64},
      {"note", "TEXT", true, 0_i64},
      {"kind", "TEXT", true, 0_i64},
      {"base", "TEXT", false, 0_i64},
      {"change", "TEXT", true, 0_i64},
      {"from_parent", "TEXT", false, 0_i64},
      {"from_sort_key", "TEXT", false, 0_i64},
      {"by", "TEXT", false, 0_i64},
      {"writer", "TEXT", true, 0_i64},
    ]

    # A save's `base` when its writer took no read of the note:
    # `Notes#set_body`, `#append_body`, `#set_body_lines`, and a forced
    # `#merge_body_lines` (coordinator, 2026-12-07, WLOG-2 Q2). The note's
    # current lines would be the newer burl's text, which this writer
    # never saw. Replay asks about every line such an entry changes
    # (WLOG-5), and never applies it clean.
    UNKNOWN_BASE = %("unknown")

    # A `base` of the lines a writer read: `[stable_id, text]` pairs.
    def self.base_of(blocks : Array(Blocks::Block)) : String
      blocks.map { |block| {block.stable_id, block.text} }.to_json
    end

    # Appends a `save` entry for note `id` in place of the write `refused`
    # stood for, and raises `KeptInLog` once it commits. Raises `refused`
    # unchanged when the log cannot take it: a session that is a
    # connection (an outer window owns the refusal), a log whose shape is
    # not the frozen one, or a note that is not there.
    def self.keep_save!(session : Merkle::Session, id : Int64, base : String,
                        change : Array({String?, String}), refused : Exception) : NoReturn
      raise refused unless session.is_a?(DB::Database)
      seq, note = WriteTransaction.open(session, log_only: true) do |conn|
        raise refused unless SchemaKnowledge.log_frozen?(conn)
        stable = conn.query_one?("SELECT stable_id FROM notes WHERE id = ?", id, as: String)
        raise refused unless stable
        conn.exec <<-SQL, stable, "save", base, change.to_json, NoteLog.by, VERSION
          INSERT INTO write_log (at, note, kind, base, change, by, writer)
          VALUES (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), ?, ?, ?, ?, ?, ?)
          SQL
        {conn.scalar("SELECT last_insert_rowid()").as(Int64), stable}
      end
      raise KeptInLog.new(seq, note, refused)
    end
  end
end

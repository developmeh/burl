require "db"
require "json"
require "./merkle"

module Burl
  # The record of each drain: one `imports` row per drain of a copy into
  # this file, written when the drain starts and finished with the tree it
  # merged (ADR-0054). The second record kind to get methods of its own
  # (plan 2184 RECORDS-2, ADR-0069 R1). Every statement naming the table
  # outside `migrate.cr` is here, but for `Attribution.line_author`'s
  # join, which stays for the identity kind.
  #
  # Trees are hex here, as `Merkle`'s methods take them; the table holds
  # them as bytes.
  module Drains
    # One drain. `merged_root` is nil until the drain finishes, and stays
    # nil for one that failed part way.
    record Row, import_id : String, started_at : String, copy_id : String?,
      fork_root : String, theirs_root : String, pre_import_root : String,
      merged_root : String?

    # The trees a row names: the base the drain merged from, the copy's
    # tree it drained, home's live tree before it, and what it merged.
    enum Tree
      Fork
      Theirs
      PreImport
      Merged

      def column : String
        case self
        in .fork?       then "fork_root"
        in .theirs?     then "theirs_root"
        in .pre_import? then "pre_import_root"
        in .merged?     then "merged_root"
        end
      end
    end

    # Starts the record of drain `import_id`. `carries_attachments` is
    # false for the dry run's mirror, which reads no attachment record
    # back (ADR-0055).
    def self.start!(conn : DB::Connection, import_id : String, copy_id : String?, fork_root : String,
                    theirs_root : String, pre_import_root : String, carries_attachments : Bool) : Nil
      conn.exec(<<-SQL, import_id, copy_id, Merkle.bin(fork_root), Merkle.bin(theirs_root), Merkle.bin(pre_import_root), carries_attachments ? 1 : 0)
        INSERT INTO imports (import_id, source_kind, copy_id, fork_root, theirs_root, pre_import_root, carried_attachments)
        VALUES (?, 'copy', ?, ?, ?, ?, ?)
        SQL
    end

    # Records on drain `import_id` the attachments it skipped, the whole
    # set, which the next drain reads back (`Import.recorded_skips`).
    def self.record_skips!(conn : DB::Connection, import_id : String, skipped : Array({String, String})) : Nil
      conn.exec "UPDATE imports SET skipped_attachments = ? WHERE import_id = ?", skipped.to_json, import_id
    end

    # Finishes drain `import_id` with the tree it merged. `state` by
    # `Migrate.to_v31`'s rule (ADR-0054; Paul, REVIEW 1070 Q2): open while
    # a row this drain queued is unanswered, which the caller asks of
    # `Conflicts.unresolved_for?` in the same transaction.
    def self.finish!(conn : DB::Connection, import_id : String, merged_root : String, open : Bool) : Nil
      conn.exec(<<-SQL, Merkle.bin(merged_root), open ? "open" : "accepted", import_id)
        UPDATE imports SET merged_root = ?, finished_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), state = ?
        WHERE import_id = ?
        SQL
    end

    # Drain `import_id`'s proposal state (ADR-0054): `open`, `accepted`,
    # `declined` or `superseded`, or nil for no such drain or one an older
    # build left unfinished.
    def self.state_of(session : DB::Database | DB::Connection, import_id : String) : String?
      session.query_one?("SELECT state FROM imports WHERE import_id = ?", import_id, as: String?)
    end

    # The drain that superseded drain `import_id`, or nil.
    def self.superseded_by(session : DB::Database | DB::Connection, import_id : String) : String?
      session.query_one?("SELECT superseded_by FROM imports WHERE import_id = ?", import_id, as: String?)
    end

    # The open proposals, oldest first: each drain's id and copy id.
    def self.open(session : DB::Database | DB::Connection) : Array({String, String?})
      session.query_all("SELECT import_id, copy_id FROM imports WHERE state = 'open' ORDER BY started_at, rowid",
        as: {String, String?})
    end

    # The open proposal of copy `copy_id`, if any: its id and the base it
    # was planned from (MR-HOLD's supersede).
    def self.open_of_copy(conn : DB::Connection, copy_id : String) : {String, String}?
      conn.query_one?(<<-SQL, copy_id, as: {String, Bytes}).try { |(id, base)| {id, Merkle.hex(base)} }
        SELECT import_id, fork_root FROM imports
         WHERE state = 'open' AND copy_id = ? ORDER BY started_at DESC, rowid DESC LIMIT 1
        SQL
    end

    # Closes open proposal `import_id` once nothing in it waits.
    def self.close!(conn : DB::Connection, import_id : String) : Nil
      conn.exec "UPDATE imports SET state = 'accepted' WHERE import_id = ? AND state = 'open'", import_id
    end

    # Marks proposal `import_id` declined: a revert took its arrival back
    # (`Checkout.unwind_imports`), so it leaves the list of open ones.
    def self.decline!(conn : DB::Connection, import_id : String) : Nil
      conn.exec "UPDATE imports SET state = 'declined' WHERE import_id = ? AND state IN ('open', 'accepted')", import_id
    end

    # Whether a drain other than `import_id` started after it and finished.
    def self.later_than?(session : DB::Database | DB::Connection, import_id : String) : Bool
      !session.query_one?(<<-SQL, import_id, import_id, as: Int64).nil?
        SELECT 1 FROM imports l, imports i
         WHERE i.import_id = ? AND l.import_id <> ? AND l.merged_root IS NOT NULL
           AND (l.started_at > i.started_at OR (l.started_at = i.started_at AND l.rowid > i.rowid))
         LIMIT 1
        SQL
    end

    # The tree home held just before drain `import_id` applied, or nil.
    def self.pre_import_of(session : DB::Database | DB::Connection, import_id : String) : String?
      session.query_one?("SELECT pre_import_root FROM imports WHERE import_id = ?", import_id, as: Bytes).try { |b| Merkle.hex(b) }
    end

    # Opens again proposal `import_id`, which its last answer closed: an
    # undo took that answer back (MR-UNDO, note 1066).
    def self.reopen!(conn : DB::Connection, import_id : String) : Nil
      conn.exec "UPDATE imports SET state = 'open' WHERE import_id = ? AND state = 'accepted'", import_id
    end

    # The base drain `import_id` was planned from and the copy's tree it
    # drained, or nil for no such drain.
    def self.trees_of(session : DB::Database | DB::Connection, import_id : String) : {String, String}?
      session.query_one?("SELECT fork_root, theirs_root FROM imports WHERE import_id = ?", import_id, as: {Bytes, Bytes})
        .try { |(base, theirs)| {Merkle.hex(base), Merkle.hex(theirs)} }
    end

    # Marks open proposal `import_id` superseded by drain `by`.
    def self.supersede!(conn : DB::Connection, import_id : String, by : String) : Nil
      conn.exec "UPDATE imports SET state = 'superseded', superseded_by = ? WHERE import_id = ? AND state = 'open'",
        by, import_id
    end

    # Every drain, oldest first by when it started, or newest first.
    def self.all(session : DB::Database | DB::Connection, newest_first : Bool = false) : Array(Row)
      rows = [] of Row
      session.query(<<-SQL) do |rs|
        SELECT import_id, started_at, copy_id, fork_root, theirs_root, pre_import_root, merged_root
          FROM imports ORDER BY started_at #{newest_first ? "DESC" : "ASC"}
        SQL
        rs.each do
          rows << Row.new(rs.read(String), rs.read(String), rs.read(String?), Merkle.hex(rs.read(Bytes)),
            Merkle.hex(rs.read(Bytes)), Merkle.hex(rs.read(Bytes)), rs.read(Bytes?).try { |b| Merkle.hex(b) })
        end
      end
      rows
    end

    # The tree `tree` of drain `import_id`, or nil for no such drain or a
    # merged tree not yet recorded.
    def self.tree(session : DB::Database | DB::Connection, import_id : String, tree : Tree) : String?
      session.query_one?("SELECT #{tree.column} FROM imports WHERE import_id = ?", import_id, as: Bytes?)
        .try { |b| Merkle.hex(b) }
    end

    # Drain `import_id`'s copy id and the tree it drained, for naming its
    # author. Raises for no such drain.
    def self.source_of(conn : DB::Connection, import_id : String) : {String?, String}
      copy_id, theirs = conn.query_one("SELECT copy_id, theirs_root FROM imports WHERE import_id = ?",
        import_id, as: {String?, Bytes})
      {copy_id, Merkle.hex(theirs)}
    end

    # Drain `import_id`'s copy id and the tree it drained, or nil for no
    # such drain here: a line's author card asks it of the drain that
    # wrote the line (`Attribution.line_author`), and a fork holds none.
    def self.origin_of(session : DB::Database | DB::Connection, import_id : String) : {String?, Bytes?}?
      session.query_one?("SELECT copy_id, theirs_root FROM imports WHERE import_id = ?", import_id, as: {String?, Bytes?})
    end

    # The finished drains a revert to `target` undoes, the ones that
    # started from it: each with its copy id and the base it merged from.
    def self.undone_by(conn : DB::Connection, target : String) : Array({String, String?, String})
      conn.query_all(<<-SQL, Merkle.bin(target), as: {String, String?, Bytes}).map { |(id, copy_id, base)| {id, copy_id, Merkle.hex(base)} }
        SELECT import_id, copy_id, fork_root FROM imports
        WHERE pre_import_root = ? AND merged_root IS NOT NULL
        SQL
    end

    # Whether a discovered drain other than `import_id` consumed `tree`
    # (#392, `Checkout.unwind_imports`).
    def self.consumed_by_other?(conn : DB::Connection, tree : String, import_id : String) : Bool
      !conn.query_one?(<<-SQL, Merkle.bin(tree), import_id, as: Int64).nil?
        SELECT 1 FROM imports
        WHERE copy_id IS NULL AND theirs_root = ? AND import_id <> ?
        LIMIT 1
        SQL
    end

    # The latest drain on `schema`'s side, other than `current`, that
    # carried attachments: its id and the skips it recorded.
    def self.latest_skips(conn : DB::Connection, schema : String, current : String) : {String, String?}?
      conn.query_one?(<<-SQL, current, as: {String, String?})
        SELECT import_id, skipped_attachments FROM #{schema}.imports
         WHERE carried_attachments = 1 AND import_id != ?
         ORDER BY rowid DESC LIMIT 1
        SQL
    end

    # The drains before ADR-0055 on `schema`'s side, other than `current`,
    # not yet settled, each with the tree it consumed.
    def self.unsettled_old(conn : DB::Connection, schema : String, current : String) : Array({String, String})
      conn.query_all(<<-SQL, current, as: {String, Bytes}).map { |id, root| {id, Merkle.hex(root)} }
        SELECT import_id, theirs_root FROM #{schema}.imports
         WHERE carried_attachments = 0 AND skipped_attachments IS NULL AND import_id != ?
        SQL
    end
  end
end

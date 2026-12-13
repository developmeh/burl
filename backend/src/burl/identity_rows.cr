module Burl
  module Identity
    # Plan 2184 RECORDS-10 (ADR-0069): the identity rows a fork, a drain and
    # a sync carry from one file to another, table by table. The copies go
    # column by column through `Migrate.carried_columns`, so a new column
    # travels with them; which tables travel, and which of their rows, is
    # said here and nowhere else.
    module Rows
      # One file's identity rows, by table: the columns read, and the rows.
      alias Tables = Hash(String, {Array(String), Array(Array(DB::Any))})

      # The identity tables a sync carries (`SyncExchange`, `SyncTree`).
      CARRIED = {"identity_keys", "alias_certificates", "cross_signatures", "key_revocations", "root_signatures",
                 "trust_records", "guidance_writes", "line_attributions", "attribution_writes"}

      # The tables a fork copies whole (`Fork.copy_identity`), and that a
      # fresh fork's digest covers whole (`Fork::Fresh.identity`).
      # `key_revocations` joined at v38 (plan 411, F4b), and `trust_records`
      # at v40 (REVIEW 2187), which is why `Fork::Fresh::TAG` moved each
      # time.
      COPIED_WHOLE = {"identity_keys", "alias_certificates", "cross_signatures", "key_revocations", "trust_records"}

      # A table's rows whose line is one of a JSON array of line ids.
      LINES_IN = "line_stable_id IN (SELECT value FROM json_each(?))"

      # Each row of `table` in `columns`, in the order the rows arrived
      # (rowid), only those `where` picks when given. `schema` is an
      # attached file's name ("theirs"), when the rows are read from one.
      def self.each(session : DB::Database | DB::Connection, table : String, columns : Array(String),
                    where : String? = nil, args : Array(DB::Any) = [] of DB::Any, schema : String? = nil,
                    & : Array(DB::Any) ->) : Nil
        from = schema ? Sql.qualified(schema, table) : Sql.quote_identifier(table)
        session.query("SELECT #{columns.map { |c| Sql.quote_identifier(c) }.join(", ")} FROM #{from}#{where ? " WHERE #{where}" : ""} ORDER BY rowid", args: args) do |rs|
          rs.each { yield columns.map { rs.read.as(DB::Any) } }
        end
      end

      # `table`'s carried columns and its rows, as `.each` reads them.
      def self.read(session : DB::Database | DB::Connection, table : String, where : String? = nil,
                    args : Array(DB::Any) = [] of DB::Any, columns : Array(String) = Migrate.carried_columns(session, table),
                    schema : String? = nil) : {Array(String), Array(Array(DB::Any))}
        found = [] of Array(DB::Any)
        each(session, table, columns, where, args, schema) { |row| found << row }
        {columns, found}
      end

      # Each row `where` picks of `table`, as one text (every carried
      # column quoted, joined by a unit separator), in an order both sides
      # agree on: a digest's input (`Fork::Fresh`). Nothing for a table
      # with no columns here.
      def self.texts(session : DB::Database, table : String, where : String?, args : Array(DB::Any)) : Array(String)
        columns = Migrate.carried_columns(session, table)
        return [] of String if columns.empty?
        texts = columns.map { |c| "quote(#{Sql.quote_identifier(c)})" }.join(" || char(31) || ")
        sql = "SELECT #{texts} FROM #{Sql.quote_identifier(table)}#{where ? " WHERE #{where}" : ""} ORDER BY 1"
        session.query_all(sql, args: args, as: String)
      end

      # What a fork carries of home's identity, table by table, with the
      # rows each keeps (nil: every row). Every key, alias certificate,
      # cross-signature, revocation and trust record, so the fork's reader
      # can verify without home. Only the attributions of `lines` (a JSON
      # array of line ids), and only the writes those name: a left-out
      # line's author is about text the fork does not hold. Only the
      # guidance writers of `notes` (a JSON array of note ids): a subtree
      # fork is not sent the rest, so it is not told who signed them
      # (GUIDE-SIGN). The copy (`Fork.copy_identity`) and the digest
      # (`Fork::Fresh.identity`) both read this, so they cover the same rows.
      def self.for_fork(session : DB::Database | DB::Connection, lines : String, notes : String) : Array({String, String?, Array(DB::Any)})
        writes = session.query_all(
          "SELECT DISTINCT write_id FROM line_attributions WHERE line_stable_id IN (SELECT value FROM json_each(?))",
          lines, as: String).to_json
        chosen = COPIED_WHOLE.to_a.map { |table| {table, nil.as(String?), [] of DB::Any} }
        chosen << {"line_attributions", LINES_IN.as(String?), [lines.as(DB::Any)]}
        chosen << {"attribution_writes", "write_id IN (SELECT value FROM json_each(?))".as(String?), [writes.as(DB::Any)]}
        chosen << {"guidance_writes", "note_stable_id IN (SELECT value FROM json_each(?))".as(String?), [notes.as(DB::Any)]}
        chosen
      end

      # Adds the identity rows home lacks. `INSERT OR IGNORE` against each
      # table's key, which is the whole statement (schema.sql), so a row
      # both files hold stays one row, and a row that differs from home's in
      # anything but its timestamp lands beside it. Nothing is verified
      # here: a reader checks a signature when it uses the row. Returns how
      # many landed.
      #
      # A column local to the file it came from (`Migrate::LOCAL_COLUMNS`) is
      # dropped, whoever read the rows: this file gives `arrival` its own
      # number, in the order the rows land.
      def self.union!(conn : DB::Connection, rows : Tables) : Int64
        added = 0_i64
        rows.each do |table, (columns, found)|
          local = Migrate::LOCAL_COLUMNS[table]? || [] of String
          kept = columns.each_index.reject { |i| local.includes?(columns[i]) }.to_a
          sql = "INSERT OR IGNORE INTO #{table} (#{kept.map { |i| columns[i] }.join(", ")}) " \
                "VALUES (#{Array.new(kept.size, "?").join(", ")})"
          found.each { |row| added += conn.exec(sql, args: kept.map { |i| row[i] }).rows_affected }
        end
        added
      end

      # Whether home lacks any of `rows`, asked before a write window is
      # opened for them. A row is held when one matches it in every column
      # but the timestamp, which is each table's key.
      def self.missing?(conn : DB::Connection, rows : Tables) : Bool
        !missing(conn, rows).empty?
      end

      # `rows` less the ones home holds, per table, in the order given, and
      # no entry for a table with none missing. The one definition of "home
      # lacks it": `.missing?` asks it before a write window opens, and the
      # drain's pass asks it before the union, so what the preview names is
      # what lands.
      def self.missing(conn : DB::Connection, rows : Tables,
                       keys : Hash(String, Array(String)) = Migrate::IDENTITY_KEYS) : Tables
        missing = Tables.new
        rows.each do |table, (columns, found)|
          # A table that names its key is asked by that key alone (so a
          # `detail` or a clock that differs is the same row); every other
          # table by all its columns but the time ones, as before.
          keyed = if named = keys[table]?
                    named.map { |c| columns.index(c) || raise "#{table} has no key column #{c}" }
                  else
                    columns.each_index.reject { |i| columns[i].in?("at", "created_at") }.to_a
                  end
          sql = "SELECT 1 FROM #{table} WHERE #{keyed.map { |i| "#{columns[i]} IS ?" }.join(" AND ")}"
          lacking = found.select { |row| conn.query_one?(sql, args: keyed.map { |i| row[i] }, as: Int64).nil? }
          missing[table] = {columns, lacking} unless lacking.empty?
        end
        missing
      end
    end
  end
end

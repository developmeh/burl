require "sqlite3"
require "./write_transaction"

# A constructor beside crystal-sqlite3's own, for a connection that must
# open a file already there (F4 on BUG note 666). The shard's constructor
# opens every file `READWRITE | CREATE` and takes no flags
# (lib/sqlite3/src/sqlite3/connection.cr:47), so a pool that grows after
# the notebook was moved away creates an empty file at its path.
#
# This one opens `READWRITE` alone, or `READONLY` when asked (a verb that
# copies a notebook it must never write: `Database.open_reader`'s
# `read_only`). A file missing at the path raises
# `Burl::PathEmptyRefused`, which crystal-db's pool does not retry: it
# retries only a `DB::PoolResourceRefused`, and only after
# `retry_delay`, 0.2 s by default. Any other failure is the shard's own
# `DB::ConnectionRefused`, as before. The rest is the shard's
# constructor as it is at 0.23.0: the `regexp` function, then the URI's
# pragmas. `existing_file_connection_spec.cr` fails when the shard moves
# off 0.23.0, so this is re-copied rather than left to drift.
#
# A `READONLY` connection also turns on extended result codes, so its
# exceptions carry SQLite's exact reason for refusing a read, such as
# SQLITE_READONLY_ROLLBACK (776), which `CLI.with_source` tells apart.
# A read-write connection keeps primary codes: `Database` compares
# those to SQLITE_BUSY exactly.
lib LibSQLite3
  fun extended_result_codes = sqlite3_extended_result_codes(db : SQLite3, onoff : Int32) : Int32
end

class SQLite3::Connection
  def initialize(options : ::DB::Connection::Options, sqlite3_options : Options, *, existing_file : Bool,
                 read_only : Bool = false)
    super(options)
    filename = sqlite3_options.filename
    code = LibSQLite3.open_v2(filename, out @db, read_only ? Flag::READONLY : Flag::READWRITE, nil)
    unless code == 0
      # SQLite hands back a handle even when the open fails, and it must
      # be closed.
      LibSQLite3.close(@db)
      if code == LibSQLite3::Code::CANTOPEN.value && !File.exists?(filename)
        raise Burl::PathEmptyRefused.new(filename)
      end
      raise DB::ConnectionRefused.new
    end
    begin
      check LibSQLite3.extended_result_codes(@db, 1) if read_only
      check LibSQLite3.create_function(@db, "regexp", 2, 1, nil, SQLite3::REGEXP_FN, nil, nil)
      if pragma_statement = sqlite3_options.pragma_statement
        check LibSQLite3.exec(@db, pragma_statement, nil, nil, nil)
      end
    rescue
      LibSQLite3.close(@db)
      raise DB::ConnectionRefused.new
    end
  end
end

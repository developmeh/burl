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
#
# Both constructors, this one and the shard's own, then harden the
# connection with `Burl::SchemaTrust.harden` before the URI's pragmas run
# (plan 1967, REVIEW 1994 F2). That module says why.
lib LibSQLite3
  fun extended_result_codes = sqlite3_extended_result_codes(db : SQLite3, onoff : Int32) : Int32
end

module Burl
  # What a `.burl` written by another program can make this process do
  # through its own schema (plan 1967, REVIEW 1994 F2). A view, trigger,
  # CHECK constraint or expression index in the file runs inside burl when
  # the file is opened, migrated, edited or searched. SQLite's guidance for
  # a database from elsewhere is `trusted_schema=OFF`, and it is set on
  # every connection, to burl's own files too: burl's schema calls only
  # built-ins and fts5, which SQLite marks innocuous, so it works unchanged
  # (measured on SQLite 3.53.3; `security_files_at_rest_spec.cr` holds it).
  #
  # `regexp` is burl's own function, backed by Crystal's PCRE2 with no
  # match limit, so it is also registered `SQLITE_DIRECTONLY`. A top-level
  # `REGEXP :pattern` (`Notes`, Find) works as before, and a use from
  # inside the schema is refused whatever `trusted_schema` says.
  #
  # `defensive` adds `SQLITE_DBCONFIG_DEFENSIVE`, which turns off
  # `writable_schema`, direct writes to fts5's shadow tables and the other
  # ways ordinary SQL can damage a file. Only the import's open of a copy
  # asks for it (`Import.source_checks!`): that is the one file from
  # elsewhere burl migrates.
  module SchemaTrust
    SQLITE_UTF8               =       1
    SQLITE_DIRECTONLY         = 0x80000
    SQLITE_DBCONFIG_DEFENSIVE =    1010

    # SQLite's result code: 0 when every step took.
    def self.harden(handle : LibSQLite3::SQLite3, defensive : Bool) : Int32
      code = LibSQLite3.exec(handle, "PRAGMA trusted_schema = OFF;", nil, nil, nil)
      return code unless code == 0
      code = LibSQLite3.create_function(handle, "regexp", 2, SQLITE_UTF8 | SQLITE_DIRECTONLY,
        nil, SQLite3::REGEXP_FN, nil, nil)
      return code unless code == 0 && defensive
      LibSQLite3.db_config(handle, SQLITE_DBCONFIG_DEFENSIVE, 1, Pointer(Int32).null)
    end
  end

  # The render harness's manifest writer (ui's `App#write_manifest`) wraps
  # its write in `.watching` and each section in `.in_section`. The
  # manifest reports what the photographed frame drew, after the database
  # has closed, so a notebook opened then is a read it must not make (plan
  # 430's audit). `.check!` raises `ManifestReadError` naming the section,
  # and records it: `.watching` raises again at its end if anything was
  # recorded, so a helper's bare `rescue` cannot turn the read into a quiet
  # default and a passing scenario.
  #
  # What it covers: every connection the `Database` driver opens (this
  # file's constructor), so every read through a `Database`, the app's or a
  # fresh one; and NoteLocator's raw open, the one live UI reader outside
  # it. Not raw `LibSQLite3.open_v2` or stock `DB.open` elsewhere (held_open,
  # hold_lock, import, strip, the phone engine), none reachable from a
  # section; and not a read served by another `Database` still open with
  # an idle connection, of which there is none at that point. The state is
  # process-wide, so a job fiber that opens a connection while the manifest
  # is written fails too; jobs re-raise only at their apply point, which
  # never runs after the loop, so that job fails quietly and no scenario
  # fails falsely. The real app writes no manifest and never sets it.
  module ManifestGuard
    class_property section : String? = nil
    class_property violation : String? = nil

    # Raises `ManifestReadError` while a section is named, recording the
    # first violation; `what` says what was opened.
    def self.check!(what : String) : Nil
      section = @@section || return
      @@violation ||= section
      raise ManifestReadError.new("the render manifest read the database after it closed (#{what}), in #{section}: report what the frame drew")
    end

    def self.in_section(name : String, &) : Nil
      @@section = name
      yield
    ensure
      @@section = nil
    end

    # The whole write. Raises at its end when any section read, even if
    # the read's own error was rescued on the way.
    def self.watching(&) : Nil
      @@violation = nil
      yield
      if section = @@violation
        raise ManifestReadError.new("the render manifest read the database after it closed, in #{section} (and the read's own error was rescued): report what the frame drew")
      end
    ensure
      @@section = nil
      @@violation = nil
    end
  end

  # Raised by `ManifestGuard.check!`. Not an `SQLite3::Exception`, so a
  # rescue of those does not hide it.
  class ManifestReadError < Exception
  end
end

class SQLite3::Connection
  # `immutable` opens the file read-only as a `file:` URI with
  # `immutable=1` (RO-SIDEFILES, plan 2320's backlog): SQLite then makes no
  # `-wal` and no `-shm` beside it, and takes no locks. Only for a file
  # this process may not write and whose `-wal` holds nothing, since an
  # immutable reader ignores a `-wal` and sees no other writer.
  def initialize(options : ::DB::Connection::Options, sqlite3_options : Options, *, existing_file : Bool,
                 read_only : Bool = false, defensive : Bool = false, immutable : Bool = false)
    super(options)
    filename = sqlite3_options.filename
    Burl::ManifestGuard.check!(File.basename(filename))
    code =
      if immutable
        LibSQLite3.open_v2("file:#{URI.encode_path(filename)}?immutable=1", out @db, Flag::READONLY | Flag::URI, nil)
      else
        LibSQLite3.open_v2(filename, out @db, read_only ? Flag::READONLY : Flag::READWRITE, nil)
      end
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
      check Burl::SchemaTrust.harden(@db, defensive: defensive)
      if pragma_statement = sqlite3_options.pragma_statement
        check LibSQLite3.exec(@db, pragma_statement, nil, nil, nil)
      end
    rescue
      LibSQLite3.close(@db)
      raise DB::ConnectionRefused.new
    end
  end

  # The shard's own constructor, kept as it is and hardened after it.
  # Every `DB.open("sqlite3://...")` in burl reaches this one, the
  # import's raw look at a copy (`Import.source_checks!`) among them.
  def initialize(options : ::DB::Connection::Options, sqlite3_options : Options)
    previous_def
    unless Burl::SchemaTrust.harden(@db, defensive: false) == 0
      LibSQLite3.close(@db)
      raise DB::ConnectionRefused.new
    end
  end
end

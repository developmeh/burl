require "sqlite3"
require "db"
require "uri"
require "./zip_writer"

module Burl
  # A `.burl` file, opened or freshly created (ADR-0011: SQLite database +
  # derived ZIP "lean tail"; ADR-0012: this is a library `ui/` links
  # in-process, not a service).
  class Database
    class AlreadyExistsError < Exception
      def initialize(path : String)
        super("#{path} already exists")
      end
    end

    class NotFoundError < Exception
      def initialize(path : String)
        super("#{path} does not exist")
      end
    end

    # Embedded at compile time, not read from a runtime-relative path — the
    # packaged binary must not depend on `backend/db/schema.sql` still
    # being next to it on disk.
    SCHEMA_SQL = {{ read_file("#{__DIR__}/../../db/schema.sql") }}

    README_TEXT = <<-TEXT
      This is a SQLite database (burl format, ADR-0011).

      Everything from the "PK" marker below onward is a ZIP archive — a
      derived, disposable export, safe to ignore if you only want the live
      data. It contains this README plus every note as markdown, mirroring
      the note tree.

      For the live data, including attachments, open this file with any
      SQLite tool:

        sqlite3 this-file.burl

      Small attachments (see the `sqlar` table) extract with zero extra
      tooling:

        sqlite3 this-file.burl -A x

      Large attachments are chunked and deflate-compressed in the `files`/
      `file_chunks` tables (recovery needs a short script — see
      docs/adr/0011-sqlite-lean-tail-polyglot.md in the burl source tree
      for one, and for the full format rationale).
      TEXT

    getter path : String
    getter db : DB::Database

    private def initialize(@path, @db)
    end

    # Opens an existing `.burl`. SQLite parses a file from the front and
    # records its own true size in its header, so a trailing ZIP tail
    # (which SQLite never sees) is simply invisible to it — opening a
    # polyglot file is an ordinary SQLite open, nothing polyglot-specific
    # to do here.
    def self.open(path : String) : Database
      raise NotFoundError.new(path) unless File.exists?(path)
      new(path, connect(path))
    end

    # Creates a brand-new `.burl`: a fresh SQLite database with
    # `schema.sql` applied, then an initial lean tail so the file is a
    # valid polyglot from the moment `create` returns (see `#save`).
    def self.create(path : String) : Database
      raise AlreadyExistsError.new(path) if File.exists?(path)
      apply_schema(path)
      database = new(path, connect(path))
      database.save
      database
    end

    def close : Nil
      @db.close
    end

    # The ADR-0011 iron rule: checkpoint WAL, truncate the file to the
    # database's true (page-count-derived) size, append a fresh ZIP tail.
    # The tail is a derived artifact and this is the only place it's
    # allowed to be written — never assume an existing tail is still
    # valid, because any write that grows the database clobbers it
    # (verified in `backend/db/polyglot_proof.py`).
    def save : Nil
      @db.exec "PRAGMA wal_checkpoint(TRUNCATE)"
      page_count = @db.scalar("PRAGMA page_count").as(Int64)
      page_size = @db.scalar("PRAGMA page_size").as(Int64)
      true_size = page_count * page_size

      File.open(@path, "r+") { |f| f.truncate(true_size) }

      entries = [ZipWriter::Entry.new("README.txt", README_TEXT.to_slice)]
      notes_as_markdown.each do |name, body|
        entries << ZipWriter::Entry.new(name, body.to_slice)
      end

      File.open(@path, "a") { |f| f.write(ZipWriter.build(entries)) }
    end

    private def notes_as_markdown : Hash(String, String)
      out = {} of String => String
      @db.query "SELECT id, title, body FROM notes ORDER BY id" do |rs|
        rs.each do
          id = rs.read(Int64)
          title = rs.read(String)
          body = rs.read(String)
          out["notes/#{id}-#{title}.md"] = "# #{title}\n\n#{body}\n"
        end
      end
      out
    end

    # Applies schema.sql to a brand-new file via a raw sqlite3_exec call,
    # bypassing crystal-db entirely for this one bootstrapping step:
    # crystal-db's prepared-statement API only compiles one statement at a
    # time, but schema.sql's triggers contain `;`-separated statements
    # inside their own BEGIN..END bodies, which a naive split-on-`;` would
    # break. sqlite3_exec (the same call crystal-sqlite3's own Connection
    # uses internally for its pragma_statement) parses the whole script
    # correctly in one call.
    private def self.apply_schema(path : String) : Nil
      handle = uninitialized LibSQLite3::SQLite3
      flags = SQLite3::Flag::READWRITE | SQLite3::Flag::CREATE
      code = LibSQLite3.open_v2(path, pointerof(handle), flags, nil)
      raise SQLite3::Exception.new(handle) unless code.zero?

      begin
        err = Pointer(UInt8).null
        code = LibSQLite3.exec(handle, SCHEMA_SQL, nil, nil, pointerof(err))
        raise SQLite3::Exception.new(handle) unless code.zero?
      ensure
        LibSQLite3.close(handle)
      end
    end

    private def self.connect(path : String) : DB::Database
      # journal_mode=WAL and foreign_keys=1 are set via URI query params,
      # which crystal-sqlite3's Connection applies as a PRAGMA statement on
      # every physical connection it opens (SQLite has both off by default
      # per-connection) — exactly the "every opener must set these"
      # requirement ADR-0011 spells out.
      encoded = URI.encode_path(File.expand_path(path))
      DB.open("sqlite3://#{encoded}?journal_mode=WAL&foreign_keys=1")
    end
  end
end

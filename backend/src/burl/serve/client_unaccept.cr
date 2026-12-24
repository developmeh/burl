require "../device_id"
require "../import"
require "../migrate"
require "../schema_knowledge"

module Burl
  module Serve
    module Client
      # The tables whose rows say what one computer has accepted.
      ACCEPTANCE_TABLES = {"guidance_acceptance", "recipe_acceptance"}

      # A fetched file that is not kept. Its message is for the person.
      class NotCleared < Corrupt; end

      NOT_CLEARED = "burl could not remove what this notebook says is already accepted on this computer, " \
                    "so it was not kept."
      DAMAGED        = "the fetched notebook failed its integrity check, so it was not kept."
      NEWER_NOTEBOOK = "the fetched notebook was made by a newer burl, so it was not kept. " \
                       "Upgrade burl on this computer."
      UNKNOWN_SCHEMA = "the fetched notebook holds a view or trigger burl did not write, so it was not kept."
      UNLIKE_TABLES  = "the fetched notebook's tables are not as burl makes them, so it was not kept."

      # How every SQLite file, and so every notebook, begins.
      SQLITE_HEADER = "SQLite format 3\u0000"

      # How far an upgrade may grow a fetched file, in pages: four times what
      # arrived and 64 MiB of 4 KiB pages over.
      UPGRADE_FACTOR =      4
      UPGRADE_SPARE  = 16_384

      # Makes the file at `path`, just arrived from another computer, fit to
      # keep. It is checked whole, upgraded where it lies when its format is
      # older than this build's, checked again, and left with none of this
      # computer's acceptances. No other row changes but the upgrade's. A file
      # of a newer format is held to the same checks without an upgrade, and
      # one that does not pass them is refused as newer.
      # Raises `NotCleared` when any of that fails, and the caller deletes the
      # file. A file that is no database is left for the caller to say so.
      def self.unaccept!(path : String, device : String = DeviceId.current) : Nil
        start = File.open(path) { |io| io.read_string({io.size, SQLITE_HEADER.bytesize}.min) }
        return unless start.to_slice == SQLITE_HEADER.to_slice
        beside = {"#{path}-wal", "#{path}-shm", "#{path}-journal"}
        # Left by an earlier try, and no part of what was fetched now.
        beside.each { |name| File.delete?(name) }
        newer = false
        Database.on_arrived(path) do |db|
          newer = db.using_connection { |conn| newer?(conn) }
          notebook = db.using_connection { |conn| admit!(conn) }
          upgrade!(db) if notebook
          db.using_connection do |conn|
            tables = judge!(conn, whole: notebook)
            refuse_outside_ids!(conn) if notebook # rule:fetchids
            next if held(conn, tables, device).zero?
            conn.transaction do
              tables.each { |table| conn.exec("DELETE FROM #{table} WHERE device = ?", device) }
            end
          end
        end
        # A change still in a log beside the file would not travel with it.
        raise NotCleared.new(NOT_CLEARED) if beside.any? { |name| File.exists?(name) }
        Database.read_alone(path) do |file|
          file.using_connection do |conn|
            raise NotCleared.new(NOT_CLEARED) unless held(conn, acceptance_tables(conn), device).zero?
          end
        end
      rescue ex : NotCleared
        raise newer && ex.message != DAMAGED ? NotCleared.new(NEWER_NOTEBOOK) : ex
      rescue ex
        # Whatever stopped it, the file has not been shown fit to keep.
        raise NotCleared.new(newer ? NEWER_NOTEBOOK : "#{NOT_CLEARED} (#{ex.message})")
      end

      # What is asked of the file before anything in it may run: SQLite's
      # integrity check, no view and no trigger name this build never declared.
      # True for a notebook; a database that is none may hold no trigger at all.
      private def self.admit!(conn : DB::Connection) : Bool
        raise NotCleared.new(DAMAGED) unless conn.query_all("PRAGMA quick_check", as: String) == ["ok"]
        notebook = !conn.query_one?("SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = 'notes'",
          as: Int64).nil?
        conn.query_all("SELECT type, name FROM sqlite_schema WHERE type IN ('view', 'trigger')",
          as: {String, String}).each do |type, name|
          declared = notebook && type == "trigger" && SchemaKnowledge.declares?(type, name)
          raise NotCleared.new(UNKNOWN_SCHEMA) unless declared
        end
        notebook
      end

      # `Import.refuse_outside_ids!`, in the client's own error.
      private def self.refuse_outside_ids!(conn : DB::Connection) : Nil
        Import.refuse_outside_ids!(conn)
      rescue ex : Import::OutsideId
        raise NotCleared.new(ex.message.to_s)
      end

      # The same, of a fork that arrived at `path`, read and not written. A
      # file that is no database is left for the caller's open to say so.
      private def self.refuse_outside_ids_at!(path : String) : Nil
        start = File.open(path) { |io| io.read_string({io.size, SQLITE_HEADER.bytesize}.min) }
        return unless start.to_slice == SQLITE_HEADER.to_slice
        Database.read_alone(path) { |file| file.using_connection { |conn| refuse_outside_ids!(conn) } }
      end

      private def self.newer?(conn : DB::Connection) : Bool
        conn.query_one("PRAGMA user_version", as: Int64) > Migrate::CURRENT_VERSION
      end

      # This build's migration and nothing else an open does: no backup, key
      # or record is made of a file that has no name yet.
      private def self.upgrade!(db : DB::Database) : Nil
        older = db.using_connection do |conn|
          next false unless conn.query_one("PRAGMA user_version", as: Int64) < Migrate::CURRENT_VERSION
          pages = conn.query_one("PRAGMA page_count", as: Int64)
          conn.exec "PRAGMA max_page_count = #{pages * UPGRADE_FACTOR + UPGRADE_SPARE}"
          true
        end
        Migrate.run(db) if older
      end

      private def self.acceptance_tables(conn : DB::Connection) : Array(String)
        ACCEPTANCE_TABLES.to_a.select do |table|
          conn.query_one?("SELECT 1 FROM sqlite_schema WHERE name = ? COLLATE NOCASE", table, as: Int64)
        end
      end

      private def self.held(conn : DB::Connection, tables : Array(String), device : String) : Int64
        tables.sum(0_i64) do |table|
          conn.query_one("SELECT count(*) FROM #{table} WHERE device = ?", device, as: Int64)
        end
      end

      # The schema at this build's format: no view, every trigger this
      # build's by name and text, the acceptance tables as burl writes them,
      # no generated or hidden column in any table, and no table or column this
      # build does not declare. A `whole` notebook
      # lacks none of those triggers and tables. Returns the acceptance tables.
      private def self.judge!(conn : DB::Connection, whole : Bool) : Array(String)
        triggers = Set(String).new
        conn.query_all("SELECT type, name, sql FROM sqlite_schema WHERE type IN ('view', 'trigger')",
          as: {String, String, String?}).each do |type, name, sql|
          declared = type == "trigger" && SchemaKnowledge.declares_as?(type, name, sql.to_s)
          raise NotCleared.new(UNKNOWN_SCHEMA) unless declared
          triggers << name
        end
        raise NotCleared.new(UNKNOWN_SCHEMA) if whole && !SchemaKnowledge.all_triggers?(triggers)
        tables = acceptance_tables(conn)
        raise NotCleared.new(UNLIKE_TABLES) if whole && tables.size < ACCEPTANCE_TABLES.size
        tables.each do |table|
          type, sql = conn.query_one("SELECT type, sql FROM sqlite_schema WHERE name = ? COLLATE NOCASE",
            table, as: {String, String?})
          raise NotCleared.new(UNLIKE_TABLES) unless type == "table" && SchemaKnowledge.declares_as?(type, table, sql.to_s)
        end
        raise NotCleared.new(UNLIKE_TABLES) if whole && !SchemaKnowledge.declared_kinds?(conn)
        # Asked of SQLite, not of the text: an ordinary table may be written
        # any way SQLite reads.
        computed = conn.query_one(<<-SQL, as: Int64)
          SELECT count(*) FROM pragma_table_list t, pragma_table_xinfo(t.name) c
           WHERE t.schema = 'main' AND t.type = 'table' AND c.hidden <> 0
          SQL
        raise NotCleared.new(UNLIKE_TABLES) unless computed.zero?
        # What this build does not declare it cannot speak for: the merge's
        # own test. An upgraded file of format 40 keeps a table no later schema
        # has, so it is refused too; no release wrote that format.
        raise NotCleared.new(NEWER_NOTEBOOK) if whole && !SchemaKnowledge.undeclared(conn).empty?
        tables
      end
    end
  end
end

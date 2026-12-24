require "../device_id"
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
      UNKNOWN_SCHEMA = "the fetched notebook holds a view or trigger burl did not write, so it was not kept."
      UNLIKE_TABLES  = "the fetched notebook's acceptance tables are not as burl makes them, so it was not kept."

      # How every SQLite file, and so every notebook, begins.
      SQLITE_HEADER = "SQLite format 3\u0000"

      # A fetched notebook starts with nothing accepted here: this computer's
      # rows leave the acceptance tables of the file at `path`, and no other
      # row changes. The file's views, triggers and those tables are judged
      # first. Raises `NotCleared` when the file is refused or the rows cannot
      # all be removed from the file itself. A file that holds none of the
      # rows is not written, and one that is no database is left for the
      # caller to say so.
      def self.unaccept!(path : String, device : String = DeviceId.current) : Nil
        start = File.open(path) { |io| io.read_string({io.size, SQLITE_HEADER.bytesize}.min) }
        return unless start.to_slice == SQLITE_HEADER.to_slice
        beside = {"#{path}-wal", "#{path}-shm", "#{path}-journal"}
        # Left by an earlier try, and no part of what was fetched now.
        beside.each { |name| File.delete?(name) }
        encoded = URI.encode_path(File.expand_path(path))
        DB.open("sqlite3://#{encoded}?initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1") do |db|
          db.using_connection do |conn|
            conn.exec "PRAGMA trusted_schema = OFF"
            tables = judge!(conn)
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
            raise NotCleared.new(NOT_CLEARED) unless held(conn, judge!(conn), device).zero?
          end
        end
      rescue ex : SQLite3::Exception | DB::Error
        raise NotCleared.new("#{NOT_CLEARED} (#{ex.message})")
      end

      private def self.held(conn : DB::Connection, tables : Array(String), device : String) : Int64
        tables.sum(0_i64) do |table|
          conn.query_one("SELECT count(*) FROM #{table} WHERE device = ?", device, as: Int64)
        end
      end

      # Refuses a view, a trigger this build does not declare, and an
      # acceptance table that is not a plain table with a stored `device`.
      # Returns the acceptance tables the file has. A file of an older format
      # is held to its triggers' names; its bodies are that format's.
      private def self.judge!(conn : DB::Connection) : Array(String)
        current = conn.query_one("PRAGMA user_version", as: Int64) == Migrate::CURRENT_VERSION
        conn.query_all("SELECT type, name, sql FROM sqlite_schema WHERE type IN ('view', 'trigger')",
          as: {String, String, String?}).each do |type, name, sql|
          declared = type == "trigger" && SchemaKnowledge.declares?(type, name) &&
                     (!current || SchemaKnowledge.declares_trigger?(name, sql.to_s))
          raise NotCleared.new(UNKNOWN_SCHEMA) unless declared
        end
        ACCEPTANCE_TABLES.to_a.select do |table|
          found = conn.query_one?("SELECT type, sql FROM sqlite_schema WHERE name = ? COLLATE NOCASE",
            table, as: {String, String?})
          next false unless found
          type, sql = found
          hidden = conn.query_one?("SELECT hidden FROM pragma_table_xinfo(?) WHERE name = 'device' COLLATE NOCASE",
            table, as: Int64)
          raise NotCleared.new(UNLIKE_TABLES) unless type == "table" && sql.to_s.starts_with?("CREATE TABLE") && hidden == 0
          true
        end
      end
    end
  end
end

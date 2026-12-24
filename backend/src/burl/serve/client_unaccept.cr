require "../device_id"

module Burl
  module Serve
    module Client
      # The tables whose rows say what one computer has accepted.
      ACCEPTANCE_TABLES = {"guidance_acceptance", "recipe_acceptance"}

      # A fetched notebook whose acceptances stayed in it. Its message is for
      # the person.
      class NotCleared < Corrupt; end

      NOT_CLEARED = "burl could not remove what this notebook says is already accepted on this computer, " \
                    "so it was not kept."

      # How every SQLite file, and so every notebook, begins.
      SQLITE_HEADER = "SQLite format 3\u0000"

      # A fetched notebook starts with nothing accepted here: this computer's
      # rows leave the acceptance tables of the file at `path`, and no other
      # row changes. Raises `Corrupt` when they cannot all be removed. A file
      # that holds none is not written, and one that is no database is left for
      # the caller to say so.
      def self.unaccept!(path : String, device : String = DeviceId.current) : Nil
        start = File.open(path) { |io| io.read_string({io.size, SQLITE_HEADER.bytesize}.min) }
        return unless start.to_slice == SQLITE_HEADER.to_slice
        encoded = URI.encode_path(File.expand_path(path))
        DB.open("sqlite3://#{encoded}?initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1") do |db|
          db.using_connection do |conn|
            conn.exec "PRAGMA trusted_schema = OFF"
            tables = ACCEPTANCE_TABLES.select do |table|
              conn.query_one?("SELECT 1 FROM sqlite_master WHERE name = ? COLLATE NOCASE", table, as: Int64)
            end
            held = -> do
              tables.sum(0_i64) do |table|
                conn.query_one("SELECT count(*) FROM #{table} WHERE device = ?", device, as: Int64)
              end
            end
            next if held.call.zero?
            conn.transaction do
              tables.each { |table| conn.exec("DELETE FROM #{table} WHERE device = ?", device) }
            end
            raise NotCleared.new(NOT_CLEARED) unless held.call.zero?
          end
        end
      rescue ex : SQLite3::Exception | DB::Error
        raise NotCleared.new("#{NOT_CLEARED} (#{ex.message})")
      end
    end
  end
end

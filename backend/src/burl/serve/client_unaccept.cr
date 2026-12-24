require "../device_id"

module Burl
  module Serve
    module Client
      # The tables whose rows say what one computer has accepted.
      ACCEPTANCE_TABLES = {"guidance_acceptance", "recipe_acceptance"}

      # A fetched notebook starts with nothing accepted here: this computer's
      # rows leave the acceptance tables of the file at `path`, and no other
      # row changes. Raises `Corrupt` when they cannot all be removed. A file
      # that holds none is not written.
      def self.unaccept!(path : String, device : String = DeviceId.current) : Nil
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
            raise Corrupt.new("this computer's acceptances stayed in the fetched file, so it was not kept") unless held.call.zero?
          end
        end
      rescue ex : SQLite3::Exception | DB::Error
        raise Corrupt.new("the fetched file could not be read as a notebook, so it was not kept: #{ex.message}")
      end
    end
  end
end

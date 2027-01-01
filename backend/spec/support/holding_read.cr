# Another connection reads the file for the block's length: a write still
# commits, and the checkpoint that a save ends with is refused.
def holding_read(path : String, &)
  other = Burl::Database.open(path)
  begin
    other.db.using_connection do |conn|
      conn.exec "BEGIN"
      begin
        conn.query_one("SELECT count(*) FROM notes", as: Int64)
        yield
      ensure
        conn.exec "COMMIT"
      end
    end
  ensure
    other.close
  end
end

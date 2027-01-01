# Two real reasons a write is not saved, for the specs that hold what each
# place says about one (plan 3242).

# Another connection holds the write lock for the block's length.
def wc_holding_lock(db : Burl::Database, &)
  other = Burl::Database.open(db.path)
  begin
    other.db.exec "BEGIN IMMEDIATE"
    yield
  ensure
    other.db.exec "ROLLBACK"
    other.close
  end
end

# Another program adds a table this build does not know, after the window
# has the file open. Every later write is refused; reading goes on.
def wc_add_unknown_table(db : Burl::Database) : Nil
  other = Burl::Database.open(db.path)
  other.db.exec "CREATE TABLE intruder (x)"
  other.close
end

# Another connection reads the file for the block's length: a write still
# commits, and the checkpoint that a save ends with is refused.
def wc_holding_read(db : Burl::Database, &)
  other = Burl::Database.open(db.path)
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

# Whether the tail autosave is armed: the next save is its own.
class Burl::UI::App
  def spec_save_owed? : Bool
    @tail_autosaver.dirty?
  end
end

# How often whose shaders draw has been decided again.
class Burl::UI::App
  getter spec_redecided : Int32 = 0

  def redecide_shaders! : Nil
    @spec_redecided += 1
    previous_def
  end
end

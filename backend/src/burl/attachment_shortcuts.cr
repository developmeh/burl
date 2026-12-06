# Shortcuts as the code outside `Attachments` reaches them (plan 2184
# RECORDS-4, ADR-0069 R1): the rows a drain, a checkout, a desk's pull and
# a strip read and write, kept apart from the add/list/open/remove
# `attachments.cr` holds. A shortcut is a path on one machine, so these
# carry the path and where it came from (`origin`) and never bytes.
#
# Raw writes, as the callers' own were: no rehash. Each caller is inside a
# pass that rebuilds or republishes the tree itself.
module Burl
  class Attachments
    # One shortcut as a pull carries it: its note by stable id, its file
    # name, its path and its origin.
    alias ShortcutRow = {String, String, String, String?}

    # Every shortcut on `session`, in the order they were added.
    def self.shortcut_rows(session : DB::Database | DB::Connection) : Array(ShortcutRow)
      session.query_all(<<-SQL, as: {String, String, String, String?})
        SELECT n.stable_id, s.filename, s.external_path, s.origin
        FROM shortcuts s JOIN notes n ON n.id = s.note_id ORDER BY s.id
        SQL
    end

    # Shortcut `id`'s file name and path on `session`. Raises for no such
    # row, as the drain reading the copy it planned from expects one.
    def self.shortcut_at(session : DB::Database | DB::Connection, id : Int64) : {String, String}
      session.query_one("SELECT filename, external_path FROM shortcuts WHERE id = ?", id, as: {String, String})
    end

    # The path and origin of some shortcut named `filename`, or nil: a
    # checkout puts back a shortcut the target tree names (`Checkout`).
    def self.shortcut_named(session : DB::Database | DB::Connection, filename : String) : {String, String?}?
      session.query_one?("SELECT external_path, origin FROM shortcuts WHERE filename = ? LIMIT 1",
        filename, as: {String, String?})
    end

    # How many shortcuts `session` holds: a path each, on this machine.
    def self.shortcut_count(session : DB::Database | DB::Connection) : Int32
      session.scalar("SELECT count(*) FROM shortcuts").as(Int64).to_i32
    end

    # Adds a shortcut to note `note_id` on `conn`.
    def self.insert_shortcut!(conn : DB::Connection, note_id : Int64, filename : String,
                              external_path : String?, origin : String?) : Nil
      conn.exec "INSERT INTO shortcuts (note_id, filename, external_path, origin) VALUES (?, ?, ?, ?)",
        note_id, filename, external_path, origin
    end

    # Removes shortcut `id` on `conn`.
    def self.drop_shortcut!(conn : DB::Connection, id : Int64) : Nil
      conn.exec "DELETE FROM shortcuts WHERE id = ?", id
    end

    # Removes every shortcut on `conn`: a rebuilt file takes home's
    # (`SyncExchange.place_shortcuts!`).
    def self.drop_all_shortcuts!(conn : DB::Connection) : Nil
      conn.exec "DELETE FROM shortcuts"
    end
  end
end

require "uri"
require "sqlite3"
require "burl-backend/burl"

module Burl
  module UI
    # Which recent notebook holds a note, by `stable_id` (#520).
    #
    # Asked by a fresh burl launched for a `burl://note/<stable_id>` link
    # that no running burl took. Paul, 2026-09-25: the link goes to a
    # running burl that has the note's notebook open; **otherwise burl
    # searches the recent notebooks and opens a new window on the one
    # that holds it**, at the note. An existing window is never switched
    # to another file.
    #
    # ## Read without being a reader anybody has to account for
    #
    # These are the person's own notebooks, opened only to answer a yes
    # or no, so the read writes nothing of theirs and changes no row.
    # It is NOT traceless in every case -- see `.read_modes` -- and this
    # comment used to say it was:
    #
    #   - **Not `Database.open`**, which migrates and saves -- a write, to
    #     a file nobody asked to change.
    #   - **Not crystal-sqlite3's `DB.open`**, which opens
    #     `READWRITE | CREATE` whatever the URI says, so a path that had
    #     gone missing between the recents list and here would be
    #     *created*.
    #   - **`immutable=1`, read-only, through a URI filename.** SQLite
    #     then takes no locks, creates no `-wal` or `-shm`, and cannot
    #     checkpoint -- so it cannot be the stray checkpointer
    #     `wal_autocheckpoint=0` exists to keep out (ADR-0015), and it
    #     cannot hold anything a running burl or `burl-mcp` would wait on.
    #
    # What `immutable` gives up is the WAL: it reads the main file as of
    # its last checkpoint. **That blind spot is NOT safe to keep**, and
    # this comment first said it was: a killed burl never checkpoints,
    # so its last changes are only in the -wal. `.read_modes` reads such a
    # file plain read-only first; see there for how it was found and what
    # that costs.
    #
    # **Every failure is "not here".** A torn read -- `burl-mcp` mid-save,
    # the window `Database#save` documents -- makes SQLite raise rather
    # than hand back wrong rows, and so does a file that is not a burl
    # database at all. Either way the answer is to try the next notebook,
    # and the worst case is the "no recent notebook holds this note"
    # footer for a note that was there: visible, and a click away from
    # being right.
    module NoteLocator
      # The first of `paths` whose notebook holds `stable_id`, or nil.
      #
      # First, not best: `paths` is the recents list, newest first, and a
      # `stable_id` names one note, so two notebooks holding it are a
      # copy and its original -- and the newer-opened is the likelier
      # meant.
      def self.find(paths : Enumerable(String), stable_id : String) : String?
        paths.find { |path| holds?(path, stable_id) }
      end

      # Does the notebook at `path` hold a note with this `stable_id`?
      def self.holds?(path : String, stable_id : String) : Bool
        return false unless Burl::Database.database_file?(path)
        read_modes(path).each do |mode|
          answer = ask(path, mode, stable_id)
          return answer unless answer.nil?
        end
        false
      end

      # One SELECT in one open mode: true or false when SQLite answered,
      # nil when it could not (open, prepare or step failed).
      private def self.ask(path : String, mode : String, stable_id : String) : Bool?
        uri = "file:#{URI.encode_path(File.expand_path(path))}?#{mode}"
        flags = ::SQLite3::Flag::READONLY | ::SQLite3::Flag::URI
        ok = LibSQLite3::Code::OKAY.value
        return nil unless LibSQLite3.open_v2(uri, out db, flags, nil) == ok
        begin
          sql = "SELECT 1 FROM notes WHERE stable_id = ?1"
          return nil unless LibSQLite3.prepare_v2(db, sql, sql.bytesize, out stmt, nil) == ok
          begin
            return nil unless LibSQLite3.bind_text(stmt, 1, stable_id, stable_id.bytesize, nil) == ok
            case LibSQLite3.step(stmt)
            when LibSQLite3::Code::ROW.value  then true
            when LibSQLite3::Code::DONE.value then false
            end
          ensure
            LibSQLite3.finalize(stmt)
          end
        ensure
          LibSQLite3.close_v2(db)
        end
      end

      # The open modes to try, in order.
      #
      # `immutable=1` alone when the -wal is empty or absent: no locks, no
      # -wal or -shm created, never a checkpoint, and the main file is the
      # whole truth.
      #
      # When a non-empty -wal is beside it, **`mode=ro` first**. Found end
      # to end (lane-520 N2): a killed burl skips its checkpoint, so its
      # last changes are only in the -wal, and an immutable read answered
      # from the file as it was before them -- a link opened the wrong
      # notebook and landed on nothing.
      #
      # **What `mode=ro` costs, measured by the seat, not assumed:** on a
      # crashed WAL database it RECOVERS the WAL index, rewriting an
      # existing -shm or CREATING a 32 KB one, and takes a read-mark for
      # the length of the SELECT. It still cannot checkpoint, so the
      # ADR-0015 hazard stays out. And in a directory it cannot write
      # (read-only media, a locked-down folder) it FAILS with
      # SQLITE_CANTOPEN -- hence `immutable=1` after it: a stale answer
      # beats none, and none reads as "no recent notebook holds this
      # note" for a note that is right there.
      private def self.read_modes(path : String) : Array(String)
        wal = "#{path}-wal"
        File.exists?(wal) && File.size(wal) > 0 ? ["mode=ro", "immutable=1"] : ["immutable=1"]
      rescue File::Error
        ["mode=ro", "immutable=1"]
      end
    end
  end
end

require "uri"
require "sqlite3"
require "burl-backend/burl"
require "burl-backend/burl/serve/sync_record"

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

      # The notebook a link's `hint` names, among `paths`: by its own id or
      # an id it syncs with. Nil when none does, and when two different
      # notebooks do.
      def self.find_notebook(paths : Enumerable(String), hint : String,
                             record : Burl::Serve::SyncRecord) : String?
        found = nil.as(String?)
        own = nil.as(String?)
        paths.each do |path|
          next unless id = notebook_id(path)
          synced = record.computers(path).compact_map(&.their_notebook)
          next unless id.starts_with?(hint) || synced.any?(&.starts_with?(hint))
          return nil if own && own != id
          own = id
          found ||= path
        end
        found
      end

      # The id of the notebook at `path`, read without migrating it; nil when
      # it has none or cannot be read.
      def self.notebook_id(path : String) : String?
        return nil if Burl::Database.held_by_this_process?(path)
        return nil unless Burl::Database.database_file?(path)
        read_modes(path).each do |mode|
          id = first_text(path, mode, "SELECT id FROM notebook_identity")
          return id if id
        end
        nil
      end

      private def self.first_text(path : String, mode : String, sql : String) : String?
        uri = "file:#{URI.encode_path(File.expand_path(path))}?#{mode}"
        flags = ::SQLite3::Flag::READONLY | ::SQLite3::Flag::URI
        ok = LibSQLite3::Code::OKAY.value
        Burl::ManifestGuard.check!(File.basename(path))
        return nil unless LibSQLite3.open_v2(uri, out db, flags, nil) == ok
        begin
          return nil unless LibSQLite3.prepare_v2(db, sql, sql.bytesize, out stmt, nil) == ok
          begin
            return nil unless LibSQLite3.step(stmt) == LibSQLite3::Code::ROW.value
            String.new(LibSQLite3.column_text(stmt, 0))
          ensure
            LibSQLite3.finalize(stmt)
          end
        ensure
          LibSQLite3.close_v2(db)
        end
      end

      # Does the notebook at `path` hold a note with this `stable_id`?
      def self.holds?(path : String, stable_id : String) : Bool
        # A notebook this process holds is never read through a path,
        # whichever path names it now (burl-fb's ruling, 2026-10-17): one
        # moved away while held is still this process's file, under a name
        # it never opened.
        return false if Burl::Database.held_by_this_process?(path)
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
        # A raw open, outside the `Database` driver the manifest guard sits
        # in, so it asks the guard itself (`Burl::ManifestGuard`).
        Burl::ManifestGuard.check!(File.basename(path))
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
      #
      # **Except when the file was moved here after its -wal was last
      # written** (plan 285, BUG 666). A notebook moved onto the path of a
      # crashed one leaves the crashed one's -wal beside it, and `mode=ro`
      # reads that WAL's frames over the new file's pages: measured with
      # sqlite3 on 2026-10-17, the read returned the OLD notebook's rows.
      # A rename changes only the moved file's metadata, so its ctime
      # passes its mtime; a checkpoint writes content, which moves both
      # together. So the -wal is skipped, and `immutable=1` reads the file
      # alone, when the -wal was last written before the file's ctime and
      # the file's content is older than its ctime too.
      #
      # Three limits, accepted (burl-fb's rulings, 2026-10-17):
      #   - A burl still holding the old file writes its tail into the same
      #     -wal when it notices the replacement (`Database#save_original!`).
      #     That -wal is then newer than the file, so it is read.
      #   - A file whose metadata alone changed after its last WAL write (a
      #     chmod, a hard link) is read immutable, which can be stale: the
      #     "no recent notebook holds this note" answer above.
      #   - A replacement written and renamed within one tick of the
      #     filesystem's clock has an mtime equal to its ctime, so the stale
      #     -wal is read.
      private def self.read_modes(path : String) : Array(String)
        wal = "#{path}-wal"
        return ["immutable=1"] unless File.exists?(wal) && File.size(wal) > 0
        moved_here_after?(path, wal) ? ["immutable=1"] : ["mode=ro", "immutable=1"]
      rescue File::Error
        ["mode=ro", "immutable=1"]
      end

      # Was the file at `path` moved there after `wal` was last written:
      # its ctime later than both the -wal's mtime and its own? False when
      # either cannot be `stat`ed.
      private def self.moved_here_after?(path : String, wal : String) : Bool
        return false unless LibC.stat(path, out file).zero? && LibC.stat(wal, out log).zero?
        file_written, file_changed = times(file)
        log_written = times(log)[0]
        log_written < file_changed && file_written < file_changed
      end

      # A `stat`'s mtime and ctime, each as {seconds, nanoseconds}.
      private def self.times(stat : LibC::Stat) : { {Int64, Int64}, {Int64, Int64} }
        {% if flag?(:darwin) %}
          {stamp(stat.st_mtimespec), stamp(stat.st_ctimespec)}
        {% else %}
          {stamp(stat.st_mtim), stamp(stat.st_ctim)}
        {% end %}
      end

      private def self.stamp(time : LibC::Timespec) : {Int64, Int64}
        {time.tv_sec.to_i64, time.tv_nsec.to_i64}
      end
    end
  end
end

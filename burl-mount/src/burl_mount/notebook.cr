require "burl-backend/burl"
require "./tree"

module Burl
  module Mount
    # The notebook a mount shows, read and never written.
    #
    # Every read is `Database.read_beside`: no migration, no checkpoint, no
    # file made or removed, the notebook byte for byte as it was. The whole
    # of it is read at once, inside one statement, so a tree is one moment's.
    #
    # Guidance, remarks and marks are never selected, so the folder cannot
    # show them.
    class Notebook
      # The notebook cannot be shown. The message names no note.
      class Unreadable < Exception
      end

      # A note's stable id as burl writes it, and the length of its hash. Both
      # go into the read log and into names, so nothing else is taken from a
      # file.
      STABLE_ID  = /\A[0-9a-f]{32}\z/
      HASH_BYTES = 32

      NOTES = <<-SQL
        SELECT n.id, n.parent_id, n.stable_id, n.title, n.format, n.extension,
               n.updated_at, h.hash, n.body
        FROM notes n LEFT JOIN note_hashes h ON h.note_id = n.id
        WHERE n.deleted = 0
        SQL

      @tree : Tree?
      @stamp : String = ""
      # When rereads began to fail, nil while they work.
      @failing_since : Time::Instant?

      # `changes` is asked in place of reading the WAL index, and must move on
      # every commit. A program with a connection of its own open has to give
      # one.
      def initialize(@path : String, @on_error : String -> = ->(_s : String) { },
                     @keep_for : Time::Span = 5.seconds, @changes : (-> String)? = nil,
                     @part : String? = nil)
        # SQLite keeps its two other files beside the file a link leads to, and
        # the stamp has to look there.
        @path = File.realpath(@path) if File.exists?(@path)
      end

      # The notes as they stand, read again only after the files changed.
      #
      # Old text never passes for current: a notebook that is gone, of another
      # format or not burl's raises. Any other failure, such as a busy file,
      # answers with the last tree read for `keep_for` and raises after that.
      def tree : Tree
        stamp = current_stamp
        held = @tree
        if held && stamp == @stamp
          @failing_since = nil
          return held
        end
        begin
          fresh = load
        rescue ex : Unreadable | Database::NotFoundError
          raise ex
        rescue ex
          raise ex unless held
          since = @failing_since ||= Time.instant
          raise ex if Time.instant - since >= @keep_for
          @on_error.call("could not reread the notebook: #{ex.class}")
          return held
        end
        @failing_since = nil
        @stamp = stamp
        @tree = fresh
      end

      # The span says what a reread costs: the whole text is held and read again
      # on each change.
      private def load : Tree
        Trace.tracer.span("burl.mount.read", parent: Trace.parent) do |span|
          load(span)
        end
      end

      private def load(span) : Tree
        rows = [] of NoteRow
        Database.read_beside(@path) do |db|
          format = db.scalar("PRAGMA user_version").as(Int64)
          unless format == Migrate::CURRENT_VERSION
            raise Unreadable.new("notebook format v#{format}; this burl-mount reads " \
                                 "v#{Migrate::CURRENT_VERSION} and never changes a notebook")
          end
          db.query(NOTES) do |rs|
            rs.each { rows << read_row(rs) }
          end
        end
        span.attributes["burl.mount.notes"] = rows.size.to_s
        span.attributes["burl.mount.bytes"] = rows.sum(0_i64) { |r| r.body.bytesize.to_i64 }.to_s
        Tree.new((part = @part) ? under(rows, part) : rows)
      end

      # The note of that id, at the top, and every note under it.
      private def under(rows : Array(NoteRow), part : String) : Array(NoteRow)
        root = rows.find { |row| row.stable_id == part }
        return [] of NoteRow unless root
        by_parent = rows.group_by(&.parent_id)
        kept = [root.copy_with(parent_id: nil)]
        pending = [root.id]
        while id = pending.pop?
          by_parent[id]?.try &.each do |row|
            kept << row
            pending << row.id
          end
        end
        kept
      end

      private def read_row(rs : DB::ResultSet) : NoteRow
        id = rs.read(Int64)
        parent = rs.read(Int64?)
        stable_id = rs.read(String)
        title = rs.read(String)
        format = rs.read(String)
        extension = rs.read(String?)
        updated = rs.read(String)
        hash = rs.read(Bytes?)
        body = rs.read(String)
        if !stable_id.matches?(STABLE_ID) || (hash && hash.size != HASH_BYTES)
          raise Unreadable.new("a note's id or hash is not one burl writes")
        end
        NoteRow.new(id, parent, stable_id, title, format, extension,
          time_of(updated), hash.try(&.hexstring) || "", body)
      end

      private def time_of(text : String) : Time
        Time.parse_rfc3339(text)
      rescue Time::Format::Error
        Time::UNIX_EPOCH
      end

      # What changes when anything commits to the notebook: the two files'
      # sizes and dates, and the WAL index's header, which counts commits.
      #
      # Reading a `-shm` this way would drop this process's own locks on it,
      # so it is only done with no connection open: `#load` closes its own before
      # it returns, and a program that keeps one open gives `changes`, which is
      # asked instead.
      private def current_stamp : String
        String.build do |io|
          {@path, "#{@path}-wal"}.each do |file|
            info = File.info?(file)
            io << (info ? "#{info.size}:#{info.modification_time.to_unix_ns}" : "-") << ' '
          end
          if changes = @changes
            io << changes.call
          elsif File.exists?("#{@path}-shm")
            header = Bytes.new(48)
            File.open("#{@path}-shm") { |shm| shm.read(header) }
            io << header.hexstring
          end
        end
      rescue ex : IO::Error
        # A file that left between the look and the read: read it all again.
        "unstamped #{Time.instant}"
      end
    end
  end
end

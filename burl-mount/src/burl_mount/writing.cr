require "digest/sha256"
require "burl-backend/burl"
require "./notebook"

module Burl
  module Mount
    # A notebook held open for saves (`--write`). The one writing connection
    # is opened here, once, and only on a notebook already in this build's
    # format, so nothing a mount does ever migrates one.
    class Writing
      # The notebook is not opened for writing. The message names no note.
      class Refused < Exception
      end

      getter database : Database
      getter notebook : Notebook
      # The one note a `--note` mount shows, with what is under it.
      getter part : String?

      # `dir` holds the lock that keeps this the only writing mount of the
      # notebook.
      def self.open(path : String, dir : String,
                    on_error : String -> = ->(_s : String) { },
                    part : String? = nil) : Writing
        raise Database::NotFoundError.new(path) unless File.exists?(path)
        real = File.realpath(path)
        lock = take_lock(dir, real)
        begin
          if why = Migrate.no_migrate_refusal(real, "burl-backend upgrade #{real}")
            raise Refused.new(why)
          end
          new(real, lock, database(real), on_error, part)
        rescue ex
          lock.close
          raise ex
        end
      end

      # The check above reads the file before it is opened; this holds for the
      # file the open gets, if another took its place meanwhile.
      private def self.database(path : String) : Database
        Database.open(path, migrate: false)
      rescue Database::OtherFormat
        raise Refused.new("#{path} has another notebook format and must be opened in burl " \
                          "first; nothing was changed")
      end

      private def self.take_lock(dir : String, notebook : String) : File
        Dir.mkdir_p(dir, 0o700)
        name = "mount-write-#{Digest::SHA256.hexdigest(notebook)[0, 16]}.lock"
        lock = File.open(File.join(dir, name), "w", perm: File::Permissions.new(0o600))
        begin
          lock.flock_exclusive(blocking: false)
        rescue IO::Error
          lock.close
          raise Refused.new("another burl-mount --write already has #{notebook}")
        end
        lock
      end

      private def initialize(@path : String, @lock : File, @database : Database,
                             on_error : String ->, @part : String?)
        @file = File.info(@path)
        # A connection that never writes, so its `data_version` moves on
        # every commit, this program's own included.
        @reader = Database.open_reader(@path, read_only: true, checkpoint_on_close: false)
        @notebook = Notebook.new(@path, on_error, changes: -> { @reader.data_version.to_s },
          part: @part)
      end

      # Whether the file at the path is still the one opened. A save into a
      # file that was moved or replaced would be seen by nobody.
      def intact? : Bool
        now = File.info?(@path)
        !now.nil? && now.same_file?(@file)
      end

      def close : Nil
        @reader.close
        @database.close
        @lock.close
      end
    end
  end
end

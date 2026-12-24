require "../paths"

module Burl
  module Serve
    # Where a resumable download keeps its partial, kept beside `client.cr`
    # so that file stays under the 500-line shape limit.
    #
    # A partial is kept only in a directory burl made for it (plan 2542,
    # ATREST M2; Paul, 2026-12-13): a rehydrate's spool, or a pull's
    # directory beside its destination. Each is made with a plain `mkdir`
    # at 0700, which neither follows a link nor accepts a name that is
    # already there, so nothing but this user can put a name where burl
    # opens one, whatever the parent directory's mode. A pull into /tmp
    # works. One that already exists is used only when it is a real
    # directory, not a link, of this user's; otherwise the download is
    # refused before anything is written. The partial and its meta are
    # made 0600.
    module Client
      PARTIAL_MODE = Burl::Paths::PRIVATE_FILE

      # What a refusal says, naming the directory.
      def self.not_burls(dir : String) : Refused
        Refused.new("#{dir} holds files burl did not make. Nothing was fetched.")
      end

      # The directory a pull of `destination` keeps its partial and meta
      # in: hidden, beside the destination, named after it.
      def self.pull_dir_for(destination : String) : String
        File.join(File.dirname(destination), ".#{File.basename(destination)}.pull")
      end

      # A pull's directory: made 0700 if missing; an existing one only when
      # it is this user's and gives group and others no access at all.
      def self.owned_pull_dir!(dir : String) : Nil
        owned_dir!(dir, 0o077)
      end

      # A rehydrate spool, as a pull's directory, except that an existing
      # one may still be readable by others: builds before this one made it
      # under the umask, 0755, and nobody else can write a name into that.
      # `partial` must not be a link.
      def self.owned_spool!(spool : String, partial : String) : Nil
        owned_dir!(spool, 0o022)
        info = File.info?(partial, follow_symlinks: false)
        raise not_burls(spool) if info && !(info.file? && info.owner_id == LibC.getuid.to_s)
      end

      private def self.owned_dir!(dir : String, refused_bits : Int32) : Nil
        begin
          Dir.mkdir(dir, Burl::Paths::PRIVATE_DIR)
        rescue File::AlreadyExistsError
        end
        info = File.info(dir, follow_symlinks: false)
        ours = info.directory? && info.owner_id == LibC.getuid.to_s
        raise not_burls(dir) unless ours && (info.permissions.value & refused_bits) == 0
      end

      # A partial opened for appending and held against every other
      # process, or a refusal.
      #
      # `a+` rather than `r+`: the file may not exist yet, and in append
      # mode a write goes to the end whatever the read position is, which
      # is what lets the same handle re-read a prefix and then continue
      # it. The `flock` is non-blocking and `Database`'s, one directory
      # over, for the same reason and with the same failure -- whoever is
      # second is refused rather than both being half right.
      #
      # Shared by the snapshot fetch and the by-hash fetch (#345). Two
      # spellings of "hold this file" is how one of them ends up without
      # the lock.
      private def self.open_partial(path : String) : File
        file = File.open(path, "a+", perm: PARTIAL_MODE)
        # A write that fails leaves nothing buffered for `close` to fail on.
        file.sync = true
        begin
          file.flock_exclusive(blocking: false)
        rescue IO::Error
          file.close
          raise Refused.new("another fetch is already writing #{path}")
        end
        file
      end
    end
  end
end

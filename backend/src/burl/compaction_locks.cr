require "digest/sha256"
require "./database"

module Burl
  # Two advisory locks that let a process compact a notebook another
  # process has open without freezing it (plan 247, COMPACTMCP), and let
  # a writer it turned away say why.
  #
  # ## The interactive lock: "a person is looking at this file"
  #
  # burl-ui holds it SHARED for as long as it has a notebook (`App#reset_to!`
  # takes it, `#close` lets it go). burl-mcp's idle compactor asks for it
  # EXCLUSIVE without waiting, and a refusal means burl-ui has the file:
  # the compactor defers. It has to, because burl-ui's tail save takes
  # `#with_exclusive_file`'s flock blocking (`Database#save`), so a
  # compaction elsewhere would freeze its window for the whole run.
  #
  # A probe of SQLite's locks cannot answer this: every burl-mcp also
  # keeps the file open, and on burl.burl the fleet's always do. The
  # question is not "is somebody else here" but "is a person's window
  # here", and only burl-ui can say that.
  #
  # ## The compacting lock: "a compaction is running on this file"
  #
  # `#compact!` holds it EXCLUSIVE for its whole run. A writer whose
  # `BEGIN IMMEDIATE` waited out `busy_timeout` asks for it SHARED without
  # waiting. If that is refused, the write lost to a compaction, and
  # burl-mcp says "compacting, try again" instead of a bare lock error
  # (burl-coordinator, 2026-11-27).
  #
  # ## Where they live
  #
  # Beside the inode lock `#with_exclusive_file` takes, named by the same
  # device and inode, at the account's site (#416) so two processes that
  # disagree about `XDG_CACHE_HOME` still meet; `.lock_dir` where the
  # account has none. A database with no file of its own (`.in_memory`,
  # or a key let go after a replace) holds neither and answers false.
  class Database
    @interactive_lock : File? = nil

    # Says that a person's window has this notebook. Idempotent; let go by
    # `#close` or `#release_interactive!`.
    #
    # Never raises. `App#reset_to!` calls it at a point where an error ends
    # the process, and a lock file that cannot be made (a sandbox with no
    # writable cache) costs only this: a compactor elsewhere will not know
    # the window is there. That is said once on stderr.
    def hold_interactive! : Nil
      return if @interactive_lock
      path = side_lock_path("interactive") || return
      file = File.open(path, "a", perm: Paths::PRIVATE_FILE)
      begin
        file.flock_shared
      rescue ex
        file.close
        raise ex
      end
      @interactive_lock = file
    rescue ex : IO::Error | File::Error
      Paths.warn_account_site_once("the interactive lock for #{@path} could not be taken (#{ex.message})")
    end

    def release_interactive! : Nil
      if file = @interactive_lock
        @interactive_lock = nil
        file.close # closing the description releases its flock
      end
    end

    # Does some other burl-ui have this notebook? Asks without waiting, and
    # holds nothing afterwards.
    def interactive_elsewhere? : Bool
      side_lock_taken?("interactive", exclusive: true)
    end

    # Runs the block holding the compacting lock (`#compact!`).
    def with_compacting_marker(&)
      path = side_lock_path("compacting")
      return yield unless path
      File.open(path, "a", perm: Paths::PRIVATE_FILE) do |file|
        file.flock_exclusive { yield }
      end
    end

    # Is a compaction running on this notebook in another process right
    # now? Asks without waiting, and holds nothing afterwards.
    def compacting_elsewhere? : Bool
      side_lock_taken?("compacting", exclusive: false)
    end

    private def side_lock_taken?(kind : String, exclusive : Bool) : Bool
      path = side_lock_path(kind) || return false
      File.open(path, "a", perm: Paths::PRIVATE_FILE) do |file|
        begin
          exclusive ? file.flock_exclusive(blocking: false) : file.flock_shared(blocking: false)
        rescue IO::Error
          return true
        end
        file.flock_unlock
      end
      false
    end

    private def side_lock_path(kind : String) : String?
      key = @held_key || return nil
      dir = self.class.account_lock_dir || self.class.lock_dir.tap { |d| Paths.make_dirs(d, Paths::PRIVATE_DIR) }
      # `.lock` last, as every lock file here is named: they outlive their
      # notebook by design, and that suffix is how the ui suite's leak
      # guard knows one (ui/spec/support/leak_guard.cr).
      File.join(dir, "#{Digest::SHA256.hexdigest("#{key[0]}:#{key[1]}")[0, 32]}.#{kind}.lock")
    end
  end
end

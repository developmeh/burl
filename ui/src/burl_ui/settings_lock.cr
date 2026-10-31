require "./settings"

# `Settings#save`'s lock, kept apart from settings.cr so that file
# stays under the shape gate's 500 lines.

module Burl
  module UI
    class Settings
      # How long `#save` waits for another burl's save before refusing
      # its own. A save holds the lock for a read, a write, an fsync and
      # a rename of one small file: 200 saves took 3.6 ms at the median
      # and 21 ms at most, on NVMe at a load average of 33 (2026-10-30).
      # So the wait runs out only when that burl has stopped or its disk
      # has. It is short because the save runs inside a frame, and the
      # next save tries a refused save's keys again.
      LOCK_WAIT = 500.milliseconds

      # Holds a `flock` across `#save`'s read, merge, write and rename.
      # Without it, two burls that read the file at once each write back
      # what they read plus their own key, and whichever renames second
      # drops the other's key (plan 285's SETTINGSATOMIC residual 1 and
      # SETTINGBADJSON residual R1).
      #
      # The lock is `.settings.json.lock` beside the file `path` resolves
      # to, not settings.json itself, because the rename gives
      # settings.json a new inode and a lock on the old one guards
      # nothing. Two burls that reach one file through different links
      # resolve to one lock. The lock file is left in place, empty:
      # deleting it would race a burl that has it open.
      #
      # This follows `Burl::Serve::RecentHosts.locked`: non-blocking
      # attempts every 2 ms up to a deadline, because `flock`'s blocking
      # form cannot be given one. Only EWOULDBLOCK means another burl
      # holds the lock. A filesystem that refuses `flock`, or a lock file
      # that cannot be opened, saves without the lock, as before it
      # existed.
      #
      # A read-only directory is the expected reason the lock file cannot
      # be opened, and it saves without a word here, because `.replace`
      # then either writes the file in place or refuses with its own
      # stderr line. In a writable directory the failure is said on
      # stderr: a lock file this user cannot open, such as one left by a
      # run as another user, would otherwise leave every save unlocked
      # and nobody told (burl-support's break pass, L2).
      protected def self.locked(path : String, &) : Nil
        target = File.exists?(path) ? File.realpath(path) : path
        lock_path = File.join(File.dirname(target), ".#{File.basename(target)}.lock")
        lock = begin
          File.open(lock_path, "a")
        rescue error : File::Error
          if File::Info.writable?(File.dirname(lock_path))
            STDERR.puts "burl: could not open #{lock_path} (#{error.os_error || error.message}), saving settings without it"
          end
          return yield
        end
        begin
          deadline = Time.instant + lock_wait
          loop do
            try_lock(lock)
            break
          rescue error : IO::Error
            errno = error.os_error
            unless errno.in?(Errno::EAGAIN, Errno::EWOULDBLOCK)
              STDERR.puts "burl: flock refused on #{lock_path} (#{errno || error.message}), saving settings without it"
              break
            end
            if Time.instant > deadline
              raise IO::TimeoutError.new("another burl held #{lock_path} for #{lock_wait.total_milliseconds.to_i} ms")
            end
            sleep 2.milliseconds
          end
          yield
        ensure
          lock.close
        end
      end

      # One method each, so `settings_lock_spec.cr` can shorten the wait
      # and see that a save waited.
      protected def self.lock_wait : Time::Span
        LOCK_WAIT
      end

      protected def self.try_lock(lock : File) : Nil
        lock.flock_exclusive(blocking: false)
      end
    end
  end
end

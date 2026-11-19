require "./settings_paths"

module Burl
  module UI
    # The one way burl replaces a small file of its own beside the person's
    # (plan 186 backlog, from TR2): `settings.json` and the shader-trust
    # store. They were two copies, and burl-support's break pass on TR2
    # found that the second copy had lost three properties the first had.
    # A property kept in one place cannot be lost from one of two.
    #
    # What both get, and a spec for each store asserts:
    # - **link-following**: a symlinked file stays a symlink, and its target
    #   is what is replaced (`Settings.resolve`);
    # - **mode**: an existing file keeps its permissions;
    # - **the in-place fallback**: a writable file in a read-only directory
    #   is written in place, because no temporary can be made beside it;
    # - **atomicity**: otherwise a temporary beside the target, fsynced and
    #   renamed over it, so a killed writer leaves the old file whole;
    # - **the lock**: an `flock` on a `.<name>.lock` beside the target,
    #   waited for up to `wait`, then a refusal. A filesystem that refuses
    #   `flock`, or a lock file that cannot be opened, saves without it.
    #
    # **The seams stay the stores' own.** A spec stops a save mid-write by
    # reopening a store's class method (`Settings.write_text`,
    # `Settings.try_lock`, `ShaderTrust::Store.before_rename`), and the UI
    # suite is one binary, so a seam on this module would be shared by
    # every spec that reopened it. Each store passes its seams in as procs.
    module AtomicReplace
      def self.locked(path : String, what : String, wait : Time::Span,
                      try_lock : Proc(File, Nil), &) : Nil
        target = Settings.resolve(path)
        lock_path = File.join(File.dirname(target), ".#{File.basename(target)}.lock")
        lock = begin
          File.open(lock_path, "a")
        rescue error : File::Error
          if File::Info.writable?(File.dirname(lock_path))
            STDERR.puts "burl: could not open #{lock_path} (#{error.os_error || error.message}), saving #{what} without it"
          end
          return yield
        end
        begin
          deadline = Time.instant + wait
          loop do
            try_lock.call(lock)
            break
          rescue error : IO::Error
            errno = error.os_error
            unless errno.in?(Errno::EAGAIN, Errno::EWOULDBLOCK)
              STDERR.puts "burl: flock refused on #{lock_path} (#{errno || error.message}), saving #{what} without it"
              break
            end
            if Time.instant > deadline
              raise IO::TimeoutError.new("another burl held #{lock_path} for #{wait.total_milliseconds.to_i} ms")
            end
            sleep 2.milliseconds
          end
          yield
        ensure
          lock.close
        end
      end

      # `mode` is used for a file that does not exist yet; an existing one
      # keeps its own.
      def self.replace(path : String, text : String, mode : File::Permissions?,
                       write : Proc(IO, String, Nil),
                       before_rename : Proc(String, Nil) = ->(_temp : String) { nil }) : Nil
        target = Settings.resolve(path)
        if existing = File.info?(target).try(&.permissions)
          raise File::AccessDeniedError.new("#{target} is not writable", file: target) unless File::Info.writable?(target)
          mode = existing
        end
        temp = File.join(File.dirname(target),
          ".#{File.basename(target)}.#{Process.pid}.#{Random::Secure.hex(4)}.tmp")
        begin
          File.open(temp, "w") do |file|
            File.chmod(temp, mode) if mode
            write.call(file, text)
            # Without it, a power cut after the rename can leave the new
            # name pointing at a file whose data was never written.
            file.fsync
          end
          before_rename.call(temp)
          File.rename(temp, target)
        rescue ex : File::AccessDeniedError
          # Only a temporary that could not be created falls back; a
          # refused rename, or a target that does not exist yet, raises.
          raise ex if existing.nil? || File.exists?(temp)
          File.open(target, "w") { |file| write.call(file, text) }
        ensure
          File.delete?(temp)
        end
      end
    end
  end
end

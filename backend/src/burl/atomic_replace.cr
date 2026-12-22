require "random/secure"
require "./paths"
require "./terminal_text"

module Burl
  # The one way burl replaces a small file of its own beside the person's
  # (plan 186 backlog): `settings.json`, the shader-trust store,
  # `identity.json` and `recent_hosts`. They were four copies, and
  # burl-support's break passes found copies that had lost properties the
  # first had. A property kept in one place cannot be lost from one of
  # four. It lives in the backend because two of its callers do; the UI
  # already requires the backend.
  #
  # What every caller gets from `.replace`, and a spec for each store
  # asserts:
  # - **link-following**: a symlinked file stays a symlink, and its target
  #   is what is replaced (`.resolve`);
  # - **mode**: an existing file keeps its permissions, and a new one gets
  #   the mode its caller asks for;
  # - **the in-place fallback**: a writable file in a read-only directory
  #   is written in place, because no temporary can be made beside it;
  # - **atomicity**: otherwise a temporary beside the target, with a random
  #   part in its name, fsynced and renamed over it, so a killed writer
  #   leaves the old file whole;
  # - **the sweep**: a temporary beside the target whose writer is gone is
  #   deleted before the new one is made (`.sweep_temporaries`).
  #
  # And from `.locked`, for a caller that reads, changes and writes back:
  # an `flock` on a `.<name>.lock` beside the target, waited for up to
  # `wait`, then a refusal (`IO::TimeoutError`). A filesystem that refuses
  # `flock`, or a lock file that cannot be opened, saves without it.
  #
  # **The seams stay the stores' own.** A spec stops a save mid-write by
  # reopening a store's class method (`Settings.write_text`,
  # `Settings.try_lock`, `ShaderTrust::Store.before_rename`), and each suite
  # is one binary, so a seam on this module would be shared by every spec
  # that reopened it. Each store passes its seams in as procs.
  module AtomicReplace
    # The most links `.resolve` follows, as Linux's own path lookup does.
    MAX_LINK_HOPS = 40

    # The file a save of `path` writes, and beside which it locks: the
    # file `path` resolves to, or `path` itself when nothing is there.
    #
    # A dangling symlink resolves to the file its last link names, so the
    # save creates that file and the link stays a link. A dotfiles
    # repository whose settings.json was never made gets it where the
    # person pointed the link (plan 285's SETTINGSATOMIC residual 3;
    # before, the rename put a regular file where the link was). Each
    # relative link is read against its own directory.
    #
    # A target whose directory does not exist, and a loop of links,
    # refuse the save. Making the directory would grow a fake one where,
    # say, a dotfiles repository is not checked out.
    #
    # A link's text is joined to its directory as it stands, not
    # normalised: `..` after a linked directory means the kernel's
    # parent, and a leading `~` is a file name, not home.
    def self.resolve(path : String) : String
      return File.realpath(path) if File.exists?(path)
      current = path
      MAX_LINK_HOPS.times do
        unless File.symlink?(current)
          return path if current == path
          dir = File.dirname(current)
          unless Dir.exists?(dir)
            raise File::NotFoundError.new("#{path} points at #{current}, and #{dir} does not exist", file: path)
          end
          return File.join(File.realpath(dir), File.basename(current))
        end
        link = File.readlink(current)
        current = Path.new(link).absolute? ? link : File.join(File.dirname(current), link)
      end
      raise File::Error.from_os_error("Unable to resolve", Errno::ELOOP, file: path)
    end

    def self.locked(path : String, what : String, wait : Time::Span,
                    try_lock : Proc(File, Nil), &) : Nil
      target = resolve(path)
      lock_path = File.join(File.dirname(target), ".#{File.basename(target)}.lock")
      lock = begin
        File.open(lock_path, "a", perm: Paths::PRIVATE_FILE).tap { |opened| Paths.narrow_lock(opened) }
      rescue error : File::Error
        if File::Info.writable?(File.dirname(lock_path))
          TerminalText::ERROR.puts "burl: could not open #{lock_path} (#{error.os_error || error.message}), saving #{what} without it"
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
            TerminalText::ERROR.puts "burl: flock refused on #{lock_path} (#{errno || error.message}), saving #{what} without it"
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
    # keeps its own. With neither, the new file is this user's alone.
    #
    # The temporary is made 0600 and only then given `mode`, so the text is
    # never in a file wider than the one it replaces, not even for the
    # moment between the open and the chmod.
    def self.replace(path : String, text : String, mode : File::Permissions?,
                     write : Proc(IO, String, Nil),
                     before_rename : Proc(String, Nil) = ->(_temp : String) { nil }) : Nil
      target = resolve(path)
      if existing = File.info?(target).try(&.permissions)
        raise File::AccessDeniedError.new("#{target} is not writable", file: target) unless File::Info.writable?(target)
        mode = existing
      end
      sweep_temporaries(target)
      temp = File.join(File.dirname(target),
        ".#{File.basename(target)}.#{Process.pid}.#{Random::Secure.hex(4)}.tmp")
      begin
        File.open(temp, "w", perm: Paths::PRIVATE_FILE) do |file|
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

    # A temporary as `.replace` names it: the file's name, the writer's
    # pid and eight hex digits.
    TEMPORARY = /\A\.(.+)\.(\d+)\.[0-9a-f]{8}\.tmp\z/

    # Deletes every temporary beside `target` that a replace which never
    # reached its rename left behind: a burl killed mid-save leaves one,
    # and nothing else removes it (plan 285's SETTINGSATOMIC residual 2,
    # then plan 186's backlog for every store). `.replace` calls it, so
    # each store sweeps under its own lock, before it writes.
    #
    # Only a temporary whose writer is gone is deleted. A store's lock
    # means no burl of this version is writing one, but a burl built
    # before that lock may be, and so may a burl that saves without the
    # lock on a filesystem that refuses `flock`. A pid that is alive,
    # ours included, keeps its temporary. A pid reused by an unrelated
    # process keeps it too, until that process exits. A pid means
    # something only in this pid namespace, so a temporary that is still
    # being written can be deleted when its burl runs on another machine
    # sharing the directory, or here in a container, flatpak or bwrap
    # sandbox sharing ~/.config. That burl's rename then fails, its save
    # is refused, and the old file stays whole.
    #
    # A sweep that fails is not worth refusing the save for: a temporary
    # costs a few hundred bytes and the next save tries again.
    def self.sweep_temporaries(target : String) : Nil
      dir = File.dirname(target)
      base = File.basename(target)
      Dir.each_child(dir) do |name|
        match = TEMPORARY.match(name)
        next unless match && match[1] == base
        pid = match[2].to_i64?
        next if pid.nil? || Process.exists?(pid)
        begin
          File.delete?(File.join(dir, name))
        rescue File::Error
          # A directory by that name, say: unlink(2) refuses it.
        end
      end
    rescue File::Error
    end
  end
end

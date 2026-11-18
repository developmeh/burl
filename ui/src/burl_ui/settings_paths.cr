require "./settings"

# Where `Settings#save` writes, and the temporaries a killed save left
# there, kept apart from settings.cr so that file stays under the shape
# gate's 500 lines.

module Burl::UI
  class Settings
    # The most links `.resolve` follows, as Linux's own path lookup does.
    MAX_LINK_HOPS = 40

    # A save's temporary, as `.replace` names it: the file's name, the
    # writer's pid and eight hex digits.
    TEMPORARY = /\A\.(.+)\.(\d+)\.[0-9a-f]{8}\.tmp\z/

    # The file a save of `path` writes, and beside which it locks: the
    # file `path` resolves to, or `path` itself when nothing is there.
    #
    # A dangling settings.json symlink resolves to the file its last link
    # names, so the save creates that file and the link stays a link. A
    # dotfiles repository whose settings.json was never made gets it
    # where the person pointed the link (plan 285's SETTINGSATOMIC
    # residual 3; before, the rename put a regular file where the link
    # was). Each relative link is read against its own directory.
    #
    # A target whose directory does not exist, and a loop of links,
    # refuse the save. Making the directory would grow a fake one where,
    # say, a dotfiles repository is not checked out.
    #
    # A link's text is joined to its directory as it stands, not
    # normalised: `..` after a linked directory means the kernel's
    # parent, and a leading `~` is a file name, not home.
    #
    # Public because the shader trust store saves the same way
    # (`ShaderTrust::Store.replace`, plan 186 TR2), and a second copy of
    # this would be one more place for the link cases to drift apart.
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

    # Deletes every temporary beside `target` that a save which never
    # reached its rename left behind (plan 285's SETTINGSATOMIC residual
    # 2): a burl killed mid-save leaves one, and nothing else removes it.
    #
    # Only a temporary whose writer is gone is deleted. `#save` sweeps
    # under `.locked`, so no burl of this version is writing one, but a
    # burl built before that lock may be, and so may a burl that saves
    # without the lock on a filesystem that refuses `flock`. A pid that
    # is alive, ours included, keeps its temporary. A pid reused by an
    # unrelated process keeps it too, until that process exits. A pid
    # means something only in this pid namespace, so a temporary that
    # is still being written can be deleted when its burl runs on
    # another machine sharing the directory, or here in a container,
    # flatpak or bwrap sandbox sharing ~/.config. That burl's rename
    # then fails, its save is refused, and the old file stays whole.
    #
    # A sweep that fails is not worth refusing the save for: a temporary
    # costs a few hundred bytes and the next save tries again.
    protected def self.sweep_temporaries(target : String) : Nil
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

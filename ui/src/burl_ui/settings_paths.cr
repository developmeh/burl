require "./settings"

# Where `Settings#save` writes, and the temporaries a killed save left
# there, kept apart from settings.cr so that file stays under the shape
# gate's 500 lines.

module Burl::UI
  class Settings
    # A save's temporary, as `AtomicReplace.replace` names it: the file's
    # name, the writer's pid and eight hex digits. Where the save writes
    # is `AtomicReplace.resolve`, shared with every store that replaces a
    # file the same way.
    TEMPORARY = /\A\.(.+)\.(\d+)\.[0-9a-f]{8}\.tmp\z/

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

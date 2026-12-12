require "./refusal"
require "./tree"

module Muta
  module Runner
    # One run per working tree.
    #
    # A second run on the same tree mutates the files the first is
    # testing. The clean-tree guard cannot catch it: the tree is clean for
    # the whole of a run's baseline (burl's bash runner, 2026-10-30).
    module Lock
      NAME = "muta-cr-run.lock"

      # Holds the tree's run lock, or refuses with 14. The answer keeps
      # the lock for as long as it stays open.
      #
      # The lock is `flock` on a file in the tree's git directory, so it
      # never shows in `git status`, and a linked worktree has one of its
      # own. The kernel drops it when the descriptor is closed, however
      # the run ends, SIGKILL included. The descriptor is not inherited.
      # If it were, a spec worker that outlived a killed run would hold
      # the lock, and `--resume` would refuse with 14 before it could end
      # that worker. The resumed run ends what is left once it holds the
      # lock (`Run#recover`). The file is never removed, because
      # a run that removed it would let a third run lock a new file of the
      # same name while a second still held the old one.
      def self.take(dir : String) : File
        ok, text = Tree.git(dir, ["rev-parse", "--absolute-git-dir"])
        raise Refusal.new("#{dir} is not a git tree, so its run lock has no place to live", 14) unless ok
        path = File.join(text.strip, NAME)
        file = File.open(path, "a")
        begin
          file.flock_exclusive(blocking: false)
        rescue IO::Error
          file.close
          raise Refusal.new("#{dir} is in use: another run holds #{path} (`fuser -v` on it names the " \
                            "process). Two runs on one tree each mutate the files the other is testing. " \
                            "Wait for it to finish, or use another worktree", 14)
        end
        file.close_on_exec = true
        file
      rescue ex : File::Error
        raise Refusal.new("cannot open the run lock: #{ex.message}", 14)
      end
    end
  end
end

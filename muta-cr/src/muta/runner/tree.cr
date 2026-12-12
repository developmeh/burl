require "./refusal"

module Muta
  module Runner
    # The working tree a run mutates, read and restored through git.
    module Tree
      def self.git(dir : String, args : Array(String)) : {Bool, String}
        captured = IO::Memory.new
        status = Process.run("git", ["-C", dir] + args, output: captured, error: Process::Redirect::Close)
        {status.success?, captured.to_s}
      rescue ex : File::Error
        raise Refusal.new("git is not on PATH (#{ex.message})", 3)
      end

      def self.head(dir : String) : String
        ok, text = git(dir, ["rev-parse", "HEAD"])
        raise Refusal.new("#{dir} is not a git tree with a HEAD", 3) unless ok
        text.strip
      end

      # `git status --porcelain` over the whole tree, less the untracked
      # paths the runner itself writes (`runner_paths`, globs relative to
      # the project).
      def self.dirt(dir : String, runner_paths : Array(String)) : Array(String)
        ok, text = git(dir, ["status", "--porcelain"])
        raise Refusal.new("git status failed in #{dir}", 3) unless ok
        text.lines.reject do |l|
          path = l[3..]? || ""
          l.starts_with?("?? ") && runner_paths.any? { |p| runner_path?(p, path) }
        end
      end

      # A pattern ending in `/` names a directory and everything under
      # it. Any other is a glob over the whole path.
      def self.runner_path?(pattern : String, path : String) : Bool
        return path.starts_with?(pattern) || path + "/" == pattern if pattern.ends_with?('/')
        File.match?(pattern, path)
      end

      # Refuses unless the tree is exactly what git says it should be.
      # Checked before the baseline as well as after each mutant: a
      # mutation an earlier run left on disk makes the baseline absorb
      # that mutant's kills, and every later mutant is then a double
      # mutant.
      def self.assert_clean(dir : String, runner_paths : Array(String), at : String) : Nil
        dirt = dirt(dir, runner_paths)
        return if dirt.empty?
        raise Refusal.new("tree dirty #{at}:\n#{dirt.join("\n")}", 3)
      end

      # Restores every tracked file. Unconditional, so it is correct after
      # a crash as well as after a loop that is still sane. Untracked and
      # ignored files stay: a root's vendored `lib/` is one.
      def self.restore(dir : String) : Nil
        git(dir, ["checkout", "--", "."])
      end
    end
  end
end

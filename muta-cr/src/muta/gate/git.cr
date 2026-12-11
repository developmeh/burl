module Muta
  module Gate
    module Git
      record Result, ok : Bool, text : String

      # `git -C dir args`, with GIT_NO_REPLACE_OBJECTS set when `real` is
      # true so a `git replace` cannot stand in for a measured commit.
      def self.run(dir : String, args : Array(String), real : Bool = false) : Result
        captured = IO::Memory.new
        env = real ? {"GIT_NO_REPLACE_OBJECTS" => "1"} : nil
        status = Process.run("git", ["-C", dir] + args, env: env, output: captured, error: IO::Memory.new)
        Result.new(status.success?, captured.to_s)
      rescue File::NotFoundError
        raise Refusal.new("git is not on PATH", 2)
      end

      # The full sha `ref` names, or nil.
      def self.commit(dir : String, ref : String, real : Bool = false) : String?
        r = run(dir, ["rev-parse", "-q", "--verify", "#{ref}^{commit}"], real)
        r.ok ? r.text.strip : nil
      end
    end
  end
end

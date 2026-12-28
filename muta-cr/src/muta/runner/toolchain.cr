require "file_utils"
require "./refusal"
require "./supervise"
require "./entry"
require "./suite_text"

module Muta
  module Runner
    # One root's compiler, entered once.
    #
    # `resolve` runs the root's toolchain prefix a single time, in the
    # clean tree, and keeps the environment it gives. Every later command
    # runs in that environment directly. A prefix that evaluates the
    # project for every command pays for it per mutant: burl's
    # `nix develop <worktree>` copied the mutated tree into the store each
    # time, 6,621 copies and 434 GiB, and filled the disk at mutant 5,624
    # of 6,122 (lenovo-server, 2026-10-30).
    class Toolchain
      getter root : Root
      getter env : Hash(String, String)

      def initialize(@root : Root, @env : Hash(String, String))
      end

      # `cache` is the run's private compiler cache and `tmp` its
      # temporary directory. Both are set over whatever the toolchain
      # exports: a dev shell may name a temporary directory it removes
      # when it exits.
      def self.resolve(root : Root, cache : String, tmp : String, base : Hash(String, String)) : Toolchain
        env = base.dup
        unless root.toolchain.empty?
          # The environment goes to a file and not to a pipe: a dev shell
          # may print a greeting on the way in, and it would be read as
          # the first variable's name.
          Dir.mkdir_p(tmp)
          file = File.join(tmp, "toolchain-#{root.name}.env")
          err = IO::Memory.new
          argv = root.toolchain + ["sh", "-c", %(env -0 > "$0"), file]
          # Entered with the run's temporary directory as its own: what
          # the prefix leaves behind is then the run's to remove. Each
          # `nix develop` leaves a `nix-shell.*` and a `nix-develop-*`
          # directory (measured 2026-12-12, nix 2.34.6).
          entry = base.merge({"TMPDIR" => tmp})
          status = begin
            Process.run(argv[0], argv[1..], env: entry, clear_env: true, chdir: root.root,
              input: Process::Redirect::Close, output: Process::Redirect::Close, error: err)
          rescue ex : File::Error
            raise Refusal.new("cannot enter #{root.name}'s toolchain (#{root.toolchain.join(" ")}): #{ex.message}", 13)
          end
          env = {} of String => String
          (File.exists?(file) ? File.read(file) : "").split('\0').each do |pair|
            name, eq, value = pair.partition('=')
            env[name] = value unless eq.empty? || name.empty?
          end
          File.delete?(file)
          unless status.success? && env.has_key?("PATH")
            raise Refusal.new("cannot enter #{root.name}'s toolchain (#{root.toolchain.join(" ")}): it exited " \
                              "#{status.exit_code? || "by a signal"} and gave #{env.size} variables.\n" \
                              "#{err.to_s.lines.last(5).join("\n")}", 13)
          end
        end
        env["CRYSTAL_CACHE_DIR"] = cache
        %w(TMPDIR TMP TEMP TEMPDIR).each { |name| env[name] = tmp }
        new(root, env)
      end

      # `crystal` as the kept environment finds it. A command is looked
      # up on the PATH of the process that starts it, which is muta-cr's
      # own and may hold another Crystal or none.
      def compiler : String
        Process.find_executable("crystal", @env["PATH"]?) ||
          raise Refusal.new("no `crystal` on #{@root.name}'s toolchain PATH (#{@env["PATH"]?})", 9)
      end

      enum Built
        Built
        Stillborn
      end

      # Compiles `target` (the entry, or one spec file) without
      # generating code, in the kept environment and never behind the
      # toolchain prefix. STILLBORN is the compiler's own refusal, read
      # off its own line: Crystal's errors open `Error:`. Any other
      # failure refuses, because a toolchain that cannot start would
      # otherwise score every remaining mutant STILLBORN, which the chain
      # subtracts from the denominator as "the compiler caught it".
      def build(target : String, log : String) : Built
        cmd = [compiler, "build", "--no-codegen", target]
        status = File.open(log, "w") do |sink|
          Process.run(cmd[0], cmd[1..], env: @env, clear_env: true, chdir: @root.root,
            input: Process::Redirect::Close, output: sink, error: sink)
        end
        return Built::Built if status.success?
        return Built::Stillborn if SuiteText.read(log).matches?(/^Error:/m)
        raise Refusal.new("the build exited #{status.exit_code? || "by a signal"} with no compiler " \
                          "'Error:' line (#{log}). That is not a mutant the compiler refused; scoring it " \
                          "STILLBORN would drop it from the denominator as one.\n" \
                          "#{SuiteText.lines(log).last(5).join("\n")}", 9)
      rescue ex : File::Error
        raise Refusal.new("cannot run #{@root.name}'s compiler: #{ex.message}", 9)
      end

      # Runs the root's specs, or one spec file, into `dir`: stdout.log,
      # output.xml, and the limits' readings. Answers the exit status.
      #
      # `--junit_output` names a file. Given a directory that exists,
      # `crystal spec` runs, prints its examples, exits 0 and writes no
      # XML (Crystal 1.19.1, 2026-09-14), and a run with no XML reads as
      # one where nothing failed.
      #
      # With `only`, each a `file:line`, the same program is compiled and
      # runs just the examples at those lines. They follow the directory or
      # the file they are in: alone, they would be all that is compiled.
      # `--location` cannot name them, because `crystal spec` takes an
      # argument ending in `.cr:<line>` for a file and leaves the option
      # without its value (Crystal 1.21.0).
      def spec(target : String?, dir : String, supervised : Supervised, only : Array(String) = [] of String) : Int32
        FileUtils.rm_rf(dir)
        Dir.mkdir_p(dir)
        cmd = [compiler, "spec", "--no-color"]
        cmd << "--link-flags" << @root.link_flags.join(" ") unless @root.link_flags.empty?
        cmd << "--junit_output" << File.join(dir, "output.xml")
        cmd << target if target
        cmd << "spec" if target.nil? && !only.empty?
        cmd.concat(only)
        supervised.run(cmd, chdir: @root.root, env: @env,
          log: File.join(dir, "stdout.log"), readings: File.join(dir, "readings.tsv"))
      end
    end
  end
end

require "./project"
require "./gate/results"
require "./gate/chain"
require "./gate/survivors"
require "./gate/ratchet"
require "./gate/parity"

module Muta
  # The release gate: the survivors file a run writes, the chain of stage
  # counts it prints, and the ratchet that reads the file at tag time.
  module Gate
    module CLI
      USAGE = <<-TEXT
          muta-cr survivors [--config FILE] RESULTS WORKTREE COMMIT POPULATION
              Write the survivors file for a run's RESULTS, measured at COMMIT,
              which must be WORKTREE's clean HEAD. POPULATION is `whole` or
              `sample <what was drawn>`.
          muta-cr chain RESULTS
              Print a run's chain of stage counts.
          muta-cr ratchet fresh   [--config FILE] SURVIVORS WORKTREE
          muta-cr ratchet tag     [--config FILE] SURVIVORS NOTES WORKTREE
          muta-cr ratchet audit   SURVIVORS DECISIONS
          muta-cr ratchet compare OLD NEW
              Is the file about this tree; may this tree be tagged; is every
              survivor ruled; what moved between two whole-tree files.
          muta-cr parity OLD NEW EXPLAINED
              Two results files for one sample, row against row. Every
              difference must have a `site<TAB>column<TAB>why` row in EXPLAINED.
        TEXT

      def self.parity(argv : Array(String), stdout : IO, stderr : IO) : Int32
        return usage(stderr) unless argv.size == 3
        Parity.compare(argv[0], argv[1], argv[2], stdout)
        0
      rescue ex : Refusal
        refuse(stderr, ex)
      end

      def self.survivors(argv : Array(String), stdout : IO, stderr : IO) : Int32
        config, args = config_and_args(argv)
        return usage(stderr) unless args.size == 4
        project = load(config, required: false)
        o = Survivors::Options.new(
          results: args[0], worktree: args[1], at: args[2], population: args[3],
          header: project.try(&.survivors_header) || Survivors::HEADER,
          runner_paths: project.try(&.runner_paths) || [] of String)
        written = IO::Memory.new
        Survivors.write(o, written)
        stdout << written
        0
      rescue ex : Refusal
        refuse(stderr, ex)
      end

      def self.chain(argv : Array(String), stdout : IO, stderr : IO) : Int32
        return usage(stderr) unless argv.size == 1
        stdout << Chain.new(Results.read(argv[0]))
        0
      rescue ex : Refusal
        refuse(stderr, ex)
      end

      def self.ratchet(argv : Array(String), stdout : IO, stderr : IO) : Int32
        verb = argv.first?
        config, args = config_and_args(argv[1..]? || [] of String)
        case {verb, args.size}
        when {"fresh", 2}
          stdout.puts "muta-cr: #{Ratchet.fresh(args[0], args[1], policy(config))}"
        when {"tag", 3}
          stdout.puts "muta-cr: #{Ratchet.tag(args[0], args[1], args[2], policy(config))}"
        when {"audit", 2}
          stdout.puts "muta-cr: #{Ratchet.audit(args[0], args[1], stdout)}"
        when {"compare", 2}
          Ratchet.compare(args[0], args[1], stdout)
        else
          return usage(stderr)
        end
        0
      rescue ex : Refusal
        refuse(stderr, ex)
      end

      private def self.policy(config : String?) : Ratchet::Policy
        gate = load(config, required: true).try(&.gate) ||
               raise ConfigError.new("the config has no `gate:` section, which fresh and tag read")
        Ratchet::Policy.new(gate.release_files, gate.unmeasured_marker)
      end

      private def self.config_and_args(argv : Array(String)) : {String?, Array(String)}
        config = nil
        args = [] of String
        i = 0
        while i < argv.size
          if argv[i] == "--config" && i + 1 < argv.size
            config = argv[i + 1]
            i += 2
          else
            args << argv[i]
            i += 1
          end
        end
        {config, args}
      end

      private def self.load(config : String?, required : Bool) : Project?
        path = config || Project.find_config
        if path.nil?
          raise ConfigError.new("no --config given and no muta-cr.yml at or above #{Dir.current}") if required
          return nil
        end
        Project.load(path)
      end

      private def self.usage(stderr : IO) : Int32
        stderr.puts "Usage:\n#{USAGE}"
        1
      end

      private def self.refuse(stderr : IO, ex : Refusal) : Int32
        stderr.puts "muta-cr: REFUSING -- #{ex.message}"
        ex.status
      end
    end
  end
end

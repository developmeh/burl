require "option_parser"
require "./run"

module Muta
  module Runner
    module CLI
      USAGE = <<-TEXT
          muta-cr run [--config FILE] --sites FILE --out DIR [--full-budget N]
                      [--deadline SECONDS] [--mem-max-mb N] [--mem-arm auto|scope|sampled]
                      [--floor N] [--resume] [--chunk N] [--min-free-mb N]
                      [--baseline-key KEY]
              Build and run each mutant of a sites file against the project's
              clean tree, and write one verdict per site to DIR/results.tsv.
              --resume goes on from the rows DIR already holds. --chunk N
              stops after N mutants, with status 18 while sites remain.
              --baseline-key KEY uses the baseline an earlier start in DIR took
              under the same KEY, when nothing it rests on has changed.
        TEXT

      def self.run(argv : Array(String), stdout : IO, stderr : IO, env : Hash(String, String) = ENV.to_h) : Int32
        config = nil
        sites = nil
        dest = nil
        budget = nil
        deadline = 1800
        mem_max = 8192
        arm = "auto"
        floor = 100
        resume = false
        chunk = nil
        min_free = 2048_i64
        key = nil
        bad = false
        OptionParser.parse(argv) do |p|
          p.on("--config FILE", "") { |v| config = v }
          p.on("--sites FILE", "") { |v| sites = v }
          p.on("--out DIR", "") { |v| dest = v }
          p.on("--full-budget N", "") { |v| budget = v.to_i? || (bad = true; nil) }
          p.on("--deadline SECONDS", "") { |v| deadline = v.to_i? || (bad = true; 0) }
          p.on("--mem-max-mb N", "") { |v| mem_max = v.to_i? || (bad = true; 0) }
          p.on("--mem-arm ARM", "") { |v| arm = v }
          p.on("--floor N", "") { |v| floor = v.to_i? || (bad = true; 0) }
          p.on("--resume", "") { resume = true }
          p.on("--chunk N", "") { |v| chunk = v.to_i? || (bad = true; nil) }
          p.on("--min-free-mb N", "") { |v| min_free = v.to_i64? || (bad = true; 0_i64) }
          p.on("--baseline-key KEY", "") { |v| key = v }
          p.unknown_args { |args| bad = true unless args.empty? }
          p.invalid_option { bad = true }
          p.missing_option { bad = true }
        end
        sites_file = sites
        out_dir = dest
        if bad || sites_file.nil? || out_dir.nil? || deadline <= 0 || mem_max <= 0 || floor < 0 ||
           min_free < 0 || chunk.try(&.<=(0)) || key.try(&.empty?) ||
           !{"auto", "scope", "sampled"}.includes?(arm)
          stderr.puts "Usage:\n#{USAGE}"
          return 1
        end
        path = config || Project.find_config ||
               raise ConfigError.new("no --config given and no muta-cr.yml at or above #{Dir.current}")
        project = Project.load(path)

        # The kernel's cap where a scope can be had, the sampled one
        # elsewhere. `auto` prints which, so a run's log says how its cap
        # was held.
        mem_arm = case arm
                  when "scope"   then MemArm::Scope
                  when "sampled" then MemArm::Sampled
                  else                Supervised.scope_available? ? MemArm::Scope : MemArm::Sampled
                  end
        stdout.puts "memory cap: #{mem_max} MB, #{mem_arm.scope? ? "held by a systemd scope" : "sampled"}"
        limits = Limits.new(deadline: deadline.seconds, mem_max_mb: mem_max, arm: mem_arm)
        Run.new(Run::Options.new(project, sites_file, out_dir, budget, limits, floor, env, stdout, stderr,
          resume: resume, chunk: chunk, min_free_mb: min_free, baseline_key: key)).run
      rescue ex : Refusal
        stderr.puts "muta-cr: REFUSING -- #{ex.message}"
        ex.status
      end
    end
  end
end

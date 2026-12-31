require "digest/sha256"
require "json"
require "./outcome"

module Muta
  module Runner
    # A baseline kept in the output directory, so a run started again
    # under the same `--baseline-key` compares against it instead of
    # running the unmutated suite once more.
    #
    # The record is written into the baseline's own directory after the
    # suite has passed whole. Taking a baseline empties that directory
    # first, so one that is cut short leaves no record behind.
    module Kept
      FILE = "kept.json"

      # One root's baseline as the rows name it. `reused` is whether an
      # earlier start of the run took it.
      record Baseline, id : String, taken : Time, reused : Bool do
        def age(now : Time) : Int64
          (now - taken).total_seconds.to_i64
        end
      end

      class Record
        include JSON::Serializable
        getter id : String
        getter taken : Int64
        getter cases : Int32
        getter conditions : Hash(String, String)

        def initialize(@id, @taken, @cases, @conditions)
        end
      end

      # Variables that differ between two starts with nothing changed: the
      # first four are systemd's (MANAGERPID changes at a reboot, the others at
      # every start), the last is the temporary directory
      # `nix develop` makes (compared on 2026-12-28, nix 2.34.6). Any other
      # difference counts, so an unknown one costs a baseline and never
      # hides a change.
      VOLATILE = %w(INVOCATION_ID JOURNAL_STREAM SYSTEMD_EXEC_PID MANAGERPID NIX_BUILD_TOP)

      def self.fresh(root : String, taken : Time) : Baseline
        Baseline.new("#{root}-#{taken.to_utc.to_s("%Y%m%dT%H%M%SZ")}", taken, false)
      end

      # What must be equal for a baseline to be used again. A variable's
      # value is held as its digest: an environment may carry a secret.
      def self.conditions(key : String, commit : String, compiler : String, root : Root,
                          env : Hash(String, String), limits : Limits) : Hash(String, String)
        held = {
          "key"        => key,
          "commit"     => commit,
          "compiler"   => "#{File.realpath(compiler)} #{Digest::SHA256.new.file(compiler).hexfinal}",
          "link flags" => root.link_flags.join(" "),
          "memory cap" => "#{limits.mem_max_mb} #{limits.arm}",
          "deadline"   => limits.deadline.total_seconds.to_s,
        }
        env.each { |name, value| held["env #{name}"] = Digest::SHA256.hexdigest(value) unless VOLATILE.includes?(name) }
        held
      end

      # The baseline kept in `dir`, or why it is not to be used.
      def self.find(dir : String, conditions : Hash(String, String)) : Baseline | String
        path = File.join(dir, FILE)
        return "none is kept" unless File.exists?(path)
        rec = Record.from_json(File.read(path))
        differ = (rec.conditions.keys | conditions.keys).select { |k| rec.conditions[k]? != conditions[k]? }
        return "#{rec.id} was taken with another #{differ.join(", ")}" unless differ.empty?
        n = Outcome.testcases(dir)
        return "#{rec.id} recorded #{rec.cases} testcases and its files hold #{n}" if n != rec.cases
        Baseline.new(rec.id, Time.unix(rec.taken), true)
      rescue ex : JSON::ParseException
        "#{path} does not parse"
      end

      def self.keep(dir : String, baseline : Baseline, cases : Int32, conditions : Hash(String, String)) : Nil
        path = File.join(dir, FILE)
        File.write("#{path}.new", Record.new(baseline.id, baseline.taken.to_unix, cases, conditions).to_json)
        File.rename("#{path}.new", path)
      end
    end
  end
end

module Muta
  # Muta::Oracle -- decides killed / survived by comparing the
  # FAILING-EXAMPLE IDENTITY SET against a baseline.
  #
  # BAKED-IN REQUIREMENT: a mutant is killed only when an example fails
  # that did NOT fail in the baseline -- identity by example NAME, split by
  # `<failure>` (assertion kill) vs `<error type=...>` (exception kill) from
  # `crystal spec --junit_output`. NEVER a count, NEVER mere presence of an
  # exception.
  #
  # Rationale for identity-not-presence: a mutant where BOTH the original
  # (baseline) and the mutant raise is a REAL difference caught by identity
  # (the SET of failing names differs) and MISSED by presence (the error
  # count is 1 in both). Take the baseline immediately before each run.
  module Oracle
    enum Outcome
      Pass
      Failure # assertion: <failure>
      Error   # exception: <error type=...>
    end

    record Example,
      classname : String,
      name : String,
      outcome : Outcome,
      error_type : String? = nil do
      # Stable identity across runs.
      def id : String
        "#{classname}::#{name}"
      end

      def failing? : Bool
        outcome != Outcome::Pass
      end
    end

    # ------------------------------------------------------------------
    # Pure: parse one JUnit output.xml into examples.
    # ------------------------------------------------------------------
    def self.parse(xml : String) : Array(Example)
      out = [] of Example
      # Match each <testcase ...>...</testcase> OR a self-closing
      # <testcase .../>. Grab attributes, then look for a child failure/error.
      xml.scan(/<testcase\b([^>]*?)(\/>|>(.*?)<\/testcase>)/m) do |m|
        attrs = m[1]
        body = m[3]? || ""
        classname = attr(attrs, "classname") || ""
        name = attr(attrs, "name") || ""
        if body =~ /<failure\b/
          out << Example.new(classname, name, Outcome::Failure)
        elsif body =~ /<error\b([^>]*)>/
          etype = attr($1, "type")
          out << Example.new(classname, name, Outcome::Error, etype)
        else
          out << Example.new(classname, name, Outcome::Pass)
        end
      end
      out
    end

    private def self.attr(s : String, key : String) : String?
      if s =~ /\b#{key}="([^"]*)"/
        $1
      end
    end

    # Set of failing example ids in a run.
    def self.failing_ids(xml : String) : Set(String)
      parse(xml).select(&.failing?).map(&.id).to_set
    end

    # ------------------------------------------------------------------
    # The verdict.
    # ------------------------------------------------------------------
    enum KillKind
      Survived
      KilledByAssertion # only newly-failing <failure>s
      KilledByException # only newly-failing <error>s
      KilledByBoth      # newly-failing of both kinds
    end

    record Verdict,
      kind : KillKind,
      newly_failing : Array(Example) do
      def killed? : Bool
        kind != KillKind::Survived
      end
    end

    # Compare a mutant run against the baseline run. Killed iff some example
    # fails in the mutant that did NOT fail in the baseline.
    def self.verdict(baseline_xml : String, mutant_xml : String) : Verdict
      baseline_failing = failing_ids(baseline_xml)
      mutant = parse(mutant_xml)

      newly = mutant.select { |e| e.failing? && !baseline_failing.includes?(e.id) }
      if newly.empty?
        return Verdict.new(KillKind::Survived, newly)
      end

      has_assert = newly.any? { |e| e.outcome == Outcome::Failure }
      has_error = newly.any? { |e| e.outcome == Outcome::Error }
      kind =
        if has_assert && has_error
          KillKind::KilledByBoth
        elsif has_assert
          KillKind::KilledByAssertion
        else
          KillKind::KilledByException
        end
      Verdict.new(kind, newly)
    end
  end
end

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
      # Each <testcase ...>...</testcase> OR a self-closing <testcase .../>.
      # Grab attributes, then look for a child failure/error.
      each_testcase(xml) do |attrs, body|
        body ||= ""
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

    # Each `<testcase` in `xml`, as the rest of its opening tag and its
    # body, or nil for a self-closing one. It walks by byte offset
    # rather than by a regex: one failure's message can run to megabytes
    # (a spec printing a whole `Bytes` diff, 2,500,039 lines on
    # 2026-12-14), and a lazy `.*?` across it exceeds PCRE's match
    # limit. Crystal's formatter escapes every message and backtrace, so
    # a literal `</testcase>` only ever closes a row. It finds the rows
    # `Runner::Outcome.testcases` counts, `<testcase` for `<testcase`.
    def self.each_testcase(xml : String, &) : Nil
      at = 0
      while start = xml.byte_index("<testcase", at)
        from = start + "<testcase".bytesize
        close = xml.byte_index('>', from) || break
        if xml.byte_at(close - 1) == '/'.ord
          yield xml.byte_slice(from, close - 1 - from), nil
          at = close + 1
        elsif stop = xml.byte_index("</testcase>", close)
          yield xml.byte_slice(from, close - from), xml.byte_slice(close + 1, stop - close - 1)
          at = stop + "</testcase>".bytesize
        else
          at = close + 1
        end
      end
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

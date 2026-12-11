require "spec"

# muta-cr :: assert-aspect prototype
#
# Wraps Crystal's expectation entry points so that every assertion reports,
# per call: the actual value it received, the matcher struct that judged it,
# the matcher's expected argument (when it carries one), and whether it
# passed. From that log we ENUMERATE assertions and TAG which matchers are
# structurally loose. We do not claim a loose matcher is "wrong" -- that is a
# human's judgement. The aspect only makes the (value, matcher) observable.

module Muta
  # An emitted record for one assertion site.
  record Obs,
    file : String,
    line : Int32,
    negated : Bool?,
    matcher : String,
    klass : String, # LOOSE | PARTIAL | TIGHT (structural class of the matcher)
    expected : String,
    actual : String,
    passed : Bool

  # Collected in order, dumped as a table at exit.
  @@log = [] of Obs

  # Heuristic for "loose" -- stated so it is auditable, not a verdict on the
  # test. A matcher is classed by the SHAPE of its pass-set (the set of actual
  # values that satisfy it):
  #
  #   LOOSE   : pass-set is a coarse partition by a property (nil-ness,
  #             truthiness, type membership). Its size is effectively unbounded
  #             and independent of any expected argument. Under `should_not`
  #             be_nil the pass-set is "everything except nil" -- maximal.
  #   PARTIAL : pass-set is constrained structurally but not pinned -- substring,
  #             membership, prefix/suffix, emptiness, an order comparison.
  #   TIGHT   : pass-set pins the actual to one value (==), one identity (same?),
  #             or a narrow numeric band, keyed off a concrete expected argument.
  LOOSE_MATCHERS = %w(
    Spec::BeNilExpectation
    Spec::BeTruthyExpectation
    Spec::BeFalseyExpectation
    Spec::BeAExpectation
  )
  PARTIAL_MATCHERS = %w(
    Spec::ContainExpectation
    Spec::MatchExpectation
    Spec::StartWithExpectation
    Spec::EndWithExpectation
    Spec::BeEmptyExpectation
    Spec::Be
  )

  def self.classify(matcher_name : String) : String
    base = matcher_name.split('(').first # strip generic args, e.g. Foo(Int32) -> Foo
    return "LOOSE" if LOOSE_MATCHERS.any? { |m| base == m || base.starts_with?(m) }
    return "PARTIAL" if PARTIAL_MATCHERS.any? { |m| base == m || base.starts_with?(m) }
    "TIGHT"
  end

  def self.expected_of(expectation) : String
    if expectation.responds_to?(:muta_expected)
      expectation.muta_expected.inspect
    else
      "—" # em dash: matcher carries no expected argument
    end
  end

  # The one place an assertion is recorded. `matched` is the raw match result
  # computed once by the caller; `negated` says whether we were on the
  # should_not path (pass == !matched).
  def self.observe(actual, expectation, negated : Bool?, matched : Bool, file : String, line : Int32)
    m = expectation.class.name
    passed = negated ? !matched : matched
    obs = Obs.new(
      file: file, line: line, negated: negated,
      matcher: m, klass: classify(m),
      expected: expected_of(expectation),
      actual: actual.inspect, passed: passed,
    )
    @@log << obs
    STDERR.puts "MUTA ASSERT #{File.basename(obs.file)}:#{obs.line} " \
                "negated=#{obs.negated} matcher=#{obs.matcher} " \
                "class=#{obs.klass} expected=#{obs.expected} " \
                "actual=#{obs.actual} passed=#{obs.passed}"
  end

  # Fallback path for matchers whose `should` overload we cannot replace
  # (generic overloads with a free type var -- see RESULT.md). We wrap the
  # matcher's own #match instead, so we still see (value, matcher, expected)
  # but not negation or the call site.
  def self.observe_match(actual, expectation, matched : Bool)
    m = expectation.class.name
    obs = Obs.new(
      file: "(match-hook)", line: 0, negated: nil,
      matcher: m, klass: classify(m),
      expected: expected_of(expectation),
      actual: actual.inspect, passed: matched,
    )
    @@log << obs
    STDERR.puts "MUTA ASSERT (match-hook) " \
                "negated=? matcher=#{obs.matcher} " \
                "class=#{obs.klass} expected=#{obs.expected} " \
                "actual=#{obs.actual} matched=#{matched}"
  end

  def self.dump
    STDERR.puts
    STDERR.puts "==== MUTA ENUMERATION (#{@@log.size} assertions observed) ===="
    @@log.each do |o|
      flag = o.klass == "LOOSE" ? "  <== WEAK MATCHER (loose pass-set)" : ""
      STDERR.printf("  %-7s %-28s negated=%-5s actual=%-24s expected=%-8s pass=%s%s\n",
        o.klass, o.matcher.split("(").first.sub("Spec::", ""),
        o.negated, o.actual, o.expected, o.passed, flag)
    end
    loose = @@log.count { |o| o.klass == "LOOSE" }
    STDERR.puts "---- #{loose} of #{@@log.size} assertions use a LOOSE matcher ----"
    STDERR.puts "NOTE: 'loose' is a structural tag on the matcher's pass-set, NOT a"
    STDERR.puts "      claim that the assertion is wrong. That call is a human's."
  end
end

Spec.after_suite { Muta.dump }

# --- expose the expected argument each matcher struct carries -----------------
struct Spec::EqualExpectation(T)
  def muta_expected
    @expected_value
  end
end

struct Spec::BeExpectation(T)
  def muta_expected
    @expected_value
  end
end

struct Spec::CloseExpectation(T, D)
  def muta_expected
    @expected_value
  end
end

struct Spec::ContainExpectation(T)
  def muta_expected
    @expected_value
  end
end

struct Spec::MatchExpectation(T)
  def muta_expected
    @expected_value
  end
end

struct Spec::StartWithExpectation(T)
  def muta_expected
    @expected_value
  end
end

struct Spec::EndWithExpectation(T)
  def muta_expected
    @expected_value
  end
end

struct Spec::BeAExpectation(T)
  def muta_expected
    T
  end

  # Universal fallback hook: every should/should_not path calls #match, so
  # wrapping match here catches be_a even though its should overload resists
  # replacement.
  def match(actual_value)
    matched = actual_value.is_a?(T)
    ::Muta.observe_match(actual_value, self, matched)
    matched
  end
end

# --- the hook: reimplement every should/should_not overload -------------------
# Bodies are copied verbatim from stdlib spec/expectations.cr (Crystal 1.18.2),
# with a single Muta.observe(...) call spliced in before the pass/fail branch so
# the match result is computed exactly once.
module Spec::ObjectExtensions
  def should(expectation : Spec::BeAExpectation(T), failure_message : String? = nil, *, file = __FILE__, line = __LINE__) : T forall T
    matched = expectation.match self
    Muta.observe(self, expectation, negated: false, matched: matched, file: file, line: line)
    if matched
      self.is_a?(T) ? self : (raise "Bug: expected #{self} to be a #{T}")
    else
      failure_message ||= expectation.failure_message(self)
      fail(failure_message, file, line)
    end
  end

  def should(expectation, failure_message : String? = nil, *, file = __FILE__, line = __LINE__)
    matched = expectation.match self
    Muta.observe(self, expectation, negated: false, matched: matched, file: file, line: line)
    unless matched
      failure_message ||= expectation.failure_message(self)
      fail(failure_message, file, line)
    end
  end

  def should_not(expectation : Spec::BeAExpectation(T), failure_message : String? = nil, *, file = __FILE__, line = __LINE__) forall T
    matched = expectation.match self
    Muta.observe(self, expectation, negated: true, matched: matched, file: file, line: line)
    if matched
      failure_message ||= expectation.negative_failure_message(self)
      fail(failure_message, file, line)
    else
      self.is_a?(T) ? (raise "Bug: expected #{self} not to be a #{T}") : self
    end
  end

  def should_not(expectation : Spec::BeNilExpectation, failure_message : String? = nil, *, file = __FILE__, line = __LINE__)
    matched = expectation.match self
    Muta.observe(self, expectation, negated: true, matched: matched, file: file, line: line)
    if matched
      failure_message ||= expectation.negative_failure_message(self)
      fail(failure_message, file, line)
    else
      self.not_nil!
    end
  end

  def should_not(expectation, failure_message : String? = nil, *, file = __FILE__, line = __LINE__)
    matched = expectation.match self
    Muta.observe(self, expectation, negated: true, matched: matched, file: file, line: line)
    if matched
      failure_message ||= expectation.negative_failure_message(self)
      fail(failure_message, file, line)
    end
  end
end

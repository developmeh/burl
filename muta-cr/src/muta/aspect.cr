require "spec"
require "./aspect/classifier"

# Muta::Aspect -- observe (value, matcher, expected) per assertion and
# ENUMERATE structurally-loose matchers. It NEVER judges which loose
# matchers are "wrong"; that is a subject judgement, not machine-readable.
# It enumerates, tags structurally, and prints the disclaimer.
#
# This file is INJECTED into a target's spec suite (the target requires
# it), not linked into muta-cr's library core -- it reopens Crystal's Spec
# matcher structs, which only makes sense where `require "spec"` is present.
#
# PREREQUISITE FIX (honored): wrap the matcher STRUCT's `#match` uniformly
# via `previous_def`, rather than reopening `Object#should`. The generic
# `should(be_a(T)) : T forall T` overload CANNOT be replaced by
# module-reopening (both defs coexist and stdlib's wins), so a should-layer
# hook silently misses every `be_a` assertion -- and an assertion with no
# call-site line cannot be attributed to a site. That is an ORACLE HOLE,
# not merely a reporting gap. Every should/should_not path funnels through
# `expectation.match`, so wrapping match catches ALL of them; `caller`
# recovers both the call site and negation (nearest `should`/`should_not`
# frame) uniformly.
module Muta
  module Aspect
    record Obs,
      file : String,
      line : Int32,
      negated : Bool?,
      matcher : String,
      klass : String,
      expected : String,
      actual : String,
      passed : Bool

    @@log = [] of Obs

    def self.reset
      @@log.clear
    end

    def self.log : Array(Obs)
      @@log
    end

    # The one place an assertion is recorded. `matched` is the raw match
    # result (from previous_def); `expected` is the matcher's expected arg
    # rendered by the caller (or "—" when the matcher carries none). Site
    # and negation are recovered from `caller`.
    #
    # `matched` is NOT constrained to Bool: a matcher's #match may return a
    # truthy non-Bool -- `MatchExpectation#match` returns `=~`'s `Int32?` --
    # exactly as `should`'s own `unless expectation.match self` treats it.
    def self.observe(actual, expectation, matched, expected : String)
      site_file, site_line, negated = call_site
      matched = !!matched
      m = expectation.class.name
      passed = negated.nil? ? matched : (negated ? !matched : matched)
      obs = Obs.new(
        file: site_file, line: site_line, negated: negated,
        matcher: m, klass: Classifier.classify(m),
        expected: expected, actual: actual.inspect, passed: passed,
      )
      @@log << obs
      STDERR.puts "MUTA ASSERT #{File.basename(obs.file)}:#{obs.line} " \
                  "negated=#{obs.negated} matcher=#{obs.matcher} " \
                  "class=#{obs.klass} expected=#{obs.expected} " \
                  "actual=#{obs.actual} passed=#{obs.passed}"
      obs
    end

    # Parse `caller` for negation and the assertion's call site. Every
    # should/should_not path is `... -> should/should_not -> match`, so the
    # site is the frame IMMEDIATELY ABOVE the should/should_not frame -- and
    # its method name gives the negation. This is filename-agnostic (it does
    # NOT assume a `_spec.cr` suffix); the fallback is the first frame that
    # is neither the crystal stdlib nor this hook file.
    FRAME = /^(?<file>.*?):(?<line>\d+):\d+ in '(?<method>.*)'$/

    def self.call_site : {String, Int32, Bool?}
      frames = caller
      frames.each_with_index do |frame, i|
        if (md = FRAME.match(frame)) && (md["method"] == "should" || md["method"] == "should_not")
          negated = (md["method"] == "should_not")
          # The caller of should/should_not is the assertion's site.
          if (nxt = frames[i + 1]?) && (nm = FRAME.match(nxt))
            return {nm["file"], nm["line"].to_i, negated}
          end
          return {"(unknown)", 0, negated}
        end
      end
      # No should frame found (unusual): first non-stdlib, non-hook frame.
      frames.each do |frame|
        if (md = FRAME.match(frame)) && !stdlib_or_hook?(md["file"])
          return {md["file"], md["line"].to_i, nil}
        end
      end
      {"(unknown)", 0, nil}
    end

    private def self.stdlib_or_hook?(file : String) : Bool
      file.includes?("/crystal/spec/") || File.basename(file) == "aspect.cr"
    end

    def self.dump
      STDERR.puts
      STDERR.puts "==== MUTA ENUMERATION (#{@@log.size} assertions observed) ===="
      @@log.each do |o|
        flag = o.klass == "LOOSE" ? "  <== WEAK MATCHER (loose pass-set)" : ""
        STDERR.printf("  %-7s %-28s negated=%-5s actual=%-26s expected=%-10s pass=%s%s\n",
          o.klass, o.matcher.split('(').first.sub("Spec::", ""),
          o.negated, o.actual, o.expected, o.passed, flag)
      end
      loose = @@log.count { |o| o.klass == "LOOSE" }
      STDERR.puts "---- #{loose} of #{@@log.size} assertions use a LOOSE matcher ----"
      STDERR.puts "NOTE: 'loose' is a structural tag on the matcher's pass-set, NOT a"
      STDERR.puts "      claim that the assertion is wrong. That call is a human's."
    end
  end
end

# after_suite, NOT at_exit: Spec runs examples inside its OWN at_exit, and
# at_exit handlers are LIFO, so an at_exit registered after `require "spec"`
# fires BEFORE any example runs and sees zero assertions (proto finding).
Spec.after_suite { Muta::Aspect.dump }

# ---------------------------------------------------------------------------
# Uniform match-wrap. Each reopen calls `previous_def` for the real match
# logic (works across the stdlib boundary, verified), then records the
# observation with the matcher's expected arg (or "—" when it has none).
# ---------------------------------------------------------------------------
struct Spec::EqualExpectation(T)
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, @expected_value.inspect); m
  end
end

struct Spec::BeExpectation(T)
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, @expected_value.inspect); m
  end
end

struct Spec::CloseExpectation(T, D)
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, "#{@expected_value.inspect}±#{@delta}"); m
  end
end

struct Spec::Be(T)
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, "#{@op} #{@expected_value.inspect}"); m
  end
end

struct Spec::MatchExpectation(T)
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, @expected_value.inspect); m
  end
end

struct Spec::ContainExpectation(T)
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, @expected_value.inspect); m
  end
end

struct Spec::StartWithExpectation(T)
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, @expected_value.inspect); m
  end
end

struct Spec::EndWithExpectation(T)
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, @expected_value.inspect); m
  end
end

struct Spec::BeAExpectation(T)
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, T.to_s); m
  end
end

struct Spec::BeNilExpectation
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, "—"); m
  end
end

struct Spec::BeTruthyExpectation
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, "—"); m
  end
end

struct Spec::BeFalseyExpectation
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, "—"); m
  end
end

struct Spec::BeEmptyExpectation
  def match(actual_value)
    m = previous_def
    ::Muta::Aspect.observe(actual_value, self, m, "—"); m
  end
end

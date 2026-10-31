require "spec"

# Pending by kind: what plantuml-spec's pending count is made of, printed
# by the suite itself (plan 318, lane-puml-metric, 1a).
#
# The pending count alone does not say how much of the spec is done:
# most pending examples are pending by design -- an `@oracle` scenario
# runs in `plantumlChecks.plantuml-oracle`, a transcript that records no utxt
# picture has nothing to compare -- and only a few are work. So every
# pending example is put in exactly one kind below, the kinds are
# printed one per line after the summary, and their sum is checked
# against the spec runner's own pending count.
#
# **A pending example that fits no kind fails the suite**, listing it.
# A new reason to pend is a new kind of example, and a tally that put it
# in "other" would let the count grow with nobody reading why. Name it
# here instead. `spec/fixtures/pending_tally/` holds the control:
# `pending_tally_spec.cr` runs it with an unnamed reason and sees it
# fail.
#
# The reason read is the `pending!` message for an example that pended
# while running, and the description for one declared `pending`, whose
# runners put the reason in brackets at its end. Crystal's spec reports
# a pending example without its message, so `pending!` is wrapped below
# to keep it.
module PendingTally
  record Kind, name : String, pattern : Regex

  # In order; the first match wins. Each pattern is written against the
  # exact text its runner produces, so a reworded reason fails loudly
  # rather than drifting into a neighbouring kind.
  KINDS = [
    Kind.new("@oracle: runs in plantumlChecks.plantuml-oracle, not here",
      /\(@oracle\)\z/),
    Kind.new("@unmeasured: needs a measurement, not code",
      /\(@unmeasured\)\z/),
    Kind.new("@renderer: waits on a step definition or a parser step",
      /\(@renderer: (no definition yet for .*|.* is a parser step|When .*)\)\z/),
    Kind.new("@renderer: the layout or a fold refuses its diagram by name",
      /\A\S+\.feature:\d+: .* -- (the layout refuses it: |message \d+: not implemented: )/),
    Kind.new("F1: a claim about something the SVG draws nowhere",
      / -- holds of the shard's SVG \(F1\): /),
    Kind.new("text art: the transcript records no utxt claim",
      / records no utxt picture, fragment or row\)?\z/),
    Kind.new("text art: the oracle refuses the diagram too",
      /(\A|: )not drawn in text art yet: a refused diagram\z/),
    Kind.new("text art: a construct refused by name",
      /(\A|: )not drawn in text art yet: (?!a refused diagram\z)/),
    Kind.new("text art: the transcript's source is not one of its fences",
      /: its source is not a fence of its transcript\)?\z/),
    Kind.new("text art: burl differs from the oracle on purpose (a D row)",
      /: \d\d D\d+: .*\)?\z/),
    Kind.new("text art: waits on a shard step definition",
      /\(no shard step: .*\)\z/),
    Kind.new("parser: a source the oracle rejects is not refused yet",
      / refuses T\d+, which the oracle rejects -- area \d+, /),
    Kind.new("parser: raises on a transcript probe",
      / parses T\d+ without raising -- area \d+, /),
  ]

  class_property last_reason : String? = nil

  def self.kind_of(reason : String) : Kind?
    KINDS.find { |k| k.pattern.matches?(reason) }
  end

  class Formatter < Spec::Formatter
    @counts = Hash(String, Int32).new(0)
    @unclassified = [] of {String, String}
    @total = 0

    def report(result)
      reason = PendingTally.last_reason
      PendingTally.last_reason = nil
      return unless result.kind.pending?
      @total += 1
      text = (reason || result.description).gsub(/\s+/, " ")
      if kind = PendingTally.kind_of(text)
        @counts[kind.name] += 1
      else
        @unclassified << {"#{result.file}:#{result.line}", text}
      end
    end

    def finish(elapsed_time, aborted)
      own = @cli.root_context.results_for(:pending).size
      @io.puts
      @io.puts "pending by kind: #{@total} pending (the runner counts #{own})"
      KINDS.each { |k| @io.puts "pending by kind: #{@counts[k.name].to_s.rjust(5)}  #{k.name}" }
      @io.puts "pending by kind: #{@unclassified.size.to_s.rjust(5)}  fits no kind"
      @unclassified.each { |where, text| @io.puts "pending by kind: unclassified #{where} -- #{text}" }

      problems = [] of String
      problems << "#{@unclassified.size} pending example(s) fit no kind; name the kind in spec/pending_tally.cr" unless @unclassified.empty?
      problems << "the kinds sum to #{@total}, the runner counts #{own} pending" unless @total == own
      return if problems.empty?
      msg = problems.join("; ")
      @io.puts "pending by kind: FAILED: #{msg}"
      @cli.root_context.report(:fail, "pending by kind: #{msg}", __FILE__, __LINE__, nil,
        Spec::AssertionFailed.new(msg, __FILE__, __LINE__))
    end
  end
end

module Spec::Methods
  # Crystal's own, keeping the message for the tally.
  def pending!(msg = "Cannot run example", file = __FILE__, line = __LINE__)
    PendingTally.last_reason = msg.to_s
    raise Spec::ExamplePending.new(msg, file, line)
  end
end

# `Spec.cli` is the runner's own (undocumented) object; `Spec.add_formatter`,
# the same call, is deprecated as internal and warns at every compile.
Spec.cli.add_formatter(PendingTally::Formatter.new(Spec.cli))

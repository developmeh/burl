require "spec"

# The examples a move of the picture oracle left drawing as the version
# before it did (plan 1354, M1). The target is the version
# `picture-oracle.pin` names first, and BEFORE is the one it names third,
# set by the move that fills the list. Each example is listed in
# `oracle_expected_diff.tsv` under the cause a re-earn slice fixes, and
# runs twice through `check`:
#
# 1. against BEFORE's recording, kept beside its fixture as
#    `<name>.<BEFORE>.svg`, or against BEFORE's jar for a live oracle
#    example. It must pass, as it did before the move, so a change that
#    breaks the example for any other reason is red here;
# 2. against the target's recording or jar. It must fail, with the
#    message the list records for it. Passing means a slice re-earned it,
#    and failing differently means it differs for some other reason.
#
# An example whose fixtures are not listed runs once, against the target.
# `oracle_expected_diff_spec.cr` holds the list itself: its counts, its
# baselines, and the version every recording names.
module OracleExpected
  PIN      = File.read(Path[__DIR__, "..", "picture-oracle.pin"]).split
  TARGET   = PIN[0]
  BEFORE   = PIN[2]?
  FIXTURES = Path[__DIR__, "fixtures"]
  LIST     = Path[__DIR__, "oracle_expected_diff.tsv"]

  # One line of the list: the key (a fixture's path under `fixtures/`, a
  # feature scenario's `file:line`, or `F1 ` and a corpus body's
  # `inspect`), the spec file that checks it, the cause, and a message an
  # example reading it fails with against the target. A key read by two
  # examples that fail differently has a line for each, under one cause.
  record Entry, key : String, file : String, cause : String, message : String

  ENTRIES = begin
    h = {} of String => Array(Entry)
    File.read_lines(LIST).each_with_index do |line, i|
      next if line.empty? || line.starts_with?('#')
      cols = line.split('\t')
      raise "#{LIST}:#{i + 1}: want 4 tab-separated columns, got #{cols.size}" unless cols.size == 4
      # An empty message would match any failure against the target.
      raise "#{LIST}:#{i + 1}: #{cols[0]} has an empty message" if cols[3].strip.empty?
      e = Entry.new(cols[0], cols[1], cols[2], cols[3])
      if (prior = h[e.key]?) && prior.first.cause != e.cause
        raise "#{LIST}:#{i + 1}: #{e.key} is listed under #{prior.first.cause} and #{e.cause}"
      end
      (h[e.key] ||= [] of Entry) << e
    end
    h
  end

  @@baseline = Set(String).new
  @@live_baseline = false
  # The listed keys a `check` ran, and the spec files that called `check`
  # at all, so a run can name a listed key no example reached.
  class_getter used = Set(String).new
  class_getter files = Set(String).new

  # The fixture at `path`: the target's recording, or BEFORE's while `check`
  # runs the example's first pass.
  def self.read(path : Path | String) : String
    File.read(@@baseline.includes?(key(path)) ? baseline(path) : path)
  end

  def self.key(path : Path | String) : String
    Path[path].relative_to(FIXTURES).to_s
  end

  def self.baseline(path : Path | String) : Path
    before = BEFORE || raise "#{LIST.basename} lists #{key(path)}, but picture-oracle.pin names no version before the target"
    p = Path[path]
    p.parent / "#{p.stem}.#{before}#{p.extension}"
  end

  # Whether a live oracle run should use BEFORE's jar: true only in the
  # first pass of a listed live example (`OracleSteps.invoke` reads it).
  def self.live_baseline? : Bool
    @@live_baseline
  end

  # Runs an example whose fixtures (or live key) are `keys`, as the header
  # says. Every key of one example is listed, or none is.
  def self.check(*keys : String, file = __FILE__, &) : Nil
    @@files << File.basename(file)
    listed = keys.to_a.select { |k| ENTRIES.has_key?(k) }
    if listed.empty?
      yield
      return
    end
    unless listed.size == keys.size
      fail "#{keys.join(", ")}: only #{listed.join(", ")} listed in #{LIST.basename}; list every fixture of the example or none"
    end
    @@used.concat(listed)
    begin
      @@baseline.concat(keys.to_a.reject(&.includes?(':')).reject(&.starts_with?("F1 ")))
      @@live_baseline = keys.any? { |k| k.includes?(':') || k.starts_with?("F1 ") }
      yield
    rescue ex
      fail "#{keys.join(", ")} against #{BEFORE}, which it is still measured against: #{ex.message}"
    ensure
      @@baseline.clear
      @@live_baseline = false
    end
    message = nil
    begin
      yield
    rescue ex
      message = ex.message.to_s
    end
    if (path = ENV["ORACLE_EXPECTED_RECORD"]?) && !path.empty?
      File.open(path, "a") { |f| f.puts "#{keys.join(" + ")}\t#{(message || "PASSED").inspect}" }
      return
    end
    entries = listed.flat_map { |k| ENTRIES[k] }
    if message.nil?
      fail "#{keys.join(", ")} now draws as #{TARGET} does: re-earned, so take #{keys.size == 1 ? "it" : "them"} off #{LIST.basename} and delete the #{BEFORE} baseline"
    end
    unless entries.any? { |e| message.includes?(e.message) }
      fail "#{keys.join(", ")} differs from #{TARGET}, but not by #{entries.map(&.cause).uniq.join(" or ")} (#{entries.first.message.inspect}): #{message}"
    end
  end

  # The listed keys whose spec file ran a `check` and which no `check` ran:
  # a key that names no fixture or scenario an example reads.
  def self.unused : Array(String)
    ENTRIES.compact_map { |k, es| k if files.includes?(es.first.file) && !used.includes?(k) }
  end
end

# A listed key no example ran is a named failure in the run's summary, as
# `ui/spec/support/leak_guard.cr` reports one: `Spec.cli.root_context.report`
# is `:nodoc:` in Crystal 1.21.0 and has no public counterpart, and an
# `exit` here would drop the summary of every other failure (burl-support,
# 2026-11-17).
Spec.after_suite do
  unless (unused = OracleExpected.unused).empty?
    ex = Spec::AssertionFailed.new("no example ran #{unused.join(", ")}", __FILE__, __LINE__)
    Spec.cli.root_context.report(:fail, "every key #{OracleExpected::LIST.basename} lists is run by an example", __FILE__, __LINE__, nil, ex)
  end
end

require "./spec_helper"
require "./gherkin/reader"
require "./gherkin/steps"
require "./gherkin/folds/*"

# The Gherkin features in `../features/`, run against `PlantUML.parse`.
#
# One example per scenario, named `<file>: <scenario title>` and located
# at the scenario's line in its feature file, so a failure names the
# claim and where it is written.
#
# **What runs.** A scenario runs when it is tagged `@parser`, or when
# it carries none of `@renderer`, `@oracle`, `@unmeasured` (the
# `@differs` and `@defect` scenarios that assert today's parser without
# also saying `@parser`). It runs only if every `When` it has is `When
# it is parsed`; one that asks for the layout or the oracle is pending.
# Everything else is pending: counted and named, never executed.
#
# **A step with no definition fails its scenario**, naming the step. It
# is never skipped: a scenario that ran half its claims and passed would
# read exactly like one that ran them all.
module FeatureRunner
  DIR = Path[__DIR__, "..", "features"].normalize

  NOT_PARSER = {"renderer", "oracle", "unmeasured"}

  # nil when the scenario runs, or why it is pending.
  def self.pending_reason(sc : Gherkin::Scenario) : String?
    return layout_pending_reason(sc) if sc.tag?("renderer") && !sc.tag?("parser")
    unless sc.tag?("parser")
      if tag = sc.tags.find { |t| NOT_PARSER.includes?(t) }
        return "@#{tag}"
      end
    end
    if other = sc.steps.find { |s| s.keyword == "When" && s.text != "it is parsed" }
      return "When #{other.text}"
    end
    nil
  end

  # A @renderer scenario runs when its only When is `When it is laid out`
  # and every step README.md's vocabulary has is defined: the folds need
  # no pixels. Otherwise it is pending, saying which. A step in no
  # vocabulary section is not a reason to wait -- the scenario runs and
  # fails on it, as a parser scenario would. Its other tags do not decide
  # it: on a @renderer scenario, @oracle means it also reproduces a
  # transcript.
  def self.layout_pending_reason(sc : Gherkin::Scenario) : String?
    if other = sc.steps.find { |s| s.keyword == "When" && s.text != "it is laid out" }
      return "@renderer: When #{other.text}"
    end
    if missing = sc.steps.find { |s| !FeatureSteps.defined?(s.text) && matches_readme?(VOCABULARY, s) }
      return "@renderer: no definition yet for #{missing}"
    end
    # A renderer scenario that asserts a parser step cannot run on the
    # renderer's side; it waits, naming the step (plan 318, slice 1).
    if parser = sc.steps.find { |s| s.keyword != "Given" && (f = FeatureSteps.matches(s.text)).any? && f.all? { |d, _| d.side.parser? } }
      return "@renderer: #{parser} is a parser step"
    end
    nil
  end

  def self.run(sc : Gherkin::Scenario, path : String) : Nil
    world = FeatureSteps::World.new
    sc.steps.each do |step|
      begin
        FeatureSteps.run(world, step)
      rescue e : Spec::ExamplePending
        # A fold step that cannot run on this diagram (its `pending!`):
        # pending in a renderer scenario, a failure in a parser one.
        # Crystal's spec reports a pending example without its message,
        # so the reason is printed here, naming the step.
        where = "#{File.basename(path)}:#{step.line}: #{step}"
        fail "#{where}\n  pending! in a parser scenario: #{e.message}", path, step.line unless side(sc).renderer?
        STDOUT.puts "\npending: #{where} -- #{e.message}"
        pending!("#{where} -- #{e.message}", path, step.line)
      rescue e : FeatureSteps::Failure | FeatureSteps::Undefined
        fail "#{File.basename(path)}:#{step.line}: #{step}\n  #{e.message}", path, step.line
      rescue e
        fail "#{File.basename(path)}:#{step.line}: #{step}\n  raised #{e.class}: #{e.message}", path, step.line
      end
    end
  end

  def self.feature_files : Array(String)
    Dir.glob((DIR / "*.feature").to_s).sort
  end

  # `features/pat.pl`, ported: a README step line to the pattern
  # `features/check.sh` accepts step text with.
  def self.readme_pattern(line : String) : Regex
    s = line
    if s.includes?(" | ")
      parts = s.split(" | ")
      prefix, rest = parts[0], parts[1..]
      pm = /\A(.*?)(\S+)\z/.match(prefix).not_nil!
      lm = /\A(\S+)(.*)\z/.match(rest[-1]).not_nil!
      rest[-1] = lm[1]
      tail = lm[2]
      s = pm[1] + "(" + ([pm[2]] + rest).join("|") + ")" + (tail.empty? ? "" : "(#{tail})?")
    end
    s = s.gsub(/([\]\[\\.*^$+{}\/])/) { |c| "\\#{c}" }
    s = s.gsub(/<[^>]*>/, ".*")
    s = s.gsub(/\.\*,\s*\.\*,\s*\\\.\\\.\\\./, ".*(, .*)*")
    s = s.gsub("\\.\\.\\.", ".*")
    Regex.new("\\A\\s*#{s}\\s*(:)?\\s*\\z")
  end

  # The README's step lines, by the heading of the section their fence
  # sits under, read the way `check.sh` reads them.
  def self.readme_steps : Hash(String, Array(String))
    by_section = Hash(String, Array(String)).new { |h, k| h[k] = [] of String }
    section = ""
    fenced = false
    File.read_lines(DIR / "README.md").each do |line|
      if line.starts_with?("```")
        fenced = !fenced
        next
      end
      if !fenced && (m = /\A###\s+(.*)\z/.match(line))
        section = m[1]
        next
      end
      next unless fenced && line.matches?(/\A(Given|When|Then)\s/)
      by_section[section] << line.sub(/\s+#.*\z/, "").rstrip
    end
    by_section
  end

  # The README patterns the parser steps answer to: Given, the one When
  # they run, and every parser Then.
  def self.parser_patterns : Array(Regex)
    steps = readme_steps
    lines = steps["Given"] + steps["When"].select { |l| l == "When it is parsed" } +
            steps.select { |k, _| k.starts_with?("Then, for the parser") }.values.flatten
    raise "README.md: no parser step lines found" if lines.size < 40
    lines.map { |l| readme_pattern(l) }
  end

  # The README patterns the renderer steps (`FeatureSteps.renderer_step`)
  # answer to: `When it is laid out` and every renderer Then.
  def self.renderer_patterns : Array(Regex)
    steps = readme_steps
    lines = steps["When"].select { |l| l == "When it is laid out" } +
            steps.select { |k, _| k.starts_with?("Then, for the renderer") }.values.flatten
    raise "README.md: no renderer step lines found" if lines.size < 20
    lines.map { |l| readme_pattern(l) }
  end

  # The side a scenario's steps must come from: a @renderer scenario
  # without @parser is the renderer's, every other one the parser's.
  def self.side(sc : Gherkin::Scenario) : FeatureSteps::Side
    sc.tag?("renderer") && !sc.tag?("parser") ? FeatureSteps::Side::Renderer : FeatureSteps::Side::Parser
  end

  # Every step line README.md has, in any section.
  VOCABULARY = readme_steps.values.flatten.map { |l| readme_pattern(l) }

  def self.matches_readme?(patterns : Array(Regex), step : Gherkin::Step) : Bool
    {"Given", "When", "Then"}.any? { |k| patterns.any? { |p| p.matches?("#{k} #{step.text}") } }
  end
end

describe "features" do
  files = FeatureRunner.feature_files
  it "finds the feature files" do
    files.size.should be > 0
  end

  features = [] of Gherkin::Feature
  files.each do |path|
    name = File.basename(path)
    begin
      feature = Gherkin.read_file(path)
    rescue e : Gherkin::Error
      it "#{name}: is readable", file: path, line: e.line do
        fail e.message.not_nil!, path, e.line
      end
      next
    end
    features << feature

    feature.scenarios.each do |sc|
      title = "#{name}: #{sc.title}"
      if reason = FeatureRunner.pending_reason(sc)
        pending "#{title} (#{reason})", file: path, line: sc.line, tags: sc.tags do
        end
      else
        it title, file: path, line: sc.line, tags: sc.tags do
          FeatureRunner.run(sc, path)
        end
      end
    end
  end

  # The step table and README.md's vocabulary, as `check.sh` reads it,
  # agree over every step the feature files contain: no definition
  # accepts text the README's parser groups would not, and every step in
  # a scenario that runs and fits a parser-group pattern has a
  # definition. (A running step that fits no parser pattern -- an oracle
  # Then in a @parser scenario -- is the scenario's own failure.)
  # Each definition is held to its own section: a parser step to the
  # parser vocabulary, a renderer step to the renderer one, so a renderer
  # step that leaks into the parser table is overreach.
  it "the step table agrees with README.md's parser vocabulary" do
    patterns = {
      FeatureSteps::Side::Parser   => FeatureRunner.parser_patterns,
      FeatureSteps::Side::Renderer => FeatureRunner.renderer_patterns,
    }
    either = patterns.values.flatten
    overreach = [] of String
    missing = [] of String
    crossed = [] of String
    features.each do |feature|
      feature.scenarios.each do |sc|
        runs = FeatureRunner.pending_reason(sc).nil?
        sc.steps.each do |step|
          found = FeatureSteps.matches(step.text)
          readme = FeatureRunner.matches_readme?(either, step)
          where = "#{File.basename(feature.path)}:#{step.line}: #{step}"
          found.each do |d, _|
            overreach << "#{where} (a #{d.side} step)" unless FeatureRunner.matches_readme?(patterns[d.side], step)
            # A running scenario takes its steps from its own side; Given
            # is shared.
            next if !runs || step.keyword == "Given" || d.side == FeatureRunner.side(sc)
            crossed << "#{where} (a #{d.side} step in a #{FeatureRunner.side(sc)} scenario)"
          end
          missing << where if runs && readme && found.empty?
        end
      end
    end
    overreach.should eq([] of String)
    missing.should eq([] of String)
    crossed.should eq([] of String)
  end
end

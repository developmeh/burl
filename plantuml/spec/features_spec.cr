require "./spec_helper"
require "./gherkin/reader"
require "./gherkin/steps"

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

  def self.run(sc : Gherkin::Scenario, path : String) : Nil
    world = FeatureSteps::World.new
    sc.steps.each do |step|
      begin
        FeatureSteps.run(world, step)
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

  # The README patterns the runner is responsible for: Given, the one
  # When it runs, and every parser Then.
  def self.parser_patterns : Array(Regex)
    steps = readme_steps
    lines = steps["Given"] + steps["When"].select { |l| l == "When it is parsed" } +
            steps.select { |k, _| k.starts_with?("Then, for the parser") }.values.flatten
    raise "README.md: no parser step lines found" if lines.size < 40
    lines.map { |l| readme_pattern(l) }
  end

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
  it "the step table agrees with README.md's parser vocabulary" do
    patterns = FeatureRunner.parser_patterns
    overreach = [] of String
    missing = [] of String
    features.each do |feature|
      feature.scenarios.each do |sc|
        runs = FeatureRunner.pending_reason(sc).nil?
        sc.steps.each do |step|
          defined = FeatureSteps.defined?(step.text)
          readme = FeatureRunner.matches_readme?(patterns, step)
          where = "#{File.basename(feature.path)}:#{step.line}: #{step}"
          overreach << where if defined && !readme
          missing << where if runs && readme && !defined
        end
      end
    end
    overreach.should eq([] of String)
    missing.should eq([] of String)
  end
end

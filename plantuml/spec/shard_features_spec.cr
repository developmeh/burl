require "./spec_helper"
require "./gherkin/reader"
require "./gherkin/shard_steps"

# The Gherkin features in `../features/`, run against the shard's text
# art (`PlantUML::Txt`, plan 318 slice 11). No oracle runs here.
#
# **Two kinds of scenario run.** One whose `When` is `When it is run
# through the shard` runs as written, every step from `ShardSteps`. And
# the **utxt arm**: one whose one `When` is `When it is run through the
# oracle`, or `... as svg`, and that says `Then the oracle's output
# matches transcript <n> of <NN-area.md>` runs again here, with the shard
# in the oracle's place -- its `Given`, `When it is run through the
# shard`, and each of its transcript `Then`s as `Then the shard's output
# matches transcript <n> of <NN-area.md>`. The `as svg` ones are taken
# because their transcripts record utxt pictures too, and only those are
# compared. Its other `Then`s are about the oracle's run (its exit code,
# its stderr, its SVG) and are not read.
#
# A scenario is pending, naming why, when the text art does not draw its
# diagram yet (the construct `NotDrawn` names), or when a transcript it
# cites records no utxt picture or fragment to compare.
module ShardRunner
  DIR            = Path[__DIR__, "..", "features"].normalize
  SHARD_WHEN     = "it is run through the shard"
  ORACLE_WHENS   = {"it is run through the oracle", "it is run through the oracle as svg"}
  ORACLE_MATCHES = /\Athe oracle's output matches transcript (\d+) of (\S+\.md)\z/

  # The steps to run, or nil when the scenario is not this runner's.
  def self.steps(sc : Gherkin::Scenario) : Array(Gherkin::Step)?
    whens = sc.steps.select(&.keyword.==("When")).map(&.text)
    return sc.steps if whens.includes?(SHARD_WHEN)
    return nil unless whens.size == 1 && ORACLE_WHENS.includes?(whens.first)
    picked = [] of Gherkin::Step
    sc.steps.each do |s|
      if s.keyword == "Given"
        picked << s
      elsif s.keyword == "When"
        picked << Gherkin::Step.new(s.keyword, s.written, SHARD_WHEN, s.line, s.docstring)
      elsif m = ORACLE_MATCHES.match(s.text)
        picked << Gherkin::Step.new(s.keyword, s.written, "the shard's output matches transcript #{m[1]} of #{m[2]}", s.line, s.docstring)
      end
    end
    picked.any? { |s| s.text.starts_with?("the shard's output") } ? picked : nil
  end

  # Why the scenario cannot be compared, read off the documents alone.
  def self.static_reason(steps : Array(Gherkin::Step)) : String?
    steps.each do |s|
      return "no shard step: #{s}" unless ShardSteps.defined?(s.text)
      if m = /\Athe shard's output matches transcript (\d+) of (\S+\.md)\z/.match(s.text)
        if why = ShardSteps.transcript_reason(m[2], m[1])
          return why
        end
      end
    end
    nil
  end

  def self.run(steps : Array(Gherkin::Step), path : String, title : String) : Nil
    world = ShardSteps::World.new
    steps.each do |step|
      begin
        ShardSteps.run(world, step)
      rescue e : Spec::ExamplePending
        STDOUT.puts "\npending: #{title} -- #{e.message}"
        raise e
      rescue e : ShardSteps::Failure
        fail "#{File.basename(path)}:#{step.line}: #{step}\n  #{e.message}", path, step.line
      rescue e
        fail "#{File.basename(path)}:#{step.line}: #{step}\n  raised #{e.class}: #{e.message}", path, step.line
      end
    end
  end
end

describe "features against the shard's text art" do
  selected = 0
  Dir.glob((ShardRunner::DIR / "*.feature").to_s).sort.each do |path|
    name = File.basename(path)
    Gherkin.read_file(path).scenarios.each do |sc|
      steps = ShardRunner.steps(sc) || next
      selected += 1
      title = "#{name}: #{sc.title}"
      if why = ShardRunner.static_reason(steps)
        pending "#{title} (#{why})", file: path, line: sc.line do
        end
      else
        it title, file: path, line: sc.line do
          ShardRunner.run(steps, path, title)
        end
      end
    end
  end

  # 209 at 3c5bca03: the scenarios run through the oracle in pipe mode
  # that cite a transcript. A fall means the arm stopped finding them.
  it "finds the transcript-matched utxt scenarios" do
    selected.should be >= 209
  end
end

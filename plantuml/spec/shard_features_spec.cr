require "./spec_helper"
require "./gherkin/reader"
require "./gherkin/shard_steps"

# The Gherkin features in `../features/`, run against the shard's text
# art (`PlantUML::Txt`, plan 318 slice 11). No oracle runs here.
#
# **Two kinds of scenario run.** One whose `When` is `When it is run
# through the shard` runs as written, every step from `ShardSteps`. And
# the **utxt arm**: one whose one `When` (not counting the classic svg
# one, `CLASSIC_WHEN`) is `When it is run through the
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
  DIR        = Path[__DIR__, "..", "features"].normalize
  SHARD_WHEN = "it is run through the shard"
  # `OracleSteps::CLASSIC_WHEN`, spelled again because this runner loads
  # no oracle file. Its scenarios' transcripts record utxt pictures as
  # the others' do; beside another When it only says which SVG the
  # oracle's reads take, so it is not a second run here.
  CLASSIC_WHEN   = "it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture"
  ORACLE_WHENS   = {"it is run through the oracle", "it is run through the oracle as svg", CLASSIC_WHEN}
  ORACLE_MATCHES = /\Athe oracle's output matches transcript (\d+) of (\S+\.md)\z/

  # The steps to run, or nil when the scenario is not this runner's.
  def self.steps(sc : Gherkin::Scenario) : Array(Gherkin::Step)?
    whens = sc.steps.select(&.keyword.==("When")).map(&.text)
    return sc.steps if whens.includes?(SHARD_WHEN)
    whens.delete(CLASSIC_WHEN) if whens.size > 1
    return nil unless whens.size == 1 && ORACLE_WHENS.includes?(whens.first)
    picked = [] of Gherkin::Step
    sc.steps.each do |s|
      if s.keyword == "Given"
        picked << s
      elsif s.keyword == "When" && s.text == CLASSIC_WHEN && whens.first != CLASSIC_WHEN
        next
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

  # The classic When is spelled here and in `oracle_steps.cr`; a rewording
  # of one would drop its 160 scenarios from this arm (as its first
  # spelling did: 51 found, plan 318's version switch). README.md is the
  # vocabulary both answer to.
  it "spells the classic When as README.md does" do
    File.read(ShardRunner::DIR / "README.md").should contain("When #{ShardRunner::CLASSIC_WHEN}\n")
  end
end

require "./spec_helper"
require "../src/burl/mcp"
require "./rules_guide"
require "./rules_case"

# Every rule of the recipe language's spec has a case (plan note 3173,
# slice 1). `rules/spec<N>.rules` names the rules of SPEC note N, one to a
# line, made from the note because a build cannot read the notebook:
#
#     slug | state | the rule in one line
#
# `built` rules have a case in `rules/spec<N>/<slug>.case` (the format is
# at the top of rules_case.cr). `ruled` rules are not built and have none:
# building one turns its line to `built`, which then asks for the case.
# `differs` rules are built and burl does otherwise: the case says what the
# note says. Today each is a mark or a stop burl does not give, so the case
# must find none, and mending burl turns it red.
# `window` rules show only in burl's window, and no case here can see them.
# `unchecked` rules are built and nothing here can set up what they need,
# such as the real clock.

private RULES  = File.join(__DIR__, "rules")
private STATES = %w[built differs ruled window unchecked]

private record Rule, slug : String, state : String, says : String

private def rules_of(file : String) : Array(Rule)
  File.read_lines(file).reject { |l| l.blank? || l.starts_with?('#') }.map do |line|
    slug, state, says = line.split('|', 3).map(&.strip)
    Rule.new(slug, state, says)
  end
end

describe "the recipe language's rules" do
  Dir.glob(File.join(RULES, "*.rules")).sort!.each do |file|
    spec = File.basename(file, ".rules")
    rules = rules_of(file)
    cases = Dir.glob(File.join(RULES, spec, "*.case")).map { |p| File.basename(p, ".case") }

    it "#{spec}: names each rule once, in a known state" do
      rules.map(&.slug).tally.select { |_, n| n > 1 }.keys.should be_empty
      rules.reject { |r| r.state.in?(STATES) }.map(&.slug).should be_empty
    end

    it "#{spec}: has a case for every built rule, and no case for any other" do
      built = rules.select { |r| r.state.in?("built", "differs") }.map(&.slug)
      (built - cases).should be_empty
      (cases - built).should be_empty
    end

    rules.each do |rule|
      path = File.join(RULES, spec, "#{rule.slug}.case")
      next unless rule.state.in?("built", "differs") && File.exists?(path)
      it "#{spec} #{rule.slug}: #{rule.says}" do
        wrong = RulesCase.check(File.read(path))
        next wrong.should be_empty unless rule.state == "differs"
        # Each of these is a mark, a stop or a text burl does not give: once it does, red.
        wrong.join.should match(/found \[\]|got no failure| reads "/)
      end
    end
  end
end

# Every recipe the guide shows is run by a case, so one it gains has to be
# given its notes and what it leaves.
describe "the recipes guide's recipes" do
  cases = Dir.glob(File.join(RULES, "guide", "*.case")).sort!

  it "has a case for each, and no case for one the guide does not show" do
    named = cases.flat_map { |path| File.read(path).scan(/^--- guide [^\n]+? = ([^\n]+)$/m).map(&.[1].strip) }.uniq!
    (RulesGuide.blocks.keys - named).should be_empty
    (named - RulesGuide.blocks.keys).should be_empty
  end

  cases.each do |path|
    it "runs #{File.basename(path, ".case")}" do
      RulesCase.check(File.read(path)).should be_empty
    end
  end
end

require "./spec_helper"

# Plan 430, RL8 unit 5c (plan 2767, Q5; Paul, 2026-12-20: "we should
# enforce this kind of naming convention so its harder to make
# mistakes"): every step burl offers a recipe follows the family rules,
# so a new step that breaks one fails here, naming the step and the rule.
# The steps are the registry's recipe verbs, the language's reading and
# splitting steps, and burl's own verb text.

private record NamedStep, pattern : String, writes : Bool, result : BurlRecipe::Kind? do
  # The pattern's words, lowercased, each slot written `{}`.
  def words : Array(String)
    BurlRecipe::Signature.new(pattern, "x", result, BurlRecipe::Origin::BuiltIn).skeleton.split(' ')
  end

  def first_slot_kind : BurlRecipe::Kind?
    BurlRecipe::Pattern.slots(pattern).first?.try(&.kind)
  end
end

private NAMING_LISTS  = [BurlRecipe::Kind::Tasks, BurlRecipe::Kind::Rows, BurlRecipe::Kind::Attachments, BurlRecipe::Kind::Notes]
private NAMING_ACTION = %w[move make rename archive add clear set delete replace]
private NAMING_SHAPE  = %w[decompose destructure]
# The one reader not named for its list (Paul, 2026-12-21: "Find thus does
# feel better", then "so stick with find"): it finds by a name what the
# `<Kind>s of` steps list, so N1 to N3 leave it out.
# The cuts of a list are left out too (Paul, 2026-12-21, REVIEW 2890: "provide
# a way to slice the first off an array which would still be an array of 1"):
# each is one step for every kind of list, so it cannot be named for one.
private NAMING_LEFT = %w[find first last]
# Rows from makes rows, where Rows of reads a note's, so it is no clause of
# Rows of and keeps its own name (Paul, 2026-12-21, REVIEW 2867).
private NAMING_MADE   = "rows from"
private NAMING_FIELDS = %w[status project context priority due title]

# Every step a recipe can name.
private def naming_steps : Array(NamedStep)
  registry = Burl::Verbs::REGISTRY.map(&.verb_spec).select(&.recipe).map do |spec|
    NamedStep.new(spec.pattern, spec.writes, spec.result)
  end
  language = BurlRecipe::TaskSets.signatures.flat_map { |sig| [NamedStep.new(sig.pattern, false, sig.result)] + filter_steps(sig) }
  own = BurlRecipe::Stdlib::VERBS.flat_map do |_, _, text|
    BurlRecipe::Parser.note(text).blocks.map { |block| NamedStep.new(block.head, true, nil) }
  end
  registry + language + own
end

# A reader's filters, as steps the rules read (RL8 unit 6b): each form as
# the first filter after the base, and after another filter's first form
# with its `and`, as a step would write them.
private def filter_steps(sig : BurlRecipe::Signature) : Array(NamedStep)
  sig.filters.each_with_index.flat_map do |forms, k|
    other = sig.filters[(k + 1) % sig.filters.size][0][0]
    forms.flat_map do |(first, later)|
      [NamedStep.new("#{sig.pattern} #{first}", false, sig.result),
       NamedStep.new("#{sig.pattern} #{other} #{later}", false, sig.result)]
    end
  end.to_a
end

private def shape?(step : NamedStep) : Bool
  NAMING_SHAPE.includes?(step.words.first)
end

private def reader?(step : NamedStep) : Bool
  !step.writes && !shape?(step) && !NAMING_LEFT.includes?(step.words.first) && head(step) != NAMING_MADE && NAMING_LISTS.includes?(step.result)
end

# The words before the first slot: what a reader is called.
private def head(step : NamedStep) : String
  step.words.take_while(&.!=("{}")).join(' ')
end

# N1: a reader is named `<Kind>s of {x}` for the list it gives.
private def n1(steps : Array(NamedStep)) : Array(String)
  steps.select { |s| reader?(s) }.compact_map do |s|
    want = "#{s.result.to_s.downcase} of"
    "N1: #{s.pattern} gives #{s.result.to_s.downcase}, so it is named \"#{want.capitalize} {x}\"" unless head(s) == want
  end
end

# N2: one name per idea. Readers that give the same kind from a slot of
# the same kind share their name, as clauses of one step.
private def n2(steps : Array(NamedStep)) : Array(String)
  steps.select { |s| reader?(s) }.group_by { |s| {s.result, s.first_slot_kind} }.compact_map do |(result, from), group|
    names = group.map { |s| head(s) }.uniq
    next if names.size <= 1
    "N2: #{names.map { |n| "\"#{n}\"" }.join(" and ")} both give #{result.to_s.downcase} from #{from.to_s.downcase}; make them one step"
  end
end

# N3: a reader's words after its first slot are filters only: the first
# `with <field> {}` or `not in {}` (with `by {}`), each later one starting
# `and`, with or without its `with`. A field may be followed by
# `like` or `matching`, and `without` stands where `with` does (RL8 unit
# 6c). Since unit 6b the filters are read off each reader's table.
private def n3(steps : Array(NamedStep)) : Array(String)
  steps.select { |s| reader?(s) }.compact_map do |s|
    rest = s.words.skip_while(&.!=("{}")).skip(1)
    bad = filters_bad(rest)
    "N3: #{s.pattern}: #{bad}" if bad
  end
end

# How many words a field and its value take at the start of `rest`: a
# field, `like` or `matching` after it if written (RL8 unit 6c), then its
# value; nil when `rest` does not start with one.
private def field_words(rest : Array(String)) : Int32?
  return nil unless NAMING_FIELDS.includes?(rest[0]?)
  return 3 if {"like", "matching"}.includes?(rest[1]?) && rest[2]? == "{}"
  rest[1]? == "{}" ? 2 : nil
end

# Why `rest`, a reader's words after its first slot, is not filters only.
private def filters_bad(rest : Array(String)) : String?
  first = true
  until rest.empty?
    unless first
      return "a later filter starts with and" unless rest[0] == "and"
      rest = rest.skip(1)
    end
    if rest[0, 3] == ["not", "in", "{}"]
      rest = rest.skip(3)
      rest = rest.skip(2) if rest[0, 2] == ["by", "{}"]
    elsif rest[0, 2] == ["matching", "{}"]
      rest = rest.skip(2)
    elsif {"with", "without"}.includes?(rest[0]?) && (n = field_words(rest.skip(1)))
      rest = rest.skip(1 + n)
    elsif !first && (n = field_words(rest))
      rest = rest.skip(n)
    else
      return "\"#{rest.join(' ')}\" is no filter"
    end
    first = false
  end
  nil
end

# N4: a step that writes starts with an action word, and is never named
# like a reader.
private def n4(steps : Array(NamedStep)) : Array(String)
  steps.select(&.writes).compact_map do |s|
    words = s.words
    if !NAMING_ACTION.includes?(words.first)
      "N4: #{s.pattern} writes, so it starts with an action (#{NAMING_ACTION.join(", ")})"
    elsif words[1]? == "of" || (words[1]?.try(&.ends_with?('s')) && words[2]? == "of" && words.size == 4)
      "N4: #{s.pattern} writes, so it is not named like a reader"
    end
  end
end

# N5: Decompose and Destructure split a value, and are exactly those words.
private def n5(steps : Array(NamedStep)) : Array(String)
  steps.select { |s| shape?(s) }.compact_map do |s|
    "N5: #{s.pattern} splits a value, so its words are \"#{s.words.first.capitalize} {x}\"" unless s.words.size == 2 && s.words[1] == "{}"
  end
end

describe "the names of burl's own steps (plan 430, RL8 unit 5c, Q5)" do
  it "finds the steps it checks: actions, readers and their filters, splitters and burl's own verbs" do
    steps = naming_steps
    steps.count(&.writes).should be > 5
    steps.count { |s| reader?(s) }.should be > 4
    steps.count { |s| shape?(s) }.should be > 1
    # Find, First of, Last of and Rows from are left out of the readers' rules.
    left_out = steps.reject { |s| s.writes || shape?(s) || reader?(s) }.select { |s| NAMING_LISTS.includes?(s.result) }
    left_out.map(&.words.first.downcase).uniq!.should eq ["find", "first", "last", "rows"]
    # The filters are read off the table, not the patterns (RL8 unit 6b).
    steps.count { |s| reader?(s) && s.words.includes?("matching") }.should be > 1
    steps.count { |s| reader?(s) && s.words.includes?("without") }.should be > 1
  end

  it "names every reader for the list it gives (N1)" do
    n1(naming_steps).should be_empty
  end

  it "gives each idea one name (N2)" do
    n2(naming_steps).should be_empty
  end

  it "writes only filters after a reader's first slot (N3)" do
    n3(naming_steps).should be_empty
  end

  it "starts every step that writes with an action (N4)" do
    n4(naming_steps).should be_empty
  end

  it "keeps the splitting steps to their two words (N5)" do
    n5(naming_steps).should be_empty
  end

  # The controls: each rule fails on a step that breaks it, naming it.
  it "fails each rule on a step that breaks it" do
    tasks = BurlRecipe::Kind::Tasks
    n1([NamedStep.new("Open tasks of {n: note}", false, tasks)]).first.should start_with "N1: Open tasks of {n: note}"
    n2([NamedStep.new("Open tasks of {n: note}", false, tasks), NamedStep.new("Tasks of {x: note}", false, tasks)])
      .first.should start_with %(N2: "open tasks of" and "tasks of")
    n3([NamedStep.new("Tasks of {x: note} sorted {s: text}", false, tasks)]).first.should start_with "N3: Tasks of {x: note} sorted {s: text}"
    n4([NamedStep.new("Errands of {n: note}", true, nil)]).first.should start_with "N4: Errands of {n: note}"
    n4([NamedStep.new("Pin {t: task}", true, nil)]).first.should start_with "N4: Pin {t: task}"
    n5([NamedStep.new("Decompose {x: tasks} by {n: text}", false, tasks)]).first.should start_with "N5: Decompose {x: tasks} by {n: text}"
  end
end

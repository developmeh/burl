require "./spec_helper"

# Plan 430, RL8 unit 6b (design note 2788, burl-coordinator 2026-12-21):
# `Tasks of` and `Notes of` are one signature per kind, their filters read
# after the base by a small grammar, in any order, each at most once (Paul,
# plan 2767 Q3), into the slots the enumerated signatures gave. The words
# a step spells out, which the verb ink draws, are the same as before for
# every order. A filter that does not read gets a mark saying why. Each
# example says what was predicted.

private FT_TITLES = {"Inbox" => 1_i64, "Filed" => 2_i64, "Projects" => 3_i64}

private def ft_vocab(verbs = [] of {Int64, String, String}) : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { FT_TITLES[ref.target]?.as(Int64?) }
  BurlRecipe::Vocabulary.new(verbs, resolve, [] of BurlRecipe::Signature)
end

private def ft_lint(body : String, verbs = [] of {Int64, String, String}) : Array({Int32, String})
  vocabulary = ft_vocab(verbs)
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R").run
    .reject(&.info).map { |p| {p.line, p.message} }
end

# The reading of the recipe's last step: its signature's name, its slots by
# name, and the words its ink draws, as text.
private def ft_read(steps : String) : {String, Hash(String, String), Array(String)}
  body = "Recipe: R\n#{steps}"
  reads = BurlRecipe::Calls.step_reads(body, ft_vocab)
  read = reads.last
  line = body.lines[read.line - 1]
  slots = read.slots.to_h { |slot, token| {slot.name, token.text} }
  {read.signature.name, slots, read.words.map { |(start, stop)| line[start...stop] }}
end

# Tasks of's filters, each as written first and after `and`, with the
# words it spells and the slots it fills.
# The word before a filter: `and` after the first; `with` before a field
# written first; nothing before a first `not in`, `matching` or `without`.
private def ft_lead(word : String, k : Int32) : Array(String)
  return ["and"] unless k.zero?
  {"not", "matching", "without"}.includes?(word) ? [] of String : ["with"]
end

private FT_TASK_FILTERS = [
  {first: %(with status "open"), later: %(and status "open"), words: %w[status], slots: {"s" => "open"}},
  {first: %(with project "home"), later: %(and project "home"), words: %w[project], slots: {"p" => "home"}},
  {first: %(not in [[Filed]] by "Task"), later: %(and not in [[Filed]] by "Task"), words: %w[not in by], slots: {"n" => "[[Filed]]", "c" => "Task"}},
  {first: %(matching "+home"), later: %(and matching "+home"), words: %w[matching], slots: {"m" => "+home"}},
  {first: %(without status "done"), later: %(and without status "done"), words: %w[without status], slots: {"xs" => "done"}},
  {first: %(without project "fun"), later: %(and without project "fun"), words: %w[without project], slots: {"xp" => "fun"}},
]

describe "Tasks of and Notes of read their filters (RL8 unit 6b)" do
  # Predicted: one signature per kind per reader, for 228 and 10 before:
  # each takes a note, a list of notes and a list of tasks.
  it "keeps one signature per kind for each reader" do
    names = BurlRecipe::TaskSets.signatures.map(&.name)
    names.count(BurlRecipe::TaskSets::TASKS).should eq 3
    names.count(BurlRecipe::TaskSets::NOTES).should eq 3
  end

  # Predicted: every order of every set of Tasks of's filters reads as one
  # reading, for a note and for a list, with the slots the filters fill and
  # the same words drawn as the enumerated signatures drew.
  it "reads every order of Tasks of's filters, drawing the same words" do
    (1..FT_TASK_FILTERS.size).each do |n|
      FT_TASK_FILTERS.each_permutation(n) do |order|
        written = order.map_with_index { |f, k| k.zero? ? f[:first] : f[:later] }.join(' ')
        words = ["Tasks", "of"] + order.each_with_index.flat_map { |f, k| ft_lead(f[:words][0], k) + f[:words] }.to_a
        slots = order.reduce({} of String => String) { |acc, f| acc.merge(f[:slots]) }
        name, got, ink = ft_read(%(  Tasks of [[Inbox]] #{written} as got))
        name.should eq BurlRecipe::TaskSets::TASKS
        got.should eq({"x" => "[[Inbox]]"}.merge(slots))
        ink.should eq words
        _, listed, _ = ft_read(%(  Tasks of [[Inbox]] as all\n  Tasks of all #{written} as got))
        listed.should eq({"x" => "all"}.merge(slots))
      end
    end
  end

  # Predicted: Notes of's two filters, either order, and `not in` without
  # `by` for Tasks of.
  it "reads Notes of's filters and a not in with no column" do
    ft_read(%(  Notes of [[Projects]] with title "Garden" and status "live" as got))[1]
      .should eq({"x" => "[[Projects]]", "t" => "Garden", "s" => "live"})
    ft_read(%(  Notes of [[Projects]] with status "live" and title "Garden" as got))[2]
      .should eq %w[Notes of with status and title]
    ft_read(%(  Tasks of [[Inbox]] not in [[Filed]] as got))[1].should eq({"x" => "[[Inbox]]", "n" => "[[Filed]]"})
  end

  # Predicted: the approved marks, each on its line, in place of "No verb
  # reads this step."
  it "marks a filter written twice, an unknown one, one with no value, and a dangling and" do
    ft_lint(%(Recipe: R\n  Tasks of [[Inbox]] with status "open" and status "done" as got))
      .should eq [{2, "status is written twice; write each filter once."}]
    ft_lint(%(Recipe: R\n  Tasks of [[Inbox]] with color "red" as got))
      .should eq [{2, "color is no filter of Tasks of; its filters are with status, with project, not in, matching, without status, without project."}]
    ft_lint(%(Recipe: R\n  Notes of [[Projects]] with color "red" as got))
      .should eq [{2, "color is no filter of Notes of; its filters are with status, with title, with title like, with title matching, without status, without title, without title like, without title matching."}]
    ft_lint(%(Recipe: R\n  Tasks of [[Inbox]] with status as got))
      .should eq [{2, %(with status needs a value, as with status "open".)}]
    ft_lint(%(Recipe: R\n  Tasks of [[Inbox]] with status "open" and as got))
      .should eq [{2, "and needs a filter after it."}]
  end

  # Predicted: a value still gets its slot's lint.
  it "lints each filter's value as its slot did" do
    ft_lint(%(Recipe: R\n  Tasks of [[Inbox]] with project "home" and status "closed" as got))
      .should eq [{2, %(status is "open" or "done".)}]
    ft_lint(%(Recipe: R\n  Tasks of [[Inbox]] not in [[Nowhere]] as got))
      .should eq [{2, %(No note is titled "Nowhere".)}]
  end

  # Predicted (burl-coordinator, 2026-12-21: 6b changes no behavior): a
  # person's verb with the same words as the reader and one filter ties
  # with it, word for word, and the step is marked as reading two ways, as
  # it was when every order was its own signature. Whether the person's
  # verb should win is plan 2763's backlog.
  it "marks a person's verb that ties with a reader and its filter" do
    verb = {41_i64, "Status", "Verb: Tasks of {x: note} with status {s: text}\n  Doc: Mine.\n  x: a note\n  s: a word\n  Archive x"}
    marks = ft_lint(%(Recipe: R\n  Tasks of [[Inbox]] with status "open" as got), [verb])
    marks.size.should eq 1
    marks[0][0].should eq 2
    marks[0][1].should start_with "This step reads as"
    marks[0][1].should contain %("Tasks of {x: note} with status {s: text}")
  end

  # Predicted: a person's verb with more words of its own still reads as
  # itself when it is what was written.
  it "leaves a person's longer verb to itself" do
    verb = {40_i64, "Sorted", "Verb: Tasks of {x: note} sorted {by: text}\n  Doc: Sorts.\n  x: a note\n  by: how\n  Archive x"}
    reads = BurlRecipe::Calls.step_reads(%(Recipe: R\n  Tasks of [[Inbox]] sorted "due"), ft_vocab([verb]))
    reads.last.signature.note_id.should eq 40_i64
  end
end

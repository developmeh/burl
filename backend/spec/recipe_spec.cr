require "./spec_helper"
require "../src/burl/mcp"

# Plan 430, slice 2: the recipe linter, read off review 1483's frames
# (lint-marked, lint-shadow, lint-cycle) and its rulings. Each example's
# comment says what was predicted before it first ran.

# The registry's verbs, and stand-ins for verbs the frames use that no slice
# has built yet, each named apart from every real verb.
private def recipe_spec_built_ins : Array(Burl::Verbs::Spec)
  doc = Burl::Verbs::Doc.new(summary: "s", writes: "w", preview: "p")
  fake = ->(name : String, pattern : String, result : Burl::Verbs::Kind?) {
    params = Burl::Verbs.slots(pattern).map { |s| Burl::Verbs::Param.new(s.name, s.kind, s.name) }
    Burl::Verbs::Spec.new(name: name, pattern: pattern, tool: "t_#{name}", title: name, description: name,
      params: params, writes: true, sent: true, doc: doc, result: result, guards_reason: "spec")
  }
  Burl::Verbs::REGISTRY.map(&.verb_spec) + [
    fake.call("note.ensure", "Ensure note {path: text} from template {template: note}", Burl::Verbs::Kind::Note),
    fake.call("task.carry", "Carry unfinished tasks from {from: note} to {to: note}", nil),
    fake.call("note.link", "Link {note: note} from {target: note}", nil),
    fake.call("note.on", "Note on {day: date}", nil),
  ]
end

private RECIPE_TITLES = {"Daily todo" => 10_i64, "Inbox" => 11_i64, "Journal" => 12_i64}

# A vocabulary over `verbs` (id, title, body) whose links resolve against
# `RECIPE_TITLES`.
private def recipe_vocab(verbs = [] of {Int64, String, String}) : Burl::Recipe::Vocabulary
  Burl::Recipe::Vocabulary.new(verbs, ->(ref : Burl::WikiLinks::Ref) { RECIPE_TITLES[ref.target]? },
    recipe_spec_built_ins)
end

private def recipe_lint(body : String, verbs = [] of {Int64, String, String}, id : Int64? = nil, format = "recipe")
  Burl::Recipe.lint(body, format, recipe_vocab(verbs), id)
end

private def recipe_messages(body : String, verbs = [] of {Int64, String, String}, id : Int64? = nil)
  recipe_lint(body, verbs, id).map { |i| {i.line, i.message} }
end

describe Burl::Recipe do
  # Predicted: no issue. A recipe with a schedule, a binding used later
  # by name, links that resolve and a quoted path reads cleanly.
  it "passes a recipe that reads" do
    body = <<-TXT
      Recipe: Start my day
        Schedule: every weekday at 07:00
        Ensure note "Todo > {today}" from template [[Daily todo]] as today_note
        Carry unfinished tasks from "Todo > {yesterday}" to today_note
        Link today_note from [[Journal]]
      TXT
    recipe_lint(body).should be_empty
  end

  # Predicted: lint-marked's three marks, with the frame's words: the
  # misspelt schedule word and the time, the unbound name with its near
  # binding, and the binding of the wrong kind.
  it "marks lint-marked's three mistakes as the frame words them" do
    body = <<-TXT
      Recipe: Start my day
        Schedule: every weekdy at 7
        Ensure note "Todo > {today}" from template [[Daily todo]] as today_note
        Carry unfinished tasks from "Todo > {yesterday}" to todays_note
        Rename attachment today_note of today_note to "Daily {today}.png"
      TXT
    recipe_messages(body).should eq([
      {2, %("weekdy" is not a schedule word: did you mean weekday?)},
      {2, "A time is written 07:00."},
      {4, "todays_note is not bound. today_note is bound on line 3."},
      {5, "Rename attachment's {file} is an attachment; today_note is a note (line 3)."},
    ])
  end

  # Predicted: the underline covers exactly the bad token. (First
  # predicted {44, 50}, which miscounted the line; "nobody" starts at
  # column 43.)
  it "underlines the bad token's columns" do
    issue = recipe_lint("Recipe: r\n  Carry unfinished tasks from [[Inbox]] to nobody").first
    {issue.start, issue.stop}.should eq({43, 49})
  end

  # Predicted: one mark, naming the closest built-in by its first word.
  it "marks a step no verb reads, suggesting one with the same first word" do
    recipe_messages("Recipe: r\n  Rename everything").should eq([
      {2, %(No verb reads this step. Did you mean "Rename {id: note} to {title: text}"?)},
    ])
    recipe_messages("Recipe: r\n  Frob it").should eq([{2, "No verb reads this step."}])
  end

  # Predicted: of note.retitle and attachment.rename, the one with more
  # literal words wins, so this reads cleanly as the attachment rename.
  it "reads a step as the pattern with the most literal words" do
    recipe_lint(%(Recipe: r\n  Rename attachment "a.png" of [[Inbox]] to "b.png")).should be_empty
    # A reading that competes: "Note on {day: date}" and a pattern with a
    # slot where "on" is both read `Note on "{today}"`, one token per
    # element. The one with more words wins; the other would mark "on" as
    # an unbound name. (Added when a mutant choosing the fewest words
    # survived: the attachment step above has no competing reading.)
    doc = Burl::Verbs::Doc.new(summary: "s", writes: "w", preview: "p")
    loose = Burl::Verbs::Spec.new(name: "note.loose", pattern: "Note {what: text} {day: date}", tool: "t_loose",
      title: "l", description: "l", params: [Burl::Verbs::Param.new("what", Burl::Verbs::Kind::Text, "w"),
                                             Burl::Verbs::Param.new("day", Burl::Verbs::Kind::Date, "d")],
      writes: false, sent: true, doc: doc, result: nil, guards_reason: "spec")
    vocab = Burl::Recipe::Vocabulary.new(([] of {Int64, String, String}), ->(ref : Burl::WikiLinks::Ref) { nil.as(Int64?) },
      recipe_spec_built_ins + [loose])
    Burl::Recipe.lint(%(Recipe: r\n  Note on "{today}"), "recipe", vocab).should be_empty
  end

  # Predicted: a link nothing carries is marked; a link in a text slot is
  # the wrong kind.
  it "marks a link that resolves to nothing, and a link in a slot that is not a note" do
    recipe_messages(%(Recipe: r\n  Rename [[Nowhere]] to "x")).should eq([{2, %(No note is titled "Nowhere".)}])
    recipe_messages(%(Recipe: r\n  Rename [[Inbox]] to [[Journal]])).should eq([
      {2, "Rename's {title} is text; [[Journal]] is a note."},
    ])
  end

  # Predicted: binding after a verb with no result is refused by name;
  # binding a name twice is refused with the first line.
  # Predicted: a binding named like a date word is refused (burl-support,
  # slice 3: "as today" would shadow the run's day).
  it "refuses a binding named like a date word" do
    recipe_messages("Recipe: r\n  Archive [[Inbox]] as today").should eq([
      {2, "today is a date word, which every step reads as the run's day. Bind another name."},
    ])
  end

  it "refuses a binding the verb cannot give, and a name bound twice" do
    recipe_messages("Recipe: r\n  Carry unfinished tasks from [[Inbox]] to [[Journal]] as moved").should eq([
      {2, %("Carry unfinished tasks from {from: note} to {to: note}" gives nothing to bind, so "as moved" binds nothing.)},
    ])
    body = "Recipe: r\n  Archive [[Inbox]] as x\n  Archive [[Journal]] as x"
    recipe_messages(body).should eq([{3, "x is already bound on line 2. A name is bound once."}])
  end

  # Predicted: a date slot takes the date words or an ISO date.
  it "checks a date slot's value" do
    recipe_lint(%(Recipe: r\n  Note on "{today}"\n  Note on "2026-11-18")).should be_empty
    recipe_messages(%(Recipe: r\n  Note on "monday")).should eq([
      {2, %(A date is "{today}", "{yesterday}", "{tomorrow}" or "2026-11-18".)},
    ])
    recipe_messages(%(Recipe: r\n  Rename [[Inbox]] to "{tmrw}")).should eq([
      {2, "{tmrw} is not a date word (today, yesterday, tomorrow) or a bound name."},
    ])
  end

  # Predicted: lint-shadow's mark, on the name in the Verb: line.
  it "marks a verb note named like a built-in, on its name" do
    body = "Verb: Archive {folder: note}\n  Doc: d\n  folder: f\n  Archive folder"
    issues = recipe_lint(body, [{20_i64, "Archive", body}], 20_i64)
    issues.map { |i| {i.line, i.start, i.stop, i.message} }.should eq([
      {1, 6, 13, "A verb may not take a built-in's name: Archive {id: note} is burl's own (note.archive). Rename this verb."},
    ])
  end

  # Predicted: a verb note with no Doc: line and no slot line gets both
  # marks on its Verb: line (review 1483 item 2).
  it "requires a verb note's Doc: line and a line per slot" do
    body = "Verb: Tidy {folder: note}\n  Archive folder"
    recipe_messages(body, [{20_i64, "Tidy", body}], 20_i64).should eq([
      {1, %(A verb note needs a "Doc:" line under its Verb: line, saying what it does.)},
      {1, %({folder} needs a line under the Doc: line saying what it means: "folder: ...".)},
    ])
  end

  # Predicted: lint-cycle's mark on Tidy, and the mirror mark on Sweep
  # (item 7: every verb on the cycle), each spelling the whole cycle.
  it "marks every verb on a cycle, each naming the whole cycle" do
    tidy = "Verb: Tidy {folder: note}\n  Doc: d\n  folder: f\n  Sweep folder"
    sweep = "Verb: Sweep {folder: note}\n  Doc: d\n  folder: f\n  Tidy folder"
    verbs = [{20_i64, "Tidy", tidy}, {21_i64, "Sweep", sweep}]
    recipe_messages(tidy, verbs, 20_i64).should eq([
      {4, "Cycle: Tidy calls Sweep (here), and Sweep calls Tidy (Sweep, line 4). A verb may not reach itself."},
    ])
    recipe_messages(sweep, verbs, 21_i64).should eq([
      {4, "Cycle: Sweep calls Tidy (here), and Tidy calls Sweep (Tidy, line 4). A verb may not reach itself."},
    ])
    recipe_messages("Recipe: r\n  Tidy [[Inbox]]", verbs).should eq([
      {2, "Tidy reaches a cycle (Tidy -> Sweep -> Tidy), so this step cannot run."},
    ])
  end

  # Predicted: a chain one deeper than MAX_DEPTH is marked at the call;
  # one at the limit is not.
  it "marks calls that nest deeper than the limit" do
    limit = Burl::Recipe::MAX_DEPTH
    verbs = (0..limit).map do |i|
      call = i < limit ? "\n  V#{i + 1}" : "\n  Archive [[Inbox]]"
      {100_i64 + i, "V#{i}", "Verb: V#{i}\n  Doc: d#{call}"}
    end
    recipe_lint("Recipe: r\n  V1", verbs).should be_empty
    recipe_messages("Recipe: r\n  V0", verbs).map(&.[1]).first.should start_with("Verbs nest #{limit + 1} deep from here (V0 > V1")
  end

  # Predicted: a Schedule: line is a schedule only in a recipe; cron is
  # checked field by field.
  it "checks the Schedule: grammar and its cron escape hatch" do
    recipe_lint(%(Recipe: r\n  Schedule: a day starts\n  Schedule: cron "0 7 * * 1-5")).should be_empty
    recipe_lint("Recipe: r\n  Schedule: every monday at 23:59").should be_empty
    recipe_messages("Recipe: r\n  Schedule: every monday at 24:00").should eq([{2, "A time is written 07:00."}])
    recipe_messages("Recipe: r\n  Schedule: every fortnight").map(&.[1]).first.should start_with(%("fortnight" is not a schedule word: one of day,))
    recipe_messages(%(Recipe: r\n  Schedule: cron "61 7 * *")).should eq([
      {2, "A cron expression has five fields (minute hour day month weekday); this has 4."},
    ])
    recipe_messages(%(Recipe: r\n  Schedule: cron "61 7 * * 1-9")).should eq([
      {2, %(In this cron expression the minute "61" is not 0-59, *, a range, a list or a step, and the day of week "1-9" is not 0-7, *, a range, a list or a step.)},
    ])
    recipe_messages("Verb: V\n  Doc: d\n  Schedule: a day starts", [{30_i64, "V", "x"}], 30_i64).should eq([
      {3, "A verb runs when it is called; a schedule belongs in a recipe note."},
    ])
  end

  # Predicted (ADR-0061): `Skip if missed` is a recipe line like
  # `Schedule:`, not a step: clean beside a Schedule: line, marked without
  # one (nothing to skip), and a schedule line, so marked in a verb. The
  # document reads both lines back.
  it "reads a Skip if missed line beside a Schedule: line" do
    recipe_lint("Recipe: r\n  Schedule: every weekday\n  Skip if missed").should be_empty
    recipe_messages("Recipe: r\n  Skip if missed").should eq([
      {2, "Skip if missed needs a Schedule: line: there is no schedule to miss."},
    ])
    recipe_messages("Verb: V\n  Doc: d\n  Skip if missed", [{30_i64, "V", "x"}], 30_i64).should eq([
      {3, "A verb runs when it is called; a schedule belongs in a recipe note."},
    ])
    doc = BurlRecipe::Parser.note("Recipe: r\n  Schedule: every monday at 07:00\n  Skip if missed")
    BurlRecipe::Schedule.skip_if_missed?(doc).should be_true
    BurlRecipe::Schedule.rule_of(doc).not_nil!.latest(Time.utc(2026, 11, 26, 9)).should eq(Time.utc(2026, 11, 23, 7))
    plain = BurlRecipe::Parser.note("Recipe: r\n  Schedule: every monday")
    BurlRecipe::Schedule.skip_if_missed?(plain).should be_false
    BurlRecipe::Schedule.rule_of(BurlRecipe::Parser.note("Recipe: r\n  Archive x")).should be_nil
  end

  # Plan 430, "Recipe header and keywords" (Paul, 2026-11-28): `Schedule:`
  # replaces the `When` schedule line, while schedules are unreleased. An
  # old line is marked with its own words rewritten, and schedules
  # nothing.
  it "marks an old When schedule line with the Schedule: line to write, and schedules nothing" do
    recipe_messages("Recipe: r\n  When every day at 07:30\n  Archive [[Inbox]]").should eq([
      {2, %(Write this schedule as "Schedule: every day at 07:30".)},
    ])
    recipe_messages("Recipe: r\n  When a day starts").should eq([
      {2, %(Write this schedule as "Schedule: a day starts".)},
    ])
    recipe_messages(%(Recipe: r\n  When cron "0 9 * * 1-5")).should eq([
      {2, %(Write this schedule as "Schedule: cron "0 9 * * 1-5"".)},
    ])
    old = BurlRecipe::Parser.note("Recipe: r\n  When every day at 07:30\n  Archive [[Inbox]]")
    BurlRecipe::Schedule.rule_of(old).should be_nil
    # Its Skip if missed has nothing to skip.
    recipe_messages("Recipe: r\n  When every day\n  Skip if missed").map(&.[1]).should contain(
      "Skip if missed needs a Schedule: line: there is no schedule to miss.")
  end

  it "reads a Schedule: line as the rule, words and cron alike" do
    doc = BurlRecipe::Parser.note("Recipe: r\n  Schedule: every weekday at 07:00\n  Archive [[Inbox]]")
    BurlRecipe::Schedule.rule_of(doc).not_nil!.latest(Time.utc(2026, 11, 28, 9)).should eq(Time.utc(2026, 11, 27, 7))
    cron = BurlRecipe::Parser.note(%(Recipe: r\n  Schedule: cron "0 9 * * 1-5"))
    BurlRecipe::Schedule.rule_of(cron).not_nil!.latest(Time.utc(2026, 11, 28, 9)).should eq(Time.utc(2026, 11, 27, 9))
    recipe_messages("Recipe: r\n  Schedule:").should eq([
      {2, %(A schedule says when: "Schedule: a day starts", "Schedule: every weekday at 07:00" or "Schedule: cron \\"0 7 * * 1-5\\"".)},
    ])
  end

  # Gherkin keywords may prefix a step (Paul, 2026-11-28: "ok 1 seems
  # right"), and carry no meaning ("1 yes"): a step reads as the words
  # after one. So the same step lints and runs the same with or without
  # it, the marks moved only by the prefix's width.
  it "reads a step led by Given, When, Then or And as the step after it" do
    steps = [%(Rename [[Inbox]] to "Inbox {today}" as box), "Archive box", "Archive todays_box", "Frob [[Inbox]]"]
    bare = "Recipe: r\n" + steps.map { |s| "  #{s}" }.join('\n')
    plain_issues = recipe_lint(bare)
    plain_issues.size.should eq(2) # the unbound name, and the step no verb reads: the control
    plain_plan = Burl::Recipe::Run.plan("Recipe: r\n" + steps[0, 2].map { |s| "  #{s}" }.join('\n'), "recipe", recipe_vocab, nil)
      .as(Array(Burl::Recipe::Run::Step))
    %w[Given When Then And].each do |word|
      led = "Recipe: r\n" + steps.map { |s| "  #{word} #{s}" }.join('\n')
      shift = word.size + 1
      recipe_lint(led).map { |i| {i.line, i.start - shift, i.stop - shift, i.message} }
        .should eq(plain_issues.map { |i| {i.line, i.start, i.stop, i.message} })
      plan = Burl::Recipe::Run.plan("Recipe: r\n" + steps[0, 2].map { |s| "  #{word} #{s}" }.join('\n'), "recipe", recipe_vocab, nil)
        .as(Array(Burl::Recipe::Run::Step))
      plan.map { |s| {s.line, s.signature.pattern, s.slots.map { |slot, token| {slot.name, token.text} }, s.bind} }
        .should eq(plain_plan.map { |s| {s.line, s.signature.pattern, s.slots.map { |slot, token| {slot.name, token.text} }, s.bind} })
    end
    # In a fence too.
    recipe_lint("```recipe\nThen Archive [[Inbox]]\n```", format: "markdown").should be_empty
    # Only the capitalized word, as Gherkin writes it, and only with a step
    # after it: a bare keyword is a step no verb reads.
    recipe_messages("Recipe: r\n  and Archive [[Inbox]]").map(&.[1]).should eq(["No verb reads this step."])
    recipe_messages("Recipe: r\n  When").map(&.[1]).should eq(["No verb reads this step."])
    BurlRecipe::Steps.keyword_prefix("Then  Archive x").should eq(6)
    BurlRecipe::Steps.keyword_prefix("Then ").should be_nil
    BurlRecipe::Steps.keyword_prefix("Thence x").should be_nil
  end

  # Paul, 2026-11-28: "lets go with Docs as thats whate have already". A
  # recipe's description is a `Doc:` line under `Recipe:`, the verb note's
  # word, and it is not a step: not linted, not run, not offered steps.
  it "reads a recipe's Doc: line as its description, not a step" do
    body = "Recipe: Tidy\n  Doc: Clears the inbox each weekday morning.\n  Schedule: every weekday at 07:00\n  Archive [[Inbox]]"
    recipe_lint(body).should be_empty
    meta = BurlRecipe::Parser.note(body).export.not_nil!.lines.compact_map(&.as?(BurlRecipe::Meta))
    meta.to_h { |m| {m.key, m.value} }["Doc"]?.should eq("Clears the inbox each weekday morning.")
    # Under the Schedule: line as well: the meta lines come in any order.
    recipe_lint("Recipe: Tidy\n  Schedule: every weekday\n  Doc: d\n  Archive [[Inbox]]").should be_empty
    Burl::Recipe::Complete.step_line?(body, "recipe", 1).should be_false
    Burl::Recipe::Complete.step_line?(body, "recipe", 3).should be_true
    steps = Burl::Recipe::Run.plan(body, "recipe", recipe_vocab, nil).as(Array(Burl::Recipe::Run::Step))
    steps.map(&.line).should eq([4])
    # A recipe has no slots, so a `<word>: meaning` line is not a doc line.
    recipe_messages("Recipe: r\n  folder: x").map(&.[0]).should eq([2])
  end

  # Predicted: a markdown note's ```recipe fences are linted with the
  # note's own line numbers, and its prose is not.
  it "lints a markdown note's recipe fences on the note's lines" do
    body = "Screenshots pile up.\n\n```recipe\nArchive [[Nowhere]]\n```\nFrob prose"
    recipe_lint(body, format: "markdown").map { |i| {i.line, i.message} }.should eq([
      {4, %(No note is titled "Nowhere".)},
    ])
  end

  # Plan 430 backlog (n): `Recipe.fences` opened on any line reading
  # ```recipe and tracked no other fence, so a recipe quoted as an example
  # inside a longer backtick fence, or a ~~~ fence, was linted as if it
  # were live. Predicted: only a ```recipe fence at the top level is one;
  # quoted inside another fence it is that fence's text; the control, a
  # top-level fence beside them, is still found, on the note's lines.
  it "finds only top-level recipe fences, not one quoted inside another fence" do
    quoted = "How to write one:\n\n````markdown\n```recipe\nArchive [[Nowhere]]\n```\n````\n"
    Burl::Recipe.fences(quoted).should be_empty
    tilde = "~~~\n```recipe\nArchive [[Nowhere]]\n```\n~~~\n"
    Burl::Recipe.fences(tilde).should be_empty
    both = quoted + "\n```recipe\nArchive [[Inbox]]\n```\n"
    found = Burl::Recipe.fences(both)
    found.size.should eq(1)
    found[0].first.should eq(10)
    found[0].lines.should eq(["Archive [[Inbox]]"])
  end

  # Predicted: a recipe note with no header line is marked on line 1.
  it "marks a recipe note with no Recipe: or Verb: line" do
    recipe_messages("Archive [[Inbox]]").should eq([
      {1, %(A recipe note starts with "Recipe: <name>" or "Verb: <pattern>".)},
    ])
  end
end

describe "burl_recipe_lint (plan 430, slice 2)" do
  # Predicted: a recipe note's marks come back with 1-based lines and
  # half-open columns; the tool does not write; body overrides the text.
  it "answers with each mark, reads only, and lints a given body in place of the note's" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox")
      recipe = notes.create(nil, "Start", body: "Recipe: Start\n  Archive [[Inbox]] as done\n  Archive gone",
        format: "recipe")
      tools = Burl::MCP::Tools.new(notes, db)
      answer = JSON.parse(tools.call("burl_recipe_lint", JSON.parse(%({"id":#{recipe.id}}))))
      answer["count"].as_i.should eq(1)
      issue = answer["issues"][0]
      {issue["line"].as_i, issue["start"].as_i, issue["end"].as_i}.should eq({3, 10, 14})
      issue["message"].as_s.should eq("gone is not bound. done is bound on line 2.")
      Burl::MCP::Tools::MUTATING.includes?("burl_recipe_lint").should be_false
      fixed = %({"id":#{recipe.id},"body":"Recipe: Start\\n  Archive [[Inbox]]"})
      JSON.parse(tools.call("burl_recipe_lint", JSON.parse(fixed)))["count"].as_i.should eq(0)
      notes.find(recipe.id).not_nil!.body.should contain("Archive gone")
    end
  end

  # RECIPEFIX (REVIEW 2151 item 2): each issue says whether it has a fix,
  # and fixed_body is the text with every fix applied; nothing is written.
  it "says which issues have a fix and answers with the fixed body, writing nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox")
      body = "Recipe: Start\nArchive [[Inbox]]\n  Archive gone"
      recipe = notes.create(nil, "Start", body: body, format: "recipe")
      tools = Burl::MCP::Tools.new(notes, db)
      answer = JSON.parse(tools.call("burl_recipe_lint", JSON.parse(%({"id":#{recipe.id}}))))
      answer["issues"].as_a.map { |i| {i["line"].as_i, i["fix"].as_bool} }.should eq([{2, true}, {3, false}])
      answer["fixable"].as_i.should eq(1)
      answer["fixed_body"].as_s.should eq("Recipe: Start\n  Archive [[Inbox]]\n  Archive gone")
      notes.find(recipe.id).not_nil!.body.should eq(body)
      clean = %({"id":#{recipe.id},"body":"Recipe: Start\\n  Archive gone"})
      JSON.parse(tools.call("burl_recipe_lint", JSON.parse(clean)))["fixed_body"].raw.should be_nil
    end
  end

  # RECIPEFIX: the lines "fix N" counts, read from the text alone: a
  # recipe note's, a markdown note's fences', and no other format's.
  it "lists the lines a fix answers, per format" do
    Burl::Recipe.fixable_lines("Recipe: R\nArchive [[A]]\n  Archive [[B]]\nArchive [[C]]", "recipe").should eq([2, 4])
    Burl::Recipe.fixable_lines("Recipe: R\n  Archive [[A]]:", "recipe").should be_empty
    Burl::Recipe.fixable_lines("Words\n```recipe\nMake notes from:\n| a |\n```", "markdown").should eq([3])
    Burl::Recipe.fixable_lines("Recipe: R\nArchive [[A]]", "todotxt").should be_empty
  end

  # RECIPEFIX: a markdown note's fences are fixed in place; its prose is
  # left as it is.
  it "fixes a markdown note's fence in place in fixed_body" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox")
      md = notes.create(nil, "Prose", body: "| prose |\n```recipe\nMake notes under [[Inbox]] from:\n| title |\n```")
      tools = Burl::MCP::Tools.new(notes, db)
      answer = JSON.parse(tools.call("burl_recipe_lint", JSON.parse(%({"id":#{md.id}}))))
      answer["fixed_body"].as_s.should eq("| prose |\n```recipe\nMake notes under [[Inbox]] from:\n  | title |\n```")
    end
  end

  # Predicted: a markdown note's fences are linted; a todotxt note is
  # refused by name.
  it "lints a markdown note's fences and refuses other formats" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      md = notes.create(nil, "Prose", body: "Words.\n```recipe\nArchive [[Nowhere]]\n```")
      todo = notes.create(nil, "Todo", format: "todotxt")
      tools = Burl::MCP::Tools.new(notes, db)
      answer = JSON.parse(tools.call("burl_recipe_lint", JSON.parse(%({"id":#{md.id}}))))
      answer["issues"].as_a.map { |i| {i["line"].as_i, i["message"].as_s} }.should eq([
        {3, %(No note is titled "Nowhere".)},
      ])
      expect_raises(Burl::MCP::Tools::ToolFailure, "is todotxt") do
        tools.call("burl_recipe_lint", JSON.parse(%({"id":#{todo.id}})))
      end
    end
  end

  # Predicted: a verb note saved in the notebook is a step another recipe
  # can name, and the shadowing verb note reads no step.
  it "reads this notebook's verb notes as steps" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Tidy", body: "Verb: Tidy {folder: note}\n  Doc: d\n  folder: f\n  Archive folder",
        format: "recipe")
      recipe = notes.create(nil, "R", body: "Recipe: R\n  Tidy [[Tidy]]\n  Tidy [[Tidy]] [[Tidy]]", format: "recipe")
      tools = Burl::MCP::Tools.new(notes, db)
      answer = JSON.parse(tools.call("burl_recipe_lint", JSON.parse(%({"id":#{recipe.id}}))))
      answer["issues"].as_a.map { |i| i["line"].as_i }.should eq([3])
    end
  end
end

describe Burl::Recipe::Complete do
  # Predicted: "Re" offers the notebook's verb first, then the built-ins
  # in Verbs.matching's order (item 4's ruled order, auto-many-ruled).
  # The reading steps are no registry verbs: since RL8 unit 5c they come
  # after every built-in that is.
  it "offers this notebook's verbs first, then built-ins in the registry search's order" do
    verbs = [{40_i64, "Review the week", "Verb: Review the week {week: date}\n  Doc: Reviews.\n  week: Any day."}]
    offers = Burl::Recipe::Complete.steps("Re", recipe_vocab(verbs))
    offers.first.signature.name.should eq("Review the week")
    all = offers.select(&.signature.origin.built_in?).map(&.signature.name)
    built = all.reject { |n| BurlRecipe::TaskSets.reader?(n) }
    all.first(built.size).should eq(built)
    # A family is one row, in the place of its best-ranked member, and shows
    # that member: "re" is in the word before and not in Add text's other
    # wordings, so Add text ... before stands for them. So the two lists are
    # compared by family, and not by the member the row shows.
    signatures = recipe_vocab(verbs).library.signatures
    searched = Burl::Verbs.matching("Re").compact_map { |m| signatures.find { |s| s.origin.built_in? && s.name == m.verb.verb_spec.name } }
    row = ->(s : BurlRecipe::Signature) { Burl::Recipe::Complete.family(s).try(&.key) || s.name }
    shown = built.map { |n| row.call(signatures.find! { |s| s.origin.built_in? && s.name == n }) }
    shown.should eq(searched.map { |s| row.call(s) }.uniq!.select { |key| shown.includes?(key) })
    built.should contain("text.add_before")
    built.should contain("note.retitle")
  end

  # Predicted: a built-in's doc is its summary, a line per parameter, and
  # Writes and Preview; a verb note's is its Doc: and slot lines and
  # where they were read (auto-name, auto-fence).
  it "gives each offer the doc drawn under the rows" do
    verbs = [{40_i64, "Tidy", "Verb: Tidy {folder: note}\n  Doc: Tidies.\n  folder: The note."}]
    vocab = recipe_vocab(verbs)
    tidy = Burl::Recipe::Complete.steps("Ti", vocab).first
    tidy.doc.should eq([{"", "Tidies."}, {"folder", "note. The note."}, {"Doc from", "the Doc: line of the verb note Tidy."}])
    archive = Burl::Recipe::Complete.steps("Archive", vocab).find!(&.signature.name.== "note.archive")
    archive.doc.map(&.[0]).should eq(["", "id", "Writes", "Preview"])
  end

  # Predicted: nothing at all for a query nothing reads (auto-no-match).
  it "offers nothing for a query no verb reads" do
    Burl::Recipe::Complete.steps("Frob", recipe_vocab).should be_empty
  end

  # Predicted: the names bound above a line, with kinds; a verb note's
  # slots count; a fence reads its own lines only.
  it "lists the bindings in scope at a line" do
    body = "Recipe: r\n  Archive [[Inbox]] as a\n  Archive a as b\n  Rename a to \"x\""
    Burl::Recipe::Complete.bindings(body, "recipe", 3, recipe_vocab).keys.should eq(%w[a b])
    Burl::Recipe::Complete.bindings(body, "recipe", 2, recipe_vocab).keys.should eq(%w[a])
    verb = "Verb: Tidy {folder: note}\n  Doc: d\n  folder: f\n  "
    Burl::Recipe::Complete.bindings(verb, "recipe", 3, recipe_vocab)["folder"].kind.should eq(Burl::Verbs::Kind::Note)
    md = "Archive [[Inbox]] as prose\n```recipe\nArchive [[Inbox]] as f\n\n```"
    Burl::Recipe::Complete.bindings(md, "markdown", 3, recipe_vocab).keys.should eq(%w[f])
  end

  # Predicted: steps are offered after a recipe's header and doc lines,
  # and inside a fence, never in a markdown note's prose.
  it "knows which lines take a step" do
    verb = "Verb: Tidy {folder: note}\n  Doc: d\n  folder: f\n  Ar"
    (0..3).map { |r| Burl::Recipe::Complete.step_line?(verb, "recipe", r) }.should eq([false, false, false, true])
    md = "Prose\n```recipe\nAr\n```\nMore"
    (0..4).map { |r| Burl::Recipe::Complete.step_line?(md, "markdown", r) }.should eq([false, false, true, false, false])
  end
end

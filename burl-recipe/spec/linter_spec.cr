require "./spec_helper"

# Built-ins for these examples, standing in for the backend's registry.
private def lint_built_ins : Array(BurlRecipe::Signature)
  [
    BurlRecipe::Signature.new("Archive {id: note}", "note.archive", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
  ]
end

private TITLES = {"Inbox" => 10_i64, "Old" => 11_i64, "Shots" => 12_i64}

# Every mark but the archive note, which these examples meet only because
# Archive is a handy built-in; "notes a step that archives" below checks
# it (plan 430 backlog (h)).
private def lint(body : String, verbs = [] of {Int64, String, String}, id : Int64? = 1_i64) : Array({Int32, String})
  lint_all(body, verbs, id).reject { |p| p.info && (p.message.ends_with?("its version history is not kept.") || p.message.ends_with?("is never used")) }
    .map { |p| {p.line, p.message} }
end

private def lint_all(body : String, verbs = [] of {Int64, String, String}, id : Int64? = 1_i64) : Array(BurlRecipe::Problem)
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { TITLES[ref.target]? }
  vocabulary = BurlRecipe::Vocabulary.new(verbs, resolve, lint_built_ins)
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), id, title: "This note").run
end

private PUBLIC_ARCHIVE_BOTH = {
  20_i64, "Archive both",
  "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b",
}

describe BurlRecipe::Linter do
  # Plan 430 backlog (h), REVIEW 2194 A: an information mark on a step
  # that archives, and on a call to a verb note that does; never a
  # problem. Predicted before the change: no marks.
  it "notes a step that archives, and a call to a verb note that archives" do
    lint_all("Recipe: R\n  Archive [[Inbox]]").map { |p| {p.line, p.start, p.stop, p.message, p.info} }
      .should eq [{2, 2, 19, BurlRecipe::Linter::ARCHIVE_NOTE, true}]
    lint_all("Recipe: R\n  Archive both [[Inbox]] and [[Old]]", [PUBLIC_ARCHIVE_BOTH])
      .map { |p| {p.message, p.info} }
      .should eq [{"Archive both archives a note, which cannot be fully undone: its version history is not kept.", true}]
    lint_all("Recipe: R\n  Rename [[Inbox]] to \"x\"").should be_empty
  end

  it "passes a recipe whose steps read as built-ins" do
    lint("Recipe: R\n  Rename [[Inbox]] to \"Inbox {today}\" as box\n  Archive box").should be_empty
  end

  it "reads a call to the note's own private verb, after the recipe" do
    body = "Recipe: R\n  Archive both [[Inbox]] and [[Old]]\n\n" \
           "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"
    lint(body).should be_empty
  end

  it "lets a private verb shadow a public verb note, with an information mark that is no problem" do
    body = "Recipe: R\n  Archive both [[Inbox]] and [[Old]]\n\n" \
           "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a"
    lint(body, [PUBLIC_ARCHIVE_BOTH]).should eq [{4, "This note's own Archive both is used here, in place of the verb note Archive both"}]
    resolve = ->(ref : BurlMd::WikiLinks::Ref) { TITLES[ref.target]? }
    vocabulary = BurlRecipe::Vocabulary.new([PUBLIC_ARCHIVE_BOTH], resolve, lint_built_ins, {20_i64 => "Verbs"})
    marks = BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64).run
      .reject { |m| m.message == BurlRecipe::Linter::ARCHIVE_NOTE }
    marks.map { |m| {m.message, m.info} }.should eq [{"This note's own Archive both is used here, in place of Archive both under Verbs", true}]
  end

  it "marks a private verb named like a built-in" do
    body = "Recipe: R\n  Archive [[Inbox]]\n\nVerb: Archive {x: note}\n  Doc: d\n  x: it\n  Archive x"
    lint(body).map(&.[0]).should contain 4
    lint(body).find { |m| m[0] == 4 }.try(&.[1]).should eq "A verb may not take a built-in's name: Archive {id: note} is burl's own (note.archive). Rename this verb."
  end

  it "marks two private verbs with the same words and the same kinds" do
    body = "Recipe: R\n  File [[Inbox]]\n\n" \
           "Verb: File {x: note}\n  Doc: d\n  x: it\n  Archive x\n\n" \
           "Verb: File {y: note}\n  Doc: d\n  y: it\n  Archive y"
    lint(body).should contain({9, "This verb reads the same as line 4's, with the same kinds. Give one of them other words or other kinds."})
  end

  describe "clauses chosen by kind (ADR-0064, ruling 2)" do
    clauses = "\n\nVerb: File {x: attachment} into {to: note}\n  Doc: d\n  x: it\n  to: where\n  Archive to\n\n" \
              "Verb: File {x: note} into {to: note}\n  Doc: d\n  x: it\n  to: where\n  Archive x"

    it "picks the clause a link fits" do
      lint("Recipe: R\n  File [[Old]] into [[Shots]]" + clauses).should be_empty
    end

    it "picks the attachment clause for a quote, since no clause takes text" do
      lint("Recipe: R\n  File \"a.png\" into [[Shots]]" + clauses).should be_empty
    end

    it "picks the text clause over the attachment clause for a plain quote" do
      body = "Recipe: R\n  File \"a.png\" into [[Shots]] as filed" \
             "\n\nVerb: File {x: attachment} into {to: note}\n  Doc: d\n  x: it\n  to: where\n  Archive to\n\n" \
             "Verb: File {x: text} into {to: note}\n  Doc: d\n  x: it\n  to: where\n  Archive to"
      # The text clause is chosen: a verb note gives nothing to bind, and
      # the mark names that clause's pattern.
      lint(body).should eq [{2, "\"File {x: text} into {to: note}\" gives nothing to bind, so \"as filed\" binds nothing."}]
    end

    it "marks a call two clauses fit equally well" do
      body = "Recipe: R\n  Use \"x\" and \"y\"" \
             "\n\nVerb: Use {a: text} and {b: attachment}\n  Doc: d\n  a: one\n  b: two\n  Archive [[Inbox]]\n\n" \
             "Verb: Use {a: attachment} and {b: text}\n  Doc: d\n  a: one\n  b: two\n  Archive [[Inbox]]"
      lint(body).first.should eq({2, "This step reads as \"Use {a: text} and {b: attachment}\" and \"Use {a: attachment} and {b: text}\". Say it so only one fits."})
    end
  end

  it "keeps the step reader's marks: an unknown step, an unbound name, a wrong kind" do
    marks = lint("Recipe: R\n  Frob [[Inbox]]\n  Archive todays_note\n  Rename [[Inbox]] to [[Old]]")
    marks.should eq [
      {2, "No verb reads this step."},
      {3, "todays_note is not bound."},
      {4, "Rename's {title} is text; [[Old]] is a note."},
    ]
  end

  # The line ends inside the quote, so the step's last value has no end
  # and the mark says so (RESULTS 2083, linter_steps.cr:115).
  it "marks a quote with no closing quote" do
    lint("Recipe: R\n  Rename [[Inbox]] to \"Inbox").should eq [{2, "This quote has no closing \"."}]
  end

  it "checks a Schedule: line, and a Skip if missed with no schedule" do
    lint("Recipe: R\n  Schedule: every weekdy at 07:00\n  Archive [[Inbox]]").map(&.[1]).should eq ["\"weekdy\" is not a schedule word: did you mean weekday?"]
    lint("Recipe: R\n  Skip if missed\n  Archive [[Inbox]]").map(&.[1]).should eq ["Skip if missed needs a Schedule: line: there is no schedule to miss."]
  end

  it "includes the parser's shape marks" do
    lint("Recipe: R\nArchive [[Inbox]]").map(&.[0]).should eq [2]
  end
end

describe "a private verb that reaches itself" do
  it "marks the call that closes the cycle" do
    body = "Recipe: R\n  Spin [[Inbox]]\n\nVerb: Spin {x: note}\n  Doc: d\n  x: it\n  Spin x"
    lint(body).should eq [{7, "Cycle: this step calls this note's Spin (line 4), which leads back here. Remove one of the calls in the loop."}]
  end
end

# A verb note's later `Verb:` block with its first block's words is a
# public clause of the same verb (ADR-0064, ruling 3), not a private verb.
# Found rendering the clause picker's scenarios (plan 430, REVIEW 2468 item
# 9): the second clause carried "This note's own Tidy is used here, in
# place of the verb note Tidy" once for each of the note's own clauses.
describe "BurlRecipe::Linter, a verb note's later public clause" do
  tidy = "Verb: Tidy {x: note}\n  Doc: Archives a note.\n  x: The note.\n  Archive x\n\n" \
         "Verb: Tidy {x: text}\n  Doc: Renames Inbox.\n  x: The new title.\n  Rename [[Inbox]] to x"

  # Predicted before the change: one information mark per clause on line 6.
  it "is not marked as standing in for its own note" do
    lint(tidy, [{30_i64, "Tidy", tidy}], 30_i64).should be_empty
  end

  # The control: a later clause is still checked like the first against
  # another note's verb with the same words.
  it "is marked like the first clause when another verb note reads the same" do
    other = {40_i64, "Tidy too", "Verb: Tidy {y: date}\n  Doc: d\n  y: when\n  Archive [[Inbox]]"}
    marks = lint(tidy, [{30_i64, "Tidy", tidy}, other], 30_i64)
    same = "The verb note \"Tidy too\" reads the same (Tidy {y: date}), so a step could not tell them apart."
    marks.should eq [{1, same}, {6, same}]
  end
end

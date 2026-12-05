require "./spec_helper"

# Plan 430 RL7: what an example's `Expect` line can say (ADR-0064,
# section 8 and ruling 5): RL6's clause set, less `missed`, and two
# clauses about the run itself.

private def xp_parse(text : String) : BurlRecipe::Expectations::Any | String
  BurlRecipe::Expectations.parse(BurlRecipe::Lexer.tokens(text))
end

private def xp_marks(body : String) : Array({Int32, String})
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { ref.target == "Inbox" ? 10_i64 : nil }
  built_ins = [BurlRecipe::Signature.new("Archive {id: note}", "note.archive", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn)]
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, built_ins)
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R").run
    .reject(&.info).map { |p| {p.line, p.message} }
end

describe BurlRecipe::Expectations do
  it "reads the run's own clauses" do
    xp_parse("the run changed nothing").should be_a(BurlRecipe::Expectations::Unchanged)
    xp_parse("The run fails at line 4").should eq BurlRecipe::Expectations::FailsAt.new(4)
  end

  it "reads RL6's clauses" do
    xp_parse("[[Today]] has 1 open task").should be_a(BurlRecipe::Clause::Count)
    xp_parse("line 1 of [[Today]] reads \"Buy stamps\"").should be_a(BurlRecipe::Clause::Line)
  end

  it "says missed is a condition's" do
    xp_parse("missed").should eq BurlRecipe::Expectations::MISSED
  end

  it "marks a line it cannot read with every form there is" do
    help = BurlRecipe::Expectations.help
    xp_parse("the run fails at line 0").should eq help
    xp_parse("the run changed everything").should eq help
    xp_parse("[[Today]] is tidy").should eq help
    help.should contain("the run changed nothing        the run fails at line N")
    help.should_not contain("missed")
  end

  it "marks an Expect line in an example the linter is not running" do
    body = "Recipe: R\n  Archive [[Inbox]]\n\nExample: one\n  Run\n  Expect [[Today]] is tidy\n  Expect missed\n  Expect the run changed nothing"
    xp_marks(body).select { |line, _| line > 4 }.should eq [
      {6, BurlRecipe::Expectations.help},
      {7, BurlRecipe::Expectations::MISSED},
    ]
  end

  it "marks a Background in a note with no example" do
    body = "Recipe: R\n  Archive [[Inbox]]\n\nBackground:\n  Sample [[Inbox]]:\n    \"\"\"\n    \"\"\""
    xp_marks(body).map(&.[1]).should contain("This note has no Example: for this background to run before.")
  end
end

require "./spec_helper"

# Plan 1303, slice 1: a question closed without an answer. The marker
# says `{single stale}` or `{multi stale}`; nothing else in the note
# changes. Every example pairs the stale heading with the same body
# under a plain marker, so a reader that ignored the word would fail it.
describe "a stale question (plan 1303)" do
  it "reads {single stale} over an unticked list as Stale, where {single} reads Unanswered" do
    stale = only_question(body("## Ship it? {single stale}", "", "- [ ] Yes", "- [ ] No"))
    stale.state.should eq BurlMd::State::Stale
    stale.stale_marked?.should be_true
    stale.kind.should eq BurlMd::Kind::Single
    stale.answered?.should be_false
    stale.problem.should be_nil

    open = only_question(body("## Ship it? {single}", "", "- [ ] Yes", "- [ ] No"))
    open.state.should eq BurlMd::State::Unanswered
    open.stale_marked?.should be_false
  end

  it "reads {multi stale} the same way" do
    q = only_question(body("## Which? {multi stale}", "", "- [ ] Linux", "- [ ] macOS"))
    q.kind.should eq BurlMd::Kind::Multi
    q.state.should eq BurlMd::State::Stale
  end

  it "cuts the whole marker from the title, markup kept" do
    only_question(body("## Use `burl-md`? {single stale}", "", "- [ ] Yes", "- [ ] No")).title
      .should eq "Use `burl-md`?"
    only_question(body("## Ship it? {single stale} ##", "", "- [ ] Yes", "- [ ] No")).title.should eq "Ship it?"
    q = only_question(body("Ship it? {multi stale}", "---", "", "- [ ] Yes", "- [ ] No"))
    {q.title, q.state}.should eq({"Ship it?", BurlMd::State::Stale})
  end

  it "reads a ticked stale question as Answered: an answer outranks the word" do
    q = only_question(body("## Ship it? {single stale}", "", "- [x] Yes", "- [ ] No"))
    q.state.should eq BurlMd::State::Answered
    q.answers.should eq ["Yes"]
    q.stale_marked?.should be_true
  end

  it "reads Invalid before Stale" do
    no_list = only_question(body("## Ship it? {single stale}", "", "No list here."))
    {no_list.state, no_list.stale_marked?}.should eq({BurlMd::State::Invalid, true})
    two = only_question(body("## Ship it? {single stale}", "", "- [x] Yes", "- [x] No"))
    two.state.should eq BurlMd::State::Invalid
    empty_field = only_question(body("## Name? {single stale}", "", "- [x] ___"))
    empty_field.state.should eq BurlMd::State::Invalid
  end

  it "reads an open short-answer field under a stale marker as Stale" do
    only_question(body("## Name? {single stale}", "", "- [ ] ___")).state.should eq BurlMd::State::Stale
  end

  it "is not a question when the stale marker is not written exactly" do
    ["## Ship it? {single  stale}", "## Ship it? {stale single}", "## Ship it? {single Stale}",
     "## Ship it? {single stale }", "## Ship it? {stale}", "## Ship it? \\{single stale\\}",
     "## Ship it? {single stale\\}", "## Ship it? `{single stale}`", "## Ship it?{single stale}",
     "## Ship it? {single stale} now"].each do |heading|
      BurlMd.questions(body(heading, "", "- [ ] Yes", "- [ ] No")).should be_empty
    end
  end

  it "ends another question's search for its list, as any marked heading does" do
    qs = BurlMd.questions(body("## Listless {single}", "", "### Lower {single stale}", "", "- [ ] a", "- [ ] b"))
    qs.map(&.state).should eq [BurlMd::State::Invalid, BurlMd::State::Stale]
  end

  it "is never what an ask composes" do
    block = BurlMd.compose("Ship it?", BurlMd::Kind::Single, ["Yes", "No"], false)
    block.should_not contain("stale")
    only_question(block).state.should eq BurlMd::State::Unanswered
  end
end

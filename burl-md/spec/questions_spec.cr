require "./spec_helper"

describe "BurlMd.questions" do
  it "reads a {single} heading over a checkbox list as one question" do
    q = only_question(body("## Ship it? {single}", "", "- [ ] Yes", "- [ ] No"))
    q.line.should eq 0
    q.level.should eq 2
    q.title.should eq "Ship it?"
    q.kind.should eq BurlMd::Kind::Single
    q.items.map(&.text).should eq ["Yes", "No"]
    q.items.map(&.line).should eq [2, 3]
    q.state.should eq BurlMd::State::Unanswered
    q.problem.should be_nil
  end

  it "reads {multi} as a multiple-choice question" do
    q = only_question(body("## Which platforms? {multi}", "", "- [ ] Linux", "- [ ] macOS"))
    q.kind.should eq BurlMd::Kind::Multi
  end

  # Plan 308, slice 1, spec 1.
  describe "a heading with no marker" do
    it "is not a question, over a checkbox list" do
      BurlMd.questions(body("## Ship it?", "", "- [ ] Yes", "- [x] No")).should be_empty
    end

    it "is not a question when the braces are not the marker's" do
      ["## Ship it? {Single}", "## Ship it? `{single}`", "## Ship it? \\{single\\}", "## Ship it? \\{single}",
       "## Ship it? {single} now", "## Ship it?{single}", "## Ship it? {either}"].each do |heading|
        BurlMd.questions(body(heading, "", "- [ ] Yes")).should be_empty
      end
    end
  end

  it "reads the marker through an ATX closing sequence and on a setext heading" do
    only_question(body("## Ship it? {single} ##", "", "- [ ] Yes")).title.should eq "Ship it?"
    q = only_question(body("Ship it? {multi}", "---", "", "- [ ] Yes"))
    q.level.should eq 2
    q.kind.should eq BurlMd::Kind::Multi
  end

  it "keeps markup in a title as written, as an item's text is" do
    only_question(body("## Use `burl-md`, **really**? {single} ##", "", "- [ ] Yes")).title
      .should eq "Use `burl-md`, **really**?"
    only_question(body("Ship it,", "*really*? {multi}", "---", "", "- [ ] Yes")).title
      .should eq "Ship it, *really*?"
  end

  # A container's prefix is on the raw line, so a quoted heading keeps
  # cmark's text rather than this shard cutting the `> ` itself.
  it "titles a heading inside a block quote with cmark's text" do
    only_question(body("> ## Use `x`? {single}", ">", "> - [ ] A")).title.should eq "Use x?"
  end

  it "takes a marker alone as a question with an empty title" do
    only_question(body("## {single}", "", "- [ ] Yes")).title.should eq ""
  end

  describe "the answered state" do
    it "is answered by one tick under {single}" do
      q = only_question(body("## Q {single}", "", "- [ ] A", "- [x] B"))
      q.state.should eq BurlMd::State::Answered
      q.answers.should eq ["B"]
    end

    # Plan 308, slice 1, spec 2.
    it "reports two ticks under {single} as invalid, not corrected" do
      q = only_question(body("## Q {single}", "", "- [x] A", "- [X] B", "- [ ] C"))
      q.state.should eq BurlMd::State::Invalid
      q.problem.should eq "2 options ticked under {single}"
      q.items.map(&.checked?).should eq [true, true, false]
    end

    it "is answered at the first tick under {multi}, and by several" do
      only_question(body("## Q {multi}", "", "- [x] A", "- [ ] B")).state.should eq BurlMd::State::Answered
      q = only_question(body("## Q {multi}", "", "- [x] A", "- [x] B"))
      q.state.should eq BurlMd::State::Answered
      q.answers.should eq ["A", "B"]
    end

    it "reports a ticked field with nothing in it as invalid" do
      q = only_question(body("## Q {single}", "", "- [ ] A", "- [x] Other: ___"))
      q.state.should eq BurlMd::State::Invalid
      q.problem.should eq "a ticked field with no answer in it"
    end

    it "reports a marked heading with no list as invalid" do
      q = only_question(body("## Q {single}", "", "Just prose."))
      q.state.should eq BurlMd::State::Invalid
      q.problem.should eq "no checkbox list under the heading"
      q.items.should be_empty
    end

    it "reports a list with no checkboxes as invalid" do
      q = only_question(body("## Q {single}", "", "- A", "- B"))
      q.state.should eq BurlMd::State::Invalid
      q.problem.should eq "no checkbox items under the heading"
    end

    # cmark-gfm does not read a checkbox inside a block quote as one, so a
    # question quoted whole has no items -- reported, never half-read.
    it "reports a question inside a block quote as having no checkboxes" do
      q = only_question(body("> ## Q {single}", ">", "> - [ ] A"))
      q.state.should eq BurlMd::State::Invalid
      q.problem.should eq "no checkbox items under the heading"
    end
  end

  describe "fields" do
    it "reads a bare ___ and an Other: ___ as open fields with their labels" do
      q = only_question(body("## Q {single}", "", "- [ ] A", "- [ ] ___", "- [ ] Other: ___"))
      q.items.map(&.field?).should eq [false, true, true]
      q.items.map(&.label).should eq [nil, "", "Other: "]
    end

    it "reads a question of only fields as short answer under either marker" do
      %w(single multi).each do |kind|
        q = only_question(body("## Name? {#{kind}}", "", "- [ ] ___"))
        q.items.all?(&.field?).should be_true
        q.state.should eq BurlMd::State::Unanswered
      end
    end

    it "does not read underscores inside the text as a field" do
      only_question(body("## Q {single}", "", "- [ ] snake___case here")).items.first.field?.should be_false
    end
  end

  # Plan 308, slice 1, spec 4.
  describe "nested lists" do
    it "keeps a nested list's checkboxes out of the question's items" do
      q = only_question(body(
        "## Q {single}", "",
        "- [ ] A",
        "  - [ ] a detail with a box",
        "  - a detail",
        "- [ ] B"))
      q.items.map(&.text).should eq ["A", "B"]
      q.items.map(&.line).should eq [2, 5]
    end

    it "is not disturbed by the nested box being ticked" do
      q = only_question(body("## Q {single}", "", "- [ ] A", "  - [x] nested", "- [ ] B"))
      q.state.should eq BurlMd::State::Unanswered
    end
  end

  # Plan 308, slice 1, spec 5.
  describe "where a question ends" do
    it "ends at the end of its list" do
      q = only_question(body("## Q {single}", "", "- [ ] A", "", "Between.", "", "- [ ] Not an option"))
      q.items.map(&.text).should eq ["A"]
    end

    it "takes no list past a heading of the same level" do
      q = only_question(body("## Q {single}", "", "## Next", "", "- [ ] A"))
      q.state.should eq BurlMd::State::Invalid
      q.items.should be_empty
    end

    it "takes no list past a heading of a higher level" do
      only_question(body("### Q {single}", "", "# Top", "", "- [ ] A")).items.should be_empty
    end

    it "reaches past prose and a lower-level heading to its list" do
      q = only_question(body("## Q {single}", "", "Why I ask.", "", "### Detail", "", "- [ ] A"))
      q.items.map(&.text).should eq ["A"]
    end

    it "takes no list past another question's heading, whatever its level" do
      qs = BurlMd.questions(body("## Q1 {single}", "", "### Q2 {multi}", "", "- [ ] A"))
      qs.map(&.title).should eq ["Q1", "Q2"]
      qs[0].items.should be_empty
      qs[1].items.map(&.text).should eq ["A"]
    end

    it "reads two questions in document order" do
      qs = BurlMd.questions(body("## One {single}", "- [ ] A", "## Two {multi}", "- [ ] B"))
      qs.map(&.title).should eq ["One", "Two"]
      qs.map(&.items.map(&.line)).should eq [[1], [3]]
    end
  end

  it "ignores plain bullets in a question's list" do
    q = only_question(body("## Q {single}", "", "- [ ] A", "- a remark", "- [ ] B"))
    q.items.map(&.text).should eq ["A", "B"]
  end

  it "reads ordered lists and other bullets" do
    q = only_question(body("## Q {multi}", "", "1. [ ] A", "2. [X] B"))
    q.items.map(&.text).should eq ["A", "B"]
    q.items.map(&.checked?).should eq [false, true]
    only_question(body("## Q {multi}", "", "+ [ ] A", "+ [ ] B")).items.size.should eq 2
  end

  # CommonMark starts a new list when the bullet or the ordered delimiter
  # changes, so a question whose items switch from `-` to `*` has ended.
  it "ends at a change of bullet, which starts a new list" do
    q = only_question(body("## Q {multi}", "", "- [ ] A", "* [ ] B", "1. [ ] C", "2) [ ] D"))
    q.items.map(&.text).should eq ["A"]
  end

  it "reads a list whose items are spaced apart" do
    q = only_question(body("## Q {multi}", "", "1. [ ] A", "", "2. [X] B"))
    q.items.map(&.text).should eq ["A", "B"]
    q.items.map(&.checked?).should eq [false, true]
  end
end

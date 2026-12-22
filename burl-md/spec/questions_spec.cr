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

  # Plan 308, P1 (coordinator, 2026-10-05): a filled field is recognised
  # by shape, because the answer shape Paul ruled carries no mark.
  describe "filled fields" do
    it "R1: reads the only item of a question as its field, filled once it has text" do
      q = only_question(body("## Name? {single}", "", "- [x] Juniper"))
      q.items.first.filled?.should be_true
      q.items.first.filled_label.should eq ""
      q.items.first.field?.should be_false
      q.answers.should eq ["Juniper"]
    end

    it "R2: reads an Other: item as a field labelled Other:, ticked or not" do
      q = only_question(body("## Q {single}", "", "- [x] Yes", "- [ ] Other: Juniper"))
      q.items.map(&.filled_label).should eq [nil, "Other: "]
      q.state.should eq BurlMd::State::Answered
    end

    it "R2 before R1: a lone Other: item keeps its label" do
      only_question(body("## Q {single}", "", "- [x] Other: Juniper")).items.first.filled_label.should eq "Other: "
    end

    it "leaves open fields open, and their label where it was" do
      q = only_question(body("## Q {single}", "", "- [ ] A", "- [ ] Other: ___"))
      q.items.map(&.filled?).should eq [false, false]
      q.items.map(&.label).should eq [nil, "Other: "]
    end

    # The two costs P1 was ruled with. Decisions, not bugs.
    it "ACCEPTED COST: a field with any other label reads as a choice once filled" do
      q = only_question(body("## Q {single}", "", "- [ ] A", "- [x] Name: Paul"))
      q.items[1].filled?.should be_false
      q.items[1].field?.should be_false
    end

    it "ACCEPTED COST: a one-option {multi} reads as a short answer" do
      q = only_question(body("## Agree? {multi}", "", "- [ ] I agree"))
      q.items.first.filled_label.should eq ""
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
  # Predicted: an option's last line is that of what stands under it, a
  # nested list or a second line, and blank lines after it are not its own.
  describe "where an option ends" do
    it "takes in what is nested under it" do
      body = "## Q {single}\n\n- [ ] A\n  - [x] sub\n- [ ] B\n  more\n  - [ ] sub\n\n    deep\n\n\n## Next"
      BurlMd.questions(body)[0].items.map { |item| {item.line, item.last_line} }.should eq [{2, 3}, {4, 8}]
    end

    it "is its own line with nothing under it, a filled field too" do
      BurlMd.questions("## Q {single}\n- [ ] A\n- [x] Other: B\n\ntext")[0].items.map(&.last_line).should eq [1, 2]
      BurlMd.questions("## Q {single}\n- [x] Mine\n  - [ ] sub")[0].items.map(&.last_line).should eq [2]
    end

    # A box after a blank line is no option of a list with none (Q23).
    it "stops before a task typed below the options" do
      BurlMd.questions("## Q {single}\n- [ ] A\n- [ ] B\n\n- [ ] Task")[0].items.map(&.last_line).should eq [1, 2]
    end
  end

  describe "where a question ends" do
    it "ends at the end of its list" do
      q = only_question(body("## Q {single}", "", "- [ ] A", "", "Between.", "", "- [ ] Not an option"))
      q.items.map(&.text).should eq ["A"]
    end

    # REVIEW 1604 Q23 (Paul, ruled): CommonMark makes a checkbox after a
    # blank line one more item of the same loose list, so it used to read
    # as an option and stop counting as a task.
    describe "a task typed after a blank line under the options (Q23)" do
      it "is not an option" do
        q = only_question(body("## Q {single}", "", "- [ ] A", "- [ ] B", "", "- [ ] A real task"))
        q.items.map(&.text).should eq ["A", "B"]
        q.items.map(&.line).should eq [2, 3]
      end

      it "leaves every task after the gap out, whatever follows it" do
        q = only_question(body("## Q {multi}", "", "- [ ] A", "- [ ] B", "", "- [ ] T1", "- [x] T2", "", "- [ ] T3"))
        q.items.map(&.text).should eq ["A", "B"]
      end

      it "does not change the answer state when the task is ticked" do
        q = only_question(body("## Q {single}", "", "- [ ] A", "- [ ] B", "", "- [x] Done task"))
        q.state.should eq BurlMd::State::Unanswered
        q.answers.should be_empty
      end

      it "still reads options that sit together with no blank line" do
        q = only_question(body("## Q {single}", "", "- [ ] A", "- [ ] B", "- [ ] C"))
        q.items.map(&.text).should eq ["A", "B", "C"]
      end

      it "keeps a list the author spaced out on purpose, every gap blank" do
        q = only_question(body("## Q {single}", "", "- [ ] A", "", "- [ ] B", "", "- [ ] C"))
        q.items.map(&.text).should eq ["A", "B", "C"]
      end

      it "still ends the list at prose (the rule the guide already states)" do
        q = only_question(body("## Q {single}", "", "- [ ] A", "- [ ] B", "", "Prose.", "", "- [ ] T"))
        q.items.map(&.text).should eq ["A", "B"]
      end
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

# Ruling D1 (coordinator, 2026-10-05): a todo.txt adoption stamp is cut
# from an item's text. Paul's first answers through this grammar were
# made in a burl that predates slice 2, which stamped them.
# The positive control for ruling D1: note 308's five questions, as Paul
# answered them in burl 1.59.0 -- the lines copied, not the database.
NOTE_308 = {{ read_file("#{__DIR__}/fixtures/note-308-answers.md") }}

describe "BurlMd.questions on a stamped answer" do
  it "reads note 308's five answers without their dates" do
    qs = BurlMd.questions(NOTE_308)
    qs.size.should eq 5
    qs.map(&.answers).should eq [
      ["Approve as drawn (recommended)"],
      ["Keep it, muted (recommended)"],
      ["Other: Mark it as complete but label it as invalid to the ui and the MCP"],
      ["Approve as drawn (recommended)"],
      ["Esc keeps a draft for this session (recommended)"],
    ]
    qs.all?(&.answered?).should be_true
  end

  it "reads note 308's typed Other as a filled field (R2 after the strip)" do
    q5c = BurlMd.questions(NOTE_308)[2]
    q5c.items[2].filled_label.should eq "Other: "
  end

  it "keeps the stamp in raw, so a write still names the line as it is" do
    q = only_question(body("## Q {single}", "", "- [x] 2026-10-05 2026-10-05 Yes", "- [ ] No"))
    q.items[0].raw.should eq "- [x] 2026-10-05 2026-10-05 Yes"
    q.items[0].text.should eq "Yes"
  end

  it "cuts one date under an open box, and the x form" do
    q = only_question(body("## Q {multi}", "", "- [ ] 2026-10-05 Yes", "- [x] x 2026-10-05 2026-10-04 No"))
    q.items.map(&.text).should eq ["Yes", "No"]
  end

  # burl-ff's break 1 (2026-10-05): the strip was keyed on the box, two
  # dates under `[x]` and one under `[ ]`, but an answer write flips only
  # the box. Unticking a 1.59.0-stamped line leaves both dates under an
  # open box, which read as "2026-10-05 Other: ..." -- R2 missed it and
  # a typed Other became a dated plain choice. Ruled: either stamp shape,
  # whatever the box.
  it "cuts both dates under an open box: an unticked stamped Other stays a field (R2)" do
    q = only_question(body("## Q {single}", "", "- [x] Yes", "- [ ] 2026-10-05 2026-10-05 Other: Juniper"))
    q.items[1].text.should eq "Other: Juniper"
    q.items[1].filled_label.should eq "Other: "
  end

  it "cuts one date under a ticked box" do
    q = only_question(body("## Q {multi}", "", "- [x] 2026-10-05 Yes", "- [ ] No"))
    q.items.map(&.text).should eq ["Yes", "No"]
  end

  it "ACCEPTED COST: an option whose own words begin with a date loses it" do
    q = only_question(body("## Which day? {single}", "", "- [ ] 2026-10-09 release", "- [ ] later"))
    q.items[0].text.should eq "release"
  end

  # burl-ff's N1, ruled 2026-10-05: the strip is NOT applied to an R1
  # field (a question's only item). What sits there was typed, and the
  # natural answer to "when?" starts with a date. Choices and R2 lines
  # still strip: the label after the dates says where the words begin.
  it "keeps a typed short answer that starts with a date, exactly" do
    ["2026-10-12 morning", "2026-10-09 2026-10-10"].each do |typed|
      b = body("## When? {single}", "", "- [ ] ___")
      after = BurlMd.apply(b, BurlMd.answer(b, only_question(b), 0, typed))
      q = only_question(after)
      q.answers.should eq [typed]
      q.items[0].filled_label.should eq ""
      # ...and refills from those exact words.
      again = BurlMd.apply(after, BurlMd.answer(after, q, 0, typed + "!"))
      only_question(again).answers.should eq [typed + "!"]
    end
  end

  it "still strips a lone stamped Other: R2's label disambiguates" do
    q = only_question(body("## Q {single}", "", "- [x] 2026-10-05 2026-10-05 Other: Juniper"))
    q.answers.should eq ["Other: Juniper"]
    q.items[0].filled_label.should eq "Other: "
  end

  it "ACCEPTED COST (N1): a short answer given in burl 1.59.0 shows its stamp" do
    q = only_question(body("## Name it {single}", "", "- [x] 2026-10-05 2026-10-05 Juniper"))
    q.answers.should eq ["2026-10-05 2026-10-05 Juniper"]
  end
end

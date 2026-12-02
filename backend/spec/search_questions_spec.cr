require "./spec_helper"
require "../src/burl"

# Search finds questions (plan 369, slice 1): a `questions` kind beside
# titles, body, tasks and tags says *where* to look, and a `?open` or
# `?done` chip says *which state* (Paul, 2026-10-11).
#
# Answered or not is burl-md's reading of the note's text, the reading
# `burl_question_answers` reports and `Tasks::Task#done` applies. An
# invalid question counts as done (Paul, 2026-10-05, plan 308 Q5c).

private alias Search = Burl::Search
private alias Q = Burl::Search::Query
private alias Kind = Burl::Search::Kind
private alias SV = Burl::SmartView
private alias QState = Burl::Search::QuestionState
private alias Vocabulary = Burl::Search::Vocabulary

private def open_chip : Burl::Search::Question
  Burl::Search::Question.new(state: QState::Open)
end

private def done_chip : Burl::Search::Question
  Burl::Search::Question.new(state: QState::Done)
end

# Two notes, in tree order "Getting started" then "A nested note", with
# three open questions, one answered and one invalid, plus a task and
# prose that mention the same words.
private def with_questions(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    first = notes.create(nil, "Getting started", format: "markdown", body: <<-BODY)
      Intro prose about the gutter.

      ## Keep the 16 px gutter? {single}

      - [ ] Yes
      - [ ] No
      BODY
    second = notes.create(nil, "A nested note", format: "markdown", body: <<-BODY)
      ## Ship it? {single}

      - [ ] Yes
      - [ ] Not yet

      ## Which platforms? {multi}

      - [x] Linux
      - [ ] macOS

      ## Both at once? {single}

      - [x] One
      - [x] Two

      ## What should the release be called? {single}

      - [ ] ___

      - [ ] ship the gutter task
      BODY
    yield notes, first, second, db
  end
end

private def question_lines(document : Search::Document) : Array({String, Int32})
  document.sections.flat_map do |section|
    section.hit_lines.map { |line| {section.title, line.number} }
  end
end

describe "Burl::Search, the questions kind" do
  describe "Kind::Questions" do
    it "comes after tags and is not on by default" do
      # Plan 2052 S5's conflicts kind is declared after it.
      Kind.values[Kind.values.index!(Kind::Tags) + 1].should eq(Kind::Questions)
      Q.new.kinds.should_not contain(Kind::Questions)
      Q::ALL_KINDS.should eq(Kind.values)
      Q::DEFAULT_KINDS.should eq([Kind::Titles, Kind::Body, Kind::Tasks, Kind::Tags])
    end

    it "lists every question with no text and no chip, grouped by note in tree order" do
      with_questions do |notes, _, _, _|
        q = Q.new(kinds: [Kind::Questions])
        q.runnable?.should be_true
        document = Search.run(notes, q)
        question_lines(document).should eq([
          {"Getting started", 2},
          {"A nested note", 0}, {"A nested note", 5}, {"A nested note", 10}, {"A nested note", 15},
        ])
        document.sections.flat_map(&.hit_lines).flat_map(&.reasons).uniq.should eq([Kind::Questions])
      end
    end

    it "says it searches for questions when the kind alone made it a search" do
      with_questions do |notes, _, _, _|
        Search.run(notes, Q.new(kinds: [Kind::Questions])).header.should eq("Searching 2 notes for questions")
        Search.run(notes, Q.questions(QState::Open)).header.should eq("Searching 2 notes for ?open")
        SV.default_title(Q.new(kinds: [Kind::Questions])).should eq("SEARCH questions")
      end
    end

    it "does not list every task when questions are on beside tasks and nothing is typed" do
      with_questions do |notes, _, _, _|
        document = Search.run(notes, Q.new(kinds: Q::ALL_KINDS))
        document.sections.flat_map(&.hit_lines).flat_map(&.reasons).uniq.should eq([Kind::Questions])
      end
    end

    it "matches typed text against the question's title, not its marker" do
      with_questions do |notes, _, _, _|
        found = Search.run(notes, Q.new(text: "ship", kinds: [Kind::Questions]))
        question_lines(found).should eq([{"A nested note", 0}])
        line = found.sections.first.hit_lines.first
        line.text[line.spans.first.to_range].downcase.should eq("ship")
        Search.run(notes, Q.new(text: "single", kinds: [Kind::Questions])).sections.should be_empty
      end
    end

    it "draws no context lines when questions are the only kind" do
      Q.new(kinds: [Kind::Questions]).context_lines_apply?.should be_false
      Q.new(kinds: [Kind::Questions, Kind::Body]).context_lines_apply?.should be_true
    end
  end

  describe "?open and ?done" do
    it "?open lists only unanswered questions" do
      with_questions do |notes, _, _, _|
        document = Search.run(notes, Q.new(kinds: [Kind::Questions], tags: [open_chip]))
        question_lines(document).should eq([
          {"Getting started", 2}, {"A nested note", 0}, {"A nested note", 15},
        ])
      end
    end

    it "?done lists answered questions, and an invalid one counts as done" do
      with_questions do |notes, _, _, _|
        document = Search.run(notes, Q.new(kinds: [Kind::Questions], tags: [done_chip]))
        question_lines(document).should eq([{"A nested note", 5}, {"A nested note", 10}])
      end
    end

    it "narrows the whole result, so task and body hits drop out" do
      with_questions do |notes, _, _, _|
        everything = Search.run(notes, Q.new(text: "gutter", kinds: Q::ALL_KINDS))
        everything.sections.flat_map(&.hit_lines).flat_map(&.reasons).uniq.sort_by(&.value)
          .should eq([Kind::Body, Kind::Tasks, Kind::Questions])
        narrowed = Search.run(notes, Q.new(text: "gutter", kinds: Q::ALL_KINDS, tags: [open_chip]))
        question_lines(narrowed).should eq([{"Getting started", 2}])
        narrowed.sections.flat_map(&.hit_lines).flat_map(&.reasons).uniq.should eq([Kind::Questions])
      end
    end

    # Plan 369 backlog Q2: `?open +burl` came back empty whatever the
    # notebook held. A question's heading tags are now its vocabulary.
    it "finds the open questions whose heading carries a tag chip, and excludes them with -" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Asks", format: "markdown", body: <<-BODY)
          ## Ship +burl after the check? {single}

          - [ ] Yes
          - [ ] No

          ## Name the release? {single}

          - [ ] Juniper
          - [ ] Oak
          BODY
        burl = Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl")
        not_burl = Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl", exclude: true)

        # The control: ?open alone lists both, so the narrowing below is
        # the tag's and not the state's.
        question_lines(Search.run(notes, Q.new(kinds: [Kind::Questions], tags: [open_chip])))
          .should eq([{"Asks", 0}, {"Asks", 5}])
        question_lines(Search.run(notes, Q.new(kinds: [Kind::Questions], tags: [open_chip, burl])))
          .should eq([{"Asks", 0}])
        question_lines(Search.run(notes, Q.new(kinds: [Kind::Questions], tags: [open_chip, not_burl])))
          .should eq([{"Asks", 5}])
      end
    end

    it "moves a question from ?open to ?done when it is answered, the next time the search runs" do
      with_questions do |notes, first, _, _|
        q = Q.new(kinds: [Kind::Questions], tags: [open_chip])
        question_lines(Search.run(notes, q)).should contain({"Getting started", 2})
        notes.set_body(first.id, first.body.sub("- [ ] Yes", "- [x] Yes"))
        question_lines(Search.run(notes, q)).should_not contain({"Getting started", 2})
        question_lines(Search.run(notes, q.copy_with(tags: [done_chip] of Burl::Search::Term)))
          .should contain({"Getting started", 2})
      end
    end

    it "reads no question out of a note that is not markdown" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Plain", format: "plain", body: "## Ship it? {single}\n\n- [ ] Yes")
        Search.run(notes, Q.new(kinds: [Kind::Questions])).sections.should be_empty
      end
    end

    it "is a term like any chip: labelled with its sigil, sorted after priority" do
      open_chip.label.should eq("?open")
      done_chip.label.should eq("?done")
      prio = Burl::Search::Priority.new(letter: 'A')
      Q.new(kinds: [Kind::Questions], tags: [open_chip, prio]).terms.last.should eq(open_chip)
    end

    it "turns the questions kind on when the chip is added with it off" do
      q = Q.new(text: "x", kinds: [Kind::Body])
      q.with_term(open_chip).kinds.should eq([Kind::Body, Kind::Questions])
      q.with_group.with_term(0, done_chip).kinds.should eq([Kind::Body, Kind::Questions])
      q.with_term(Burl::Search::Priority.new(letter: 'A')).kinds.should eq([Kind::Body])
    end

    it "takes its chips away when the questions kind is turned off, and nothing else" do
      prio = Burl::Search::Priority.new(letter: 'A')
      q = Q.new(text: "x", kinds: [Kind::Body, Kind::Questions], tags: [open_chip, prio])
      off = q.with_kinds([Kind::Body])
      off.kinds.should eq([Kind::Body])
      off.terms.should eq([prio] of Burl::Search::Term)
      q.with_kinds([Kind::Questions]).terms.should eq(q.terms)
    end
  end

  describe "callable from outside the drawer (REVIEW 1135 item 11)" do
    it "Query.questions builds the questions-only query, with or without a state" do
      Q.questions.should eq(Q.new(kinds: [Kind::Questions]))
      Q.questions(QState::Open).should eq(Q.new(kinds: [Kind::Questions], tags: [open_chip]))
      with_questions do |notes, _, _, _|
        Search.run(notes, Q.questions(QState::Open)).hit_count.should eq(3)
        Search.run(notes, Q.questions(QState::Done)).hit_count.should eq(2)
      end
    end
  end

  describe "a saved view" do
    it "writes the kind and the chip, and reads them back" do
      q = Q.new(kinds: [Kind::Questions], tags: [open_chip])
      SV.serialize(q).should eq(["kind:questions", "question:?open"])
      parsed = SV.parse(SV.serialize(q).join('\n'))
      parsed.query.should eq(q)
      parsed.refused.should be_empty
    end

    it "reads ?open and ?done as tokens, and refuses any other ? word" do
      SV.term_of("?open").should eq(open_chip)
      SV.term_of("?done").should eq(done_chip)
      SV.term_of("-?open").should eq(Burl::Search::Question.new(state: QState::Open, exclude: true))
      SV.term_of("?Open").should be_nil
      SV.term_of("?answered").should be_nil
      SV.term_of("?").should be_nil
    end

    it "refuses a question token under another key, and a tag under question:" do
      SV.parse("tag:?open").refused.should eq(["tag:?open"])
      SV.parse("question:+burl").refused.should eq(["question:+burl"])
    end

    it "still writes nothing for the four default kinds" do
      SV.serialize(Q.new(text: "x")).should eq(["find:x"])
      SV.parse("find:x").query.kinds.should eq(Q::DEFAULT_KINDS)
    end
  end

  describe "the completion's vocabulary" do
    it "counts open and done questions, and offers them for a typed ?" do
      with_questions do |_, _, _, db|
        entries = Vocabulary.of(db.db)
        open = entries.find! { |e| e.family.question? && e.name == "open" }
        done = entries.find! { |e| e.family.question? && e.name == "done" }
        {open.count, open.label, open.term}.should eq({3, "?open", open_chip})
        {done.count, done.label, done.term}.should eq({2, "?done", done_chip})
        Vocabulary.matching(entries, "?").map(&.label).should eq(["?open", "?done"])
        Vocabulary.matching(entries, "?d").map(&.label).should eq(["?done"])
      end
    end
  end
end

require "./spec_helper"
require "../src/burl"

# The search engine, against a real `.burl`.
#
# `ui/spec/find_spec.cr` argues why a query model is specced rather than
# photographed and the argument is the same here, only more so: a
# render golden of the results pane can show that rows appeared, and
# every interesting claim below -- that row 14 is context and row 12 is
# a hit, that `home` finds `+home` and not "buy home insurance", that a
# hitless search names three widenings each of which really would find
# something -- is invisible in a picture.
private alias Search = Burl::Search
private alias Q = Burl::Search::Query
private alias Kind = Burl::Search::Kind
private alias Match = Burl::Search::Match
private alias Tag = Burl::Search::Tag
private alias TagKind = Burl::Search::TagKind
private alias Place = Burl::Search::Place

private def with_notes(&)
  with_test_db do |db|
    yield Burl::Notes.new(db.db)
  end
end

# One note whose body has a hit in the middle, so context lines have
# somewhere to reach in both directions.
private def with_paragraph(&)
  with_notes do |notes|
    note = notes.create(nil, "Storage engine", body: <<-BODY)
      first line
      second line
      chose sqlite here
      fourth line
      fifth line
      BODY
    yield notes, note
  end
end

describe Burl::Search do
  describe ".run, the states before a search" do
    it "does nothing at all for a query nobody has typed into" do
      with_paragraph do |notes, _|
        document = Search.run(notes, Q.new)
        document.sections.should be_empty
        document.hit_count.should eq(0)
        document.error.should be_nil
        document.widenings.should be_empty
        # Not an empty result -- an unasked question. `#empty?` is
        # reserved for a search that ran.
        document.empty?.should be_false
        document.header.should be_nil
        document.empty_text.should be_nil
      end
    end

    it "refuses a pattern that does not compile, and runs nothing" do
      with_paragraph do |notes, _|
        document = Search.run(notes, Q.new(text: "[", match: Match::Regexp))
        document.failed?.should be_true
        document.error.not_nil!.should_not be_empty
        document.sections.should be_empty
        # Section 11 item 7: nothing runs, no reference is created. No
        # widenings either -- a refused query has not been narrowed,
        # it has been rejected, and offering to relax it would be
        # answering a different question.
        document.widenings.should be_empty
        document.searched.should eq(0)
      end
    end

    it "puts the reason in the empty text, not the word 'bad pattern'" do
      # `find.cr` says two words because it has 158px. The drawer is
      # full width and section 11 item 7 asks for the reason.
      with_paragraph do |notes, _|
        document = Search.run(notes, Q.new(text: "(", match: Match::Regexp))
        document.empty_text.should eq(document.error)
      end
    end
  end

  describe ".run, the result document" do
    it "reports a body hit at its real line number, zero-based" do
      with_paragraph do |notes, note|
        document = Search.run(notes, Q.new(text: "sqlite", kinds: [Kind::Body]))
        section = document.sections.first
        section.note_id.should eq(note.id)
        section.stable_id.should eq(note.stable_id)
        hit = section.hit_lines.first
        hit.number.should eq(2)
        # ...and one-based only where a document prints it.
        hit.display_number.should eq(3)
        hit.text.should eq("chose sqlite here")
      end
    end

    it "surrounds each hit with plus and minus one line by default" do
      with_paragraph do |notes, _|
        section = Search.run(notes, Q.new(text: "sqlite")).sections.first
        section.lines.map(&.number).should eq([1, 2, 3])
        section.lines.map(&.hit?).should eq([false, true, false])
      end
    end

    it "lets a consumer tell a hit row from a context row without re-matching" do
      # Section 2's third structural fact, as an assertion. If the
      # only way to answer this were to re-run the match on the text,
      # the model would have become a hit list with extra fields.
      with_paragraph do |notes, _|
        section = Search.run(notes, Q.new(text: "sqlite")).sections.first
        context = section.lines.first
        context.reasons.should be_empty
        context.spans.should be_empty
        hit = section.lines[1]
        hit.reasons.should eq([Kind::Body])
        hit.spans.map(&.start).should eq([6])
        hit.spans.map(&.size).should eq([6])
      end
    end

    it "honours 0 and 2 context lines" do
      with_paragraph do |notes, _|
        Search.run(notes, Q.new(text: "sqlite", context_lines: 0))
          .sections.first.lines.map(&.number).should eq([2])
        Search.run(notes, Q.new(text: "sqlite", context_lines: 2))
          .sections.first.lines.map(&.number).should eq([0, 1, 2, 3, 4])
      end
    end

    it "clips the context window at both ends of the body" do
      with_notes do |notes|
        notes.create(nil, "Short", body: "hit here\ntail")
        section = Search.run(notes, Q.new(text: "hit", context_lines: 2)).sections.first
        section.lines.map(&.number).should eq([0, 1])
      end
    end

    it "merges overlapping context windows instead of repeating a line" do
      with_notes do |notes|
        notes.create(nil, "Dense", body: "one\nhit a\nmiddle\nhit b\nfive")
        section = Search.run(notes, Q.new(text: "hit")).sections.first
        section.lines.map(&.number).should eq([0, 1, 2, 3, 4])
        section.lines.map(&.hit?).should eq([false, true, false, true, false])
      end
    end

    it "never demotes a hit line to context because a neighbour reached it" do
      with_notes do |notes|
        notes.create(nil, "Adjacent", body: "hit one\nhit two")
        section = Search.run(notes, Q.new(text: "hit")).sections.first
        section.lines.map(&.hit?).should eq([true, true])
        section.hit_count.should eq(2)
      end
    end

    it "counts hit lines, not matches" do
      # A line holding the word twice is one row in the document, and a
      # count saying two would disagree with the screen it labels. The
      # spans are still there for anybody who wants the other number.
      with_notes do |notes|
        notes.create(nil, "Twice", body: "sqlite and sqlite again")
        section = Search.run(notes, Q.new(text: "sqlite", kinds: [Kind::Body])).sections.first
        section.hit_count.should eq(1)
        section.hit_lines.first.spans.size.should eq(2)
      end
    end

    it "makes a title-only hit a section with no lines under it" do
      with_notes do |notes|
        notes.create(nil, "sqlite research", body: "nothing much here")
        section = Search.run(notes, Q.new(text: "sqlite")).sections.first
        section.title_hit.should be_true
        section.title_spans.map(&.start).should eq([0])
        section.lines.should be_empty
        section.hit_count.should eq(1)
      end
    end

    it "leaves out a note nothing in which matched" do
      with_notes do |notes|
        notes.create(nil, "Storage", body: "chose sqlite")
        notes.create(nil, "Unrelated", body: "no mention of the word")
        document = Search.run(notes, Q.new(text: "sqlite"))
        document.sections.map(&.title).should eq(["Storage"])
        document.note_count.should eq(1)
        document.searched.should eq(2)
        document.total.should eq(2)
      end
    end
  end

  describe ".run, the matcher" do
    it "finds a hit inside a word, which FTS cannot see" do
      # The measurement behind `search.cr`'s "this does not use FTS"
      # header. `notes_fts` indexes tokens, so it cannot answer an
      # infix question -- using it to shortlist candidates would drop
      # this hit silently.
      with_notes do |notes|
        notes.create(nil, "Storage", body: "chose sqlite here")
        notes.search("qli").should be_empty
        notes.search("qli*").should be_empty
        Search.run(notes, Q.new(text: "qli")).hit_count.should eq(1)
      end
    end

    it "folds case for a text query and not for a regex one" do
      # Inherited from the split `find.cr` already ships, and asserted
      # rather than assumed because it is the one place the two modes
      # deliberately disagree.
      with_notes do |notes|
        notes.create(nil, "Case", body: "Nested structure")
        Search.run(notes, Q.new(text: "nested")).hit_count.should eq(1)
        Search.run(notes, Q.new(text: "nested", match: Match::Regexp)).hit_count.should eq(0)
        Search.run(notes, Q.new(text: "Ne.ted", match: Match::Regexp)).hit_count.should eq(1)
      end
    end

    it "treats a text query's regex metacharacters as literal text" do
      with_notes do |notes|
        notes.create(nil, "Literal", body: "a.c here\nabc there")
        section = Search.run(notes, Q.new(text: "a.c", kinds: [Kind::Body])).sections.first
        section.hit_lines.map(&.number).should eq([0])
      end
    end

    it "does not count a zero-width match as a hit" do
      # `x*` matches emptily at every position and boxes nothing, so a
      # line it only ever matched emptily is no match at all.
      with_notes do |notes|
        notes.create(nil, "Empty", body: "no letter here")
        Search.run(notes, Q.new(text: "z*", match: Match::Regexp)).hit_count.should eq(0)
        Search.run(notes, Q.new(text: "o*", match: Match::Regexp)).hit_count
          .should be > 0
      end
    end
  end

  describe ".run, the four kinds" do
    it "looks only at titles when only Titles is on" do
      with_notes do |notes|
        notes.create(nil, "sqlite research", body: "nothing")
        notes.create(nil, "Storage", body: "chose sqlite")
        document = Search.run(notes, Q.new(text: "sqlite", kinds: [Kind::Titles]))
        document.sections.map(&.title).should eq(["sqlite research"])
        document.sections.first.lines.should be_empty
      end
    end

    it "looks only at task lines when only Tasks is on" do
      with_notes do |notes|
        notes.create(nil, "Mixed", format: "markdown",
          body: "prose about invoices\n- [ ] chase the invoice")
        document = Search.run(notes, Q.new(text: "invoice", kinds: [Kind::Tasks]))
        lines = document.sections.first.hit_lines
        lines.map(&.number).should eq([1])
        lines.first.reasons.should eq([Kind::Tasks])
      end
    end

    it "matches a task by its whole raw line, where the boxes go" do
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: "x 2026-01-01 pay the bill")
        section = Search.run(notes, Q.new(text: "x 2026", kinds: [Kind::Tasks])).sections.first
        section.hit_lines.first.spans.map(&.start).should eq([0])
      end
    end

    it "matches a tag by its token and not by prose that reads the same" do
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt",
          body: "buy home insurance\nfix the gutter +home")
        section = Search.run(notes, Q.new(text: "home", kinds: [Kind::Tags])).sections.first
        section.hit_lines.map(&.number).should eq([1])
        # ...and the span is on the `+home` token, not on the word.
        section.hit_lines.first.spans.map(&.start).should eq([15])
      end
    end

    it "boxes a pair and a priority chip on a chips-only hit, not only the tags" do
      # #507, the third reader the `Term` union left behind. A
      # chips-only query has no text predicate, so passing the chips is
      # the match and the chips are what gets boxed. `#label` is the
      # literal text of every member as a task line writes it.
      with_notes do |notes|
        notes.create(nil, "A", format: "todotxt", body: "(B) mow +home ike:sched")
        document = Search.run(notes, Q.new(tags: [
          Burl::Search::Pair.new(key: "ike", value: "sched"),
          Burl::Search::Priority.new(letter: 'B'),
        ] of Burl::Search::Term))
        document.hit_count.should eq(1)
        line = "(B) mow +home ike:sched"
        boxed = document.sections.first.hit_lines.first.spans.map { |s| line[s.start, s.size] }
        boxed.sort.should eq(["(B)", "ike:sched"])
      end
    end

    # #519. The wildcard's whole claim is "any value", so the example
    # has to carry **two different values** -- one value would pass
    # identically for a `Pair` hard-coded to it, and the assertion
    # would be measuring nothing about the wildcard.
    it "matches every value of a key, and only lines that carry the key" do
      with_notes do |notes|
        notes.create(nil, "A", format: "todotxt",
          body: "mow ike:sched\nchase ike:done\nrest +home")
        document = Search.run(notes, Q.new(
          tags: [Burl::Search::PairKey.new(key: "ike")] of Burl::Search::Term))
        document.hit_count.should eq(2)
        document.sections.first.hit_lines.map(&.number).should eq([0, 1])

        # **The line the rejected model would have returned.** A
        # nilable `value` on `Pair` spells this as
        # `todo.pairs["ike"]? == nil`, which is true for `rest +home`
        # -- so the wildcard would have answered with the one task
        # that does *not* carry the key. Line 2 being absent above is
        # the assertion; this is the same fact stated so a reader
        # meets the reason next to it.
        document.sections.first.hit_lines.map(&.number).should_not contain(2)

        # The box is on the key and its colon, which is what `#label`
        # spells: the wildcard is not claiming the value it found.
        line = "mow ike:sched"
        spans = document.sections.first.hit_lines.first.spans
        spans.map { |s| line[s.start, s.size] }.should eq(["ike:"])
      end
    end

    it "excludes every value of a key when the wildcard is crossed out" do
      with_notes do |notes|
        notes.create(nil, "A", format: "todotxt",
          body: "mow ike:sched\nchase ike:done\nrest +home")
        # With a `+home` beside it so the query has something to match
        # on: an exclusion alone would make every line without the key
        # a hit, which is a different question and a much weaker one.
        document = Search.run(notes, Q.new(tags: [
          Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "home"),
          Burl::Search::PairKey.new(key: "ike", exclude: true),
        ] of Burl::Search::Term))
        document.hit_count.should eq(1)
        document.sections.first.hit_lines.map(&.number).should eq([2])
      end
    end

    it "records both reasons when two kinds hit one line" do
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: "fix the gutter +home")
        section = Search.run(notes, Q.new(text: "home", kinds: [Kind::Tasks, Kind::Tags])).sections.first
        section.hit_lines.first.reasons.should eq([Kind::Tasks, Kind::Tags])
        # One span, not two overlapping rectangles.
        section.hit_lines.first.spans.size.should eq(1)
      end
    end

    it "reads no tasks out of a note whose format holds none" do
      with_notes do |notes|
        notes.create(nil, "Plain", format: "plain", body: "- [ ] not a task here")
        Search.run(notes, Q.new(text: "task", kinds: [Kind::Tasks])).hit_count.should eq(0)
      end
    end

    it "finds nothing with every kind switched off, and says so" do
      with_paragraph do |notes, _|
        document = Search.run(notes, Q.new(text: "sqlite", kinds: [] of Kind))
        document.empty?.should be_true
        document.empty_text.should eq("no hits")
      end
    end
  end

  describe ".run, the tag chips" do
    it "narrows across kinds: a project chip AND a context chip" do
      # Paul, 2026-09-10: AND across kinds. Reaching for a different
      # sigil narrows, which is the "refine-and-narrow" half that
      # survived.
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: <<-BODY)
          call the plumber +home @phone
          call the bank +work @phone
          paint the shed +home
          BODY
        document = Search.run(notes, Q.new(text: "call",
          tags: [Tag.new(TagKind::Project, "home"), Tag.new(TagKind::Context, "phone")]))
        document.sections.first.hit_lines.map(&.number).should eq([0])
      end
    end

    it "widens within a kind: two project chips OR" do
      # The other half of the same ruling, and the half that reads
      # backwards until you say the gesture out loud: clicking a
      # second project is "also show me these".
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: <<-BODY)
          fix the tap +home
          file the tax +work
          walk the dog +pets
          BODY
        document = Search.run(notes,
          Q.new(tags: [Tag.new(TagKind::Project, "home"), Tag.new(TagKind::Project, "work")]))
        document.sections.first.hit_lines.map(&.number).should eq([0, 1])
      end
    end

    it "ORs within each kind before ANDing the kinds together" do
      # The rule stated as one sentence, asserted as one fixture:
      # (home OR work) AND (phone OR errand).
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: <<-BODY)
          a +home @phone
          b +work @errand
          c +pets @phone
          d +home @desk
          BODY
        document = Search.run(notes, Q.new(tags: [
          Tag.new(TagKind::Project, "home"), Tag.new(TagKind::Project, "work"),
          Tag.new(TagKind::Context, "phone"), Tag.new(TagKind::Context, "errand"),
        ]))
        document.sections.first.hit_lines.map(&.number).should eq([0, 1])
      end
    end

    it "rejects on any exclusion, which therefore never ORs" do
      # `-+home -+work` means neither. OR-ing exclusions would mean
      # "reject only a task carrying both", which every task with one
      # tag would pass -- a filter that hides nothing.
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: <<-BODY)
          a +home
          b +work
          c +pets
          BODY
        # "a" is on the excluded line and nowhere else, so the text
        # predicate has one candidate and the chips reject it.
        document = Search.run(notes, Q.new(text: "a",
          tags: [Tag.new(TagKind::Project, "home", exclude: true),
                 Tag.new(TagKind::Project, "work", exclude: true)]))
        document.hit_count.should eq(0)
        both = Search.run(notes,
          Q.new(tags: [Tag.new(TagKind::Project, "home", exclude: true),
                       Tag.new(TagKind::Project, "work", exclude: true)]))
        both.sections.first.hit_lines.map(&.number).should eq([2])
      end
    end

    it "excludes a chip's tasks when the chip is an exclusion" do
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: "call home +home\ncall work +work")
        document = Search.run(notes, Q.new(text: "call",
          tags: [Tag.new(TagKind::Project, "home", exclude: true)]))
        document.sections.first.hit_lines.map(&.number).should eq([1])
      end
    end

    it "runs a search that is chips and no text at all" do
      # #119's "every task tagged +home, across the tree". Nothing was
      # typed into the query box, and the chips are the whole query.
      with_notes do |notes|
        notes.create(nil, "A", format: "todotxt", body: "mow the lawn +home")
        notes.create(nil, "B", format: "todotxt", body: "file the tax +work")
        document = Search.run(notes, Q.new(tags: [Tag.new(TagKind::Project, "home")]))
        document.hit_count.should eq(1)
        document.sections.map(&.title).should eq(["A"])
        # The chip's own token is boxed, since that is what matched.
        document.sections.first.hit_lines.first.spans.size.should eq(1)
      end
    end

    it "runs an exclude-only chip row, with nothing to box" do
      with_notes do |notes|
        notes.create(nil, "A", format: "todotxt", body: "mow the lawn +home\nfile the tax +work")
        document = Search.run(notes,
          Q.new(tags: [Tag.new(TagKind::Project, "home", exclude: true)]))
        hit = document.sections.first.hit_lines.first
        hit.number.should eq(1)
        hit.spans.should be_empty
        hit.hit?.should be_true
      end
    end

    it "keeps a chipped query off titles and prose" do
      # A chip is task vocabulary, so a query carrying one is asking
      # about tasks. Raised to the coordinator as an interpretation --
      # note 81 says `.chips` sits beside `.kinds` and never says how
      # they combine.
      with_notes do |notes|
        notes.create(nil, "home notes", format: "todotxt", body: "about home\nmow it +home")
        document = Search.run(notes, Q.new(text: "home",
          tags: [Tag.new(TagKind::Project, "home")]))
        document.sections.first.title_hit.should be_false
        document.sections.first.hit_lines.map(&.number).should eq([1])
      end
    end

    it "matches no chip against an unadopted markdown line" do
      # #292/#273: an untouched markdown note's `+tokens` are words. A
      # chip that matched them would turn "C++ notes" into a project.
      with_notes do |notes|
        notes.create(nil, "Untouched", format: "markdown", body: "- [ ] mow the lawn +home")
        Search.run(notes, Q.new(tags: [Tag.new(TagKind::Project, "home")]))
          .hit_count.should eq(0)
      end
    end

    it "matches a chip against an adopted markdown line" do
      with_notes do |notes|
        notes.create(nil, "Adopted", format: "markdown",
          body: "- [ ] 2026-09-01 mow the lawn +home")
        Search.run(notes, Q.new(tags: [Tag.new(TagKind::Project, "home")]))
          .hit_count.should eq(1)
      end
    end
  end

  describe ".run, scope" do
    it "searches only the named subtree, and the subtree includes its root" do
      with_notes do |notes|
        root = notes.create(nil, "Projects", body: "sqlite at the root")
        notes.create(root.id, "Child", body: "sqlite in the child")
        notes.create(nil, "Elsewhere", body: "sqlite outside")
        document = Search.run(notes, Q.new(text: "sqlite", scope: [Place.new(root.stable_id)]))
        document.sections.map(&.title).sort.should eq(["Child", "Projects"])
        document.searched.should eq(2)
        document.total.should eq(3)
      end
    end

    it "survives a rename, because the scope is held by stable id" do
      # Note 81 section 11 item 5, as an assertion rather than a
      # promise.
      with_notes do |notes|
        root = notes.create(nil, "Projects", body: "sqlite at the root")
        query = Q.new(text: "sqlite", scope: [Place.new(root.stable_id)])
        notes.rename(root.id, "Renamed entirely")
        Search.run(notes, query).sections.map(&.title).should eq(["Renamed entirely"])
      end
    end

    it "subtracts an excluded subtree from everywhere else" do
      with_notes do |notes|
        hidden = notes.create(nil, "Archive", body: "sqlite archived")
        notes.create(hidden.id, "Old", body: "sqlite old")
        notes.create(nil, "Live", body: "sqlite live")
        document = Search.run(notes,
          Q.new(text: "sqlite", scope: [Place.new(hidden.stable_id, exclude: true)]))
        document.sections.map(&.title).should eq(["Live"])
      end
    end

    it "excludes a subtree from inside an included one" do
      with_notes do |notes|
        root = notes.create(nil, "Projects", body: "sqlite root")
        inner = notes.create(root.id, "Archive", body: "sqlite archive")
        notes.create(inner.id, "Deep", body: "sqlite deep")
        notes.create(root.id, "Live", body: "sqlite live")
        document = Search.run(notes, Q.new(text: "sqlite",
          scope: [Place.new(root.stable_id), Place.new(inner.stable_id, exclude: true)]))
        document.sections.map(&.title).sort.should eq(["Live", "Projects"])
      end
    end

    it "reports a deleted subtree as a skip and runs on the rest" do
      # Section 11 item 7: a deleted scope is a state, not a crash.
      with_notes do |notes|
        gone = notes.create(nil, "Doomed", body: "sqlite doomed")
        kept = notes.create(nil, "Kept", body: "sqlite kept")
        query = Q.new(text: "sqlite",
          scope: [Place.new(gone.stable_id), Place.new(kept.stable_id)])
        notes.delete(gone.id)
        document = Search.run(notes, query)
        document.sections.map(&.title).should eq(["Kept"])
        document.skipped.map(&.stable_id).should eq([gone.stable_id])
        document.skipped.first.reason.should eq(Search::SkipReason::Missing)
        document.skipped.first.exclude.should be_false
        document.skipped_text.should eq("1 scope skipped - not in this notebook")
      end
    end

    it "reports a deleted exclusion too, and which side it was on" do
      with_notes do |notes|
        gone = notes.create(nil, "Doomed", body: "nothing")
        notes.create(nil, "Kept", body: "sqlite kept")
        query = Q.new(text: "sqlite", scope: [Place.new(gone.stable_id, exclude: true)])
        notes.delete(gone.id)
        document = Search.run(notes, query)
        document.hit_count.should eq(1)
        document.skipped.first.exclude.should be_true
      end
    end

    it "searches nothing when every included subtree is gone" do
      with_notes do |notes|
        gone = notes.create(nil, "Doomed", body: "sqlite")
        notes.create(nil, "Elsewhere", body: "sqlite")
        query = Q.new(text: "sqlite", scope: [Place.new(gone.stable_id)])
        notes.delete(gone.id)
        document = Search.run(notes, query)
        document.searched.should eq(0)
        document.hit_count.should eq(0)
        document.skipped.size.should eq(1)
      end
    end
  end

  describe ".run, the header" do
    it "states the query and how much of the notebook was looked at" do
      with_notes do |notes|
        root = notes.create(nil, "Projects", body: "sqlite")
        notes.create(nil, "Elsewhere", body: "sqlite")
        Search.run(notes, Q.new(text: "sqlite")).header
          .should eq(%(Searching 2 notes for "sqlite"))
        Search.run(notes, Q.new(text: "sqlite", scope: [Place.new(root.stable_id)])).header
          .should eq(%(Searching 1 of 2 notes for "sqlite"))
        Search.run(notes, Q.new(text: "sql.te", match: Match::Regexp)).header
          .should eq(%(Searching 2 notes for "sql.te" (regex)))
      end
    end

    it "names the chips when they are the query" do
      with_notes do |notes|
        notes.create(nil, "A", format: "todotxt", body: "mow +home")
        Search.run(notes, Q.new(tags: [Tag.new(TagKind::Project, "home")])).header
          .should eq("Searching 1 note for +home")
      end
    end

    it "names a pair and a priority chip too, not only the tags" do
      # #507. `Document.subject` read `query.tags`, which was every
      # chip until `Term` became `Tag | Pair | Priority`. A person
      # filtering on `ike:sched` read a header that claimed to be
      # searching for their text alone, and the exclusion mark has to
      # follow every member rather than only one.
      with_notes do |notes|
        notes.create(nil, "A", format: "todotxt", body: "(B) mow +home ike:sched")
        Search.run(notes, Q.new(tags: [
          Burl::Search::Pair.new(key: "ike", value: "sched"),
          Burl::Search::Priority.new(letter: 'B'),
        ] of Burl::Search::Term)).header.should eq("Searching 1 note for ike:sched (B)")
        Search.run(notes, Q.new(text: "mow", tags: [
          Burl::Search::Pair.new(key: "due", value: "7d", exclude: true),
        ] of Burl::Search::Term)).header.should eq(%(Searching 1 note for "mow" -due:7d))
      end
    end

    it "is ASCII, which the font atlas requires" do
      with_notes do |notes|
        notes.create(nil, "A", body: "sqlite")
        header = Search.run(notes, Q.new(text: "sqlite")).header.not_nil!
        header.each_char { |c| c.ascii?.should be_true }
      end
    end
  end

  describe ".run, the widenings" do
    # Widenings are the way out of a search that found nothing, and appear
    # only then: dropping the scope here would find a second hit, and is
    # still not offered.
    it "offers none on a search that found something" do
      with_notes do |notes|
        inside = notes.create(nil, "Inside", body: "sqlite lives here")
        notes.create(nil, "Elsewhere", body: "sqlite lives here too")
        document = Search.run(notes, Q.new(text: "sqlite", scope: [Place.new(inside.stable_id)]))
        document.hit_count.should eq(1)
        document.widenings.should be_empty
        # The fixture fired: without the scope there is more to find.
        Search.run(notes, Q.new(text: "sqlite")).hit_count.should eq(2)
      end
    end

    it "names dropping the scope when the hits are outside it" do
      with_notes do |notes|
        empty = notes.create(nil, "Empty corner", body: "nothing of interest")
        notes.create(nil, "Elsewhere", body: "sqlite lives here")
        document = Search.run(notes, Q.new(text: "sqlite", scope: [Place.new(empty.stable_id)]))
        document.empty?.should be_true
        document.widenings.map(&.kind).should eq([Search::WideningKind::DropScope])
        widening = document.widenings.first
        widening.hit_count.should eq(1)
        # The offer is a `Query`, so accepting it is re-running this
        # engine rather than a second implementation of the same
        # relaxation.
        Search.run(notes, widening.query).hit_count.should eq(1)
      end
    end

    it "names turning the other kinds on" do
      with_notes do |notes|
        notes.create(nil, "Storage", body: "chose sqlite")
        document = Search.run(notes, Q.new(text: "sqlite", kinds: [Kind::Titles]))
        document.widenings.map(&.kind).should eq([Search::WideningKind::AllKinds])
        document.widenings.first.hit_count.should eq(1)
      end
    end

    it "names dropping the chips" do
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: "chase the invoice +work")
        document = Search.run(notes, Q.new(text: "invoice",
          tags: [Tag.new(TagKind::Project, "home")]))
        document.widenings.map(&.kind).should eq([Search::WideningKind::DropTags])
      end
    end

    it "offers the chip widening for a pair or a priority, not only for a tag" do
      # #507. The gate read `query.tags`, so a search filtered on
      # `ike:sched` or `(B)` alone found nothing and was offered no way
      # out -- the one state where a widening is the entire point. The
      # union made `tags` a subset of the chips and the gate did not
      # follow.
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: "chase the invoice ike:done")
        [Q.new(text: "invoice", tags: [Burl::Search::Pair.new(key: "ike", value: "sched")] of Burl::Search::Term),
         Q.new(text: "invoice", tags: [Burl::Search::Priority.new(letter: 'B')] of Burl::Search::Term)].each do |query|
          document = Search.run(notes, query)
          document.hit_count.should eq(0)
          document.widenings.map(&.kind).should eq([Search::WideningKind::DropTags])
          # And the widening it offers actually finds the line.
          Search.run(notes, document.widenings.first.query).hit_count.should eq(1)
        end
      end
    end

    it "drops every chip when it says it does, and says chips rather than tags" do
      # The other half of the same line. `copy_with(tags: [] of Tag)`
      # already dropped pairs and priorities too, so the behaviour was
      # right and the sentence was stale; the label now matches.
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: "chase the invoice +work")
        document = Search.run(notes, Q.new(text: "invoice", tags: [
          Tag.new(TagKind::Project, "home"),
          Burl::Search::Pair.new(key: "ike", value: "sched"),
        ] of Burl::Search::Term))
        widening = document.widenings.first
        widening.label.should eq("ignore the chip filters")
        widening.query.terms.should be_empty
        widening.query.groups.should be_empty
      end
    end

    it "keeps saying tags when the chips really are all tags" do
      # The label names what it will actually drop, so the wider
      # sentence appears only for a query that has earned it. This is
      # also what keeps `tag-click-context-row` -- the one scenario
      # that draws this offer -- off the re-record list.
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: "chase the invoice +work")
        document = Search.run(notes, Q.new(text: "invoice", tags: [
          Tag.new(TagKind::Project, "home"),
          Tag.new(TagKind::Context, "desk", exclude: true),
        ] of Burl::Search::Term))
        document.widenings.first.label.should eq("ignore the tag filters")
      end
    end

    it "names reading the pattern literally" do
      # A pattern that compiles and finds nothing, whose text is
      # nonetheless in the notebook: `a{2}` means "aa" to a regex and
      # is four characters to a person.
      with_notes do |notes|
        notes.create(nil, "Literal", body: "the a{2} placeholder")
        document = Search.run(notes, Q.new(text: "a{2}", match: Match::Regexp))
        document.empty?.should be_true
        document.widenings.map(&.kind).should eq([Search::WideningKind::LiteralText])
        Search.run(notes, document.widenings.first.query).hit_count.should eq(1)
      end
    end

    it "offers them in the fixed order, capped at three" do
      # Three qualifying widenings at once, each of which alone finds
      # something the query as posed does not.
      #
      # There is deliberately no fixture with four. `AllKinds` is the
      # missing one and it is close to unconstructable here: with a
      # chip on, only the task kinds can hit, and a `Tags` match is a
      # match on a token that is *inside* the raw line `Tasks` already
      # matched -- so a case where turning `Tags` on is the only thing
      # that helps would have to be a case where `Tasks` was off. The
      # cap is asserted as a bound rather than staged.
      with_notes do |notes|
        scope = notes.create(nil, "Empty corner", format: "todotxt", body: <<-BODY)
          baa job +home
          a{2} note +work
          BODY
        notes.create(nil, "Elsewhere", format: "todotxt", body: "baa report +work")
        document = Search.run(notes, Q.new(text: "a{2}", match: Match::Regexp,
          kinds: [Kind::Tasks],
          scope: [Place.new(scope.stable_id)],
          tags: [Tag.new(TagKind::Project, "work")]))
        document.empty?.should be_true
        document.widenings.size.should be <= Search::MAX_WIDENINGS
        document.widenings.map(&.kind).should eq([
          Search::WideningKind::DropScope,
          Search::WideningKind::DropTags,
          Search::WideningKind::LiteralText,
        ])
        # Every one of them is an offer that pays out.
        document.widenings.each do |widening|
          Search.run(notes, widening.query).hit_count.should eq(widening.hit_count)
          widening.hit_count.should be > 0
        end
      end
    end

    it "never offers a widening that would also find nothing" do
      with_notes do |notes|
        empty = notes.create(nil, "Empty corner", body: "nothing")
        notes.create(nil, "Elsewhere", body: "also nothing")
        document = Search.run(notes, Q.new(text: "sqlite", scope: [Place.new(empty.stable_id)]))
        document.empty?.should be_true
        document.widenings.should be_empty
      end
    end

    it "does not go looking for widenings of a widening" do
      # The guard that stops the relaxation pass recursing. If it did,
      # a hitless search on a notebook with several filters on would
      # not terminate in any useful time.
      with_notes do |notes|
        notes.create(nil, "A", body: "nothing here")
        document = Search.run(notes, Q.new(text: "sqlite", kinds: [Kind::Titles],
          match: Match::Regexp))
        document.widenings.should be_empty
      end
    end

    it "offers nothing to a search that found something" do
      with_paragraph do |notes, _|
        Search.run(notes, Q.new(text: "sqlite")).widenings.should be_empty
      end
    end
  end

  describe ".reresolve" do
    it "leaves an unmoved line where it is" do
      with_paragraph do |notes, note|
        Search.reresolve(notes, note.id, 2, "chose sqlite here").should eq(2)
      end
    end

    it "follows a line that moved" do
      # The `{note_id, line}` address goes stale the moment a line is
      # inserted above it, silently. A result document held in the
      # CONTEXT pane outlives plenty of edits.
      with_paragraph do |notes, note|
        notes.set_body(note.id, "inserted\n" + notes.find(note.id).not_nil!.body)
        Search.reresolve(notes, note.id, 2, "chose sqlite here").should eq(3)
      end
    end

    it "falls back to the top of the note when the text is gone" do
      with_paragraph do |notes, note|
        notes.set_body(note.id, "rewritten entirely")
        Search.reresolve(notes, note.id, 2, "chose sqlite here").should eq(0)
      end
    end

    it "falls back to the top when two lines carry the same text" do
      # **This is the case #498 corrected.** It used to answer the
      # first line carrying the text; note 81 section 11 item 7 says a
      # moved hit falls back to the note's top, and a hit whose new
      # home cannot be named is exactly that.
      #
      # What makes it more than a preference is what happened next:
      # `TaskWrite` refuses the identical address as `Status::Stale`,
      # so the app jumped the person to a row it would then decline to
      # tick. Two components each self-consistent, disagreeing where
      # neither one's own specs could look.
      with_notes do |notes|
        note = notes.create(nil, "Twins", body: "one\nsame line\ntwo\nsame line")
        notes.set_body(note.id, "prefix\none\nsame line\ntwo\nsame line")
        Search.reresolve(notes, note.id, 1, "same line").should eq(0)
      end
    end

    it "re-resolves a blank line only when the note has exactly one" do
      # The blank-text guard this used to carry was a special case of
      # the ambiguity rule above, and is gone with it: two blank lines
      # cannot say which one a blank hit meant, and one can.
      with_notes do |notes|
        gappy = notes.create(nil, "Gappy", body: "one\n\ntwo\n\nthree")
        notes.set_body(gappy.id, "prefix\none\n\ntwo\n\nthree")
        Search.reresolve(notes, gappy.id, 1, "").should eq(0)

        single = notes.create(nil, "One gap", body: "one\n\ntwo")
        notes.set_body(single.id, "prefix\none\n\ntwo")
        Search.reresolve(notes, single.id, 1, "").should eq(2)
      end
    end

    it "answers the same line TaskWrite would write to" do
      # The unification asserted rather than trusted: one rule, so a
      # jump can never land where a tick then refuses.
      with_notes do |notes|
        note = notes.create(nil, "Todo", format: "todotxt", body: "mow the lawn +home")
        notes.set_body(note.id, "call the bank +work\nmow the lawn +home")
        lines = Burl::Blocks.split(notes.find(note.id).not_nil!.body)
        address = Burl::LineAddress.new(note_id: note.id, line: 0,
          text: "mow the lawn +home")
        Search.reresolve(notes, note.id, 0, "mow the lawn +home")
          .should eq(Burl::TaskWrite.locate(lines, address))
      end
    end

    it "answers nil when the note itself is gone" do
      with_paragraph do |notes, note|
        notes.delete(note.id)
        Search.reresolve(notes, note.id, 2, "chose sqlite here").should be_nil
      end
    end

    it "takes a section and a line straight off a document" do
      with_paragraph do |notes, _|
        document = Search.run(notes, Q.new(text: "sqlite"))
        section = document.sections.first
        line = section.hit_lines.first
        Search.reresolve(notes, section, line).should eq(2)
      end
    end
  end
end

# #470, plan 370: `due_before:D` and `due_after:D` are keywords, not a range
# syntax (Paul: "due_after and due_before no ranges to parse just keywords"),
# and each excludes day D. Written as the tokens a person types, so the
# grammar is exercised from the front door.
describe "the due bounds" do
  body = [
    "a due:2026-09-01", # 0: the day after is excluded
    "b due:2026-09-15", # 1
    "c due:2026-09-30", # 2
    "d due:2026-10-01", # 3: the day before is excluded
    "e no date",        # 4
    "f due:tomorrow",   # 5: a key with no day
  ].join('\n')

  hits = ->(tokens : Array(String)) do
    with_notes do |notes|
      notes.create(nil, "A", format: "todotxt", body: body)
      terms = tokens.map { |token| Burl::SmartView.term_of(token).not_nil! }
      Burl::Search.run(notes, Q.new(tags: terms))
        .sections.first.hit_lines.map(&.number)
    end
  end

  it "keeps the days strictly after due_after" do
    hits.call(["due_after:2026-09-01"]).should eq([1, 2, 3])
  end

  it "keeps the days strictly before due_before" do
    hits.call(["due_before:2026-10-01"]).should eq([0, 1, 2])
  end

  it "makes the open interval between the two when both are given" do
    hits.call(["due_after:2026-09-01", "due_before:2026-10-01"]).should eq([1, 2])
  end

  it "keeps a task with no day out of an include, and in an exclusion" do
    hits.call(["due_after:2026-09-01"]).should_not contain(4)
    hits.call(["due_after:2026-09-01", "-due_before:2026-09-16"]).should eq([2, 3])
  end

  it "refuses a bound that is not a day, and spells the others back" do
    Burl::SmartView.term_of("due_before:tomorrow").should be_nil
    Burl::SmartView.term_of("due_after:2026-13-45").should be_nil
    term = Burl::SmartView.term_of("-due_after:2026-09-01").not_nil!
    Burl::SmartView.term_token(term).should eq("-due_after:2026-09-01")
    q = Q.new(tags: [term, Burl::SmartView.term_of("due_before:2026-10-01").not_nil!])
    Burl::SmartView.serialize(q).sort.should eq(["pair:-due_after:2026-09-01", "pair:due_before:2026-10-01"])
    Burl::SmartView.parse(Burl::SmartView.body(q)).query.should eq(q)
  end
end

require "./spec_helper"
require "../src/burl_ui/search_results"

# The results document, as rows.
#
# Everything here is the half a golden cannot check. A photograph of
# the results pane and a photograph of the same pane with every line
# number one too small are the same picture to anybody who is not
# counting, and "the reference drew nothing" and "the document says no
# hits" are the same picture full stop. Both are one assertion here.
private alias Results = Burl::UI::SearchResults
private alias Kind = Burl::UI::SearchResults::Kind
private alias Search = Burl::Search
private alias Q = Burl::Search::Query
private alias SKind = Burl::Search::Kind
private alias Match = Burl::Search::Match

private def with_notes(&)
  with_test_db do |db|
    yield Burl::Notes.new(db.db)
  end
end

# A hit in the middle of a body, so context reaches both ways.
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

private def rows_for(notes, query, dropped = nil)
  Results.rows(Search.run(notes, query), dropped)
end

describe Burl::UI::SearchResults do
  describe ".rows, the document" do
    it "opens with the header sentence, inside the scroll" do
      with_paragraph do |notes, _|
        rows = rows_for(notes, Q.new(text: "sqlite"))
        rows.first.kind.should eq(Kind::Header)
        rows.first.text.should eq(%(Searching 1 note for "sqlite"))
        # Part of the document, not chrome held outside it -- section
        # 2's reference prints it as the buffer's first line.
        rows.first.gutter.should be_empty
      end
    end

    it "heads each note's lines with its title" do
      with_paragraph do |notes, note|
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        section = rows.find { |r| r.kind.section? }.not_nil!
        section.text.should eq("Storage engine")
        section.address.not_nil!.note_id.should eq(note.id)
      end
    end

    it "numbers lines one-based in the gutter and zero-based in the address" do
      # The off-by-one a golden cannot see. `line.number` is the
      # `{note_id, line}` address every task tool uses; the gutter is
      # the only place one is added.
      with_paragraph do |notes, _|
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        hit = rows.find { |r| r.kind.hit? }.not_nil!
        hit.gutter.should eq("3:")
        hit.address.not_nil!.line.should eq(2)
        hit.text.should eq("chose sqlite here")
      end
    end

    it "writes section 2's own notation: a colon for a hit, bare for context" do
      with_paragraph do |notes, _|
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        lines = rows.select { |r| r.kind.hit? || r.kind.context? }
        lines.map(&.gutter).should eq(["2", "3:", "4"])
        lines.map(&.kind).should eq([Kind::Context, Kind::Hit, Kind::Context])
      end
    end

    it "lets a consumer tell a hit from context three ways, none of them the text" do
      # The distinction must survive the render boundary. If a
      # renderer had to re-check the text to decide how to draw a row,
      # the document would have degraded into a hit list with extra
      # fields.
      with_paragraph do |notes, _|
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        hit = rows.find { |r| r.kind.hit? }.not_nil!
        context = rows.find { |r| r.kind.context? }.not_nil!
        hit.kind.hit?.should be_true
        hit.spans.should_not be_empty
        hit.gutter.should end_with(":")
        context.kind.hit?.should be_false
        context.spans.should be_empty
        context.gutter.should_not end_with(":")
      end
    end

    it "carries the match spans so the boxes need no second match" do
      with_paragraph do |notes, _|
        hit = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
          .find { |r| r.kind.hit? }.not_nil!
        hit.spans.map(&.start).should eq([6])
        hit.spans.map(&.size).should eq([6])
      end
    end

    it "boxes a title that matched, in the section row" do
      with_notes do |notes|
        notes.create(nil, "sqlite research", body: "nothing here")
        rows = rows_for(notes, Q.new(text: "sqlite"))
        section = rows.find { |r| r.kind.section? }.not_nil!
        section.spans.map(&.start).should eq([0])
        # A title-only hit is a section with no lines under it. The
        # note is the hit.
        rows.count { |r| r.kind.hit? || r.kind.context? }.should eq(0)
      end
    end

    it "boxes the title and lists the lines when both matched" do
      # The combined state, which neither of the two around it
      # reaches: a section row carrying spans *and* having hit lines
      # under it. A renderer that treated `title_hit` as "this
      # section has no lines" would draw the title and drop the body
      # hits, and the two single-sided specs would both still pass.
      with_notes do |notes|
        notes.create(nil, "sqlite notes", body: "one\nchose sqlite here\nthree")
        rows = rows_for(notes, Q.new(text: "sqlite"))
        section = rows.find { |r| r.kind.section? }.not_nil!
        section.spans.map(&.start).should eq([0])
        rows.select { |r| r.kind.hit? }.map(&.gutter).should eq(["2:"])
        rows.select { |r| r.kind.context? }.map(&.gutter).should eq(["1", "3"])
      end
    end

    it "leaves a section's spans empty when only the body matched" do
      with_paragraph do |notes, _|
        rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
          .find { |r| r.kind.section? }.not_nil!.spans.should be_empty
      end
    end

    it "separates notes with one blank row, and never leads with one" do
      with_notes do |notes|
        notes.create(nil, "A", body: "sqlite one")
        notes.create(nil, "B", body: "sqlite two")
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        kinds = rows.map(&.kind)
        kinds.count(Kind::Blank).should eq(1)
        kinds.index(Kind::Blank).not_nil!
          .should be > kinds.index(Kind::Section).not_nil!
      end
    end

    it "keeps every row in document order" do
      with_notes do |notes|
        notes.create(nil, "A", body: "one\nsqlite two\nthree")
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        rows.map(&.kind).should eq([
          Kind::Header, Kind::Section, Kind::Context, Kind::Hit, Kind::Context,
        ])
      end
    end
  end

  describe ".rows, the three states a golden cannot separate" do
    it "gives a hitless search a notice and its widenings" do
      with_notes do |notes|
        notes.create(nil, "Storage", body: "chose sqlite")
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Titles]))
        rows.map(&.kind).should eq([Kind::Header, Kind::Notice, Kind::Widening])
        rows[1].text.should eq("no hits")
        rows[2].text.should eq("search titles, bodies, tasks and tags (1)")
        rows[2].widening.should_not be_nil
      end
    end

    it "gives a refused pattern the reason and nothing else" do
      # No header: a query that was refused was never run, so there is
      # nothing to say how much of the notebook it looked at. And no
      # widenings -- a refused query has not been narrowed, it has
      # been rejected.
      with_paragraph do |notes, _|
        rows = rows_for(notes, Q.new(text: "[", match: Match::Regexp))
        rows.map(&.kind).should eq([Kind::Notice])
        rows.first.text.should_not eq("no hits")
        rows.first.text.should_not be_empty
      end
    end

    it "gives a query nobody has typed no rows at all" do
      # **This is the state that looks like "no hits" in a
      # photograph.** An empty row list and a one-row list are the
      # same blank pane on screen and are not the same thing, and this
      # is the only place the difference is checkable.
      with_paragraph do |notes, _|
        rows_for(notes, Q.new).should be_empty
      end
    end

    it "offers at most three widenings, each carrying what it would find" do
      with_notes do |notes|
        notes.create(nil, "Literal", body: "the a{2} placeholder")
        rows = rows_for(notes, Q.new(text: "a{2}", match: Match::Regexp))
        widenings = rows.select { |r| r.kind.widening? }
        widenings.size.should be <= Burl::Search::MAX_WIDENINGS
        widenings.first.text.should eq("search for the text literally (1)")
        widenings.first.widening.not_nil!.hit_count.should eq(1)
      end
    end
  end

  describe ".rows, what the search could not look at" do
    it "says what a deleted scope skipped, under the header" do
      with_notes do |notes|
        gone = notes.create(nil, "Doomed", body: "sqlite doomed")
        notes.create(nil, "Kept", body: "sqlite kept")
        query = Q.new(text: "sqlite", kinds: [SKind::Body],
          scope: [Burl::Search::Place.new(gone.stable_id),
                  Burl::Search::Place.new(notes.all.find { |n| n.title == "Kept" }.not_nil!.stable_id)])
        notes.delete(gone.id)
        rows = Results.rows(Search.run(notes, query))
        rows[0].kind.should eq(Kind::Header)
        rows[1].kind.should eq(Kind::Skipped)
        rows[1].text.should eq("1 scope skipped - not in this notebook")
        # ...and the search still drew what it could reach.
        rows.count { |r| r.kind.hit? }.should eq(1)
      end
    end

    it "says how many hits went away with their notes" do
      # Section 11 item 7's header line. It needs a *before*, so the
      # engine can never produce it and it is passed in.
      with_paragraph do |notes, _|
        rows = rows_for(notes, Q.new(text: "sqlite"),
          Results::Dropped.new(hits: 3, notes: 2))
        dropped = rows.find { |r| r.kind.dropped? }.not_nil!
        dropped.text.should eq("3 hits dropped - 2 notes are gone")
      end
    end

    it "counts one hit and one note in the singular" do
      with_paragraph do |notes, _|
        rows = rows_for(notes, Q.new(text: "sqlite"),
          Results::Dropped.new(hits: 1, notes: 1))
        rows.find { |r| r.kind.dropped? }.not_nil!
          .text.should eq("1 hit dropped - 1 note is gone")
      end
    end

    it "keeps every sentence ASCII, which the font atlas requires" do
      with_paragraph do |notes, _|
        rows = rows_for(notes, Q.new(text: "sqlite"),
          Results::Dropped.new(hits: 2, notes: 1))
        rows.each { |row| row.text.each_char { |c| c.ascii?.should be_true } }
      end
    end
  end

  describe ".vanished" do
    it "names the notes that had hits and now have none" do
      with_notes do |notes|
        a = notes.create(nil, "A", body: "sqlite one")
        notes.create(nil, "B", body: "sqlite two")
        query = Q.new(text: "sqlite", kinds: [SKind::Body])
        before = Search.run(notes, query)
        notes.delete(a.id)
        after = Search.run(notes, query)
        Results.vanished(before, after).map(&.title).should eq(["A"])
      end
    end

    it "names a note that merely stopped matching, because it cannot tell" do
      # **Candidates, not an answer.** A note leaves the document for
      # two reasons and only one of them is "dropped with a header
      # line". Telling them apart needs a `Burl::Notes`, so the caller
      # filters by existence -- and this spec is what stops somebody
      # reading the return value as the answer.
      with_notes do |notes|
        a = notes.create(nil, "A", body: "sqlite one")
        notes.create(nil, "B", body: "sqlite two")
        query = Q.new(text: "sqlite", kinds: [SKind::Body])
        before = Search.run(notes, query)
        notes.set_body(a.id, "nothing of interest")
        after = Search.run(notes, query)
        Results.vanished(before, after).map(&.title).should eq(["A"])
        # ...and the note is still there, which is how the caller
        # knows not to report it as dropped.
        notes.find(a.id).should_not be_nil
      end
    end

    it "is empty when nothing went away" do
      with_paragraph do |notes, _|
        query = Q.new(text: "sqlite")
        document = Search.run(notes, query)
        Results.vanished(document, document).should be_empty
      end
    end
  end

  describe ".gutters, and the alignment trap under them" do
    it "makes a hit's gutter one character longer than a context line's" do
      # The trap. A hit at line 10 is `10:` and a context line at 9 is
      # `9` -- so the widest gutter is not the widest *number*, and a
      # column sized on `display_number.to_s` would be one glyph short
      # and push every hit row right of every context row.
      #
      # Deliberately no `gutter_width` helper returning 3: a character
      # count is only a width if the digits are tabular, and burl
      # measures DejaVuSans through `#measure_text` precisely because
      # nothing may assume a glyph's advance. The strings are the
      # checkable part; the pixels are the renderer's.
      with_notes do |notes|
        body = Array.new(12) { |i| i == 9 ? "sqlite here" : "line #{i}" }.join("\n")
        notes.create(nil, "Twelve", body: body)
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        rows.select { |r| r.kind.hit? }.map(&.gutter).should eq(["10:"])
        rows.select { |r| r.kind.context? }.map(&.gutter).should eq(["9", "11"])
        Results.gutters(rows).should eq(["9", "10:", "11"])
      end
    end

    it "lists each distinct gutter once, in document order" do
      with_notes do |notes|
        notes.create(nil, "A", body: "sqlite one\ntwo")
        notes.create(nil, "B", body: "sqlite three\nfour")
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        Results.gutters(rows).should eq(["1:", "2"])
      end
    end

    it "is empty for a document with no numbered rows" do
      with_notes do |notes|
        notes.create(nil, "Storage", body: "chose sqlite")
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Titles]))
        rows.none? { |r| r.kind.hit? || r.kind.context? }.should be_true
        Results.gutters(rows).should be_empty
      end
    end
  end

  describe ".row_of" do
    it "finds the row a note's line is drawn on" do
      with_paragraph do |notes, note|
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        index = Results.row_of(rows, note.id, 2).not_nil!
        rows[index].kind.should eq(Kind::Hit)
        rows[index].gutter.should eq("3:")
      end
    end

    it "finds a context row too, so a jump can land on one" do
      with_paragraph do |notes, note|
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        rows[Results.row_of(rows, note.id, 1).not_nil!].kind.should eq(Kind::Context)
      end
    end

    it "never answers the section row, whose address is line 0" do
      # The section row carries the note's address so a click on the
      # title can open the note, and its line is 0 -- which is also a
      # real body line. Without the kind test a jump to line 0 would
      # land on the header.
      with_notes do |notes|
        note = notes.create(nil, "A", body: "sqlite one\ntwo")
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        rows[Results.row_of(rows, note.id, 0).not_nil!].kind.should eq(Kind::Hit)
      end
    end

    it "answers nil for a line this document does not draw" do
      with_paragraph do |notes, note|
        rows = rows_for(notes, Q.new(text: "sqlite", kinds: [SKind::Body]))
        Results.row_of(rows, note.id, 4).should be_nil
      end
    end
  end
end

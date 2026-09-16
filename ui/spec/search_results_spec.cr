require "./spec_helper"
require "../src/burl_ui/search_results"
require "../src/burl_ui/virtual_note"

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

  # #364's field, and the whole reason it is a parameter rather than
  # something this module derives: `task_index` names a position in
  # the reference's own projection, so it is asserted against a real
  # `VirtualNote::SearchSource` rather than against an array this
  # spec built to agree with itself.
  describe "#task_index, against a real projection" do
    it "points at the projection entry for the line it is drawn on" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Todo", format: "todotxt", body: <<-BODY)
          mow the lawn +home
          chase the invoice +work
          BODY
        source = Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "invoice"))
        note = source.build(db.db)
        rows = Results.rows(note.document.not_nil!, nil, note.tasks)
        hit = rows.find { |r| r.kind.hit? }.not_nil!
        index = hit.task_index.not_nil!
        # The index resolves through the reference's own accessor, and
        # lands on the line the row is drawn from.
        task = note.task(index).not_nil!
        task.note_id.should eq(hit.address.not_nil!.note_id)
        task.line.should eq(hit.address.not_nil!.line)
        task.raw.should eq(hit.text)
      end
    end

    it "sets it on a context row, not only on the hit" do
      # Paul ruled the gesture is about **where the click happens**, so
      # a context row -- a line of the note the person can see and
      # point at -- carries one.
      #
      # This spec was pinned inverted for one commit, asserting that it
      # did not, and naming the single line responsible:
      # `SearchSource.task_hits` selected on
      # `line.reasons.any?(&.task_line?)`, scoping the projection by
      # **why the engine returned the line**. The widening replaced
      # that selection with `drawn` -- every line the document draws --
      # and moved the reason test into a separate mask that only the
      # lens layout consults. The inversion matches the cause the old
      # comment named, which is the half worth checking: a spec that
      # flips for a reason nobody predicted is a finding, not a fix.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Todo", format: "todotxt", body: <<-BODY)
          mow the lawn +home
          chase the invoice +work
          call the bank +work
          BODY
        source = Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "invoice"))
        note = source.build(db.db)
        rows = Results.rows(note.document.not_nil!, nil, note.tasks)
        context = rows.select { |r| r.kind.context? }
        context.should_not be_empty
        context.each { |row| row.task?.should be_true }
      end
    end

    it "sets it whatever kind produced the hit" do
      # The invisible distinction, closed. Two identical lines, one
      # searched with kinds=[Tasks] and one with kinds=[Body]: the
      # reader cannot tell them apart on screen, so the gesture must
      # not either. Same widening, same one-line cause as above.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Todo", format: "todotxt", body: "write the docs +burl")
        by_task = Burl::UI::VirtualNote::SearchSource.new(
          Q.new(text: "docs", kinds: [SKind::Tasks])).build(db.db)
        by_body = Burl::UI::VirtualNote::SearchSource.new(
          Q.new(text: "docs", kinds: [SKind::Body])).build(db.db)
        task_row = ->(note : Burl::UI::VirtualNote) {
          Results.rows(note.document.not_nil!, nil, note.tasks)
            .find { |r| r.kind.hit? }.not_nil!
        }
        task_row.call(by_task).task?.should be_true
        task_row.call(by_body).task?.should be_true
      end
    end

    it "leaves a title hit without one" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "invoice notes", format: "todotxt", body: "mow the lawn +home")
        source = Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "invoice"))
        note = source.build(db.db)
        rows = Results.rows(note.document.not_nil!, nil, note.tasks)
        rows.find { |r| r.kind.section? }.not_nil!.task?.should be_false
      end
    end

    it "leaves a hit on a line that is not a task without one" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Prose", body: "an invoice in ordinary prose")
        source = Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "invoice"))
        note = source.build(db.db)
        rows = Results.rows(note.document.not_nil!, nil, note.tasks)
        rows.find { |r| r.kind.hit? }.not_nil!.task?.should be_false
      end
    end

    it "leaves a markdown task line without one, because the projection is todotxt" do
      # `SearchSource.task_hits` is todotxt-only on `TaskSource`'s
      # terms, so the gesture reaches exactly the lines whose
      # vocabulary `TaskList.tag_of_token` can consult. A markdown
      # checkbox hit is in the document and not in the projection.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Md", format: "markdown",
          body: "- [ ] 2026-09-01 chase the invoice +work")
        source = Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "invoice"))
        note = source.build(db.db)
        rows = Results.rows(note.document.not_nil!, nil, note.tasks)
        rows.find { |r| r.kind.hit? }.not_nil!.task?.should be_false
      end
    end

    it "is nil everywhere when no projection is passed" do
      with_notes do |notes|
        notes.create(nil, "Todo", format: "todotxt", body: "chase the invoice +work")
        rows = rows_for(notes, Q.new(text: "invoice"))
        rows.none?(&.task?).should be_true
      end
    end
  end

  # #364's token ranges. The renderer splits its runs at these so a
  # tag is clickable; without them the only spans on a results row
  # are the *match* spans, and the gesture reached exactly the tokens
  # the query had highlighted.
  describe "#tokens, the tag ranges a click needs" do
    it "finds every tag on the line, not only the matched one" do
      # burl-ca's finding, as an assertion. The query is `burl`, so
      # `+burl` carries a match span and `@desk` carries none -- and
      # both must be tokens, because a gesture whose reach depends on
      # the query rather than the line is the leak this whole row
      # model exists to prevent.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Todo", format: "todotxt", body: "write the +burl addendum @desk")
        note = Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "burl")).build(db.db)
        row = Results.rows(note.document.not_nil!, nil, note.tasks)
          .find { |r| r.kind.hit? }.not_nil!
        row.tokens.map(&.label).should eq(["+burl", "@desk"])
        # ...and only one of them is a match, which is the asymmetry
        # that used to decide the gesture.
        row.spans.size.should eq(1)
      end
    end

    it "locates a token by its own boundaries, not by searching for its text" do
      # `+home` inside `+homework` is the case a `text.index("+home")`
      # would get wrong, and it would get it wrong *silently* -- the
      # range would land on the first four characters of the longer
      # token and the click would filter on a tag the line does not
      # carry.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Todo", format: "todotxt", body: "sort +homework then +home")
        note = Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "sort")).build(db.db)
        row = Results.rows(note.document.not_nil!, nil, note.tasks)
          .find { |r| r.kind.hit? }.not_nil!
        row.tokens.map(&.label).should eq(["+homework", "+home"])
        row.tokens.map { |t| t.span.start }.should eq([5, 20])
        # The ranges name the text they claim to.
        row.tokens.each do |token|
          "sort +homework then +home"[token.span.to_range].should eq(token.label)
        end
      end
    end

    it "asks TaskList.tag_of_token rather than deciding by shape" do
      # `app_todotxt.cr:430`'s rule -- *membership rather than shape*.
      # A `+foo` inside a URL is not a project, and the parsed
      # `TodoLine` is what says so. Deciding here by "starts with a
      # plus" would reintroduce the bug that comment records.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Todo", format: "todotxt",
          body: "read https://example.com/a+plus and +real")
        note = Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "read")).build(db.db)
        row = Results.rows(note.document.not_nil!, nil, note.tasks)
          .find { |r| r.kind.hit? }.not_nil!
        row.tokens.map(&.label).should eq(["+real"])
      end
    end

    it "gives a context row its tokens too" do
      # Same reason `task_index` is set on one: Paul's ruling is about
      # where the click happens, and a context line is a line the
      # person can see and point at.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Todo", format: "todotxt", body: "mow the lawn +home\nfind it +work")
        note = Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "find")).build(db.db)
        rows = Results.rows(note.document.not_nil!, nil, note.tasks)
        rows.select { |r| r.kind.context? }.first.tokens.map(&.label).should eq(["+home"])
      end
    end

    it "leaves a non-task row without tokens" do
      with_notes do |notes|
        notes.create(nil, "Prose", body: "an +invoice in ordinary prose")
        rows = rows_for(notes, Q.new(text: "invoice"))
        rows.find { |r| r.kind.hit? }.not_nil!.tokens.should be_empty
      end
    end
  end

  describe ".archived_band_text" do
    it "counts notes and spells it the way the tree does" do
      # `label (count)` is `.widening_text`'s shape, and it is also how
      # `app_draw.cr`'s `section_count` spells the Archive section's
      # count in the tree. One feature spelling its count two ways in
      # two panes is a difference a person notices and cannot explain,
      # so this example is as much about the tree as about this string.
      Results.archived_band_text(3).should eq("Archived (3)")
    end

    it "does not pluralise, and one is the case that would tempt it" do
      # `.widening_text` does not either. The band is a label with a
      # number after it, not a sentence -- `.dropped_text` is the
      # sentence in this file and it pluralises properly, which is the
      # contrast worth keeping.
      Results.archived_band_text(1).should eq("Archived (1)")
    end

    it "stays inside the font atlas" do
      # `.dropped_text`'s constraint, asserted rather than trusted: the
      # atlas is raylib's default 95 printable ASCII glyphs, so a
      # character outside that range draws as the fallback box. A
      # future edit reaching for an en dash or a bullet fails here
      # instead of in a golden nobody looks at closely.
      text = Results.archived_band_text(12)
      text.each_char { |c| c.ord.should be < 127 }
      text.should_not be_empty
    end
  end

  # #538's band, in the four states the answer can be in.
  #
  # ## The fixture's titles and creation order are LOAD-BEARING
  #
  # The note that must end up **second** is created **first** and titled
  # `A …` so that alphabetical order also puts it first. Measured before
  # these examples were written: with no rule applied, `Search.run` hands
  # sections back in creation order, which here is also alphabetical, and
  # that order puts the archived note **first** -- so the right answer is
  # one **neither fallback can produce**, and arm 1 can only go green if
  # the rule ran.
  #
  # A fixture whose creation order already produced the right answer is
  # how the sibling lane got a green assertion, a green mutation, and a
  # meaningless arrangement. Tidying `A`/`B` into prettier titles
  # restores that silently.
  #
  # One thing this fixture deliberately cannot do: because creation and
  # alphabetical order **agree** here, an arm cannot say *which* fallback
  # fired when the rule is absent. That is fine for the claim being made
  # and would be a false reading of it as two claims.
  describe ".rows, the archived band" do
    it "puts live sections first and the archived ones under a band" do
      with_notes do |notes|
        retired = notes.create(nil, "A retired sqlite", body: "chose sqlite here")
        notes.create(nil, "B current sqlite", body: "chose sqlite here")
        notes.set_archived(retired.id, true)
        rows = rows_for(notes, Q.new(text: "sqlite"))

        # Presence first, position second: a bare `.not_nil!` on a
        # missing band raises NilAssertionError, which names no claim --
        # and two different mutations then die identically. Measured:
        # removing the band emission and forcing the gate false both
        # killed this example with the same opaque error.
        rows.any?(&.kind.archived_band?).should be_true
        band = rows.index { |r| r.kind.archived_band? }.not_nil!
        titles = rows.select(&.kind.section?).map(&.text)
        titles.should eq(["B current sqlite", "A retired sqlite"])

        # The live section is above the band and the archived one below
        # it -- stated as positions rather than as an order, because
        # "live first" and "archived under the band" are two claims and
        # a title list alone only carries the first.
        live_at = rows.index { |r| r.kind.section? && r.text == "B current sqlite" }.not_nil!
        archived_at = rows.index { |r| r.kind.section? && r.text == "A retired sqlite" }.not_nil!
        live_at.should be < band
        archived_at.should be > band
      end
    end

    it "counts the notes under it, not the hit lines" do
      with_notes do |notes|
        # Two hits in one note. A band counting lines would say 2.
        retired = notes.create(nil, "A retired sqlite",
          body: "chose sqlite here\nand sqlite again")
        notes.create(nil, "B current sqlite", body: "chose sqlite here")
        notes.set_archived(retired.id, true)
        rows = rows_for(notes, Q.new(text: "sqlite"))

        rows.any?(&.kind.archived_band?).should be_true
        band = rows.find { |r| r.kind.archived_band? }.not_nil!
        band.text.should eq("Archived (1)")
        # The control that makes the number mean something: the note
        # really does have two hit rows under the band.
        hits = rows.count { |r| r.kind.hit? }
        hits.should eq(3)
      end
    end

    it "draws no band when nothing archived matched" do
      # **Arm 1 minus one line.** Same titles, same creation order, same
      # query -- only the `set_archived` call is gone. Without that, this
      # example would pass on any fixture in the suite, because nothing
      # else here is archived: the absence of a band would be attributable
      # to the corpus rather than to the rule. Arm 1 is this example's
      # control and this is arm 1's; neither means much alone.
      with_notes do |notes|
        notes.create(nil, "A retired sqlite", body: "chose sqlite here")
        notes.create(nil, "B current sqlite", body: "chose sqlite here")
        rows = rows_for(notes, Q.new(text: "sqlite"))

        rows.any?(&.kind.archived_band?).should be_false
        rows.select(&.kind.section?).size.should eq(2)
      end
    end

    it "leads with the notice when only archived notes matched" do
      # The ruling: live results lead, and when there are none, saying so
      # IS the lead.
      #
      # **The tell is that a `Notice` exists at all**, not where the band
      # sits. `Document#empty_text` returns "no hits" only when `sections`
      # is empty, and an archived section is a section -- so under a
      # no-op this note is simply a live hit, the document is not empty,
      # and there is no notice to emit. Asserting the band's *position*
      # would pass on that wrong frame; asserting the notice cannot.
      with_notes do |notes|
        retired = notes.create(nil, "A retired sqlite", body: "chose sqlite here")
        notes.set_archived(retired.id, true)
        rows = rows_for(notes, Q.new(text: "sqlite"))

        # Both presences asserted before either position, so the two
        # mutations this arm is meant to separate fail on DIFFERENT
        # lines: removing the band leaves the notice, forcing the gate
        # false leaves neither.
        rows.any?(&.kind.notice?).should be_true
        rows.any?(&.kind.archived_band?).should be_true
        notice = rows.index { |r| r.kind.notice? }.not_nil!
        band = rows.index { |r| r.kind.archived_band? }.not_nil!
        notice.should be < band
        rows[notice].text.should eq(Results::LIVE_EMPTY_NOTICE)
        rows.select(&.kind.section?).map(&.text).should eq(["A retired sqlite"])
      end
    end

    it "spells that notice the way the engine spells an empty document" do
      # `LIVE_EMPTY_NOTICE` duplicates `Document#empty_text`'s words
      # because that method returns nil in the archived-only case and the
      # string cannot be borrowed at runtime. This pins the two together:
      # a genuinely empty document's notice must read the same. Duplicated
      # with a check beats duplicated silently.
      with_notes do |notes|
        notes.create(nil, "Unrelated", body: "nothing matching here")
        rows = rows_for(notes, Q.new(text: "sqlite"))
        rows.find { |r| r.kind.notice? }.not_nil!.text.should eq(Results::LIVE_EMPTY_NOTICE)
      end
    end

    it "draws no band when nothing matched at all" do
      # The arm that catches a band emitted unconditionally: it fails
      # nothing else in this set.
      with_notes do |notes|
        notes.create(nil, "Unrelated", body: "nothing matching here")
        rows = rows_for(notes, Q.new(text: "sqlite"))
        rows.any?(&.kind.archived_band?).should be_false
      end
    end
  end
end

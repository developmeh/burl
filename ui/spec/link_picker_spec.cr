require "./spec_helper"
require "../src/burl_ui/link_picker"

# The wikilink dropdown's model, specced against a real `.burl` rather
# than only photographed.
#
# Two halves, and the first is the reason this file is long. `.opening` is
# a *parser*, and a golden can only ever show that some rows appeared --
# it cannot show that `[[Done]] and [[hal` completes the second opener and
# not the first, or that a `]]` on the next line does not close the one
# above it. `BURL_UI_SCRIPT` cannot show it either: it dispatches into
# `App#build_actions` and never touches raylib's keyboard pipeline, so the
# only other place these cases could be checked is by hand, once, on a
# running window.
private def with_seeded_notes(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    root = notes.create(nil, "Projects", body: "")
    notes.create(root.id, "Storage engine", body: "chose sqlite")
    notes.create(nil, "Storage engine", body: "a second note with the same title")
    notes.create(nil, "Unrelated", body: "no mention of the word at all")
    yield notes, notes.all
  end
end

describe Burl::UI::LinkPicker do
  describe ".opening" do
    it "reports the opener and everything typed since it" do
      opening = Burl::UI::LinkPicker.opening("see [[stor", 10).not_nil!
      opening.start.should eq(4)
      opening.query.should eq("stor")
      # What the insertion has to delete backwards over: `[[` plus the
      # query.
      opening.size.should eq(6)
    end

    it "reports an opener with nothing typed after it yet" do
      opening = Burl::UI::LinkPicker.opening("see [[", 6).not_nil!
      opening.start.should eq(4)
      opening.query.should eq("")
    end

    it "reports an opener at the very end of the buffer" do
      # The `- 1` in every one of these scans is where an off-by-one
      # would hide, and the last two characters of the line are exactly
      # where it would show.
      Burl::UI::LinkPicker.opening("[[", 2).should_not be_nil
      Burl::UI::LinkPicker.opening("[[a", 3).try(&.query).should eq("a")
    end

    it "does not report an opener the caret has not reached" do
      # A caret between the two brackets has typed one square bracket,
      # not an opener.
      Burl::UI::LinkPicker.opening("see [[stor", 5).should be_nil
      Burl::UI::LinkPicker.opening("see [[stor", 0).should be_nil
    end

    it "ignores a link that is already closed" do
      # `WikiLinks.extract` sees this as one complete link, and so must
      # this: it is written, and re-offering the dropdown for it would
      # fight the person editing its text.
      Burl::UI::LinkPicker.opening("see [[Storage engine]] here", 21).should be_nil
      Burl::UI::LinkPicker.opening("see [[Storage engine]]", 22).should be_nil
    end

    it "completes the second of two openers on one line" do
      line = "[[Done]] and [[hal"
      opening = Burl::UI::LinkPicker.opening(line, line.size).not_nil!
      opening.start.should eq(13)
      opening.query.should eq("hal")
    end

    it "completes the innermost of two unclosed openers" do
      # `[[a [[b` -- `extract` steps an unclosed opener forward by two,
      # so it would see both, and the caret is inside the later one.
      opening = Burl::UI::LinkPicker.opening("[[a [[b", 7).not_nil!
      opening.start.should eq(4)
      opening.query.should eq("b")
    end

    it "treats a `]]` on another line as no closer at all" do
      # The caller hands over one line, which is the whole point: a link
      # never spans a newline (`WikiLinks`' own rule), so an opener whose
      # only `]]` is on a later line is genuinely unclosed and the
      # dropdown belongs on it.
      body = "see [[stor\nand ]] later"
      line = body.lines.first
      Burl::UI::LinkPicker.opening(line, line.size).try(&.query).should eq("stor")
    end

    it "stops once a label has been started" do
      # `|` means the target half is finished; there is nothing left for
      # the dropdown to complete, and it must not overwrite the label.
      Burl::UI::LinkPicker.opening("[[Storage engine|the ", 21).should be_nil
    end

    it "gives up on a query no title could be" do
      long = "[[" + "x" * (Burl::UI::LinkPicker::MAX_QUERY + 1)
      Burl::UI::LinkPicker.opening(long, long.size).should be_nil
      ok = "[[" + "x" * Burl::UI::LinkPicker::MAX_QUERY
      Burl::UI::LinkPicker.opening(ok, ok.size).should_not be_nil
    end

    it "finds nothing in a line with no opener" do
      Burl::UI::LinkPicker.opening("just some prose", 9).should be_nil
      Burl::UI::LinkPicker.opening("", 0).should be_nil
    end
  end

  describe ".run" do
    it "offers nothing at all for an empty query" do
      with_seeded_notes do |notes, all|
        Burl::UI::LinkPicker.run(notes, all, "").rows.should be_empty
        Burl::UI::LinkPicker.run(notes, all, "   ").rows.should be_empty
      end
    end

    it "carries the stable id a bound link needs" do
      with_seeded_notes do |notes, all|
        results = Burl::UI::LinkPicker.run(notes, all, "Unrelated")
        candidate = results.candidates.first
        candidate.stable_id.size.should eq(Burl::WikiLinks::ID_LENGTH)
        # ...and the link built from it is one `WikiLinks` reads back as
        # bound, to this exact note. That round trip is the feature.
        ref = Burl::WikiLinks.at(Burl::UI::LinkPicker.insertion(candidate), 3).not_nil!
        ref.bound?.should be_true
        ref.id.should eq(candidate.stable_id)
        notes.resolve_ref(ref).should eq(candidate.id)
      end
    end

    it "tells two notes with the same title apart by their tree path" do
      with_seeded_notes do |notes, all|
        results = Burl::UI::LinkPicker.run(notes, all, "Storage engine")
        results.candidates.map(&.title).should eq(["Storage engine", "Storage engine"])
        # The whole disambiguation: same text, different path, and two
        # different stable ids behind them. `Notes#resolve_title` picks
        # the lowest rowid silently; this is what lets a person choose.
        results.candidates.map(&.path).sort.should eq(["", "Projects"])
        results.candidates.map(&.stable_id).uniq.size.should eq(2)
      end
    end

    it "ranks an exact title above a prefix above a bare substring" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "a storage note")
        notes.create(nil, "storage")
        notes.create(nil, "storage engine")
        results = Burl::UI::LinkPicker.run(notes, notes.all, "storage")
        results.candidates.map(&.title).should eq(["storage", "storage engine", "a storage note"])
      end
    end

    # #393, measured 2026-10-05: the picker's candidates come from
    # SQLite `LIKE`, which folds ASCII only -- the same fold resolution
    # uses -- so a note titled `École` is not a candidate for `école`,
    # and the create row offers `école` as the different note resolution
    # says it is. This is what keeps the exact row agreeing with
    # resolution; `rank`'s tier 0 states the same rule for itself.
    it "offers an accented title only as resolution would resolve it" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "École")
        lower = Burl::UI::LinkPicker.run(notes, notes.all, "école")
        lower.candidates.map(&.title).should_not contain("École")
        lower.create_title.should eq("école")
        # The control: the spelling resolution does match is offered, and
        # nothing is offered for creation.
        same = Burl::UI::LinkPicker.run(notes, notes.all, "ÉCOLE")
        same.candidates.map(&.title).should eq(["École"])
        same.create_title.should be_nil
      end
    end

    it "offers to create a note when nothing carries that title" do
      with_seeded_notes do |notes, all|
        results = Burl::UI::LinkPicker.run(notes, all, "Brand new")
        results.create_title.should eq("Brand new")
        results.rows.map(&.text).should eq(["Create note \"Brand new\""])
        # The create row is not a candidate, which is what
        # `App#accept_link_picker!` branches on.
        results.rows.first.candidate_index.should be_nil
        results.candidate_at(0).should be_nil
      end
    end

    it "does not offer to create a note that already exists" do
      with_seeded_notes do |notes, all|
        # Case-insensitively, because `Notes#resolve_title` is -- an
        # offer to create `unrelated` beside a note called `Unrelated`
        # would be an offer to make the duplicate the tie-break exists
        # to cope with.
        Burl::UI::LinkPicker.run(notes, all, "unrelated").create_title.should be_nil
      end
    end

    it "puts the create row last, under the matches" do
      with_seeded_notes do |notes, all|
        rows = Burl::UI::LinkPicker.run(notes, all, "Storage").rows
        rows.size.should eq(3)
        rows[0].candidate_index.should eq(0)
        rows[1].candidate_index.should eq(1)
        rows[2].candidate_index.should be_nil
        # Enter with nothing moved picks a *match*, not a new note.
        rows.first.candidate_index.should_not be_nil
      end
    end

    it "skips a hit the tree has not seen yet rather than offering an unbindable row" do
      with_seeded_notes do |notes, all|
        # `all` is a snapshot; a note created after it was taken has no
        # stable id to bind to as far as this call is concerned, and an
        # unbound link is the state the feature exists to stop producing.
        notes.create(nil, "Unrelated sequel")
        Burl::UI::LinkPicker.run(notes, all, "Unrelated sequel").candidates.should be_empty
      end
    end

    # Plan 285, BUG NULTITLE: the query is folded the way `Notes#create`
    # will store it before it is resolved, so a pasted "Foo<BEL>" finds
    # the "Foo" that exists rather than offering to make a second one,
    # and a query of control characters alone offers no create row.
    it "folds the query before resolving it, so a control character cannot make a second note" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Foo")
        results = Burl::UI::LinkPicker.run(notes, notes.all, "Foo\u0007")
        results.create_title.should be_nil
        results.candidates.map(&.title).should eq(["Foo"])

        Burl::UI::LinkPicker.run(notes, notes.all, "Bar\u0007").create_title.should eq("Bar")
        Burl::UI::LinkPicker.run(notes, notes.all, "\u0007\t").rows.should be_empty
      end
    end

    # The same case end to end, as `App#create_link_picker_note!` drives
    # it: the create row's title goes to `EditController#create_child_of`.
    # Unfolded, "Foo<BEL>" is offered, and created as a second "Foo".
    it "leaves one Foo when the picker is asked for Foo<BEL>" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Parent")
        notes.create(nil, "Foo")
        tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
        ctl = Burl::UI::EditController.new(notes, tree)
        if title = Burl::UI::LinkPicker.run(notes, notes.all, "Foo\u0007").create_title
          ctl.create_child_of(parent.id, title)
        end
        notes.all.count { |n| n.title == "Foo" }.should eq(1)
      end
    end
  end

  describe ".fit_path" do
    # The measuring block is `{ |t| t.size }` throughout -- one "pixel"
    # per character, so these examples read as arithmetic rather than as
    # font metrics while exercising the identical code path a
    # proportional `#measure_text` takes.
    it "keeps a path that already fits" do
      Burl::UI::LinkPicker.fit_path("Welcome / Examples", 100) { |t| t.size }
        .should eq("Welcome / Examples")
    end

    it "drops elements from the front, not the back" do
      # The tail is the half that disambiguates: two notes called "Notes"
      # are told apart by their immediate parents, not by the root they
      # share.
      Burl::UI::LinkPicker.fit_path("Welcome / Examples", 15) { |t| t.size }
        .should eq("... / Examples")
    end

    it "gives up rather than showing one element with no marker" do
      Burl::UI::LinkPicker.fit_path("Welcome / Examples", 5) { |t| t.size }
        .should eq("")
      Burl::UI::LinkPicker.fit_path("", 100) { |t| t.size }.should eq("")
    end
  end

  describe ".insertion" do
    it "writes the bound form the grammar reads back" do
      candidate = Burl::UI::LinkPicker::Candidate.new(
        id: 1_i64, title: "Storage engine",
        stable_id: "0de00000000000000000000000000001", path: "", archived: false)
      Burl::UI::LinkPicker.insertion(candidate)
        .should eq("[[Storage engine::0de00000000000000000000000000001]]")
    end

    it "keeps a title that would break the grammar from breaking it" do
      # A title containing `]]` would end the link before its own id and
      # produce exactly the unbound, half-written link this feature
      # exists to prevent. The id is authoritative and the text is
      # presentation (ADR-0016 part 2), so dropping the brackets from the
      # text costs nothing that resolution depends on.
      candidate = Burl::UI::LinkPicker::Candidate.new(
        id: 1_i64, title: "odd ]] title | here",
        stable_id: "0de00000000000000000000000000001", path: "", archived: false)
      text = Burl::UI::LinkPicker.insertion(candidate)
      ref = Burl::WikiLinks.at(text, 3).not_nil!
      ref.bound?.should be_true
      ref.id.should eq("0de00000000000000000000000000001")
      ref.target.should eq("odd  title  here")
    end
  end
end

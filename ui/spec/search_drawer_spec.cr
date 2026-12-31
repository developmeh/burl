require "./spec_helper"
require "burl-backend/burl/smart_view"
require "../src/burl_ui/search_drawer"
require "../src/burl_ui/virtual_note"

# The search drawer's model (#496, #499): every control is a function
# from a `Search::Query` to a `Search::Query`, the `in:` grammar, and
# the search source's projection of a document into a virtual note.
# Specced rather than photographed for `find.cr`'s reason: a golden can
# show that a toggle lit, and cannot say that the last kind refused to
# go dark or that `-Examples` became an exclusion.
private alias SD = Burl::UI::SearchDrawer
private alias Q = Burl::Search::Query
private alias Kind = Burl::Search::Kind

describe Burl::UI::SearchDrawer do
  describe "the words on screen and in a saved view" do
    it "are the same for every kind" do
      Burl::Search::Kind.each { |kind| SD.kind_label(kind).should eq(Burl::SmartView.kind_word(kind)) }
    end

    it "are the same for every join" do
      Burl::Search::Join.each { |join| SD.join_label(join).should eq(Burl::SmartView.join_word(join)) }
    end
  end

  describe ".toggle_kind" do
    it "flips a kind on and off, and refuses to empty the set" do
      q = Q.new(kinds: [Kind::Body])
      SD.toggle_kind(q, Kind::Body).kinds.should eq([Kind::Body])
      with_tasks = SD.toggle_kind(q, Kind::Tasks)
      with_tasks.kinds.should eq([Kind::Body, Kind::Tasks])
      SD.toggle_kind(with_tasks, Kind::Body).kinds.should eq([Kind::Tasks])
    end
  end

  describe ".step_match" do
    it "walks the engine's two modes and no others" do
      q = Q.new
      q.match.text?.should be_true
      SD.step_match(q).match.regexp?.should be_true
      SD.step_match(SD.step_match(q)).match.text?.should be_true
      SD.match_label(Burl::Search::Match::Text).should eq("text")
      SD.match_label(Burl::Search::Match::Regexp).should eq("regex")
    end
  end

  describe ".toggle_case" do
    it "flips case without touching the match mode" do
      q = Q.new
      q.case_sensitive.should be_false
      cased = SD.toggle_case(q)
      cased.case_sensitive.should be_true
      cased.match.text?.should be_true
      SD.toggle_case(cased).case_sensitive.should be_false
    end

    # The claim AC 4 actually makes, and the reason it is not just two
    # icons: one cycling chip could reach the first row of note 99
    # §14's table and the last, and the two in between were states the
    # engine could always perform and nothing could ask for. Asserted
    # as all four, because a spec that checked only the two new ones
    # would pass just as happily if the two old ones had been lost.
    it "reaches all four combinations of case and regex" do
      reached = [] of {Bool, Bool}
      [false, true].each do |want_case|
        [false, true].each do |want_regex|
          q = Q.new
          q = SD.step_match(q) if want_regex
          q = SD.toggle_case(q) if q.case_sensitive != want_case
          reached << {q.case_sensitive, q.match.regexp?}
        end
      end
      reached.should eq([{false, false}, {false, true}, {true, false}, {true, true}])
    end

    # The constraint from disk, not a preference (note 99 §14, and
    # `Query`'s own `case_sensitive` default). A `match:regex` clause
    # already written to a `.burl` carries no case line, so reading it
    # back has to give case-sensitive regex -- and stepping the match
    # mode from the drawer must *not* re-derive case that way, or the
    # two toggles are welded again by the back door.
    it "leaves a stored regex clause reading back case-sensitive" do
      Q.new(match: Burl::Search::Match::Regexp).case_sensitive.should be_true
      SD.step_match(Q.new).case_sensitive.should be_false
    end
  end

  describe ".step_lines" do
    it "cycles 0..2 and wraps" do
      q = Q.new(context_lines: 1)
      SD.step_lines(q).context_lines.should eq(2)
      SD.step_lines(SD.step_lines(q)).context_lines.should eq(0)
      SD.step_lines(q, -1).context_lines.should eq(0)
      SD.lines_label(q).should eq("lines 1")
    end

    it "is inert while the control is greyed, and keeps the number for later" do
      # §14 Q3: the control greys out when kinds = tasks alone. The
      # value is kept rather than zeroed, so switching `body` back on
      # restores the person's choice.
      q = Q.new(kinds: [Kind::Tasks, Kind::Tags], context_lines: 2)
      q.context_lines_apply?.should be_false
      SD.lines_label(q).should eq("lines -")
      SD.step_lines(q).context_lines.should eq(2)
      SD.toggle_kind(q, Kind::Body).context_lines.should eq(2)
    end
  end

  describe ".parse_scope" do
    it "reads comma-separated names, a leading - as exclude, and drops blanks" do
      titles = {"Examples" => "aaa", "Getting started" => "bbb"}
      parsed = SD.parse_scope(" Examples , -Getting started,, - , Nowhere ") { |name| titles[name]? }
      parsed.places.map { |p| {p.stable_id, p.exclude} }.should eq([{"aaa", false}, {"bbb", true}])
      parsed.unknown.should eq(["Nowhere"])
    end

    it "asks the resolver exactly as a [[link]] would, once per name" do
      asked = [] of String
      SD.parse_scope("A, B") { |name| asked << name; nil }
      asked.should eq(["A", "B"])
    end
  end

  describe "scope editing" do
    it "adds, excludes, and removes places by stable id" do
      q = SD.with_place(Q.new, "bbb")
      q = SD.with_place(q, "aaa")
      q.scope.map(&.stable_id).should eq(["aaa", "bbb"])
      q = SD.toggle_exclude(q, "bbb")
      q.excludes.map(&.stable_id).should eq(["bbb"])
      # Adding an excluded id again keeps it excluded: the query's own
      # normalisation, relied on rather than re-implemented.
      SD.with_place(q, "bbb").excludes.map(&.stable_id).should eq(["bbb"])
      SD.without_last_place(q).scope.map(&.stable_id).should eq(["aaa"])
      SD.without_last_place(Q.new).scope.should be_empty
    end

    it "labels a chip by title, with - for exclude and (gone) for a dead id" do
      SD.chip_label("Examples", false).should eq("Examples")
      SD.chip_label("Examples", true).should eq("-Examples")
      SD.chip_label(nil, true).should eq("-(gone)")
    end
  end

  describe ".status" do
    it "names unknown scope names before anything else" do
      SD.status(nil, ["Nowhere"], false).should eq("no note named \"Nowhere\"")
      SD.status(nil, [] of String, false).should eq("")
    end

    it "reads the document's header, count and skips" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Chores", "Call Mom +family\nShip it +burl\n", format: "todotxt")
        doc = Burl::Search.run(notes, Q.new(text: "Mom"))
        status = SD.status(doc, [] of String, false)
        status.should start_with("Searching 1 note for \"Mom\"")
        status.should contain("1 hit in 1 note")

        none = Burl::Search.run(notes, Q.new(text: "zzz"))
        SD.status(none, [] of String, false).should contain("no hits")

        bad = Burl::Search.run(notes, Q.new(text: "(", match: Burl::Search::Match::Regexp))
        SD.status(bad, [] of String, false).should eq(bad.error)
      end
    end

    # The marker is appended to whatever the line already said rather
    # than replacing it: the old answer is still the only answer there
    # is, and hiding it would lose the counts a person is comparing
    # against.
    it "marks an answer the query has moved on from, on every shape of answer" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Chores", "Call Mom +family\nShip it +burl\n", format: "todotxt")

        doc = Burl::Search.run(notes, Q.new(text: "Mom"))
        fresh = SD.status(doc, [] of String, false)
        stale = SD.status(doc, [] of String, true)
        stale.should start_with(fresh)
        stale.should end_with(SD::STALE_TEXT)
        fresh.should_not contain(SD::STALE_TEXT)

        none = Burl::Search.run(notes, Q.new(text: "zzz"))
        SD.status(none, [] of String, true).should end_with(SD::STALE_TEXT)

        # The `error` arm was a bare early return before the marker
        # existed. It is the arm most likely to be missed, and the one
        # where a person is most likely to edit the query and wonder
        # why the complaint has not moved.
        bad = Burl::Search.run(notes, Q.new(text: "(", match: Burl::Search::Match::Regexp))
        SD.status(bad, [] of String, true).should eq("#{bad.error} - #{SD::STALE_TEXT}")
      end
    end

    # Two negative controls. Without them the marker would look correct
    # while firing in the two states that have no past answer to be
    # stale about -- which is the failure mode a test aimed at the
    # finding cannot see.
    it "says nothing about staleness where there is no answer to be stale" do
      SD.status(nil, [] of String, true).should eq("")
      SD.status(nil, ["Nowhere"], true).should eq("no note named \"Nowhere\"")
    end
  end
end

describe Burl::UI::VirtualNote::SearchSource do
  it "projects a document's task-line hits into an addressable note and keeps the document" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      todo = notes.create(nil, "Chores", "Call Mom +family\n\nShip it +burl\n", format: "todotxt")
      notes.create(nil, "Prose", "The word burl appears in prose.\n- [ ] a markdown task +burl\n", format: "markdown")

      source = Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "burl"))
      note = source.build(db.db)

      # The document has both notes; the task projection has only the
      # todotxt line, addressed at its own line of the body (2, past the
      # blank), so a tick through it lands where the hit is.
      doc = note.document.not_nil!
      doc.note_count.should eq(2)
      note.count.should eq(1)
      note.address(0).not_nil!.should eq(Burl::LineAddress.new(todo.id, 2, "Ship it +burl"))
      note.title.should eq("SEARCH \"burl\"")
      source.label.should eq("SEARCH \"burl\"")
      Burl::UI::VirtualNote::SearchSource.new(Q.new).label.should eq("SEARCH")

      ref = Burl::UI::VirtualNote::Reference.open(source, db.db)
      ref.document.should_not be_nil
      Burl::UI::VirtualNote::Reference.open(Burl::UI::VirtualNote::TaskSource.new, db.db).document.should be_nil
    end
  end

  it "addresses every drawn task line and lays out only the task-kind hits" do
    # Paul, 2026-09-10: a click on a token in a search view filters
    # whatever kind put the line on screen, and a context row is
    # clickable too. So a Body hit on a task line and a context row are
    # in `#tasks` (addressable) but not in `#lens?` (laid out); the task
    # kinds' own hits are in both; and `#source` still has one line per
    # task, so a lens index is an address index.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Chores",
        "Call Mom +family\nBuy oat milk\nShip it +burl\nWrite the burl notes\n", format: "todotxt")

      # `burl` as a Body hit only: line 3 says burl in prose, line 2 has
      # the +burl tag. Context lines 1 either side draw lines 1..3.
      body_only = Burl::UI::VirtualNote::SearchSource.new(
        Q.new(text: "burl", kinds: [Kind::Body], context_lines: 1)).build(db.db)
      body_only.tasks.map(&.line).should eq([1, 2, 3])
      Burl::Blocks.split(body_only.source).size.should eq(3)
      (0..2).map { |i| body_only.lens?(i) }.should eq([false, false, false])
      body_only.address(2).not_nil!.text.should eq("Write the burl notes")
      # The row's number is the document's hits, not the addressable set:
      # two hits, three reachable lines.
      body_only.hit_count.should eq(2)
      body_only.count.should eq(3)
      Burl::UI::VirtualNote::Reference.new(
        Burl::UI::VirtualNote::TaskSource.new, body_only).hit_count.should eq(2)

      # The same query with the task kinds on: lines 2 and 3 are task
      # lines whose text says burl, so both are Tasks hits and laid out;
      # line 1 is drawn as their context, addressable but not laid out.
      all_kinds = Burl::UI::VirtualNote::SearchSource.new(
        Q.new(text: "burl", context_lines: 1)).build(db.db)
      all_kinds.tasks.map(&.line).should eq([1, 2, 3])
      (0..2).map { |i| all_kinds.lens?(i) }.should eq([false, true, true])
      all_kinds.lens?(3).should be_false

      # A note with no mask lays out everything it addresses.
      Burl::UI::VirtualNote::TaskSource.new.build(db.db).lens?(0).should be_true
    end
  end

  it "labels its scope by title and its kind by glyph, and a task source says nothing (#497)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Welcome", "", format: "markdown")
      b = notes.create(nil, "Examples", "", format: "markdown")
      scope = [Burl::Search::Place.new(stable_id: a.stable_id, exclude: true),
               Burl::Search::Place.new(stable_id: b.stable_id),
               Burl::Search::Place.new(stable_id: "0" * 32)]
      source = Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "x", scope: scope, match: Burl::Search::Match::Regexp))
      source.scope_label(notes).should eq("Examples, -Welcome, (gone)")
      source.kind_glyph.should eq(".re")
      Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "x")).scope_label(notes).should be_nil
      Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "x")).kind_glyph.should be_nil
      task = Burl::UI::VirtualNote::TaskSource.new
      task.scope_label(notes).should be_nil
      task.kind_glyph.should be_nil
      task.kind_labels.should be_empty
      source.kind_labels.should eq(["titles", "body", "tasks", "tags"])
      Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "x", kinds: [Kind::Tags, Kind::Titles]))
        .kind_labels.should eq(["titles", "tags"])
    end
  end

  it "names the lit kinds in the drawer's own words (#497)" do
    # FILTERS' kinds row. The words are `SearchDrawer.kind_label`'s, so
    # the toggles, the manifest and the CONTEXT column cannot disagree
    # about what a kind is called -- `body`, not `bodies`.
    kinds = [Burl::Search::Kind::Tasks, Burl::Search::Kind::Tags]
    Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "x", kinds: kinds))
      .kind_labels.should eq(["tasks", "tags"])
  end

  it "orders the kinds by enum value however they were toggled (#497)" do
    # `Query` normalises `kinds` by value, so FILTERS' row reads the
    # same whichever order the toggles were clicked in. Without it the
    # row would reorder itself on a gesture that changed nothing, and
    # the golden asserting it would be asserting a click sequence.
    forwards = [Burl::Search::Kind::Titles, Burl::Search::Kind::Tags]
    backwards = [Burl::Search::Kind::Tags, Burl::Search::Kind::Titles]
    Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "x", kinds: forwards)).kind_labels
      .should eq(Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "x", kinds: backwards)).kind_labels)
  end

  it "says every kind for a query that narrowed none, and none for a task source (#497)" do
    # The two ends the render scenarios pair off: `searches-regex-glyph`
    # shows all four and `searches-kinds-filtered` shows two, which is
    # what distinguishes a row reading the query from one printing
    # `ALL_KINDS`. A `TaskSource` is not a search and has no kinds at
    # all, which is why FILTERS is absent on every `tasks-*` frame.
    Burl::UI::VirtualNote::SearchSource.new(Q.new(text: "x"))
      .kind_labels.should eq(["titles", "body", "tasks", "tags"])
    Burl::UI::VirtualNote::TaskSource.new.kind_labels.should be_empty
  end
end

# --- #507: the filters row ------------------------------------------

private alias Tag = Burl::Search::Tag
private alias TagKind = Burl::Search::TagKind

describe "Burl::UI::SearchDrawer, the filters row (#507)" do
  describe ".wrap" do
    it "lays chips on one row while they fit and starts the next at the same x" do
      # Four chips of 100 between x=10 and a right edge of 330, 4 apart:
      # 10..110, 114..214, 218..318 fit; the fourth would end at 422.
      placed = SD.wrap([100, 100, 100, 100], 10, 330, 4)
      placed.should eq([{0, 10}, {0, 114}, {0, 218}, {1, 10}])
      SD.wrapped_rows(placed).should eq(2)
    end

    it "keeps a chip that ends exactly at the right edge on its row" do
      SD.wrap([100, 100, 112], 10, 330, 4).should eq([{0, 10}, {0, 114}, {0, 218}])
      SD.wrap([100, 100, 113], 10, 330, 4).should eq([{0, 10}, {0, 114}, {1, 10}])
    end

    it "gives a chip wider than the row a row of its own rather than dropping it" do
      placed = SD.wrap([50, 500, 50], 10, 330, 4)
      placed.should eq([{0, 10}, {1, 10}, {2, 10}])
      SD.wrapped_rows(placed).should eq(3)
    end

    it "is one row for no chips at all, and one row at a width that holds them" do
      SD.wrapped_rows(SD.wrap([] of Int32, 10, 330, 4)).should eq(1)
      SD.wrapped_rows(SD.wrap([100, 100, 100], 10, 1000, 4)).should eq(1)
    end
  end

  describe ".exclude" do
    it "moves an exclusion to the trailing All group on an ungrouped strip" do
      burl = Tag.new(kind: TagKind::Project, name: "burl")
      desk = Tag.new(kind: TagKind::Context, name: "desk")
      q = Q.new(tags: [burl, desk])
      q.grouped_by_hand?.should be_false
      flipped = SD.exclude(q, 1, desk)
      flipped.groups.last.join.should eq(Burl::Search::Join::All)
      flipped.groups.last.terms.map(&.label).should eq(["@desk"])
    end

    # The guard. `Query#default_grouping?` ignores empty groups, so a
    # default-grouped query carrying one open `+ group` row answers
    # `true` on its own -- and the no-group overload re-defaults the
    # grouping, which drops that row. Press `+ group`, right-click a
    # chip, and the row you just made is gone with nothing said.
    #
    # Specced here rather than as a render scenario on purpose. The
    # gesture is a right-click at a literal pixel, and #464 is the
    # standing ticket for scenarios that silently stop testing their
    # subject when layout moves -- two of which this branch already
    # found. The decision is what matters, so the decision is what is
    # asserted.
    it "keeps an open group row when a chip is excluded" do
      burl = Tag.new(kind: TagKind::Project, name: "burl")
      opened = Q.new(tags: [burl]).with_group
      opened.groups.size.should eq(2)
      opened.groups.last.terms.should be_empty

      opened.grouped_by_hand?.should be_true
      kept = SD.exclude(opened, 0, burl)
      kept.groups.size.should eq(2)
      kept.groups.last.terms.should be_empty
      kept.terms.map { |t| {t.label, t.exclude} }.should eq([{"+burl", true}])
    end

    it "flips back, and an open row survives the round trip" do
      burl = Tag.new(kind: TagKind::Project, name: "burl")
      opened = Q.new(tags: [burl]).with_group
      there = SD.exclude(opened, 0, burl)
      back = SD.exclude(there, 0, there.groups.first.terms.first)
      back.terms.map(&.exclude).should eq([false])
      back.groups.size.should eq(2)
    end

    # **The premise the guard above rests on, asserted rather than
    # assumed.** That guard is only meaningful while an empty group is
    # invisible to `Query#default_grouping?` -- that invisibility is
    # what makes the bare predicate answer `true` for a strip carrying
    # an open row, and so what makes the second conjunct load-bearing
    # rather than redundant.
    #
    # If that ever reverts to comparing `@groups` whole, the defect
    # becomes unreachable and the guard goes quietly inert: still
    # green, still passing, asserting nothing. This example fails
    # instead, and names why.
    #
    # A guard that depends on a premise should assert the premise, or
    # it cannot tell "nothing is broken" from "I can no longer see".
    it "is premised on an empty group being invisible to default_grouping?" do
      burl = Tag.new(kind: TagKind::Project, name: "burl")
      opened = Q.new(tags: [burl]).with_group
      opened.groups.size.should eq(2)
      opened.default_grouping?.should be_true
    end
  end
  describe ".tag_chip_label" do
    it "labels a term with its sigil and a leading minus when excluded" do
      SD.tag_chip_label(Tag.new(kind: TagKind::Project, name: "burl")).should eq("+burl")
      SD.tag_chip_label(Tag.new(kind: TagKind::Context, name: "home", exclude: true)).should eq("-@home")
    end

    # `Query#with_exclusion` is lane A's verb and these two examples are
    # on loan to it, not a second opinion about it. `Query.term_with_
    # exclusion` cases over the whole `Term` union and every example in
    # `search_query_spec.cr` passes it a project tag, so the `Pair` and
    # `Priority` arms are written and unexercised. They belong beside
    # the verb; they live here until they are moved, because deleting
    # them was the alternative and that would have taken the arms'
    # only coverage with them.
    it "flips a pair's exclusion, an arm no tag example reaches" do
      pair = Burl::Search::Pair.new(key: "due", value: "7d")
      q = Q.new(tags: [pair])
      flipped = q.with_exclusion(pair, true)
      flipped.terms.map { |t| {t.label, t.exclude} }.should eq([{"due:7d", true}])
      flipped.with_exclusion(pair, false).should eq(q)
    end

    it "flips a priority's exclusion, likewise" do
      pri = Burl::Search::Priority.new(letter: 'A')
      q = Q.new(tags: [pri])
      flipped = q.with_exclusion(pri, true)
      flipped.terms.map { |t| {t.label, t.exclude} }.should eq([{"(A)", true}])
      flipped.with_exclusion(pri, false).should eq(q)
    end

    # The movement the drawer has to draw, and the reason
    # `#handle_search_right_click` picks its overload by
    # `#default_grouping?`: on an ungrouped strip an exclusion leaves
    # its own kind's row and joins the single trailing `All` group.
    it "moves a newly excluded term into the trailing All group" do
      burl = Tag.new(kind: TagKind::Project, name: "burl")
      desk = Tag.new(kind: TagKind::Context, name: "desk")
      q = Q.new(tags: [burl, desk])
      q.groups.map(&.join).should eq([Burl::Search::Join::Any, Burl::Search::Join::Any])
      flipped = q.with_exclusion(desk, true)
      flipped.groups.size.should eq(2)
      flipped.groups.last.join.should eq(Burl::Search::Join::All)
      flipped.groups.last.terms.map(&.label).should eq(["@desk"])
    end
  end
end

# #517: the two pure functions the fixed rows are laid out by. Not
# under the filters-row describe above, because these are about the
# strip's own two rows and the widths at which each splits in half.
describe "Burl::UI::SearchDrawer, a row that will not fit (#517)" do
  # #517. The arithmetic that decides whether a strip row holds its
  # right-anchored element or gives it a row of its own.
  #
  # **The numbers in the boundary example are measured, not invented.**
  # They are burl's own row 0 at the widths the render harness
  # photographed: `Find`'s field starts at x=376, the acts cluster is
  # 137 wide (`Save as view...` 109, a gap of 8, the `x` 20), the
  # margin is `TEXT_X` and the floor is `SEARCH_FIELD_MIN_W`. So
  # `.row_split` has to put the break between 571 and 570, and a change
  # to any of those constants moves this example rather than passing
  # quietly.
  describe ".row_split" do
    it "leaves the right-anchored element at the edge while both fit" do
      flex_w, right_x, wrapped = SD.row_split(376, 137, 800, 10, 8, 40)
      wrapped.should be_false
      right_x.should eq(653)
      flex_w.should eq(269)
    end

    it "still shares the row where the flexible half is exactly at its floor" do
      flex_w, _, wrapped = SD.row_split(376, 137, 571, 10, 8, 40)
      wrapped.should be_false
      flex_w.should eq(40)
    end

    it "gives the right-anchored element its own row one pixel further in" do
      flex_w, right_x, wrapped = SD.row_split(376, 137, 570, 10, 8, 40)
      wrapped.should be_true
      # The half that was competing takes the width it was competing
      # for; before #517 it was floored at 40 and the two overlapped.
      flex_w.should eq(184)
      right_x.should eq(423)
    end

    it "keeps the floor on the wrapped row, below any window burl opens" do
      flex_w, _, wrapped = SD.row_split(376, 137, 300, 10, 8, 40)
      wrapped.should be_true
      flex_w.should eq(40)
    end

    it "hands the whole row over when there is nothing anchored to the right" do
      # An empty status: `right_w` is zero, so the split reduces to the
      # formula this replaced with its clamp never reached.
      flex_w, right_x, wrapped = SD.row_split(33, 0, 800, 10, 8, 40)
      wrapped.should be_false
      right_x.should eq(790)
      flex_w.should eq(749)
    end
  end

  # #517's other half: what a status line does when even its own row
  # cannot hold it. The measurer here is one unit per character, so the
  # examples are about the algorithm rather than about a font.
  describe ".elide_left" do
    it "leaves a string that already fits alone" do
      SD.elide_left("2 hits", 10, &.size).should eq("2 hits")
    end

    it "drops from the left and keeps the tail" do
      got = SD.elide_left("Searching 6 notes - query changed since this ran", 40, &.size)
      got.size.should be <= 40
      got.should start_with("...")
      # The tail is #529's staleness marker, and dropping it would
      # leave a line that reads as describing the current query --
      # which is the defect #529 exists to make impossible.
      got.should end_with("query changed since this ran")
    end

    it "takes exactly as much as it has to" do
      # 10 characters of room: the ellipsis plus the last seven.
      SD.elide_left("abcdefghijklmnop", 10, &.size).should eq("...jklmnop")
    end

    it "gives back the ellipsis alone when even that is too wide" do
      SD.elide_left("anything at all", 2, &.size).should eq("...")
    end

    it "gives back the ellipsis alone when nothing of the text fits beside it" do
      SD.elide_left("abcdef", 3, &.size).should eq("...")
    end
  end
end

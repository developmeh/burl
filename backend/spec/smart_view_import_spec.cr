require "./spec_helper"

# A smart view through the real verbs (#500): a note of
# `Note::VIEW_FORMAT` whose blocks are clauses, published to a copy,
# edited on both sides through `Blocks#set_text` (the editor-shaped
# edit that keeps a block's identity), drained back. What is asserted
# is Paul's two rules -- different clauses merge with no decision, the
# same clause changed on both sides queues, full stop -- plus the guard
# that no selection surface sees the view, on either file, before or
# after the drain. Every collision is built in the fixture; nothing here
# asserts an absence it did not first cause.
private VIEW_BODY = Burl::SmartView.body(Burl::Search::Query.new(
  text: "burl", kinds: [Burl::Search::Kind::Tasks, Burl::Search::Kind::Body]))

private def with_view_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "A plain note", body: "Prose that mentions burl.")
      notes.create(nil, "Open burl work", body: VIEW_BODY, format: Burl::Note::VIEW_FORMAT)
      home.save
      copy_id = home.publish_copy_to(copy_path)
      yield home, copy_path, copy_id
    end
  end
end

private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db), Burl::Blocks.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

private def view_of(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).views.find { |n| n.title == "Open burl work" } || raise "no view"
end

private def clauses_of(db : Burl::Database) : Array(Burl::Blocks::Block)
  Burl::Blocks.new(db.db).of(view_of(db).id)
end

private def expect_coherent(db : Burl::Database)
  db.merkle.consistent?.should be_true
  Burl::Blocks.new(db.db).consistent?.should be_true
  dangling_object_refs(db).should be_empty
end

describe "a smart view (#500)" do
  it "is hidden from every selection surface and listed only by name" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Note", body: "burl")
      view = notes.create(nil, "Kept", body: VIEW_BODY, format: Burl::Note::VIEW_FORMAT)

      notes.all.map(&.title).should eq(["Note"])
      notes.all(including_views: true).map(&.title).sort.should eq(["Kept", "Note"])
      notes.views.map(&.id).should eq([view.id])
      # The count and the cap see the row; that is stated, not hidden.
      notes.count.should eq(2)
      # Find never offers it: the FTS triggers skip the format on insert
      # and on update, so a rename cannot slip it in either.
      notes.search("burl").map(&.title).should eq(["Note"])
      notes.rename(view.id, "Kept burl")
      notes.search("burl").map(&.title).should eq(["Note"])
      # And the parse is the query it was saved from.
      Burl::SmartView.parse(notes.find(view.id).not_nil!.body).query
        .should eq(Burl::SmartView.parse(VIEW_BODY).query)
    end
  end

  it "is never a sibling: the previous root by the verbs' list is the visible one, not a view" do
    # The arrangement that could lose a note (burl-41, 2026-09-10): a view
    # kept at the root sorts after every root that existed, and a root
    # created afterwards -- an assistant's `burl_note_create` with no
    # `after_id`, or a drain -- sorts after the view. `#children` is what
    # the tree verbs walk for a note's neighbours, so with the view in it,
    # indenting that note would make the view its parent and the note
    # would vanish from a tree that never draws its parent.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      first = notes.create(nil, "First")
      view = notes.create(nil, "Kept", body: VIEW_BODY, format: Burl::Note::VIEW_FORMAT)
      late = notes.create(nil, "Late")
      # The hazard exists: the view really sits between them by sort key.
      [first.sort_key, view.sort_key, late.sort_key].should eq([first.sort_key, view.sort_key, late.sort_key].sort)
      siblings = notes.children(nil)
      siblings.map(&.title).should eq(["First", "Late"])
      idx = siblings.index! { |n| n.id == late.id }
      siblings[idx - 1].id.should eq(first.id)
    end
  end

  it "travels to a published copy as a view, and the copy hides it too" do
    with_view_fork do |home, copy_path, _|
      with_copy(copy_path) do |copy, notes, _|
        view_of(copy).format.should eq(Burl::Note::VIEW_FORMAT)
        notes.all.map(&.title).should eq(["A plain note"])
        clauses_of(copy).map(&.text).should eq(Burl::Blocks.split(VIEW_BODY))
        clauses_of(copy).map(&.stable_id).should eq(clauses_of(home).map(&.stable_id))
      end
    end
  end

  it "merges edits to different clauses with no decision" do
    with_view_fork do |home, copy_path, _|
      base = clauses_of(home)
      base.map(&.text).should eq(["find:burl", "kind:body", "kind:tasks"])
      # Theirs narrows the text; mine drops the body kind. Two clauses,
      # two sides, nothing contested.
      with_copy(copy_path) do |_, _, blocks|
        blocks.set_text(base[0].stable_id, "find:burl notes")
      end
      Burl::Blocks.new(home.db).set_text(base[1].stable_id, "kind:tags")
      home.save

      result = home.import_from!(copy_path)
      result.nothing_to_do.should be_false
      result.conflict_count.should eq(0)
      home.db.scalar("SELECT COUNT(*) FROM merge_conflicts").should eq(0)
      merged = clauses_of(home)
      merged.map(&.text).should eq(["find:burl notes", "kind:tags", "kind:tasks"])
      merged.map(&.stable_id).should eq(base.map(&.stable_id))
      Burl::SmartView.parse(view_of(home).body).query.text.should eq("burl notes")
      Burl::Notes.new(home.db).all.map(&.title).should eq(["A plain note"])
      expect_coherent(home)
    end
  end

  it "queues a clause changed on both sides, keeps mine live, and never composes it" do
    with_view_fork do |home, copy_path, _|
      base = clauses_of(home)
      find_sid = base[0].stable_id
      # Disjoint character edits on one clause: a prefix on theirs, a
      # suffix on mine. For a prose block the second tier would compose
      # these into `find:the burl notes`; for a clause that is a query
      # nobody typed, so it must queue instead.
      with_copy(copy_path) do |_, _, blocks|
        blocks.set_text(find_sid, "find:the burl")
      end
      Burl::Blocks.new(home.db).set_text(find_sid, "find:burl notes")
      home.save

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(1)
      pending = Burl::Conflicts.pending(home)
      pending.size.should eq(1)
      row = pending.first
      row.block_stable_id.should eq(find_sid)
      row.scalar?.should be_false
      row.view?.should be_true
      # Mine is live and untouched by the drain.
      clauses_of(home).map(&.text).should eq(["find:burl notes", "kind:body", "kind:tasks"])
      Burl::SmartView.parse(view_of(home).body).query.text.should eq("burl notes")

      # Edited is refused for a clause -- the smart-view editor is where a
      # clause is edited, not a text box (Paul, 2026-09-10). Theirs is an
      # honest answer and takes the copy's clause.
      expect_raises(Burl::Conflicts::Error, /smart view/) do
        Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Edited, "find:anything")
      end
      Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)
      clauses_of(home).map(&.text).should eq(["find:the burl", "kind:body", "kind:tasks"])
      Burl::Conflicts.pending(home).should be_empty
      expect_coherent(home)
    end
  end
end

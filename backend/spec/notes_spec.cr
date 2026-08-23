require "./spec_helper"

describe Burl::Notes do
  it "creates a root note with an opening sort_key and an identity of its own" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Root")
      note.parent_id.should be_nil
      note.title.should eq("Root")
      note.body.should eq("")
      # Read straight back out of `RETURNING` — the place the old REAL
      # `sort_key` needed an explicit `CAST` to come back with the right
      # type at all.
      note.sort_key.should_not be_empty
      note.stable_id.should match(/\A[0-9a-f]{32}\z/)
      notes.find(note.id).not_nil!.sort_key.should eq(note.sort_key)
      notes.find(note.id).not_nil!.stable_id.should eq(note.stable_id)
    end
  end

  it "gives every note a distinct stable id, which the rowid cannot be" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      ids = (1..10).map { |i| notes.create(nil, "n#{i}").stable_id }
      ids.uniq.size.should eq(10)
    end
  end

  it "appends after the current last sibling, per parent" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      a = notes.create(root.id, "A")
      b = notes.create(root.id, "B")
      a.sort_key.should be < b.sort_key

      other_root = notes.create(nil, "Other root")
      # Root notes (parent_id nil) are one sibling group too.
      other_root.sort_key.should be > root.sort_key
      notes.children(nil).map(&.title).should eq(["Root", "Other root"])
    end
  end

  it "computes a sort_key strictly between two siblings" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      a = notes.create(root.id, "A")
      b = notes.create(root.id, "B")
      mid = notes.sort_key_between(a.sort_key, b.sort_key)
      inserted = notes.create(root.id, "Between", sort_key: mid)
      inserted.sort_key.should be > a.sort_key
      inserted.sort_key.should be < b.sort_key
      notes.children(root.id).map(&.title).should eq(["A", "Between", "B"])

      notes.sort_key_between(nil, a.sort_key).should be < a.sort_key
      notes.sort_key_between(b.sort_key, nil).should be > b.sort_key
      notes.sort_key_between(nil, nil).should_not be_empty
    end
  end

  it "renames and edits body, bumping updated_at via the schema trigger" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Old title", body: "old body")
      notes.rename(note.id, "New title")
      notes.set_body(note.id, "new body")

      fetched = notes.all.find! { |n| n.id == note.id }
      fetched.title.should eq("New title")
      fetched.body.should eq("new body")
      fetched.updated_at.should be >= note.updated_at
    end
  end

  it "finds a note by id, or nil if absent" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Findable")
      notes.find(note.id).try(&.title).should eq("Findable")
      notes.find(999_999_i64).should be_nil
    end
  end

  it "lists direct children in sibling (sort_key) order, distinct from subtree" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      b = notes.create(root.id, "B")
      a = notes.create(root.id, "A", sort_key: notes.sort_key_between(nil, b.sort_key))
      grandchild = notes.create(a.id, "Grandchild")

      notes.children(root.id).map(&.id).should eq([a.id, b.id])
      notes.children(nil).map(&.id).should eq([root.id])
    end
  end

  it "moves a note to a new parent and sort position" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "A")
      b = notes.create(nil, "B")
      child = notes.create(a.id, "Child")

      key = notes.next_sort_key(b.id)
      notes.move(child.id, b.id, key)

      moved = notes.all.find! { |n| n.id == child.id }
      moved.parent_id.should eq(b.id)
      moved.sort_key.should eq(key)
    end
  end

  it "refuses a move that would create a cycle" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      child = notes.create(root.id, "Child")
      grandchild = notes.create(child.id, "Grandchild")

      expect_raises(Burl::Notes::CycleError) { notes.move(root.id, grandchild.id, notes.next_sort_key(grandchild.id)) }
      expect_raises(Burl::Notes::CycleError) { notes.move(root.id, root.id, notes.next_sort_key(root.id)) }

      # Rejected moves must not have partially applied.
      unchanged = notes.all.find! { |n| n.id == root.id }
      unchanged.parent_id.should be_nil
    end
  end

  it "allows moving to root (nil parent) without a cycle check" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      child = notes.create(root.id, "Child")

      notes.move(child.id, nil, notes.next_sort_key(nil))

      moved = notes.all.find! { |n| n.id == child.id }
      moved.parent_id.should be_nil
    end
  end

  it "counts every note, including ones nested arbitrarily deep" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.count.should eq(0)
      root = notes.create(nil, "Root")
      child = notes.create(root.id, "Child")
      notes.create(child.id, "Grandchild")
      notes.count.should eq(3)
      # A cascading delete has to be reflected too -- the footer's
      # "N notes" would otherwise keep counting a deleted subtree.
      notes.delete(child.id)
      notes.count.should eq(1)
    end
  end

  it "deletes a note and cascades to its subtree" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      child = notes.create(root.id, "Child")
      grandchild = notes.create(child.id, "Grandchild")

      notes.delete(child.id)

      remaining = notes.all.map(&.id)
      remaining.should contain(root.id)
      remaining.should_not contain(child.id)
      remaining.should_not contain(grandchild.id)
    end
  end

  it "restores a deleted note (and, replayed per row, its subtree) via restore" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      child = notes.create(root.id, "Child", body: "child body")
      grandchild = notes.create(child.id, "Grandchild")

      captured = [child, grandchild] # parent-before-child order, as a caller would capture it
      notes.delete(child.id)
      notes.all.map(&.id).should_not contain(child.id)

      captured.each { |n| notes.restore(n) }

      restored_ids = notes.all.map(&.id)
      restored_ids.should contain(child.id)
      restored_ids.should contain(grandchild.id)
      restored_child = notes.all.find! { |n| n.id == child.id }
      restored_child.parent_id.should eq(root.id)
      restored_child.body.should eq("child body")
      # The identity has to come back *as it was*. A restore that minted
      # a new `stable_id` would give the text back and quietly orphan
      # every `[[Text::id]]` link pointing at this note — an undo that
      # loses relationships instead of restoring them.
      restored_child.stable_id.should eq(child.stable_id)
      restored_child.sort_key.should eq(child.sort_key)
      restored_grandchild = notes.all.find! { |n| n.id == grandchild.id }
      restored_grandchild.parent_id.should eq(child.id)
      restored_grandchild.stable_id.should eq(grandchild.stable_id)
    end
  end

  it "defaults a new note's format to markdown" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Default format")
      note.format.should eq("markdown")
      # Through RETURNING above and through a plain SELECT here -- the two
      # read the same column by position and have disagreed before (see
      # RETURNING_NOTE's CAST comment).
      notes.find(note.id).try(&.format).should eq("markdown")
    end
  end

  it "round-trips an explicit format through create" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      # Over `Burl::Note::FORMATS` rather than a list written out here
      # (ticket #170): this spec had drifted to four values and was
      # silently not covering `code` at all, which is precisely the
      # failure mode of a hand-copied set -- the test that was supposed
      # to notice a new format was itself a place a new format had to be
      # remembered.
      Burl::Note::FORMATS.each_with_index do |format, i|
        note = notes.create(nil, "Note #{i}", format: format)
        note.format.should eq(format)
        notes.find(note.id).try(&.format).should eq(format)
      end
    end
  end

  it "rejects a format outside the schema's allowed set" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      expect_raises(SQLite3::Exception) { notes.create(nil, "Bad", format: "rtf") }
    end
  end

  it "sets a note's format after the fact, bumping updated_at" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Todo list", body: "x buy milk +errands")
      note.format.should eq("markdown")

      notes.set_format(note.id, "todotxt")

      fetched = notes.find(note.id).not_nil!
      fetched.format.should eq("todotxt")
      fetched.body.should eq("x buy milk +errands") # untouched
      fetched.updated_at.should be >= note.updated_at
    end
  end

  it "restores a deleted note with its original format, not the default" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Tasks", format: "todotxt")
      notes.delete(note.id)

      restored = notes.restore(note)
      restored.format.should eq("todotxt")
      notes.find(note.id).try(&.format).should eq("todotxt")
    end
  end

  it "defaults a new note's rich_spans to NULL" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Unstyled")
      # Through RETURNING and through a plain SELECT, same as `format`
      # above: the two read this column by position, and this one is the
      # newest and so the most likely to be missed by one of them.
      note.rich_spans.should be_nil
      notes.find(note.id).try(&.rich_spans).should be_nil
    end
  end

  it "round-trips rich_spans JSON, bumping updated_at" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Styled", body: "hello world", format: "richtext")
      json = %([{"from":0,"to":5,"bold":true,"italic":false}])

      notes.set_rich_spans(note.id, json)

      fetched = notes.find(note.id).not_nil!
      fetched.rich_spans.should eq(json)
      fetched.body.should eq("hello world") # the plain text is untouched
      fetched.updated_at.should be >= note.updated_at
    end
  end

  it "keeps body and rich_spans independent, so search still sees plain text" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Styled", body: "findable prose", format: "richtext")
      notes.set_rich_spans(note.id, %([{"from":0,"to":8,"bold":true}]))

      # The whole reason spans live in their own column: FTS indexes
      # `body`, and `body` is still nothing but words.
      notes.search("findable").map(&.id).should contain(note.id)

      notes.set_body(note.id, "findable rewritten prose")
      notes.find(note.id).try(&.rich_spans).should eq(%([{"from":0,"to":8,"bold":true}]))
    end
  end

  it "restores a deleted note with its rich_spans intact" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Styled", body: "hello", format: "richtext")
      notes.set_rich_spans(note.id, %([{"from":0,"to":5,"bold":true}]))
      # Re-read so the captured row carries the spans -- `create`'s
      # RETURNING predates them, exactly as an undo capture would.
      captured = notes.find(note.id).not_nil!
      notes.delete(note.id)

      restored = notes.restore(captured)
      restored.rich_spans.should eq(%([{"from":0,"to":5,"bold":true}]))
      notes.find(note.id).try(&.rich_spans).should eq(%([{"from":0,"to":5,"bold":true}]))
    end
  end

  it "keeps FTS in sync through create/rename/delete (search reflects live state)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Findable title", body: "unique body content")
      notes.search("Findable").map(&.id).should contain(note.id)

      notes.rename(note.id, "Renamed")
      notes.search("Findable").map(&.id).should_not contain(note.id)
      notes.search("Renamed").map(&.id).should contain(note.id)

      notes.delete(note.id)
      notes.search("Renamed").map(&.id).should_not contain(note.id)
    end
  end

  it "searches titles only, ignoring bodies that match" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      in_title = notes.create(nil, "widget notes", body: "nothing relevant")
      in_body = notes.create(nil, "unrelated", body: "all about the widget")

      # `#search_like` finds both; the title-only form is the difference.
      notes.search_like("widget").map(&.[0]).should contain(in_body.id)
      ids = notes.search_titles_like("widget").map(&.[0])
      ids.should contain(in_title.id)
      ids.should_not contain(in_body.id)
    end
  end

  it "does not let body matches consume the title search's limit" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      # Twenty body-only matches sorting *before* the one title match:
      # this is the case a client-side filter over `#search_like` gets
      # wrong, because the limit is spent before the filter runs.
      20.times { |i| notes.create(nil, "aaa #{i}", body: "needle") }
      wanted = notes.create(nil, "zzz needle", body: "")

      notes.search_like("needle", limit: 20).map(&.[0]).should_not contain(wanted.id)
      notes.search_titles_like("needle", limit: 20).map(&.[0]).should contain(wanted.id)
    end
  end
end

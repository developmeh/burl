require "./spec_helper"

# #548, the window half. **Every mutator must run its `Merkle#touch!`
# inside the same transaction that wrote the rows**, or the database is
# briefly inconsistent: rows committed, hash not yet. A `find_with_hash`
# landing there pairs the NEW body with the OLD hash, and `merge_body`
# assigns stable ids by index into a base that is one version behind
# what the caller read.
#
# ## Why this tests the property and not the outcome
#
# **The outcome is untestable here without a race.** The window is
# transient -- both commits complete before the call returns, so the
# final state is consistent whether or not the fix is in. Asserting
# "the hash is current after the call" is green before and after: an
# assertion that cannot fail, and it was specified and withdrawn before
# it was written twelve times.
#
# So this asserts the property the fix changes: **at the moment
# `touch!` runs, the merkle handle is on the caller's connection rather
# than on the pool.** `Merkle#transactional` is reentrant by asking
# exactly that question -- a `DB::Database` means nobody owns a
# transaction and it opens its own; a `DB::Connection` means it is
# already inside one.
#
# The seam is a `previous_def` wrapper in this file, so nothing in
# `src/` carries a hook for its own test.
class Burl::Merkle
  @@touch_sessions = [] of String

  def self.touch_sessions : Array(String)
    @@touch_sessions
  end

  def self.watching_touches(&)
    @@touch_sessions.clear
    yield
    @@touch_sessions.dup
  end

  def touch!(note_id : Int64?) : String
    @@touch_sessions << (@db.is_a?(DB::Database) ? "pool" : "window")
    previous_def
  end
end

private def sessions_for(&) : Array(String)
  Burl::Merkle.watching_touches { yield }
end

describe "every mutator touches inside its own write window (#548)" do
  # `create` and `restore` reach the window through `deferring_hash`;
  # the rest through a bare `WriteTransaction.open` followed by a
  # `touch!` outside it.  Both shapes are the same defect.
  it "create" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      sessions_for { notes.create(nil, "n", "a\nb") }.should eq(["window"])
    end
  end

  it "restore" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "n", "a\nb")
      notes.delete(note.id)
      sessions_for { notes.restore(note) }.should eq(["window"])
    end
  end

  it "rename" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "n", "a\nb").id
      sessions_for { notes.rename(id, "renamed") }.should eq(["window"])
    end
  end

  it "set_format" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "n", "a\nb").id
      sessions_for { notes.set_format(id, "todotxt") }.should eq(["window"])
    end
  end

  it "set_icon" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "n", "a\nb").id
      sessions_for { notes.set_icon(id, "star") }.should eq(["window"])
    end
  end

  it "set_extension" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "n", "a\nb").id
      sessions_for { notes.set_extension(id, ".cr") }.should eq(["window"])
    end
  end

  it "set_rich_spans" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "n", "a\nb").id
      sessions_for { notes.set_rich_spans(id, nil) }.should eq(["window"])
    end
  end

  # **Two `touch!` calls in one method**, the second for the parent the
  # note left.  A uniform transformation is most likely to be got wrong
  # here, so the expectation names both.
  it "move, both touches" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "a", "").id
      b = notes.create(nil, "b", "").id
      child = notes.create(a, "c", "x").id
      sessions_for { notes.move(child, b, "m") }.should eq(["window", "window"])
    end
  end

  it "delete" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "n", "a\nb").id
      sessions_for { notes.delete(id) }.should eq(["window"])
    end
  end

  # The one site that was already correct, kept as the control: if the
  # seam ever reported "window" for everything, this case could not tell
  # anybody.
  it "set_body was already inside its window" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "n", "a\nb").id
      sessions_for { notes.set_body(id, "a\nb\nc") }.should eq(["window"])
    end
  end
end

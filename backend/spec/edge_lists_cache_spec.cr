require "./spec_helper"

# `Merkle#edges_of` keeps the lists it resolved from deltas, so a note read
# resolves each ancestor's delta chain once a process, not twice a read.
# The guidance cascade reads every ancestor's list, and each read walked
# the ancestor's chain back to its full list: read.large's +15 ms on the
# perf fixture, which failed the v38 batch's re-check (60.4 ms against 60;
# burl-deltaedges, 2026-11-29). A hash covers its list, so a list kept only
# once it digests to its hash is right in any file. Helpers are prefixed
# `elc_`, since every backend spec shares one binary.

# A note whose live version is stored as a delta, and that version's hash.
private def elc_delta(db : Burl::Database, title : String = "Alpha", lines : Int32 = 30) : String
  notes = Burl::Notes.new(db.db)
  note = notes.create(nil, title, body: (1..lines).map { |i| "#{title} line #{i}" }.join('\n'))
  db.save
  5.times do |i|
    notes.append_body(note.id, "#{title} more #{i}")
    db.save
  end
  hash = db.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?", note.id, as: Bytes)
  # The fixture fired: the live version is a delta.
  db.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq = -1", hash).as(Int64).should eq(1)
  hash.hexstring
end

# What `edges_of` answered for `hash`, and how many queries it issued.
private def elc_read(db : Burl::Database, hash : String) : {Array(String), Int32}
  queries = 0
  Burl::EdgeLists.on_query = -> { queries += 1; nil }
  begin
    {db.merkle.edges_of(hash), queries}
  ensure
    Burl::EdgeLists.on_query = nil
  end
end

private def elc_fresh(& : ->) : Nil
  budget = Burl::EdgeLists.cache_budget
  Burl::EdgeLists.forget_resolved
  begin
    yield
  ensure
    Burl::EdgeLists.cache_budget = budget
    Burl::EdgeLists.forget_resolved
  end
end

describe "Burl::Merkle#edges_of's resolved lists" do
  # Predicted: the first read queries the store, the second does not, and
  # both answer the list the delta resolves to.
  it "reads a delta's list from the store once" do
    elc_fresh do
      with_test_db do |db|
        hash = elc_delta(db)
        Burl::EdgeLists.forget_resolved
        first, cold = elc_read(db, hash)
        second, warm = elc_read(db, hash)
        cold.should be > 0
        warm.should eq(0)
        second.should eq(first)
        first.should eq(Burl::EdgeLists.resolve_hex(db.db, hash))
      end
    end
  end

  # Predicted: a full list costs one read of its rows, as before deltas,
  # so it is read each time rather than held.
  it "reads a full list from the store each time" do
    elc_fresh do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Short", body: "one\ntwo")
        db.save
        hash = db.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?", note.id, as: Bytes)
        db.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq = -1", hash).as(Int64).should eq(0)
        Burl::EdgeLists.forget_resolved
        elc_read(db, hash.hexstring)
        _, again = elc_read(db, hash.hexstring)
        again.should be > 0
      end
    end
  end

  # Predicted: a delta whose added child was rewritten resolves to a list
  # that does not digest to its hash; it is answered, as before, and not
  # kept, so once the row is put back the right list is read.
  it "does not keep a list that does not digest to its hash" do
    elc_fresh do
      with_test_db do |db|
        hash = elc_delta(db)
        Burl::Notes.new(db.db).create(nil, "Elsewhere", body: "a line no version of Alpha holds")
        db.save
        Burl::EdgeLists.forget_resolved
        bytes = hash.hexbytes
        seq, child = db.db.query_one("SELECT seq, child_hash FROM object_edges WHERE parent_hash = ? AND seq >= 0 LIMIT 1",
          bytes, as: {Int64, Bytes})
        list = Burl::EdgeLists.resolve_hex(db.db, hash)
        other = db.db.query_all("SELECT hash FROM objects WHERE kind = 'block'", as: Bytes)
          .find! { |block| !list.includes?(block.hexstring) }
        db.db.exec "UPDATE object_edges SET child_hash = ? WHERE parent_hash = ? AND seq = ?", other, bytes, seq
        wrong, _ = elc_read(db, hash)
        wrong.should contain(other.hexstring)
        db.db.exec "UPDATE object_edges SET child_hash = ? WHERE parent_hash = ? AND seq = ?", child, bytes, seq
        right, _ = elc_read(db, hash)
        right.should_not contain(other.hexstring)
        right.should contain(child.hexstring)
      end
    end
  end

  # Predicted: with room for one list, reading a second drops the first,
  # which is then read from the store again.
  it "drops the oldest list past its budget" do
    elc_fresh do
      with_test_db do |db|
        alpha = elc_delta(db, "Alpha")
        beta = elc_delta(db, "Beta")
        Burl::EdgeLists.forget_resolved
        Burl::EdgeLists.cache_budget = Burl::EdgeLists.resolve_hex(db.db, alpha).size + 1
        elc_read(db, alpha)
        elc_read(db, beta)
        _, beta_again = elc_read(db, beta)
        _, alpha_again = elc_read(db, alpha)
        beta_again.should eq(0)
        alpha_again.should be > 0
      end
    end
  end

  # Predicted: a list bigger than the whole budget is answered and not
  # kept, so the list already held stays held.
  it "keeps what it holds when a list is bigger than its budget" do
    elc_fresh do
      with_test_db do |db|
        alpha = elc_delta(db, "Alpha")
        gamma = elc_delta(db, "Gamma", 90)
        Burl::EdgeLists.forget_resolved
        budget = Burl::EdgeLists.resolve_hex(db.db, alpha).size + 1
        # The fixture fired: Gamma's list is bigger than the budget.
        Burl::EdgeLists.resolve_hex(db.db, gamma).size.should be > budget
        Burl::EdgeLists.cache_budget = budget
        elc_read(db, alpha)
        elc_read(db, gamma)
        _, alpha_again = elc_read(db, alpha)
        alpha_again.should eq(0)
      end
    end
  end
end

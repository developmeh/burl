require "./spec_helper"

# Plan 280 (lane-twicenamed). A copy whose tree names one note twice --
# at the top and under another note -- with every object valid on its
# own, used to drain with no error and no conflict, keeping whichever
# placement the comparison met first. Measured on master 0bb3d6fe: Alpha
# stayed at the top and the placement under Beta was dropped. #432's
# validation checked each object and never the tree. No burl writer makes
# such a tree; a damaged or forged upload can, and `serve` accepts
# uploads. The drain now refuses it before anything is adopted, naming
# the note.

private def tn_root!(db : Burl::Database, text : String, edges : Array(String)) : String
  hash = Burl::Merkle.digest(Burl::Merkle.preimage(text, edges))
  db.db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'root', ?, ?)",
    Burl::Merkle.bin(hash), text.bytesize, text
  edges.each_with_index do |child, seq|
    db.db.exec "INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)",
      Burl::Merkle.bin(hash), seq.to_i64, Burl::Merkle.bin(child)
  end
  db.db.exec "UPDATE merkle_roots SET hash = ? WHERE name = 'live'", Burl::Merkle.bin(hash)
  db.merkle.root_hash.should eq(hash)
  hash
end

# Home with "Alpha" and "Beta", published to a copy. With `twice`, the
# copy's live root then names Alpha twice: Beta's object holding Alpha as
# its child is minted by moving Alpha under Beta and back, and the root is
# rebuilt to name it beside the top-level Alpha. Without it, Alpha is
# simply moved under Beta in the copy: one note in one new place.
private def tn_pair(twice : Bool, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    alpha = notes.create(nil, "Alpha", body: "a1")
    beta = notes.create(nil, "Beta", body: "b")
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        merkle = copy.merkle
        key = copy_notes.find(alpha.id).not_nil!.sort_key
        beta_alone = merkle.hash_of(beta.id).not_nil!
        copy_notes.move(alpha.id, beta.id, key)
        if twice
          beta_with = merkle.hash_of(beta.id).not_nil!
          copy_notes.move(alpha.id, nil, key)
          root = merkle.root_hash
          text = copy.db.query_one("SELECT body FROM objects WHERE hash = ?", Burl::Merkle.bin(root), as: String)
          tn_root!(copy, text, merkle.edges_of(root).map { |h| h == beta_alone ? beta_with : h })
          # The fixture fired: the live tree reaches Alpha twice.
          top = merkle.root_children(merkle.root_hash).map { |h| merkle.note_object(h) }
          top.map(&.stable_id).count(alpha.stable_id).should eq(1)
          under_beta = top.find! { |o| o.stable_id == beta.stable_id }.children.map { |h| merkle.note_object(h).stable_id }
          under_beta.should eq([alpha.stable_id])
        end
        copy.save
      ensure
        copy.close
      end
      yield home, copy_path, alpha
    end
  end
end

private def tn_refusal(alpha : Burl::Note) : String
  %(the source's object store is damaged, so nothing was drained -- ) +
    %(its tree names note "Alpha" (#{alpha.stable_id}) twice)
end

describe "draining a copy whose tree names one note twice" do
  it "is refused naming the note, and writes nothing" do
    tn_pair(twice: true) do |home, copy_path, alpha|
      root_before = home.merkle.root_hash
      objects_before = home.db.scalar("SELECT COUNT(*) FROM objects")
      error = expect_raises(Burl::Import::Refused) { home.import_from!(copy_path) }
      error.message.should eq(tn_refusal(alpha))
      home.merkle.root_hash.should eq(root_before)
      # Refused before adoption: none of the copy's objects came in.
      home.db.scalar("SELECT COUNT(*) FROM objects").should eq(objects_before)
      home.db.scalar("SELECT COUNT(*) FROM imports").should eq(0)
      Burl::Notes.new(home.db).find(alpha.id).not_nil!.parent_id.should be_nil
    end
  end

  it "is refused by the dry run in the same words" do
    tn_pair(twice: true) do |home, copy_path, alpha|
      error = expect_raises(Burl::Import::Refused) { home.import_report(copy_path) }
      error.message.should eq(tn_refusal(alpha))
    end
  end

  it "still drains a note moved to one new place (the absence control)" do
    tn_pair(twice: false) do |home, copy_path, alpha|
      home.import_from!(copy_path).conflict_count.should eq(0)
      beta = Burl::Notes.new(home.db).all.find! { |n| n.title == "Beta" }
      Burl::Notes.new(home.db).find(alpha.id).not_nil!.parent_id.should eq(beta.id)
    end
  end
end

# burl-support's break pass on a908f21a: the walk parsed with the class
# method, so a note whose object was damaged before the copy was
# published -- the same bytes held in both files -- lost the naming
# `Merkle#note_object` gives it (lane-unreadactions), and `merge` went
# back to a stack trace.
describe "draining a copy that carries home's note burl cannot read" do
  it "still names the note, as the drain did before the walk" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "a1")
      other = notes.create(nil, "Other", body: "o")
      home.save
      body = home.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                               "WHERE nh.note_id = ?", other.id, as: String)
      hash = Burl::Merkle.digest(Burl::Merkle.preimage(body, [] of String))
      home.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
        Burl::Merkle.bin(hash), body.bytesize, body
      home.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(hash), other.id
      home.merkle.update_root!
      home.save
      # The fixture fired: home's live tree names the damaged object.
      home.merkle.root_children(home.merkle.root_hash).should contain(hash)
      home.merkle.unreadable_note_reason(hash).not_nil!.should contain("edge(s)")
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          Burl::Notes.new(copy.db).create(nil, "Sent back", body: "from the train")
          copy.save
          # Both files hold the damaged bytes, and theirs' tree names them.
          copy.merkle.root_children(copy.merkle.root_hash).should contain(hash)
        ensure
          copy.close
        end
        error = expect_raises(Burl::Merkle::UnreadableNote) { home.import_from!(copy_path) }
        error.sentence.should eq(%(note #{other.id} "Other" is stored in a form this burl cannot read))
      end
    end
  end
end

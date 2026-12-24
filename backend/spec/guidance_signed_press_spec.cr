require "./spec_helper"

# A press on a note's guidance counts on the computer whose host key
# signed it, for the notebook, note, text, counter and time it was made
# for, and nowhere else. Helpers are prefixed `gsp_`, since every backend
# spec shares one binary.

private def with_gsp(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db, writer: nil)
    guidance = Burl::Guidance.new(db.db, writer: nil)
    note = notes.create(nil, "Work", body: "")
    guidance.set(note.id, ["Lanes never push."])
    yield db, guidance, note
  end
end

private def gsp_complete?(db : Burl::Database, note : Burl::Note) : Bool
  Burl::Guidance.new(db.db, writer: nil).cascade(note.id).complete?
end

private def gsp_row(db : Burl::Database, note : Burl::Note)
  db.db.query_one?("SELECT guidance_hash, accepted_at, at_counter, signature FROM guidance_acceptance " \
                   "WHERE note_stable_id = ? AND device = ?", note.stable_id, Burl::DeviceId.current,
    as: {Bytes, String, Int64?, Bytes?})
end

# Another computer: a config folder of its own, with a key when `make`.
private def gsp_elsewhere(make : Bool = true, &)
  with_scratch_path("") do |dir|
    Dir.mkdir_p(dir)
    saved = Burl::AcceptSignature.keys
    keys = Burl::AcceptSignature::FileKeys.new(File.join(dir, "serve_host_key_ed25519"))
    keys.signing if make
    Burl::AcceptSignature.keys = keys
    begin
      yield keys, dir
    ensure
      Burl::AcceptSignature.keys = saved
    end
  end
end

describe "a press on a note's guidance" do
  it "is written with this computer's signature, and counts" do
    with_gsp do |db, guidance, note|
      gsp_complete?(db, note).should be_false
      hash = guidance.accept!(note.id).not_nil!
      row = gsp_row(db, note).not_nil!
      row[0].should eq(Burl::Merkle.bin(hash))
      row[3].not_nil!.size.should eq(64)
      guidance.accepted?(note.stable_id, hash).should be_true
      guidance.press(note.stable_id).should eq(Burl::GuidanceWrites::Press.new(hash, row[2]))
      gsp_complete?(db, note).should be_true
    end
  end

  # What every row was before format 46, and what anyone who can write the
  # file can put there.
  it "does not count as a bare row, whatever it names" do
    with_gsp do |db, guidance, note|
      hash = guidance.object_for(note.id).not_nil!.hash
      db.db.exec "INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash, at_counter) VALUES (?, ?, ?, 0)",
        note.stable_id, Burl::DeviceId.current, Burl::Merkle.bin(hash)
      guidance.accepted?(note.stable_id, hash).should be_false
      guidance.press(note.stable_id).should be_nil
      gsp_complete?(db, note).should be_false
    end
  end

  it "does not count once its hash, its counter or its time is changed" do
    {"guidance_hash = x'#{"ab" * 32}'", "at_counter = 7", "at_counter = NULL", "accepted_at = '2026-01-01T00:00:00.000Z'"}.each do |change|
      with_gsp do |db, guidance, note|
        hash = guidance.accept!(note.id).not_nil!
        db.db.exec "UPDATE guidance_acceptance SET #{change}"
        guidance.press(note.stable_id).should be_nil
        guidance.accepted?(note.stable_id, hash).should be_false
        gsp_complete?(db, note).should be_false
      end
    end
  end

  # A note's guidance hash covers its own lines' ids, so two notes never
  # share one. The row moved to another note is no press there at all.
  it "does not count for another note" do
    with_gsp do |db, guidance, note|
      other = Burl::Notes.new(db.db, writer: nil).create(nil, "Play", body: "")
      guidance.set(other.id, ["Lanes never push."])
      guidance.accept!(note.id)
      guidance.press(note.stable_id).should_not be_nil
      db.db.exec "UPDATE guidance_acceptance SET note_stable_id = ?", other.stable_id
      guidance.press(other.stable_id).should be_nil
      gsp_complete?(db, other).should be_false
    end
  end

  it "does not count in another notebook that holds the same note and text" do
    with_gsp do |db, guidance, note|
      hash = guidance.accept!(note.id).not_nil!
      gsp_complete?(db, note).should be_true
      db.db.exec "UPDATE notebook_identity SET id = ?", "f" * 32
      guidance.accepted?(note.stable_id, hash).should be_false
      gsp_complete?(db, note).should be_false
    end
  end

  it "does not count on a computer with another key, or with none, and reading makes no key" do
    with_gsp do |db, guidance, note|
      hash = guidance.accept!(note.id).not_nil!
      gsp_elsewhere do |_keys, _dir|
        guidance.accepted?(note.stable_id, hash).should be_false
        gsp_complete?(db, note).should be_false
      end
      gsp_elsewhere(make: false) do |_keys, dir|
        guidance.accepted?(note.stable_id, hash).should be_false
        gsp_complete?(db, note).should be_false
        Dir.children(dir).should be_empty
      end
      gsp_complete?(db, note).should be_true
    end
  end

  # The row carries no key and names none a check would use: a row made
  # with another key, for this computer's device id and over this
  # computer's own fingerprint, is still not this computer's.
  it "does not count when another key signed it in this computer's name" do
    with_gsp do |db, guidance, note|
      hash = guidance.object_for(note.id).not_nil!.hash
      here = Burl::AcceptSignature.keys.signing
      notebook = db.db.query_one("SELECT id FROM notebook_identity", as: String)
      at = Burl::AcceptSignature.now
      claim = Burl::Guidance.press_claim(notebook, note.stable_id, Burl::Merkle.bin(hash), 0_i64, Burl::DeviceId.current, at)
      forged = Burl::Serve::HostKeyPair.generate.sign(Burl::AcceptSignature.statement(claim, here.fingerprint))
      db.db.exec "INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash, accepted_at, at_counter, signature) " \
                 "VALUES (?, ?, ?, ?, 0, ?)", note.stable_id, Burl::DeviceId.current, Burl::Merkle.bin(hash), at, forged
      guidance.accepted?(note.stable_id, hash).should be_false
      # The control: the same row under this computer's key.
      db.db.exec "UPDATE guidance_acceptance SET signature = ?", here.sign(Burl::AcceptSignature.statement(claim, here.fingerprint))
      guidance.accepted?(note.stable_id, hash).should be_true
    end
  end

  it "writes nothing, and says which file, when this computer's key can be neither read nor made" do
    with_gsp do |db, guidance, note|
      gsp_elsewhere(make: false) do |keys, dir|
        File.chmod(dir, 0o500)
        begin
          error = expect_raises(Burl::AcceptSignature::NoKey) { guidance.accept!(note.id) }
          error.message.not_nil!.should start_with("Not accepted: burl cannot read or create the host key at ")
          error.message.not_nil!.should contain(keys.path)
        ensure
          File.chmod(dir, 0o700)
        end
        gsp_row(db, note).should be_nil
      end
    end
  end

  it "leaves an earlier press as it was when a later one cannot be signed" do
    with_gsp do |db, guidance, note|
      guidance.accept!(note.id)
      before = gsp_row(db, note)
      guidance.set(note.id, ["Lanes never merge."])
      gsp_elsewhere(make: false) do |_keys, dir|
        File.chmod(dir, 0o500)
        begin
          expect_raises(Burl::AcceptSignature::NoKey) { guidance.accept!(note.id) }
        ensure
          File.chmod(dir, 0o700)
        end
      end
      gsp_row(db, note).should eq(before)
    end
  end

  it "is withdrawn by deleting its row, which needs no key" do
    with_gsp do |db, guidance, note|
      guidance.accept!(note.id)
      gsp_elsewhere(make: false) do |_keys, dir|
        guidance.unaccept!(note.id)
        Dir.children(dir).should be_empty
      end
      gsp_row(db, note).should be_nil
      gsp_complete?(db, note).should be_false
    end
  end
end

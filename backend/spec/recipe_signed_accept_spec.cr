require "./spec_helper"

# A recipe's accept and a todo.txt line's record count on the computer
# whose host key signed them, each for the notebook, the note or line,
# and exactly what its row holds, and each only as what it is. Helpers
# are prefixed `rsa_`, since every backend spec shares one binary.

private RSA_LINE = "water the plants [[Tidy]] due:2099-01-05"

private record RsaCase, db : Burl::Database, notes : Burl::Notes, tidy : Burl::Note, other : Burl::Note,
  line : String do
  def acceptance : Burl::Recipe::Acceptance
    Burl::Recipe::Acceptance.new(db.db, notes)
  end

  def lines : Burl::Recipe::TodoLines
    Burl::Recipe::TodoLines.new(notes)
  end

  def yours? : Bool
    lines.yours?(line, RSA_LINE)
  end

  # This computer's row under `key`: hash, reach, time, signature.
  def row(key : String)
    db.db.query_one?("SELECT recipe_hash, reach, accepted_at, signature FROM recipe_acceptance " \
                     "WHERE note_stable_id = ? AND device = ?", key, Burl::DeviceId.current, as: {Bytes, String?, String, Bytes?})
  end
end

# Two recipes with the same steps, and a dated line that links the first.
private def with_rsa(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox")
    tidy = notes.create(nil, "Tidy", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
    other = notes.create(nil, "Sweep", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
    todo = notes.create(nil, "Today", body: RSA_LINE, format: "todotxt")
    line = db.db.query_one("SELECT stable_id FROM blocks WHERE note_id = ?", todo.id, as: String)
    yield RsaCase.new(db, notes, tidy, other, line)
  end
end

# Another computer: a config folder of its own, with a key when `make`.
private def rsa_elsewhere(make : Bool = true, &)
  with_scratch_path("") do |dir|
    Dir.mkdir_p(dir)
    saved = Burl::AcceptSignature.keys
    keys = Burl::AcceptSignature::FileKeys.new(File.join(dir, "serve_host_key_ed25519"))
    keys.signing if make
    Burl::AcceptSignature.keys = keys
    begin
      yield dir
    ensure
      Burl::AcceptSignature.keys = saved
    end
  end
end

# A config folder where no key can be made: its path runs through a file.
private def rsa_no_key(&)
  with_scratch_path(".file") do |blocker|
    File.write(blocker, "")
    saved = Burl::AcceptSignature.keys
    Burl::AcceptSignature.keys = Burl::AcceptSignature::FileKeys.new(File.join(blocker, "serve_host_key_ed25519"))
    begin
      yield
    ensure
      Burl::AcceptSignature.keys = saved
    end
  end
end

describe "a recipe's accept" do
  it "is written with this computer's signature, and counts" do
    with_rsa do |c|
      c.acceptance.accepted?(c.tidy.id).should be_false
      c.acceptance.accept!(c.tidy.id).should be_true
      row = c.row(c.tidy.stable_id).not_nil!
      row[3].not_nil!.size.should eq(64)
      c.acceptance.accepted?(c.tidy.id).should be_true
      c.acceptance.accepted_at(c.tidy.id).should_not be_nil
      c.acceptance.accepted?(c.other.id).should be_false
    end
  end

  # The list a triggered recipe is looked for in. A row that does not
  # verify is no accept, so its note is not on it.
  it "is listed among this computer's accepts only while its row verifies" do
    with_rsa do |c|
      c.acceptance.accept!(c.tidy.id)
      hash, reach = c.acceptance.fingerprint(c.other.body)
      c.db.db.exec "INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach) VALUES (?, ?, ?, ?)",
        c.other.stable_id, Burl::DeviceId.current, Burl::Merkle.bin(hash), reach.to_json
      c.acceptance.accepted_ids.should eq([c.tidy.id])
      c.db.db.exec "UPDATE recipe_acceptance SET signature = NULL"
      c.acceptance.accepted_ids.should be_empty
    end
  end

  # What every row was before format 46, and what anyone who can write the
  # file can put there.
  it "does not count as a bare row, whatever it names, and gives no time to count a schedule from" do
    with_rsa do |c|
      hash, reach = c.acceptance.fingerprint(c.tidy.body)
      c.db.db.exec "INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach) VALUES (?, ?, ?, ?)",
        c.tidy.stable_id, Burl::DeviceId.current, Burl::Merkle.bin(hash), reach.to_json
      c.acceptance.accepted?(c.tidy.id).should be_false
      c.acceptance.accepted_at(c.tidy.id).should be_nil
      c.acceptance.stored(c.tidy).should be_nil
    end
  end

  it "does not count once its hash, its reach or its time is changed" do
    {"recipe_hash = x'#{"ab" * 32}'", %(reach = '{"x":"y"}'), "reach = NULL", "accepted_at = '2026-01-01T00:00:00.000Z'"}.each do |change|
      with_rsa do |c|
        c.acceptance.accept!(c.tidy.id)
        c.db.db.exec "UPDATE recipe_acceptance SET #{change}"
        c.acceptance.stored(c.tidy).should be_nil
        c.acceptance.accepted?(c.tidy.id).should be_false
        c.acceptance.accepted_at(c.tidy.id).should be_nil
      end
    end
  end

  # The two recipes read the same, so they hash the same: only the note
  # the signature names keeps the row from counting for the other.
  it "does not count for another recipe that reads the same" do
    with_rsa do |c|
      c.acceptance.accept!(c.tidy.id)
      c.acceptance.fingerprint(c.other.body).should eq(c.acceptance.fingerprint(c.tidy.body))
      c.db.db.exec "UPDATE recipe_acceptance SET note_stable_id = ?", c.other.stable_id
      c.acceptance.accepted?(c.other.id).should be_false
      c.acceptance.accepted?(c.tidy.id).should be_false
    end
  end

  it "does not count in another notebook that holds the same recipe" do
    with_rsa do |c|
      c.acceptance.accept!(c.tidy.id)
      c.acceptance.accepted?(c.tidy.id).should be_true
      c.db.db.exec "UPDATE notebook_identity SET id = ?", "f" * 32
      c.acceptance.accepted?(c.tidy.id).should be_false
    end
  end

  it "does not count on a computer with another key, or with none, and reading makes no key" do
    with_rsa do |c|
      c.acceptance.accept!(c.tidy.id)
      rsa_elsewhere { |_dir| c.acceptance.accepted?(c.tidy.id).should be_false }
      rsa_elsewhere(make: false) do |dir|
        c.acceptance.accepted?(c.tidy.id).should be_false
        Dir.children(dir).should be_empty
      end
      c.acceptance.accepted?(c.tidy.id).should be_true
    end
  end

  it "is not recorded, and says so, when this computer has no key and none can be made" do
    with_rsa do |c|
      rsa_no_key do
        error = expect_raises(Burl::AcceptSignature::NoKey) { c.acceptance.accept!(c.tidy.id) }
        error.message.not_nil!.should start_with("Not accepted: burl ")
      end
      c.row(c.tidy.stable_id).should be_nil
    end
  end
end

describe "a todo.txt line's record" do
  it "is written with this computer's signature, and counts" do
    with_rsa do |c|
      c.yours?.should be_false
      c.lines.record!(c.line, RSA_LINE)
      c.row("line:#{c.line}").not_nil![3].not_nil!.size.should eq(64)
      c.yours?.should be_true
    end
  end

  it "does not count as a bare row" do
    with_rsa do |c|
      digest = c.lines.parts(RSA_LINE).not_nil!.digest
      c.db.db.exec "INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach) VALUES (?, ?, ?, ?)",
        "line:#{c.line}", Burl::DeviceId.current, digest, %({"made":"typed"})
      c.lines.stored(c.line).should be_nil
      c.yours?.should be_false
    end
  end

  it "does not count once what it asks for, how it was made, or its time is changed" do
    {"recipe_hash = x'#{"ab" * 32}'", %(reach = '{"made":"press"}'), "accepted_at = '2026-01-01T00:00:00.000Z'"}.each do |change|
      with_rsa do |c|
        c.lines.record!(c.line, RSA_LINE)
        c.db.db.exec "UPDATE recipe_acceptance SET #{change}"
        c.lines.stored(c.line).should be_nil
        c.yours?.should be_false
      end
    end
  end

  # A used-up record is signed as used up, so taking the word out of the
  # row does not give the line back: the row is then no record at all.
  it "stays used up when the word is taken out of its row" do
    with_rsa do |c|
      c.lines.record!(c.line, RSA_LINE)
      c.lines.ticked!(c.line)
      c.lines.stored(c.line).not_nil!.used.should be_true
      c.yours?.should be_false
      c.db.db.exec %(UPDATE recipe_acceptance SET reach = '{"made":"typed"}')
      c.lines.stored(c.line).should be_nil
      c.yours?.should be_false
    end
  end

  it "comes back, signed again, when the person unticks the line" do
    with_rsa do |c|
      c.lines.record!(c.line, RSA_LINE)
      c.lines.ticked!(c.line)
      c.lines.unticked!(c.line, RSA_LINE)
      c.yours?.should be_true
    end
  end

  it "does not count for another line" do
    with_rsa do |c|
      c.lines.record!(c.line, RSA_LINE)
      c.db.db.exec "UPDATE recipe_acceptance SET note_stable_id = 'line:' || ?", "f" * 32
      c.lines.stored("f" * 32).should be_nil
    end
  end

  it "does not count on a computer with another key, or with none, and reading makes no key" do
    with_rsa do |c|
      c.lines.record!(c.line, RSA_LINE)
      rsa_elsewhere { |_dir| c.yours?.should be_false }
      rsa_elsewhere(make: false) do |dir|
        c.yours?.should be_false
        Dir.children(dir).should be_empty
      end
      c.yours?.should be_true
    end
  end

  # No person is there when a run leaves the record of the next line, so
  # it is signed only with a key this computer already has.
  it "is not made by a run, and no key is made, on a computer that has no key" do
    with_rsa do |c|
      rsa_elsewhere(make: false) do |dir|
        c.lines.record!(c.line, RSA_LINE, Burl::Recipe::TodoLines::Made::Run)
        Dir.children(dir).should be_empty
      end
      c.row("line:#{c.line}").should be_nil
      c.lines.record!(c.line, RSA_LINE, Burl::Recipe::TodoLines::Made::Run)
      c.yours?.should be_true
    end
  end

  it "is not made for a person's line when no key can be made, and a press then says so" do
    with_rsa do |c|
      rsa_no_key do
        c.lines.record!(c.line, RSA_LINE)
        c.row("line:#{c.line}").should be_nil
        expect_raises(Burl::AcceptSignature::NoKey) do
          c.lines.record!(c.line, RSA_LINE, Burl::Recipe::TodoLines::Made::Press)
        end
      end
      c.row("line:#{c.line}").should be_nil
    end
  end

  # With the key gone the record no longer verifies, so the line waits
  # whether it is ticked or not.
  it "is no record once this computer's key is gone, ticked or not" do
    with_rsa do |c|
      rsa_elsewhere do |dir|
        c.lines.record!(c.line, RSA_LINE)
        c.yours?.should be_true
        File.delete(File.join(dir, "serve_host_key_ed25519"))
        c.yours?.should be_false
        c.lines.ticked!(c.line)
        c.lines.unticked!(c.line, RSA_LINE)
        c.yours?.should be_false
      end
    end
  end
end

describe "a line's record and a recipe's accept" do
  # Both are rows of one table, told apart by what their signature says
  # they are, never by the id a row is put under.
  it "a line's signed record never answers for a recipe, under any id" do
    with_rsa do |c|
      c.lines.record!(c.line, RSA_LINE)
      c.db.db.exec "UPDATE recipe_acceptance SET note_stable_id = ?", c.tidy.stable_id
      c.acceptance.stored(c.tidy).should be_nil
      c.acceptance.accepted?(c.tidy.id).should be_false
      c.acceptance.accepted_at(c.tidy.id).should be_nil
    end
  end

  # The same, with the row made to say all a recipe's accept would: the
  # recipe's own hash and reach, signed as a line's record.
  it "a line's signature on a row that reads as a recipe's accept does not accept the recipe" do
    with_rsa do |c|
      hash, reach = c.acceptance.fingerprint(c.tidy.body)
      notebook = c.db.db.query_one("SELECT id FROM notebook_identity", as: String)
      at = Burl::AcceptSignature.now
      {c.tidy.stable_id, c.line}.each do |subject|
        claim = Burl::AcceptSignature::Claim.new(Burl::AcceptSignature::Kind::Line, notebook, subject,
          Burl::Merkle.bin(hash), reach.to_json, Burl::DeviceId.current, at)
        c.db.db.exec "INSERT OR REPLACE INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach, accepted_at, signature) " \
                     "VALUES (?, ?, ?, ?, ?, ?)", c.tidy.stable_id, Burl::DeviceId.current, Burl::Merkle.bin(hash),
          reach.to_json, at, Burl::AcceptSignature.sign(claim)
        c.acceptance.accepted?(c.tidy.id).should be_false
      end
      # The control: the same row under a recipe's signature accepts it.
      spec_sign_recipe_accepts!(c.db)
      c.acceptance.accepted?(c.tidy.id).should be_true
    end
  end

  it "a recipe's signed accept never answers for a line, under any id" do
    with_rsa do |c|
      c.acceptance.accept!(c.tidy.id)
      c.db.db.exec "UPDATE recipe_acceptance SET note_stable_id = 'line:' || ?", c.line
      c.lines.stored(c.line).should be_nil
      c.yours?.should be_false
    end
  end

  # The same, with the row made to say all a line's record would.
  it "a recipe's signature on a row that reads as a line's record does not make the line the person's" do
    with_rsa do |c|
      digest = c.lines.parts(RSA_LINE).not_nil!.digest
      notebook = c.db.db.query_one("SELECT id FROM notebook_identity", as: String)
      at = Burl::AcceptSignature.now
      kept = %({"made":"typed"})
      {c.line, "line:#{c.line}"}.each do |subject|
        claim = Burl::Recipe::Acceptance.claim(notebook, subject, digest, kept, Burl::DeviceId.current, at)
        c.db.db.exec "INSERT OR REPLACE INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach, accepted_at, signature) " \
                     "VALUES (?, ?, ?, ?, ?, ?)", "line:#{c.line}", Burl::DeviceId.current, digest, kept, at,
          Burl::AcceptSignature.sign(claim)
        c.yours?.should be_false
      end
    end
  end
end

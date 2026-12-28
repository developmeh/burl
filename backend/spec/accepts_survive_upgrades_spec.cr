require "./spec_helper"
require "compress/gzip"
require "./support/accept_keeps"

# ADR-0077: an accept made since format 46 counts after every later upgrade,
# while the text and what it does are the same.
#
# Two things hold it. A stored notebook for each format, written by a burl
# that was released with it, is opened here and its accepts are asked for. And
# the bytes an accept is made of are pinned as literals, so that a change that
# comes without a format step is seen too.
#
# **When an example here goes red:** keep the old rule as a reader beside the
# new one, and add a pin or a stored notebook for the new one. Never change or
# replace the one that is here: people's notebooks hold what it says.

private ASU_FOLDER = File.join(__DIR__, "fixtures", "accepts")
private ASU_FIRST  = 46_i64

private def asu_stored(format : Int64) : String
  File.join(ASU_FOLDER, "v#{format}.burl.gz")
end

private def asu_formats : Array(Int64)
  Dir.children(ASU_FOLDER).compact_map(&.match(/\Av(\d+)\.burl\.gz\z/).try(&.[1].to_i64)).sort!
end

# A copy of a stored notebook, as its burl left it.
private def asu_copy(format : Int64, &)
  with_scratch_path do |path|
    File.open(asu_stored(format)) { |file| Compress::Gzip::Reader.open(file) { |io| File.write(path, io) } }
    yield path
  end
end

private def asu_open(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

private def asu_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# Every row of both tables, of every device, each column as SQLite writes it
# out: the columns format 46 has, whatever a later one adds.
private def asu_rows(path : String) : Array(String)
  asu_raw(path) do |raw|
    raw.query_all("SELECT 'guidance ' || quote(note_stable_id) || quote(device) || quote(guidance_hash) || quote(accepted_at) || " \
                  "quote(at_counter) || quote(signature) FROM guidance_acceptance ORDER BY note_stable_id, device", as: String) +
      raw.query_all("SELECT 'recipe ' || quote(note_stable_id) || quote(device) || quote(recipe_hash) || quote(accepted_at) || " \
                    "quote(reach) || quote(signature) FROM recipe_acceptance ORDER BY note_stable_id, device", as: String)
  end
end

private def asu_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |note| note.title == title }
end

# What counts as accepted on the computer this runs as, through the reads that
# decide it: guidance, a removal, a recipe, a recipe typed here, a dated line.
private def asu_counting(db : Burl::Database) : Array(String)
  notes = Burl::Notes.new(db.db)
  guidance = Burl::Guidance.new(db.db, writer: nil)
  acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
  rules = asu_note(db, AcceptKeeps::RULES)
  line = notes.blocks.of(asu_note(db, AcceptKeeps::TODAY).id).first
  counting = [] of String
  counting << "guidance" if guidance.object_for(rules.id).try { |object| guidance.accepted?(rules.stable_id, object.hash) }
  counting << "removal" unless guidance.removals_waiting.includes?(asu_note(db, AcceptKeeps::REMOVED).id)
  counting << "recipe" if acceptance.accepted?(asu_note(db, AcceptKeeps::WATER).id)
  counting << "typed" if acceptance.accepted?(asu_note(db, AcceptKeeps::TYPED).id)
  counting << "line" if acceptance.lines.yours?(line.stable_id, line.text)
  counting
end

private ASU_ALL = %w(guidance removal recipe typed line)

private ASU_KEEP = "A pinned value moved, so accepts people already made would stop counting. " \
                   "Keep the old rule as a reader and add a pin for the new one; do not change this one (ADR-0077)."

private def asu_pin(value : String, pinned : String) : Nil
  fail("#{ASU_KEEP}\n  pinned: #{pinned}\n     now: #{value}") unless value == pinned
end

describe "an accept across upgrades" do
  it "has a stored notebook for this build's format, and for each one since 46" do
    missing = (ASU_FIRST..Burl::Migrate::CURRENT_VERSION.to_i64).to_a - asu_formats
    fail("spec/fixtures/accepts has no stored notebook of format #{missing.join(", ")}: " \
         "make one as its README.md says") unless missing.empty?
  end

  it "counts each of the five, in a stored notebook of every format" do
    asu_formats.each do |format|
      asu_copy(format) do |path|
        AcceptKeeps.on(AcceptKeeps::A) do
          asu_open(path) { |db| {format, asu_counting(db)}.should eq({format, ASU_ALL}) }
        end
      end
    end
  end

  it "counts another computer's two on that computer, and only those" do
    asu_formats.each do |format|
      asu_copy(format) do |path|
        AcceptKeeps.on(AcceptKeeps::A) { asu_open(path) { } }
        AcceptKeeps.on(AcceptKeeps::B) do
          asu_open(path) { |db| {format, asu_counting(db)}.should eq({format, %w(guidance recipe)}) }
        end
      end
    end
  end

  it "leaves every row of every computer as it was, at the first open and the second" do
    asu_formats.each do |format|
      asu_copy(format) do |path|
        before = asu_rows(path)
        before.size.should eq(7)
        before.count(&.includes?(AcceptKeeps::B.device)).should eq(2)
        AcceptKeeps.on(AcceptKeeps::A) do
          2.times do
            asu_open(path) { }
            asu_rows(path).should eq(before)
          end
          asu_open(path) { |db| asu_counting(db).should eq(ASU_ALL) }
        end
      end
    end
  end

  # Opening a notebook reads the hashes it holds. A text is hashed again when
  # its note is, so a changed hash of the same text shows here.
  it "counts each of the five once every note is hashed again, with no text changed" do
    asu_formats.each do |format|
      asu_copy(format) do |path|
        AcceptKeeps.on(AcceptKeeps::A) do
          asu_open(path) do |db|
            notes = Burl::Notes.new(db.db)
            {AcceptKeeps::WATER, AcceptKeeps::TYPED}.each do |title|
              note = asu_note(db, title)
              notes.set_body(note.id, note.body)
            end
            db.merkle.rebuild!
            {format, asu_counting(db)}.should eq({format, ASU_ALL})
          end
          asu_open(path) { |db| {format, asu_counting(db)}.should eq({format, ASU_ALL}) }
        end
      end
    end
  end

  # Each takes one accept away and leaves its neighbors counting, so a read
  # that said no to everything would be red here.
  it "does not count a row with no signature" do
    asu_formats.each do |format|
      asu_copy(format) do |path|
        asu_raw(path) do |raw|
          raw.exec "UPDATE guidance_acceptance SET signature = NULL WHERE device = ? AND note_stable_id = " \
                   "(SELECT stable_id FROM notes WHERE title = ?)", AcceptKeeps::A.device, AcceptKeeps::RULES
          raw.exec "UPDATE guidance_acceptance SET signature = NULL WHERE device = ? AND note_stable_id = " \
                   "(SELECT stable_id FROM notes WHERE title = ?)", AcceptKeeps::A.device, AcceptKeeps::REMOVED
          raw.exec "UPDATE recipe_acceptance SET signature = NULL WHERE device = ? AND note_stable_id = " \
                   "(SELECT stable_id FROM notes WHERE title = ?)", AcceptKeeps::A.device, AcceptKeeps::WATER
        end
        AcceptKeeps.on(AcceptKeeps::A) { asu_open(path) { |db| asu_counting(db).should eq(%w(typed line)) } }
      end
    end
  end

  # The text is changed and the row's hash with it, so the row names the text
  # the note has and only the signature does not.
  it "does not count a row whose hash was changed after it was signed" do
    asu_formats.each do |format|
      asu_copy(format) do |path|
        AcceptKeeps.on(AcceptKeeps::A) do
          asu_open(path) do |db|
            notes = Burl::Notes.new(db.db)
            typed = asu_note(db, AcceptKeeps::TYPED)
            changed = AcceptKeeps::TYPED_BODY + "\n  Archive [[Log]]"
            notes.set_body(typed.id, changed)
            hash = Burl::Recipe::Acceptance.new(db.db, notes).hash_of(changed)
            db.db.exec "UPDATE recipe_acceptance SET recipe_hash = ? WHERE device = ? AND note_stable_id = ?",
              hash.hexbytes, AcceptKeeps::A.device, typed.stable_id
            asu_counting(db).should eq(%w(guidance removal recipe line))
          end
        end
      end
    end
  end

  it "does not count a row another key signed, with that key's public half in the notebook" do
    asu_formats.each do |format|
      asu_copy(format) do |path|
        stable = ""
        AcceptKeeps.on(AcceptKeeps::A, key: AcceptKeeps::B) do
          asu_open(path) do |db|
            water = asu_note(db, AcceptKeeps::WATER)
            stable = water.stable_id
            Burl::Recipe::Acceptance.new(db.db, Burl::Notes.new(db.db)).accept!(water.id).should be_true
            pair = AcceptKeeps::B.pair
            root = Burl::Identity::Root.new(Burl::Identity.fingerprint(pair.public_key), pair.public_key, "other", "")
            Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, root) }
            # Under that key it does count, so the row is a whole one.
            asu_counting(db).should eq(%w(recipe))
          end
        end
        AcceptKeeps.on(AcceptKeeps::A) { asu_open(path) { |db| asu_counting(db).should eq(%w(guidance removal typed line)) } }
      end
    end
  end
end

describe "what an accept is made of" do
  it "signs the statement of each kind as it did in format 46" do
    {
      "guidance" => "0000000e6275726c206163636570742076310000000867756964616e6365000000206163636539373030303030303030" \
                    "303030303030303030303030303030303031000000206163636539373030303030303030303030303030303030303030" \
                    "30303030303200000020000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f000000013700" \
                    "00002061636365393730303030303030303030303030303030303030303030306130310000002e76323a7177744c6c2f" \
                    "434e7731725a45327943586776365a4a354a43575531445273576449696d4e63704c79484d00000018323032362d3132" \
                    "2d32375432303a30303a30302e3030305a",
      "recipe" => "0000000e6275726c20616363657074207631000000067265636970650000002061636365393730303030303030303030" \
                  "303030303030303030303030303030310000002061636365393730303030303030303030303030303030303030303030" \
                  "3030303200000020000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f0000002b7b226163" \
                  "636539373030303030303030303030303030303030303030303030303033223a2230306666227d000000206163636539" \
                  "3730303030303030303030303030303030303030303030306130310000002e76323a7177744c6c2f434e7731725a4532" \
                  "7943586776365a4a354a43575531445273576449696d4e63704c79484d00000018323032362d31322d32375432303a30" \
                  "303a30302e3030305a",
      "line" => "0000000e6275726c20616363657074207631000000046c696e6500000020616363653937303030303030303030303030" \
                "303030303030303030303030303100000020616363653937303030303030303030303030303030303030303030303030" \
                "303200000020000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f000000107b226d616465" \
                "223a227479706564227d0000002061636365393730303030303030303030303030303030303030303030306130310000" \
                "002e76323a7177744c6c2f434e7731725a45327943586776365a4a354a43575531445273576449696d4e63704c79484d" \
                "00000018323032362d31322d32375432303a30303a30302e3030305a",
      "typed" => "0000000e6275726c20616363657074207631000000057479706564000000206163636539373030303030303030303030" \
                 "303030303030303030303030303031000000206163636539373030303030303030303030303030303030303030303030" \
                 "30303200000020000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f0000002b7b22616363" \
                 "6539373030303030303030303030303030303030303030303030303033223a2230306666227d00000020616363653937" \
                 "30303030303030303030303030303030303030303030306130310000002e76323a7177744c6c2f434e7731725a453279" \
                 "43586776365a4a354a43575531445273576449696d4e63704c79484d00000018323032362d31322d32375432303a3030" \
                 "3a30302e3030305a",
    }.each do |word, pinned|
      kind = Burl::AcceptSignature::Kind.values.find! { |known| known.word == word }
      asu_pin(AcceptKeeps.statement(kind).hexstring, pinned)
    end
  end

  it "gives the same signature, and the same name to the key" do
    pair = AcceptKeeps::A.pair
    asu_pin(pair.fingerprint, "v2:qwtLl/CNw1rZE2yCXgv6ZJ5JCWU1DRsWdIimNcpLyHM")
    asu_pin(pair.sign(AcceptKeeps.statement(Burl::AcceptSignature::Kind::Guidance)).hexstring,
      "8809e3be0033bb76dc935b71508350847aff594092572dce36369cdeebfd4e0cea48214ddb2ca6036e8927bdc8de6ab9" \
      "24420bb660f96784413e7d33e78e8c04")
  end

  it "hashes guidance, and its removal, as in format 46" do
    asu_pin(AcceptKeeps.guidance_hash, "01df21b4458e264348ddc77ba4b32a7eebd546e398a4d57324a3c67036f376f8")
    asu_pin(Burl::GuidanceWrites::REMOVED, "9076603288f2984d79810478536a2df1efe517ef112bdd19f000229dc3434e23")
  end

  it "hashes a recipe, and what it reaches, as in format 46" do
    pinned = {
      "a link and a verb note" => {"d353d2c9e077727f39177c3d2f89b192d4eaf342229ec00c85342a8e38d2780d",
                                   %({"acce9700000000000000000000000022":"946d81cda8dda599756363e90ec20041765b523729fe4ea870c28ede554861f5"})},
      "a Doc: line that links" => {"8a1648d89253854726def531b49a8d2a89c29d53ac506d723e9b6343ce9a87cf",
                                   %({})},
      "an Example: block" => {"eab2883806afa29f7facbe6e50ce8deffbf7a8cfdaa959ee4f38981095ca7ae4",
                              %({"acce9700000000000000000000000022":"946d81cda8dda599756363e90ec20041765b523729fe4ea870c28ede554861f5"})},
      "a find in every note" => {"12365ee5e457291ecd6ce49eee947c6e659ce6c48e5fddab867496234551e499",
                                 %({"reads:notebook":"1"})},
    }
    with_test_db do |db|
      AcceptKeeps.on(AcceptKeeps::A) do
        now = AcceptKeeps.fingerprints(db)
        now.keys.should eq(pinned.keys)
        now.each do |name, (hash, reach)|
          asu_pin("#{name}: #{hash} #{reach}", "#{name}: #{pinned[name][0]} #{pinned[name][1]}")
        end
      end
    end
  end

  it "reads what a dated line asks for as in format 46" do
    with_test_db do |db|
      AcceptKeeps.on(AcceptKeeps::A) { asu_pin(AcceptKeeps.line_digest(db), "55c21958cc366539f0583626ac49f6d8d486b4fa435a85431f5bd2fb9edc17f2") }
    end
  end
end

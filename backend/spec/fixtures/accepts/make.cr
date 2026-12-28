require "compress/gzip"
require "../../support/accept_keeps"

# Makes a stored notebook of `spec/fixtures/accepts/`, by the presses and saves
# a person makes, and prints it, with the values that are pinned.
#
# It is not part of the suite, and no build makes its own file again: a stored
# notebook says what a released burl wrote. README.md beside it says how each
# one was made.
module AcceptKeeps
  def self.make(path : String) : Nil
    db = Burl::Database.create(path)
    begin
      link(db)
      on(A) { fill(db) }
      on(B) do
        notes = Burl::Notes.new(db.db)
        guidance(db).accept!(id_of(notes, RULES)) || raise "B's guidance was not accepted"
        Burl::Recipe::Acceptance.new(db.db, notes).accept!(id_of(notes, WATER)) || raise "B's recipe was not accepted"
      end
      db.save
    ensure
      db.close
    end
  end

  # The two computers have one owner: each is linked with the other.
  private def self.link(db : Burl::Database) : Nil
    a, b = A.owner, B.owner
    Burl::WriteTransaction.open(db.db) { |conn| {a, b}.each { |signer| Burl::Identity.record_root!(conn, signer.root) } }
    Burl::Identity::Link.sign_half!(db.db, a, b.root.fingerprint)
    Burl::Identity::Link.sign_half!(db.db, b, a.root.fingerprint)
  end

  private def self.fill(db : Burl::Database) : Nil
    notes = Burl::Notes.new(db.db)
    rules = notes.create(nil, RULES)
    removed = notes.create(nil, REMOVED)
    notes.create(nil, LOG)
    notes.create(nil, TIDY, body: TIDY_BODY, format: "recipe")
    water = notes.create(nil, WATER, body: WATER_BODY, format: "recipe")
    typed = notes.create(nil, TYPED, body: "", format: "recipe")
    today = notes.create(nil, TODAY, body: TODAY_LINE, format: "todotxt")
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes)

    guidance(db).set(rules.id, RULES_LINES)
    guidance(db).accept!(rules.id) || raise "the guidance was not accepted"

    # The owner's key signs this text and no other, so that taking it back
    # waits for a press, and the text above is in force by its accept alone.
    Burl::Attribution.device_signer = A.owner
    Burl::Guidance.new(db.db, writer: Burl::Attribution::Writer.new(A.name, "ui", A.name)).set(removed.id, REMOVED_LINES)
    Burl::Attribution.device_signer = nil
    guidance(db).set(removed.id, [] of String)
    raise "no removal waits" unless guidance(db).removals_waiting == [removed.id]
    guidance(db).accept_removal!(removed.id) || raise "the removal was not accepted"

    signed = db.db.query_all("SELECT DISTINCT note_stable_id FROM guidance_writes WHERE key_fingerprint <> ''", as: String)
    raise "signed guidance: #{signed}" unless signed == [removed.stable_id]

    acceptance.accept!(water.id) || raise "the recipe was not accepted"

    notes.atomically do
      Burl::Recipe::Acceptance.new(notes.session, notes).vouching(typed.id, TYPED_BODY, "") { notes.set_body(typed.id, TYPED_BODY) }
    end
    raise "the typed recipe was not accepted" unless acceptance.accepted?(typed.id)

    lines = notes.blocks.of(today.id).map { |block| {block.stable_id, block.text} }
    acceptance.lines.edited!([] of {String, String}, lines)
    raise "the line has no record" unless acceptance.lines.yours?(lines[0][0], TODAY_LINE)
  end

  private def self.guidance(db : Burl::Database) : Burl::Guidance
    Burl::Guidance.new(db.db, writer: Burl::Attribution::Writer.new("burl-mcp on test", "mcp", "test"))
  end

  private def self.id_of(notes : Burl::Notes, title : String) : Int64
    notes.all.find! { |note| note.title == title }.id
  end

  # The file and the pinned values, as text a log can carry.
  def self.print(io : IO) : Nil
    path = File.tempname("accepts", ".burl")
    make(path)
    packed = IO::Memory.new
    Compress::Gzip::Writer.open(packed, level: Compress::Deflate::BEST_COMPRESSION, &.write(File.read(path).to_slice))
    io.puts "FORMAT #{Burl::Migrate::CURRENT_VERSION}, #{File.size(path)} bytes, #{packed.size} packed"
    io.puts "SHA256 #{Digest::SHA256.hexdigest(File.read(path))}"
    Base64.strict_encode(packed.to_slice).each_char.each_slice(400) { |part| io.puts "FILE #{part.join}" }
    Burl::AcceptSignature::Kind.each { |kind| io.puts "PIN statement #{kind.word} #{statement(kind).hexstring}" }
    io.puts "PIN signature #{A.pair.sign(statement(Burl::AcceptSignature::Kind::Guidance)).hexstring}"
    io.puts "PIN fingerprint #{A.pair.fingerprint}"
    io.puts "PIN guidance #{guidance_hash}"
    io.puts "PIN removed #{Burl::GuidanceWrites::REMOVED}"
    pins = File.tempname("accepts", ".burl")
    db = Burl::Database.create(pins)
    on(A) do
      fingerprints(db).each { |name, (hash, reach)| io.puts "PIN recipe #{name} | #{hash} | #{reach}" }
      io.puts "PIN line #{line_digest(db)}"
    end
    db.close
    {path, pins}.each { |file| File.delete?(file) }
  end
end

require "./spec_helper"

# Plan 2542, GUIDEBOX (Paul, REVIEW 2656): "the box shows the text the
# press accepts". `Guidance#reading` is the one place that says what a
# note's guidance box reads and how the note's guidance lines stand
# against its stored text; `Guidance#set` brings the stored text to the
# lines on a save, changed or not.

# A note "Guided" whose guidance is two lines, with the stored text made.
private def with_reading(lines : Array(String) = ["Lanes never push.", "Ask first."], &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    guidance = Burl::Guidance.new(db.db)
    guided = notes.create(nil, "Guided", body: "g")
    plain = notes.create(nil, "Plain", body: "p")
    guidance.set(guided.id, lines)
    db.save
    yield db, guidance, guided, plain
  end
end

# The first guidance line of `note`, rewritten with no rehash: the lines
# and the stored text now differ.
private def rewrite_first_line!(db : Burl::Database, note : Burl::Note, text : String) : Nil
  db.db.exec(<<-SQL, text, note.id, note.id)
    UPDATE guidance_blocks SET text = ?
     WHERE note_id = ? AND ordinal = (SELECT MIN(ordinal) FROM guidance_blocks WHERE note_id = ?)
    SQL
end

describe "Burl::Guidance#reading (plan 2542, REVIEW 2656)" do
  it "reads the lines when they are the stored text" do
    with_reading do |_, guidance, guided|
      reading = guidance.reading(guided.id)
      reading.lines.should eq(["Lanes never push.", "Ask first."])
      reading.standing.should eq(Burl::Guidance::Standing::Same)
      reading.standing.agrees?.should be_true
      guidance.accepted_lines(guided.id).should eq(["Lanes never push.", "Ask first."])
    end
  end

  it "agrees for a text with a blank line inside it" do
    with_reading(["First rule.", "", "Second rule."]) do |_, guidance, guided|
      guidance.reading(guided.id).standing.should eq(Burl::Guidance::Standing::Same)
      guidance.reading(guided.id).lines.should eq(["First rule.", "", "Second rule."])
    end
  end

  it "reads nothing for a note with no guidance" do
    with_reading do |_, guidance, _, plain|
      reading = guidance.reading(plain.id)
      reading.lines.should be_empty
      reading.standing.should eq(Burl::Guidance::Standing::None)
      reading.standing.agrees?.should be_true
      guidance.accepted_lines(plain.id).should be_nil
    end
  end

  it "reads the stored text when a line differs from it" do
    with_reading do |db, guidance, guided|
      rewrite_first_line!(db, guided, "Push freely.")
      # Setup control: the lines say one thing and the cascade's text another.
      guidance.of(guided.id).map(&.text).should eq(["Push freely.", "Ask first."])
      guidance.accept!(guided.id)
      guidance.cascade(guided.id).text.should eq("Lanes never push.\nAsk first.")

      reading = guidance.reading(guided.id)
      reading.lines.should eq(["Lanes never push.", "Ask first."])
      reading.standing.should eq(Burl::Guidance::Standing::LinesDiffer)
      reading.standing.agrees?.should be_false
    end
  end

  it "reads the stored text when the note holds no lines for it" do
    with_reading do |db, guidance, guided|
      db.db.exec("DELETE FROM guidance_blocks WHERE note_id = ?", guided.id)
      reading = guidance.reading(guided.id)
      reading.lines.should eq(["Lanes never push.", "Ask first."])
      reading.standing.should eq(Burl::Guidance::Standing::LinesDiffer)
    end
  end

  it "reads the lines, as not in force, when no stored text names them" do
    with_reading do |db, guidance, _, plain|
      db.db.exec(<<-SQL, plain.id)
        INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id) VALUES (?, 'V', 'Push freely.', 'gr-line-1')
        SQL
      reading = guidance.reading(plain.id)
      reading.lines.should eq(["Push freely."])
      reading.standing.should eq(Burl::Guidance::Standing::NotInForce)
      reading.standing.agrees?.should be_false
      guidance.accepted_lines(plain.id).should be_nil
    end
  end
end

describe "Burl::Guidance#set and a stored text that differs (plan 2542, REVIEW 2656)" do
  it "makes the stored text the lines on a save of the same lines, and the old press no longer holds" do
    with_reading do |db, guidance, guided|
      guidance.accept!(guided.id)
      rewrite_first_line!(db, guided, "Push freely.")
      merkle = Burl::Merkle.new(db.db)
      before = merkle.hash_of(guided.id)

      guidance.set(guided.id, ["Push freely.", "Ask first."])

      guidance.accepted_lines(guided.id).should eq(["Push freely.", "Ask first."])
      guidance.reading(guided.id).standing.should eq(Burl::Guidance::Standing::Same)
      merkle.hash_of(guided.id).should_not eq(before)
      guidance.cascade(guided.id).complete?.should be_false
    end
  end

  it "makes a stored text for lines that had none" do
    with_reading do |db, guidance, _, plain|
      db.db.exec(<<-SQL, plain.id)
        INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id) VALUES (?, 'V', 'Push freely.', 'gr-line-2')
        SQL
      guidance.set(plain.id, ["Push freely."])
      guidance.accepted_lines(plain.id).should eq(["Push freely."])
      guidance.reading(plain.id).standing.should eq(Burl::Guidance::Standing::Same)
    end
  end

  it "writes nothing on a save of the same lines when they are the stored text" do
    with_reading do |db, guidance, guided, plain|
      guidance.accept!(guided.id)
      merkle = Burl::Merkle.new(db.db)
      before = {merkle.hash_of(guided.id), merkle.hash_of(plain.id)}
      writes = db.db.scalar("SELECT count(*) FROM guidance_writes").as(Int64)

      guidance.set(guided.id, ["Lanes never push.", "Ask first."])
      guidance.set(plain.id, [] of String)

      {merkle.hash_of(guided.id), merkle.hash_of(plain.id)}.should eq(before)
      db.db.scalar("SELECT count(*) FROM guidance_writes").as(Int64).should eq(writes)
      guidance.cascade(guided.id).complete?.should be_true
    end
  end
end

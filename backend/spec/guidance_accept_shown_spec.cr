require "./spec_helper"

# REVIEW 3132: a press accepts the text that was shown. `Guidance#accept!`
# and `#accept_removal!` take what the caller showed, and write nothing
# when the note holds something else by then. Helpers are prefixed `gas_`,
# since every backend spec shares one binary.

private def with_gas(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    guidance = Burl::Guidance.new(db.db)
    guided = notes.create(nil, "Guided", body: "g")
    guidance.set(guided.id, ["Lanes never push.", "Ask first."])
    db.save
    yield db, guidance, guided
  end
end

private def gas_presses(db : Burl::Database) : Int64
  db.db.query_one("SELECT COUNT(*) FROM guidance_acceptance", as: Int64)
end

describe "a press names the guidance text that was shown (REVIEW 3132)" do
  it "accepts the text when the note still holds the text shown" do
    with_gas do |db, guidance, guided|
      shown = guidance.text_for(guided.id).not_nil!.hash
      guidance.accept!(guided.id, shown).should eq(shown)
      guidance.cascade(guided.id).complete?.should be_true
      gas_presses(db).should eq(1)
    end
  end

  it "writes nothing when the text changed after it was shown" do
    with_gas do |db, guidance, guided|
      shown = guidance.text_for(guided.id).not_nil!.hash
      guidance.set(guided.id, ["Lanes never push.", "Ask first.", "Push when asked."])
      # Setup control: the note holds another text now.
      guidance.text_for(guided.id).not_nil!.hash.should_not eq(shown)
      guidance.accept!(guided.id, shown).should be_nil
      gas_presses(db).should eq(0)
      guidance.cascade(guided.id).complete?.should be_false
    end
  end

  it "leaves an earlier press as it was when the text changed after it was shown" do
    with_gas do |db, guidance, guided|
      first = guidance.accept!(guided.id).not_nil!
      guidance.set(guided.id, ["Lanes may push."])
      shown = guidance.text_for(guided.id).not_nil!.hash
      guidance.set(guided.id, ["Lanes may push.", "Always."])
      guidance.accept!(guided.id, shown).should be_nil
      gas_presses(db).should eq(1)
      guidance.accepted?(guided.stable_id, first).should be_true
      guidance.cascade(guided.id).complete?.should be_false
    end
  end

  it "accepts whatever the note holds when no shown text is named, as the terminal's own check does before it" do
    with_gas do |_db, guidance, guided|
      guidance.accept!(guided.id).should eq(guidance.text_for(guided.id).not_nil!.hash)
    end
  end
end

describe "a press names the removal that was shown (REVIEW 3132)" do
  it "accepts the removal when it is still the one shown" do
    with_gas do |_db, guidance, guided|
      guidance.accept!(guided.id)
      guidance.set(guided.id, [] of String)
      shown = guidance.removal_mark(guided.stable_id).not_nil!
      guidance.accept_removal!(guided.id, shown).should be_true
      guidance.removed(guided.id).should be_nil
    end
  end

  it "writes nothing when another removal waits than the one shown" do
    with_gas do |db, guidance, guided|
      guidance.accept!(guided.id)
      guidance.set(guided.id, [] of String)
      shown = guidance.removal_mark(guided.stable_id).not_nil!
      # A text pressed and removed again after the removal was shown.
      guidance.set(guided.id, ["Lanes may push."])
      guidance.accept!(guided.id)
      guidance.set(guided.id, [] of String)
      later = guidance.removal_mark(guided.stable_id).not_nil!
      # Setup control: it is another removal.
      later.should_not eq(shown)
      before = db.db.query_one("SELECT hex(guidance_hash) FROM guidance_acceptance", as: String)
      guidance.accept_removal!(guided.id, shown).should be_false
      db.db.query_one("SELECT hex(guidance_hash) FROM guidance_acceptance", as: String).should eq(before)
      guidance.removed(guided.id).should_not be_nil
    end
  end
end

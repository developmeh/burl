require "./spec_helper"
require "../src/burl_ui/*"

# Plan 2542, WORDS: the line under a person's two levels says what Allow
# (or Add) records at the level chosen. Verified records that the key is
# theirs; only Trusted says you trust them. Once both sides allow, the line
# says only that, since this side does not know the other side's level.
describe "What a person card says it records (plan 2542, WORDS)" do
  it "says Verified records that the key is theirs, on the cards" do
    Burl::UI::TrustWords.record_line("verified", "pauls-mbp", "dana-mbp", "work.burl", allow: true).should eq(
      "Allow records, signed with pauls-mbp's key, that this key is dana-mbp's in work.burl.")
  end

  it "keeps Trusted's words on the cards" do
    Burl::UI::TrustWords.record_line("trusted", "pauls-mbp", "dana-mbp", "work.burl", allow: true).should eq(
      "Allow records, signed with pauls-mbp's key, that you trust dana-mbp in work.burl.")
  end

  it "says the same in Add a person's key, with its own start and end" do
    Burl::UI::TrustWords.record_line("verified", "pauls-mbp", "sam-xps", "work.burl", allow: false).should eq(
      "Records, signed with pauls-mbp's key, that this key is sam-xps's in work.burl. It travels with every copy.")
    Burl::UI::TrustWords.record_line("trusted", "pauls-mbp", "sam-xps", "work.burl", allow: false).should eq(
      "Records, signed with pauls-mbp's key, that you trust sam-xps in work.burl. It travels with every copy.")
  end

  it "says only that both allowed once they have" do
    Burl::UI::TrustWords.both_allowed("dana-mbp").should eq("You and dana-mbp both allowed.")
  end
end

# Each card's own line, as its draw path takes it, at the level that card
# holds: Add a person's key (T2), the request card (P2) and the typer's
# card (P4). Helpers prefixed `twd_`: every UI spec compiles into one binary.
class Burl::UI::App
  def twd_levels!(level : String) : Nil
    @trust_level = level
    @person_card_level = level
    @person_level = level
  end

  def twd_lines(signer : String, name : String) : {String, String, String}
    {trust_add_record_line(signer, name), person_card_record_line(signer, name), person_typer_record_line(signer, name)}
  end
end

private def with_twd_app(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Welcome", body: "Start here.")
    db.save
    yield Burl::UI::App.new(notes, db), File.basename(db.path)
  end
end

describe "Each person card's line at its own level (plan 2542, WORDS)" do
  it "draws Verified's line on all three cards, which start on Verified" do
    with_twd_app do |app, file|
      app.twd_lines("pauls-mbp", "dana-mbp").should eq({
        "Records, signed with pauls-mbp's key, that this key is dana-mbp's in #{file}. It travels with every copy.",
        "Allow records, signed with pauls-mbp's key, that this key is dana-mbp's in #{file}.",
        "Allow records, signed with pauls-mbp's key, that this key is dana-mbp's in #{file}.",
      })
    end
  end

  it "draws Trusted's line on all three cards once Trusted is chosen" do
    with_twd_app do |app, file|
      app.twd_levels!("trusted")
      app.twd_lines("pauls-mbp", "dana-mbp").should eq({
        "Records, signed with pauls-mbp's key, that you trust dana-mbp in #{file}. It travels with every copy.",
        "Allow records, signed with pauls-mbp's key, that you trust dana-mbp in #{file}.",
        "Allow records, signed with pauls-mbp's key, that you trust dana-mbp in #{file}.",
      })
    end
  end
end

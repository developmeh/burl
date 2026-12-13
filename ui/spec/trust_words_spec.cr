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

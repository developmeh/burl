require "./spec_helper"
require "../src/burl/identity_trust_changes"

# REVIEW 3080: one change's words fitted to a width. The name gives way
# first, then the computer's name; then the words after the change go,
# then the computer, then the name. The key part, when the words have one,
# and what changed are always there. Widths here are counted in characters.

private def tcf_change(name : String, quoted : Bool, before : String?, after : String?, by : String? = "galaxy-s24",
                       agent : Bool = false, ended : String? = nil) : Burl::Identity::TrustChanges::Change
  Burl::Identity::TrustChanges::Change.new(name, "wn3N...HHg", quoted, agent, before, after, by, ended)
end

private def tcf_fit(change, room : Int32, lead = "Trust changed since you last looked: ", tail = ". See Identity.",
                    row = false) : String
  change.fitted(room, lead, tail, row: row, &.size)
end

describe "Burl::Identity::TrustChanges::Change#fitted" do
  it "is the whole words when they fit, in the footer's form and in a row's" do
    dana = tcf_change("Dana", true, nil, "trusted")
    tcf_fit(dana, 200).should eq(%(Trust changed since you last looked: "Dana" wn3N...HHg trusted by galaxy-s24. See Identity.))
    tcf_fit(dana, 200, "Trust: ", "").should eq("Trust: #{dana.sync_text}")
    tcf_fit(dana, 200, "", "", row: true).should eq(dana.row_text)
    sam = tcf_change("Sam", false, "verified", "trusted")
    tcf_fit(sam, 200, "", "").should eq(sam.sync_text)
    bot = tcf_change("lane-a", false, nil, "guidance", "studio-mac", agent: true)
    tcf_fit(bot, 200, "", "").should eq(bot.sync_text)
    cy = tcf_change("Cy", false, "trusted", nil, nil, ended: "studio-mac's")
    tcf_fit(cy, 200, "", "", row: true).should eq(cy.row_text)
  end

  it "is the row's and the sync line's own words when they fit, whoever's key ended" do
    ["their", "its", "this computer's", "studio-mac's"].each do |whose|
      [false, true].each do |agent|
        gone = tcf_change("Cy", false, agent ? "guidance" : "trusted", nil, nil, agent: agent, ended: whose)
        tcf_fit(gone, 200, "", "", row: true).should eq(gone.row_text)
        tcf_fit(gone, 200, "", "").should eq(gone.sync_text)
      end
    end
    own = tcf_change("C" * 300, false, "trusted", nil, nil, ended: "their")
    tcf_fit(own, 44, "", "", row: true).should eq("#{"C" * 5}.. wn3N...HHg: removed, their key ended")
    here = tcf_change("C" * 300, false, "trusted", nil, nil, ended: "this computer's")
    tcf_fit(here, 54, "", "", row: true).should eq("#{"C" * 5}.. wn3N...HHg: removed, this computer's key ended")
    tcf_fit(here, 30, "", "", row: true).should eq("C.. wn3N...HHg: removed")
  end

  it "shortens a long name first seen and keeps the key part, the level and the computer" do
    long = tcf_change("D" * 300, true, nil, "trusted")
    fitted = tcf_fit(long, 100)
    fitted.size.should be <= 100
    fitted.should eq(%(Trust changed since you last looked: "#{"D" * 11}.." wn3N...HHg trusted by galaxy-s24. See Identity.))
  end

  it "shortens the computer's name after the name, and keeps the key part and the level" do
    long = tcf_change("D" * 300, true, nil, "trusted", "g" * 300)
    fitted = tcf_fit(long, 90)
    fitted.size.should be <= 90
    fitted.should start_with(%(Trust changed since you last looked: "D.." wn3N...HHg trusted by ggg))
    fitted.should end_with("gg... See Identity.")
    row = tcf_fit(long, 60, "", "", row: true)
    row.size.should be <= 60
    row.should start_with(%("D.." wn3N...HHg: trusted by ggg))
  end

  it "keeps the level of a person already known with a very long name" do
    sam = tcf_change("S" * 300, false, "verified", "trusted")
    fitted = tcf_fit(sam, 90)
    fitted.size.should be <= 90
    fitted.should contain("raised to trusted by galaxy-s24. See Identity.")
    fitted.should start_with("Trust changed since you last looked: SSS")
  end

  it "drops the words after the change, then the computer, then the name, and the level last" do
    long = tcf_change("D" * 300, true, nil, "trusted", "g" * 300)
    lead = "Trust changed since you last looked: "
    tcf_fit(long, 75).should eq(%(#{lead}"D.." wn3N...HHg trusted by g..))
    tcf_fit(long, 65).should eq(%(#{lead}"D.." wn3N...HHg trusted))
    tcf_fit(long, 59).should eq("#{lead}wn3N...HHg trusted")
    # Narrower than that the caller cuts the end; the words are never empty.
    tcf_fit(long, 10).should eq("#{lead}wn3N...HHg trusted")
    sam = tcf_change("S" * 300, false, "verified", "trusted", "g" * 300)
    tcf_fit(sam, 10, "", "").should eq("raised to trusted")
  end

  it "keeps what changed for a removed person whose computer's key ended" do
    cy = tcf_change("C" * 300, false, "trusted", nil, nil, ended: "#{"s" * 300}'s")
    row = tcf_fit(cy, 60, "", "", row: true)
    row.size.should be <= 60
    row.should start_with("C.. wn3N...HHg: removed, sss")
    row.should end_with("s..'s key ended")
  end

  it "shortens an agent's name and keeps that it is an agent and what changed" do
    bot = tcf_change("l" * 300, false, nil, "guidance", "studio-mac", agent: true)
    fitted = tcf_fit(bot, 60, "", "")
    fitted.size.should be <= 60
    fitted.should end_with(".. (agent): its guidance counts, by studio-mac")
  end

  it "holds the sync line's notes in front of the trust words" do
    sam = tcf_change("S" * 300, false, "verified", "trusted")
    lead = "Synced with galaxy-s24 at 14:32: 3 changes came in, 2 sent. Trust: "
    fitted = tcf_fit(sam, 120, lead, ".")
    fitted.size.should be <= 120
    fitted.should start_with("#{lead}SSS")
    fitted.should end_with(".. raised to trusted by galaxy-s24.")
  end
end

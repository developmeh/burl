require "./spec_helper"

# A bug that existed only at the *intersection* of #43 and #45 — each of
# which was correct alone, specced alone, and verified alone.
#
# #43 binds a stable id into every note that was already writing
# `[[that title]]`, which rewrites **other notes'** bodies. #45 hashes a
# note on every mutation, from that note's own mutation method. Neither is
# wrong. Together, the referring notes' hashes described bodies those
# notes no longer had, because `#bind_link_ids!` writes with a raw UPDATE
# and no `touch!` followed it.
#
# It is exactly the failure mode ADR-0016 part 5 chose hashes to avoid —
# "a counter fails silently when one write path forgets to bump it" — and
# it arrived anyway, through a write path that did not exist when either
# half was written. It is also silent: nothing compares a hash until a
# second device exists, so the first symptom would have been a sync that
# claimed every referring note had changed.
describe "the Merkle tree and #43's id binding" do
  it "rehashes the referring notes that creating a target rewrote" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      referrer = notes.create(nil, "Referrer", body: "see [[Ideas]] here")
      notes.merkle.consistent?.should be_true

      # Creating `Ideas` is what binds its id into Referrer's body.
      notes.create(nil, "Ideas")

      notes.find(referrer.id).not_nil!.body.should contain("::")
      notes.merkle.consistent?.should be_true
    end
  end

  it "rehashes the referring notes that a rename rewrote" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      target = notes.create(nil, "Target")
      notes.create(nil, "Referrer", body: "points at [[Target]]")
      notes.merkle.consistent?.should be_true

      notes.rename(target.id, "Renamed")
      notes.merkle.consistent?.should be_true
    end
  end
end

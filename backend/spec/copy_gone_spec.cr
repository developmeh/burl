require "./spec_helper"

# Plan 280 backlog, "a published-copy record can outlive the root it names"
# (measured 2026-12-08: both the preview and the drain refused, in internal
# words, "the fork pin fork:<id> is missing here"). Paul, REVIEW 2404:
# "This copy can't come home: the version it started from is gone." Helpers
# are prefixed `cgo_`, since every backend spec shares one binary.

private CGO_SENTENCE = "This copy can't come home: the version it started from is gone."

# Home publishes a copy, both edit Alpha, and every root naming the copy's
# fork root is then dropped and the store compacted, so the record names a
# root home no longer holds.
private def cgo_orphaned(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one")
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        Burl::Notes.new(copy.db).set_body(alpha.id, "one\nthe copy's line")
      ensure
        copy.save
        copy.close
      end
      notes.set_body(alpha.id, "one, edited at home")
      home.save
      home.db.exec "DELETE FROM merkle_roots WHERE hash = (SELECT fork_root FROM published_copies)"
      home.compact!
      home.db.scalar("SELECT count(*) FROM published_copies").should eq(1) # the fixture fired: the record stayed
      yield home, copy_path, alpha.id
    end
  end
end

describe "a copy whose starting version is gone (plan 280; Paul, REVIEW 2404)" do
  it "is refused by the preview in Paul's words" do
    cgo_orphaned do |home, copy_path, _|
      expect_raises(Burl::Import::Refused, CGO_SENTENCE) { home.import_report(copy_path) }
    end
  end

  it "is refused by the drain in Paul's words, and home is left as it was" do
    cgo_orphaned do |home, copy_path, alpha|
      before = home.merkle.root_hash
      expect_raises(Burl::Import::Refused, CGO_SENTENCE) { home.import_from!(copy_path) }
      home.merkle.root_hash.should eq(before)
      Burl::Notes.new(home.db).find(alpha).not_nil!.body.should eq("one, edited at home")
    end
  end
end

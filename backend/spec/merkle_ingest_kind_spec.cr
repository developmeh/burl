require "./spec_helper"

# `Merkle#ingest!` refuses a received object whose declared kind its
# body's tag does not belong to (burl-syncdiff2's H2, 2026-11-28). The
# hash covers the body, and so the tag, but not the kind, which used to be
# stored as the sender named it. Helpers are prefixed `mik_`, since every
# backend spec shares one binary.

private MIK_KINDS = %w[note root block settings guidance annotations annotation]

# A body for each tag a current object of `kind` may open with. ingest!
# hashes a body and does not parse it, so the tag and one more field are
# enough.
private def mik_bodies(kind : String) : Array(String)
  Burl::Merkle.tag_prefixes(kind).map { |prefix| "#{prefix}4:mik_," }
end

describe "Burl::Merkle#ingest!'s kind check" do
  # Predicted: every tag of every kind is accepted under its own kind and
  # stored under it.
  it "stores an object under its declared kind when the body's tag is that kind's" do
    with_test_db do |db|
      MIK_KINDS.each do |kind|
        # The fixture fired: every kind has at least one tag.
        mik_bodies(kind).should_not be_empty
        mik_bodies(kind).each do |body|
          blob = Burl::Merkle::Blob.of(kind, body, [] of String)
          db.merkle.ingest!(blob.hash, kind, body, [] of String).should be_true
          db.merkle.object_kind(blob.hash).should eq(kind)
        end
      end
    end
  end

  # Predicted: every pairing of a body with another kind's declaration is
  # refused, and the store holds nothing new. A block body declared as a
  # note is the first of them.
  it "refuses an object whose declared kind its body's tag is not, for every pair of kinds" do
    with_test_db do |db|
      objects = db.db.scalar("SELECT count(*) FROM objects").as(Int64)
      pairs = 0
      MIK_KINDS.each do |declared|
        MIK_KINDS.each do |actual|
          next if declared == actual
          mik_bodies(actual).each do |body|
            next if Burl::Merkle.tag_prefixes(declared).any? { |prefix| body.starts_with?(prefix) }
            blob = Burl::Merkle::Blob.of(declared, body, [] of String)
            refusal = expect_raises(Burl::Merkle::Error) do
              db.merkle.ingest!(blob.hash, declared, body, [] of String)
            end
            refusal.message.not_nil!.should contain("declared #{declared}")
            pairs += 1
          end
        end
      end
      # The fixture fired: every kind against every other, each tag once.
      pairs.should be >= MIK_KINDS.size * (MIK_KINDS.size - 1)
      db.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(objects)
    end
  end
end

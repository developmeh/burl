require "spec"
require "../src/burl/discovery/listing"

# The listing is what the Serve panel draws (plan 411 D1-1, D1a Revision 1).
# These pin the parts a golden reads: the suffix, quiet rows, and that the
# fake hands back what it was given.
describe Burl::Discovery::Listing do
  it "takes the suffix from the four characters after SHA256:" do
    fp = "SHA256:c7E0" + "A" * 39
    Burl::Discovery::Listing.suffix(fp).should eq("c7E0")
    Burl::Discovery::Listing.suffix(nil).should be_nil
  end

  it "marks a row not answering after two misses, and not after one" do
    row = ->(misses : Int32) do
      Burl::Discovery::Listing::Row.new(
        name: "notes on nixos", host: "nixos", address: "10.0.0.2", port: 7373_u16,
        sources: Burl::Discovery::Listing::Sources::Lan, misses: misses)
    end
    row.call(1).answering?.should be_true
    row.call(2).answering?.should be_false
  end

  it "fills Pull with the row's address and port, not its hostname" do
    Burl::Discovery::Listing::Row.new(
      name: "notes", host: "nixos", address: "10.0.0.2", port: 7374_u16,
      sources: Burl::Discovery::Listing::Sources::Recent).base_url.should eq("http://10.0.0.2:7374")
  end

  it "keeps the moments it was given, so relative times are reproducible" do
    taken = Time.utc(2026, 10, 16, 12, 0, 0)
    snapshot = Burl::Discovery::Listing::Snapshot.new(
      Burl::Discovery::Listing::State::Nothing, looked_at: taken - 3.seconds, taken_at: taken)
    snapshot.taken_at.should eq(taken)
    snapshot.looked_at.should eq(taken - 3.seconds)
    Burl::Discovery::Listing::Snapshot.new(Burl::Discovery::Listing::State::Looking, taken_at: Time.utc).looked_at.should be_nil
  end

  it "carries both tags on one row found both ways" do
    both = Burl::Discovery::Listing::Sources::Lan | Burl::Discovery::Listing::Sources::Recent
    both.lan?.should be_true
    both.recent?.should be_true
  end
end

describe Burl::Discovery::FakeListing do
  it "returns the snapshot it holds and counts the looks it was asked for" do
    snapshot = Burl::Discovery::Listing::Snapshot.new(
      Burl::Discovery::Listing::State::Filtered, recent_tried: 2, taken_at: Time.utc(2026, 10, 16))
    fake = Burl::Discovery::FakeListing.new(snapshot)
    fake.snapshot.state.should eq(Burl::Discovery::Listing::State::Filtered)
    fake.snapshot.recent_tried.should eq(2)
    fake.snapshot.looking?.should be_false
    fake.look_again
    fake.looks.should eq(1)
    fake.close
    fake.closed?.should be_true
  end
end

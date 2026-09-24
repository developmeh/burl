require "./spec_helper"

# What is deliberately NOT asserted here, with the reason, because an
# assertion that cannot fail should not be written:
#
#   - that an `Attributes` cannot hold a value outside `AttributeValue`.
#     There is no mutation that makes that red: the type restriction is
#     the compiler's, so the "failure" is a build error rather than a
#     failing example, and an example asserting it would pass on every
#     tree that compiles at all.
describe Burl::OTel::Attributes do
  it "keeps keys in insertion order" do
    attributes = Burl::OTel::Attributes.new
    attributes["z"] = "1"
    attributes["a"] = "2"
    attributes["m"] = "3"

    attributes.keys.should eq(["z", "a", "m"])
  end

  it "keeps a re-assigned key in its original position" do
    # The ordering a trace viewer shows must not depend on which values
    # happened to be written twice.
    attributes = Burl::OTel::Attributes.new
    attributes["z"] = "1"
    attributes["a"] = "2"
    attributes["z"] = "3"

    attributes.keys.should eq(["z", "a"])
    attributes["z"].should eq("3")
    attributes.size.should eq(2)
  end

  it "widens any integer to Int64, which is OTLP's only integer" do
    attributes = Burl::OTel::Attributes.new
    attributes["small"] = 7_i8
    attributes["plain"] = 512

    attributes["small"].should be_a(Int64)
    attributes["plain"].should be_a(Int64)
    attributes["plain"].should eq(512)
  end

  it "widens any float to Float64, which is OTLP's only double" do
    attributes = Burl::OTel::Attributes.new
    attributes["ratio"] = 0.5_f32

    attributes["ratio"].should be_a(Float64)
  end

  it "holds an array of values" do
    attributes = Burl::OTel::Attributes.new
    attributes["kinds"] = ["a", "b"] of Burl::OTel::AttributeValue

    attributes["kinds"].should eq(["a", "b"])
  end

  it "merges another list over itself, later writes winning" do
    base = Burl::OTel::Attributes.new
    base["service.name"] = "burl-ui"
    base["keep"] = "me"

    over = Burl::OTel::Attributes.new
    over["service.name"] = "from-env"

    base.merge!(over)

    base["service.name"].should eq("from-env")
    base["keep"].should eq("me")
    base.keys.should eq(["service.name", "keep"])
  end

  describe ".discard" do
    it "throws writes away and stays empty" do
      # The point is that a call site inside a disabled tracer's block
      # can write attributes for the life of the process without the
      # list growing.
      discard = Burl::OTel::Attributes.discard
      100.times { |i| discard["burl.iteration"] = i }
      discard["kept"] = "no"

      discard.size.should eq(0)
      discard.empty?.should be_true
      discard["kept"]?.should be_nil
    end

    it "is one instance, because a second would be an allocation on the free path" do
      Burl::OTel::Attributes.discard.should be(Burl::OTel::Attributes.discard)
    end

    it "ignores a merge as well as a write" do
      # `#merge!` funnels through the same `#store`, and this is the
      # example that keeps it that way -- a second write path added
      # later would leak straight past the discard.
      over = Burl::OTel::Attributes.new
      over["a"] = "b"

      Burl::OTel::Attributes.discard.merge!(over)

      Burl::OTel::Attributes.discard.size.should eq(0)
    end
  end
end

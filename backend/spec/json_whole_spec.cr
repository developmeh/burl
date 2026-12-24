require "./spec_helper"

private def jw_of(text : String, **options) : Int32?
  Burl::JsonWhole.of(JSON.parse(text), **options)
end

describe Burl::JsonWhole do
  it "gives a whole number in the range, and nil for every other value" do
    jw_of("0").should eq(0)
    jw_of("1000000000").should eq(1_000_000_000)
    ["1000000001", "2147483648", "9999999999", "-1", "-9999999999", "1.5", %("7"), "null", "true", "[7]"].each do |text|
      jw_of(text).should be_nil
    end
    Burl::JsonWhole.of(nil).should be_nil
  end

  it "takes a range of the caller's" do
    jw_of("-3", within: Int32::MIN..Int32::MAX).should eq(-3)
    jw_of("2147483647", within: Int32::MIN..Int32::MAX).should eq(Int32::MAX)
    jw_of("2147483648", within: Int32::MIN..Int32::MAX).should be_nil
    jw_of("8", within: 0..7).should be_nil
  end
end

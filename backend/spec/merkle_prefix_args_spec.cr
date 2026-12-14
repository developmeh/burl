require "./spec_helper"

describe "Burl::Merkle.prefix_args" do
  it "binds each prefix's length in bytes and then the prefix, in order" do
    Burl::Merkle.prefix_args(["ab", "é"]).should eq([2_i64, "ab", 2_i64, "é"] of DB::Any)
  end

  it "matches PREFIX_TEST's two placeholders per prefix" do
    prefixes = ["a", "b", "c"]
    clause = "(#{Array.new(prefixes.size, Burl::Merkle::PREFIX_TEST).join(" OR ")})"
    clause.count('?').should eq(Burl::Merkle.prefix_args(prefixes).size)
  end
end

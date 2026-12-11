require "./spec_helper"

describe Muta::Aspect::Classifier do
  it "tags coarse-property matchers LOOSE" do
    Muta::Aspect::Classifier.classify("Spec::BeNilExpectation").should eq("LOOSE")
    Muta::Aspect::Classifier.classify("Spec::BeAExpectation(Account)").should eq("LOOSE")
    Muta::Aspect::Classifier.classify("Spec::BeTruthyExpectation").should eq("LOOSE")
  end

  it "tags structural-but-unpinned matchers PARTIAL" do
    Muta::Aspect::Classifier.classify("Spec::ContainExpectation(String)").should eq("PARTIAL")
    Muta::Aspect::Classifier.classify("Spec::Be(Int32)").should eq("PARTIAL") # order comparison
  end

  it "tags value/identity matchers TIGHT" do
    Muta::Aspect::Classifier.classify("Spec::EqualExpectation(Int32)").should eq("TIGHT")
    Muta::Aspect::Classifier.classify("Spec::CloseExpectation(Float64, Float64)").should eq("TIGHT")
  end

  it "does NOT confuse Be (order) with BeExpectation (identity, same?)" do
    # exact-base match, unlike a prefix match: BeExpectation is TIGHT.
    Muta::Aspect::Classifier.classify("Spec::BeExpectation(String)").should eq("TIGHT")
  end

  it "falls through to TIGHT for an unlisted / custom matcher" do
    Muta::Aspect::Classifier.classify("MyApp::CustomExpectation").should eq("TIGHT")
  end
end

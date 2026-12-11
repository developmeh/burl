require "./spec_helper"

# A "rich" value: we really wanted to pin its fields, but the test only
# checks that it exists. That is the weak-test smell the aspect surfaces.
record Account, id : Int32, balance : Int32, owner : String

def make_account
  Account.new(id: 7, balance: 100, owner: "ada")
end

describe "muta assert-aspect demo" do
  it "TIGHT: pins the value with eq" do
    (40 + 2).should eq(42)
  end

  it "LOOSE: should_not be_nil on a rich value (a strong check was wanted)" do
    make_account.should_not be_nil
  end

  it "LOOSE: be_a only checks the type, not the contents" do
    make_account.should be_a(Account)
  end

  it "LOOSE: be_truthy admits every non-false, non-nil value" do
    make_account.balance.should be_truthy
  end

  it "PARTIAL: contain constrains structurally but does not pin" do
    "ada lovelace".should contain("ada")
  end

  it "TIGHT-fail: an assertion that fails is attributed to (value, matcher)" do
    (40 + 1).should eq(42)
  end

  it "EXCEPTION: raises before any assertion runs" do
    raise "boom -- nothing was asserted here"
  end
end

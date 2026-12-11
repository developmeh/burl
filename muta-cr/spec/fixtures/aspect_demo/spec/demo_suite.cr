require "../../../../src/muta/aspect"

# A "rich" value: the test only checks it EXISTS, not its fields -- the
# weak-matcher smell the aspect enumerates (never judges).
record Account, id : Int32, balance : Int32, owner : String

def make_account
  Account.new(id: 7, balance: 100, owner: "ada")
end

describe "muta assert-aspect demo" do
  it "TIGHT: pins the value with eq" do
    (40 + 2).should eq(42)
  end

  it "LOOSE: should_not be_nil on a rich value" do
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
end

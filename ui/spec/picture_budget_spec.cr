require "./spec_helper"
require "../src/burl_ui/picture_budget"

# Plan 1857 S1d step 7: which picture textures to let go of.
describe Burl::UI::PictureBudget do
  mib = 1024_i64 * 1024

  it "is 64 MiB by default" do
    Burl::UI::PictureBudget.new.budget.should eq(64 * mib)
  end

  it "releases nothing while the textures held are within the budget, on screen or not" do
    budget = Burl::UI::PictureBudget.new(64 * mib)
    budget.use("a", 16 * mib)
    budget.use("b", 16 * mib)
    budget.use("c", 32 * mib)
    budget.release(Set(String).new).should be_empty
    budget.total.should eq(64 * mib)
  end

  it "releases the least recently used off-screen textures until within the budget" do
    budget = Burl::UI::PictureBudget.new(40 * mib)
    budget.use("old", 16 * mib)
    budget.use("older-use-renewed", 16 * mib)
    budget.use("mid", 16 * mib)
    budget.use("older-use-renewed", 16 * mib) # drawn again: now the newest
    # 48 MiB held, 8 over: releasing the oldest, "old", is enough.
    budget.release(Set(String).new).should eq(["old"])
    budget.held?("old").should be_false
    budget.held?("mid").should be_true
    budget.held?("older-use-renewed").should be_true
  end

  it "never releases a texture a sticker on screen uses, even over the budget" do
    budget = Burl::UI::PictureBudget.new(16 * mib)
    budget.use("shown", 16 * mib)
    budget.use("gone", 16 * mib)
    budget.use("shown-too", 16 * mib)
    budget.release(Set{"shown", "shown-too"}).should eq(["gone"])
    budget.total.should eq(32 * mib) # still over, and that is right
    budget.release(Set{"shown", "shown-too"}).should be_empty
  end

  it "keeps releasing past the oldest when one release is not enough" do
    budget = Burl::UI::PictureBudget.new(10 * mib)
    budget.use("a", 8 * mib)
    budget.use("b", 8 * mib)
    budget.use("c", 8 * mib)
    budget.release(Set{"c"}).should eq(["a", "b"])
  end

  # Exactly at the budget is within it, so a release that lands there is
  # the last one: the next picture scrolled back to is still loaded.
  it "stops releasing once the total is exactly the budget" do
    budget = Burl::UI::PictureBudget.new(32 * mib)
    budget.use("a", 16 * mib)
    budget.use("b", 16 * mib)
    budget.use("c", 16 * mib)
    budget.release(Set(String).new).should eq(["a"])
    budget.total.should eq(32 * mib)
  end

  it "releases everything on a file change" do
    budget = Burl::UI::PictureBudget.new
    budget.use("a", mib)
    budget.use("b", mib)
    budget.release_all.sort.should eq(["a", "b"])
    budget.total.should eq(0)
  end
end

require "./spec_helper"

# #569. `Burl::Runtime` is what the cooperative-safety comments in this
# tree cite now that `-Dpreview_mt` is no longer the reason (Crystal 1.21).
describe Burl::Runtime do
  it "passes in this process, whose default execution context has one scheduler" do
    Burl::Runtime.assert_default_context_has_one_scheduler!
  end

  it "refuses a default context with more than one scheduler (positive control)" do
    expect_raises(Burl::Runtime::NotSingleScheduler, /capacity 4, not 1/) do
      Burl::Runtime.check_default_capacity!(4)
    end
  end

  it "accepts exactly one" do
    Burl::Runtime.check_default_capacity!(1)
  end
end

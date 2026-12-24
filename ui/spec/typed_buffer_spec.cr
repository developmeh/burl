require "./spec_helper"

# Plan 430, slice OWNRECIPE: whether every change to a buffer since it was
# loaded was a person's own.
describe Burl::UI::TypedBuffer do
  it "holds while each change is made as typed" do
    text = ""
    typed = Burl::UI::TypedBuffer.new
    typed.loaded(text)
    typed.typed(-> { text }) { text = "a" }
    typed.typed(-> { text }) { text = "ab" }
    typed.only_typed?(text).should be_true
  end

  it "is spoiled by a change made another way, before or after one typed" do
    text = ""
    typed = Burl::UI::TypedBuffer.new
    typed.loaded(text)
    text = "theirs"
    typed.only_typed?(text).should be_false
    typed.typed(-> { text }) { text += "!" }
    typed.only_typed?(text).should be_false
    typed.loaded(text)
    typed.only_typed?(text).should be_true
  end

  it "vouches for nothing before a load" do
    Burl::UI::TypedBuffer.new.only_typed?("").should be_false
  end
end

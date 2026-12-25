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

  # An editor's undo history outlives a save, and can bring back what a
  # load or a save since left behind.
  it "counts no undo once text no person typed has been in the editor" do
    text = ""
    typed = Burl::UI::TypedBuffer.new
    typed.loaded(text, 1_u64)
    text = "theirs"
    typed.loaded(text, 1_u64)
    typed.typed(-> { text }, history: true) { text = "" }
    typed.only_typed?(text).should be_false
    # A new editor has no history.
    typed.loaded(text, 2_u64)
    typed.typed(-> { text }, history: true) { text = "a" }
    typed.only_typed?(text).should be_true
  end

  it "counts an undo of a person's own typing" do
    text = ""
    typed = Burl::UI::TypedBuffer.new
    typed.loaded(text, 1_u64)
    typed.typed(-> { text }) { text = "a" }
    typed.loaded(text, 1_u64)
    typed.typed(-> { text }, history: true) { text = "" }
    typed.only_typed?(text).should be_true
  end

  it "vouches for nothing before a load" do
    Burl::UI::TypedBuffer.new.only_typed?("").should be_false
  end
end

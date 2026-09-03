require "./spec_helper"
require "../src/burl_ui/word_list"

# The strings #252's panel draws.
#
# Four labels is a small surface to spec, and it is specced for the
# reason `find_spec.cr` gives about its own: a golden proves *some* text
# appeared where the header goes and cannot say what it said. Two of
# these four have a load-bearing shape rather than merely a wording --
# the header shares its separator with the two other panels that take
# this column, and the armed label puts its verb first so a truncation
# eats the word and not the question -- and both are exactly the kind of
# thing a later edit "tidies" without noticing.
describe Burl::UI::WordList do
  describe ".header" do
    it "reads DICTIONARY - n" do
      Burl::UI::WordList.header(7).should eq "DICTIONARY - 7"
    end

    it "says nothing special about an empty dictionary" do
      # The count is the count. The panel's *empty* case is a line in
      # the list (see `.empty_text`), not a different header -- a header
      # that changed shape would make the two states two layouts.
      Burl::UI::WordList.header(0).should eq "DICTIONARY - 0"
    end

    it "uses the same separator the other two column panels use" do
      # `Find::SEPARATOR`, referenced rather than copied, so `RESULTS -
      # 6`, `TASKS - 12` and `DICTIONARY - 7` cannot drift apart in how
      # they punctuate. Asserting the constant and not the literal is
      # what makes this a test of the sharing.
      Burl::UI::WordList.header(1).should end_with "#{Burl::UI::Find::SEPARATOR}1"
    end
  end

  describe ".armed_label" do
    it "puts the verb before the word" do
      # The whole point of the ordering: this column truncates, and
      # `forget some-very-long-w..` still says what the next Delete
      # does where the word with `forget` cut off would not.
      Burl::UI::WordList.armed_label("teh").should eq "forget teh?"
      Burl::UI::WordList.armed_label("teh").should start_with "forget "
    end

    it "asks rather than announces" do
      # An armed row is a question. A label reading `forget teh` would
      # be indistinguishable from a report that it had already happened.
      Burl::UI::WordList.armed_label("burl").should end_with "?"
    end
  end

  describe "the ASCII rule" do
    it "keeps every drawn string inside the font atlas" do
      # `Fonts.load` bakes the ASCII block plus `Fonts::CODEPOINTS`'
      # punctuation, so anything outside that list draws as a tofu box
      # (fonts_spec.cr asserts the list itself). Every other label
      # module here says so in a comment; this asserts it, because it
      # costs one example and a comment has never stopped anybody
      # pasting in a nicer arrow.
      strings = [
        Burl::UI::WordList::HINT,
        Burl::UI::WordList.header(3),
        Burl::UI::WordList.empty_text,
        Burl::UI::WordList.armed_label("word"),
      ]
      strings.each do |s|
        s.each_char { |c| c.ord.should be < 128 }
      end
    end
  end

  describe ".empty_text" do
    it "names the gesture that fills the list" do
      # This is the one screen where somebody may not know there *is* a
      # gesture: the words arrive from a right-click in the body pane,
      # which is nowhere near this column.
      Burl::UI::WordList.empty_text.should contain "right-click"
    end
  end
end

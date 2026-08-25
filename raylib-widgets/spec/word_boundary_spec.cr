require "./spec_helper"
require "../src/raylib-widgets/word_boundary"

# The rule both editors move by (#258), on its own, where an off-by-one
# is a two-line test rather than a caret in a screenshot.
describe RaylibWidgets::WordBoundary do
  describe ".left" do
    it "lands on the start of the word the caret is inside" do
      RaylibWidgets::WordBoundary.left("hello world", 8).should eq 6
    end

    it "crosses the run of spaces before it rather than stopping in it" do
      RaylibWidgets::WordBoundary.left("hello   world", 8).should eq 0
    end

    it "saturates at the start" do
      RaylibWidgets::WordBoundary.left("hello", 0).should eq 0
      RaylibWidgets::WordBoundary.left("   ", 3).should eq 0
    end

    it "treats an underscore as part of the word and a hyphen as not" do
      RaylibWidgets::WordBoundary.left("snake_case", 10).should eq 0
      RaylibWidgets::WordBoundary.left("kebab-case", 10).should eq 6
    end

    it "clamps an index past the end" do
      RaylibWidgets::WordBoundary.left("hi", 99).should eq 0
    end
  end

  describe ".right" do
    it "lands just past the end of the word the caret is inside" do
      RaylibWidgets::WordBoundary.right("hello world", 2).should eq 5
    end

    it "crosses the run of spaces after it rather than stopping in it" do
      RaylibWidgets::WordBoundary.right("hello   world", 5).should eq 13
    end

    it "saturates at the end" do
      RaylibWidgets::WordBoundary.right("hello", 5).should eq 5
      RaylibWidgets::WordBoundary.right("   ", 0).should eq 3
    end

    it "is the inverse of .left from inside a word" do
      text = "alpha beta gamma"
      forward = RaylibWidgets::WordBoundary.right(text, 7)
      RaylibWidgets::WordBoundary.left(text, forward).should eq 6
    end
  end

  describe ".word_char?" do
    it "is the rule Ctrl+D has used since #99: alphanumeric or underscore" do
      RaylibWidgets::WordBoundary.word_char?('a').should be_true
      RaylibWidgets::WordBoundary.word_char?('7').should be_true
      RaylibWidgets::WordBoundary.word_char?('_').should be_true
      RaylibWidgets::WordBoundary.word_char?('-').should be_false
      RaylibWidgets::WordBoundary.word_char?(' ').should be_false
      RaylibWidgets::WordBoundary.word_char?('.').should be_false
    end
  end
end

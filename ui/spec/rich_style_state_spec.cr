require "./spec_helper"
require "../src/burl_ui/rich_style_state"

# What the toolbar reports and what a press with no selection queues
# (#102, ADR-0020 sections 1 and 2).
#
# Every case here is a boundary. #102 names the three that matter --
# which characters a pending style covers, whether a selection's runs
# agree, and the caret at offset 0 or on a run boundary -- and says a
# golden can only report that the picture changed. So they are asserted
# here, with no window, the way `rich_text_spec.cr` next door asserts the
# offset arithmetic it guards.

# Named apart from `rich_text_spec.cr`'s `Span`: `crystal spec` compiles
# every spec file into one program, so a top-level alias is shared and a
# second definition of the same name is a compile error rather than a
# shadow.
alias StyleSpan = Burl::UI::RichText::Span
alias State = Burl::UI::RichStyleState
alias Tri = Burl::UI::RichStyleState::Tri

private def sspan(from, to, **rest)
  StyleSpan.new(from, to, **rest)
end

SS_RED  = {255_u8, 0_u8, 0_u8}
SS_BLUE = {0_u8, 0_u8, 255_u8}

describe Burl::UI::RichStyleState do
  # The gaps are the whole reason this method exists: spans are sparse,
  # so a fold that visited only the runs would answer "all bold" about a
  # selection that is half unstyled.
  describe ".runs" do
    it "covers the range exactly once, gaps included" do
      State.runs([sspan(2, 4, bold: true)], 0, 6).should eq [
        {0, 2, nil},
        {2, 4, sspan(2, 4, bold: true)},
        {4, 6, nil},
      ]
    end

    it "reports one gap for a range with no spans at all" do
      State.runs([] of StyleSpan, 0, 5).should eq [{0, 5, nil}]
    end

    it "clips runs to the range rather than reporting their full extent" do
      State.runs([sspan(0, 10, bold: true)], 3, 6).should eq [
        {3, 6, sspan(0, 10, bold: true)},
      ]
    end

    it "is empty for an empty range" do
      State.runs([sspan(0, 4, bold: true)], 3, 3).should be_empty
    end
  end

  describe ".bold" do
    it "is On when every character carries it" do
      State.bold([sspan(0, 4, bold: true)], 0, 4).should eq Tri::On
    end

    it "is Off when no character carries it" do
      State.bold([sspan(0, 4, italic: true)], 0, 4).should eq Tri::Off
    end

    # The case that makes this a Tri and not a Bool. Answering "off" here
    # would make one press wipe styling the user cannot see -- ADR-0020
    # names that as the lie the two-state button tells.
    it "is Mixed when the selection straddles a boundary" do
      State.bold([sspan(0, 2, bold: true)], 0, 4).should eq Tri::Mixed
    end

    it "is Mixed when a plain gap sits between two bold runs" do
      spans = [sspan(0, 2, bold: true), sspan(4, 6, bold: true)]
      State.bold(spans, 0, 6).should eq Tri::Mixed
    end

    # A selection lying entirely inside one run does not become Mixed
    # just because the run extends past it.
    it "is On for a selection inside a longer bold run" do
      State.bold([sspan(0, 10, bold: true)], 3, 6).should eq Tri::On
    end
  end

  describe ".italic" do
    it "answers about italic and not about bold" do
      spans = [sspan(0, 4, bold: true, italic: false)]
      State.italic(spans, 0, 4).should eq Tri::Off
      State.bold(spans, 0, 4).should eq Tri::On
    end
  end

  # One swatch's state, not "the colour of the selection": a selection
  # half red and half blue reports Mixed on both buttons rather than
  # needing a type that holds two colours.
  describe ".color" do
    it "is On when every character carries that exact colour" do
      State.color([sspan(0, 4, color: SS_RED)], 0, 4, SS_RED).should eq Tri::On
    end

    it "is Off for a different colour" do
      State.color([sspan(0, 4, color: SS_RED)], 0, 4, SS_BLUE).should eq Tri::Off
    end

    it "is Mixed on both swatches when the selection holds two colours" do
      spans = [sspan(0, 2, color: SS_RED), sspan(2, 4, color: SS_BLUE)]
      State.color(spans, 0, 4, SS_RED).should eq Tri::Mixed
      State.color(spans, 0, 4, SS_BLUE).should eq Tri::Mixed
    end
  end

  # The caret inherits from the character BEFORE it, so typing at the end
  # of a bold word continues it.
  describe ".at_caret" do
    it "takes the run the caret has just been typing in, not the one after" do
      spans = [sspan(0, 4, bold: true), sspan(4, 8, italic: true)]
      State.at_caret(spans, 4).should eq sspan(0, 4, bold: true)
    end

    it "takes the run after the caret at offset 0, where there is nothing before" do
      State.at_caret([sspan(0, 4, bold: true)], 0).should eq sspan(0, 4, bold: true)
    end

    it "is nil in plain text" do
      State.at_caret([sspan(4, 8, bold: true)], 2).should be_nil
    end

    it "is nil just past the end of the last run's text" do
      State.at_caret([sspan(0, 4, bold: true)], 9).should be_nil
    end

    # Offset 0 of an unstyled note: nothing before, nothing after.
    it "is nil at offset 0 with no spans" do
      State.at_caret([] of StyleSpan, 0).should be_nil
    end
  end

  describe Burl::UI::RichStyleState::Pending do
    it "is empty until something is queued" do
      State::Pending.new.empty?.should be_true
      State::Pending.new(bold: true).empty?.should be_false
    end

    # Pressing a lit button clears, in the no-selection case too: the
    # second press queues an explicit false rather than un-queueing to
    # nil, because the caret may be sitting inside a bold run that the
    # typed characters would otherwise inherit.
    it "toggles a queued bold to an explicit false rather than to nothing" do
      once = State::Pending.new.toggle_bold
      once.bold.should be_true
      twice = once.toggle_bold
      twice.bold.should be_false
      twice.empty?.should be_false
    end

    it "keeps the other attributes while toggling one" do
      State::Pending.new(italic: true, color: SS_RED).toggle_bold
        .should eq State::Pending.new(bold: true, italic: true, color: SS_RED)
    end

    # A swatch is not a two-state toggle: pressing red when red is queued
    # removes the colour, because "not red" has no meaning.
    it "toggles a queued colour to Clear rather than to another colour" do
      once = State::Pending.new.toggle_color(SS_RED)
      once.color.should eq SS_RED
      once.toggle_color(SS_RED).color.should eq Burl::UI::RichText::ColorOp::Clear
    end

    it "replaces one queued colour with another rather than clearing" do
      State::Pending.new.toggle_color(SS_RED).toggle_color(SS_BLUE).color.should eq SS_BLUE
    end
  end
end

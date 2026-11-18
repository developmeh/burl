require "./spec_helper"
require "../src/burl_ui/next_action"

# Plan 1501, NEXTACTION: which line Accel+] and Accel+[ go to. The App
# half (where the search starts, and the caret) is next_action_app_spec.cr.
private MARKDOWN = <<-MD
  # Title

  - [ ] first open
  - [x] done, skipped
  prose
  ## Ship it? {single}

  - [ ] Yes
  - [ ] No

  after
  - [ ] last open
  MD

describe Burl::UI::NextAction do
  describe ".lines" do
    it "lists open boxes and unanswered questions, but not a question's options" do
      # 2 first open, 5 the question; 7 and 8 are its options; 11 last open
      # (the prose at 10 ends the options list, or "last open" would be one).
      Burl::UI::NextAction.lines(MARKDOWN, "markdown").should eq [2, 5, 11]
    end

    it "drops an answered question" do
      answered = MARKDOWN.sub("- [ ] Yes", "- [x] Yes")
      Burl::UI::NextAction.lines(answered, "markdown").should eq [2, 11]
    end

    it "lists open todo.txt lines and not done ones" do
      body = "(A) call\nx 2026-11-18 done\n\nwrite it up\n"
      Burl::UI::NextAction.lines(body, "todotxt").should eq [0, 3]
    end

    it "has nothing in a format that holds no tasks, or with no format" do
      Burl::UI::NextAction.lines("- [ ] looks like one", "plain").should be_empty
      Burl::UI::NextAction.lines("- [ ] looks like one", nil).should be_empty
    end
  end

  describe ".step" do
    items = [2, 5, 10]

    it "goes to the first item after the line, never the line itself" do
      Burl::UI::NextAction.step(items, 2, true).should eq Burl::UI::NextAction::Target.new(5, false)
      Burl::UI::NextAction.step(items, 3, true).should eq Burl::UI::NextAction::Target.new(5, false)
    end

    it "finds an item on line 0 from -1" do
      Burl::UI::NextAction.step([0, 4], -1, true).should eq Burl::UI::NextAction::Target.new(0, false)
    end

    it "wraps to the first item past the last one" do
      Burl::UI::NextAction.step(items, 10, true).should eq Burl::UI::NextAction::Target.new(2, true)
    end

    it "goes back to the last item before the line, and wraps to the last past the first" do
      Burl::UI::NextAction.step(items, 10, false).should eq Burl::UI::NextAction::Target.new(5, false)
      Burl::UI::NextAction.step(items, 2, false).should eq Burl::UI::NextAction::Target.new(10, true)
    end

    it "steps to the one item there is, as a wrap" do
      Burl::UI::NextAction.step([4], 4, true).should eq Burl::UI::NextAction::Target.new(4, true)
    end

    it "is nil with no items" do
      Burl::UI::NextAction.step([] of Int32, 0, true).should be_nil
    end
  end

  describe ".message" do
    it "says none, says each wrap, and says nothing for an ordinary step" do
      Burl::UI::NextAction.message(nil, true).should eq "No open questions or tasks in this note"
      wrapped = Burl::UI::NextAction::Target.new(2, true)
      Burl::UI::NextAction.message(wrapped, true).should eq "wrapped to the first open item"
      Burl::UI::NextAction.message(wrapped, false).should eq "wrapped to the last open item"
      Burl::UI::NextAction.message(Burl::UI::NextAction::Target.new(5, false), true).should be_nil
    end
  end
end

describe "Burl::UI::NextAction items (K1, K2)" do
  it "lists each item's words beside its line" do
    Burl::UI::NextAction.items("(A) call\nx 2026-11-18 done\nwrite", "todotxt").should eq [{0, "call"}, {2, "write"}]
  end
end

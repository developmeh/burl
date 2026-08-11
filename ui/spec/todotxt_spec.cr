require "./spec_helper"
require "../src/burl_ui/todotxt"

describe Burl::UI::Todotxt do
  it "parses a plain line as an open, unprioritised, untagged task" do
    line = Burl::UI::Todotxt.parse_line("Buy milk")
    line.done.should be_false
    line.priority.should be_nil
    line.text.should eq("Buy milk")
    line.projects.should be_empty
    line.contexts.should be_empty
  end

  it "parses a done line, dropping the marker and its completion date" do
    line = Burl::UI::Todotxt.parse_line("x 2026-08-10 2026-08-01 Renew passport")
    line.done.should be_true
    line.text.should eq("Renew passport")
  end

  it "only treats a leading 'x' followed by whitespace as the done marker" do
    Burl::UI::Todotxt.parse_line("xylophone lesson").done.should be_false
    Burl::UI::Todotxt.parse_line("xylophone lesson").text.should eq("xylophone lesson")
    # A bare "x" with nothing after it is a task named "x", not a task
    # marked done with no text.
    Burl::UI::Todotxt.parse_line("x").done.should be_false
    Burl::UI::Todotxt.parse_line("x").text.should eq("x")
    # ...and "x" mid-line is just a word.
    Burl::UI::Todotxt.parse_line("Draw an x here").done.should be_false
  end

  it "parses a priority, and only an uppercase one" do
    line = Burl::UI::Todotxt.parse_line("(A) Call Mom")
    line.priority.should eq('A')
    line.text.should eq("Call Mom")

    Burl::UI::Todotxt.parse_line("(Z) Later").priority.should eq('Z')

    # Lowercase is not a priority per the format; eating it would silently
    # delete a real word from the task.
    lower = Burl::UI::Todotxt.parse_line("(a) Call Mom")
    lower.priority.should be_nil
    lower.text.should eq("(a) Call Mom")
  end

  it "strips a creation date but keeps the priority that precedes it" do
    line = Burl::UI::Todotxt.parse_line("(B) 2026-08-01 Water the plants")
    line.priority.should eq('B')
    line.done.should be_false
    line.text.should eq("Water the plants")
  end

  it "collects multiple projects and contexts, keeping them in the text" do
    line = Burl::UI::Todotxt.parse_line(
      "x 2026-08-10 (A) Email +burl release notes to @paul and @list about +docs")
    line.done.should be_true
    line.priority.should eq('A')
    line.projects.should eq(["burl", "docs"])
    line.contexts.should eq(["paul", "list"])
    # Tokens stay in place: `text` is the sentence, `projects`/`contexts`
    # are an index into it, not a partition of it.
    line.text.should eq("Email +burl release notes to @paul and @list about +docs")
  end

  it "accepts a completed line's priority before the completion date too" do
    line = Burl::UI::Todotxt.parse_line("x (A) 2026-08-10 Email release notes")
    line.done.should be_true
    line.priority.should eq('A')
    line.text.should eq("Email release notes")
  end

  it "deduplicates repeated tags, in first-appearance order" do
    line = Burl::UI::Todotxt.parse_line("Tidy +home again +home @weekend @weekend")
    line.projects.should eq(["home"])
    line.contexts.should eq(["weekend"])
  end

  it "does not mistake an infix + or @ for a tag" do
    line = Burl::UI::Todotxt.parse_line("Mail alice@example.com about C++")
    line.projects.should be_empty
    line.contexts.should be_empty
    line.text.should eq("Mail alice@example.com about C++")
  end

  it "handles empty and whitespace-only lines without raising" do
    blank = Burl::UI::Todotxt.parse_line("")
    blank.done.should be_false
    blank.priority.should be_nil
    blank.text.should eq("")
    blank.projects.should be_empty
    blank.contexts.should be_empty

    spaces = Burl::UI::Todotxt.parse_line("   \t  ")
    spaces.text.should eq("")
    spaces.done.should be_false
  end

  it "parses a whole body, dropping blank lines" do
    lines = Burl::UI::Todotxt.parse(<<-TODO)
      (A) Ship the format column +burl

      x 2026-08-10 Read the todo.txt spec @research
      TODO
    lines.size.should eq(2)
    lines[0].priority.should eq('A')
    lines[0].projects.should eq(["burl"])
    lines[1].done.should be_true
    lines[1].contexts.should eq(["research"])
  end
end

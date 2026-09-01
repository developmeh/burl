require "./spec_helper"

# The parse half of #273: which lines of a markdown body are task items,
# and how the one write this module owns -- flipping a checkbox cell --
# behaves. The addressing/filtering contract layered on top belongs to
# `tasks_spec.cr`'s markdown block; the MCP tool shapes to `mcp_spec.cr`.

describe Burl::MarkdownTasks do
  describe ".scan" do
    it "reads bullet and ordered items, checked or not" do
      items = Burl::MarkdownTasks.scan("- [ ] dash\n* [x] star\n\n1. [ ] numbered\n2) [x] parenthesised")
      items.map(&.line).should eq([0, 1, 3, 4])
      items.map(&.checked).should eq([false, true, false, true])
      items.map(&.text).should eq(["dash", "star", "numbered", "parenthesised"])
    end

    it "counts a capital [X] as checked, because cmark does" do
      # Reading is permissive where writing is not: `set_checked` below
      # only ever writes the lowercase cell.
      items = Burl::MarkdownTasks.scan("- [X] shouted")
      items.map(&.checked).should eq([true])
    end

    it "does not read a checkbox inside a code block as a task" do
      # The reason this module holds a real parser and not a regex: a
      # regex over lines cannot tell these apart, and cmark's AST gives
      # the distinction for free. Both kinds of code block, because they
      # are two different pieces of the spec.
      body = "```\n- [ ] fenced away\n```\n\n    - [ ] indented away\n\n- [ ] real"
      items = Burl::MarkdownTasks.scan(body)
      items.map(&.line).should eq([6])
      items.map(&.text).should eq(["real"])
    end

    it "is not fooled by a checkbox-shaped paragraph" do
      # `[ ]` outside a list item is plain text; an item without the
      # cell is an ordinary bullet. Neither is a task.
      items = Burl::MarkdownTasks.scan("[ ] no marker\n\n- no checkbox\n\n- [ ] the task")
      items.map(&.line).should eq([4])
    end

    it "does not read a quoted checkbox as a task, because cmark does not" do
      # Measured against the pinned cmark-gfm rather than assumed from
      # GitHub's rendering: the tasklist extension leaves items inside a
      # block quote unflagged, so burl does too -- "task" means "what
      # cmark says is one" everywhere in #273, and this pin is what
      # keeps `CHECKBOX` honest about carrying no quote prefix. If a
      # cmark upgrade starts flagging these, this spec fails and the
      # locator needs the prefix back.
      Burl::MarkdownTasks.scan("prose\n\n> - [ ] quoted").should be_empty
    end

    it "hands back the checkbox line verbatim, continuation lines as text" do
      body = "- [x] first line\n  second line"
      item = Burl::MarkdownTasks.scan(body).first
      item.raw.should eq("- [x] first line")
      item.text.should eq("first line second line")
    end
  end

  describe ".set_checked" do
    it "changes the checkbox cell and not one other character" do
      Burl::MarkdownTasks.set_checked("- [ ] task  ", true).should eq("- [x] task  ")
      Burl::MarkdownTasks.set_checked("- [x] task", false).should eq("- [ ] task")
      # Indentation and ordered markers survive.
      Burl::MarkdownTasks.set_checked("    2) [ ] deep", true).should eq("    2) [x] deep")
    end

    it "writes lowercase over a capital, and never a capital" do
      # #273's spelling rule: `[X]` is read as done, but the only cell
      # this module writes is `[x]` -- reopening then completing a
      # shouted box normalises it, completing an already-done one is a
      # no-op upstream and never reaches this call.
      Burl::MarkdownTasks.set_checked("- [X] shouted", false).should eq("- [ ] shouted")
      Burl::MarkdownTasks.set_checked("- [X] shouted", true).should eq("- [x] shouted")
    end

    it "refuses a line with no checkbox cell rather than guessing" do
      # Nil is the contract that lets the MCP tool fail loudly instead
      # of editing prose: brackets later in a sentence are not a cell,
      # and a quoted line is one `.scan` never addresses (see above).
      Burl::MarkdownTasks.set_checked("just prose", true).should be_nil
      Burl::MarkdownTasks.set_checked("- a bullet with [ ] inside", true).should be_nil
      Burl::MarkdownTasks.set_checked("> - [ ] quoted", true).should be_nil
      Burl::MarkdownTasks.set_checked("", true).should be_nil
    end

    it "round-trips with .scan on the lines scan reported" do
      # The two halves of the module agree: every line scan addresses is
      # one set_checked can flip, whatever the marker or nesting.
      body = "- [ ] plain\n  - [x] nested star\n\n10. [X] ordered"
      lines = Burl::Blocks.split(body)
      items = Burl::MarkdownTasks.scan(body)
      items.size.should eq(3)
      items.each do |item|
        flipped = Burl::MarkdownTasks.set_checked(lines[item.line], !item.checked)
        flipped.should_not be_nil
        rescanned = Burl::MarkdownTasks.scan(Burl::Blocks.join(
          lines.map_with_index { |text, index| index == item.line ? flipped.not_nil! : text }))
        rescanned.find { |found| found.line == item.line }.not_nil!.checked.should eq(!item.checked)
      end
    end
  end
end

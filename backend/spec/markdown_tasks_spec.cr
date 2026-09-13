require "./spec_helper"

# The parse half of #273: which lines of a markdown body are task items,
# and how the one write this module owns -- flipping a checkbox cell --
# behaves. The addressing/filtering contract layered on top belongs to
# `tasks_spec.cr`'s markdown block; the MCP tool shapes to `mcp_spec.cr`.
#
# Since #292 it is also the cut half: where a task line stops being
# markdown and starts being a todo.txt line. The todo.txt *reading* of
# that half is `tasks_spec.cr`'s, because this module does not depend on
# `Todotxt` and the split is what keeps that true.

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

    it "names the item each nested item sits inside, from the tree (#291)" do
      # Flat, in document order, and now each one knowing its parent --
      # the relation cmark had all along and `.scan` used to discard.
      items = Burl::MarkdownTasks.scan(
        "- [ ] parent\n  - [x] child\n    - [ ] grandchild\n- [ ] sibling\n")

      items.map(&.line).should eq([0, 1, 2, 3])
      items.map(&.parent_line).should eq([nil, 0, 1, nil])
    end

    it "counts only tasklist items as parents, not every list item" do
      # A checkbox nested under a plain bullet has no *task* enclosing
      # it. The relation is between tasks, so it is a root.
      Burl::MarkdownTasks.scan("- shopping\n  - [ ] milk\n")
        .map(&.parent_line).should eq([nil])
      # And one under a task, two list levels down, still names the task.
      Burl::MarkdownTasks.scan("- [ ] trip\n  - packing\n    - [ ] socks\n")
        .map(&.parent_line).should eq([nil, 0])
    end

    it "reads nesting the way cmark does, not the way the whitespace looks" do
      # One space under a `- ` marker is a sibling in CommonMark, since
      # the marker's content column is two. A rule that measured the
      # indent would call the second item a child and disagree with the
      # renderer drawing the same file.
      Burl::MarkdownTasks.scan("- [ ] one\n - [ ] two\n")
        .map(&.parent_line).should eq([nil, nil])
    end
  end

  describe ".ordinals" do
    it "is .scan's own order, keyed on the line both walks already hold" do
      # The whole point of it existing: the renderer holds cmark's
      # `tasklist_item_line` for the box it is about to draw, and the
      # toggle holds `Item#line` for the task it is about to write. Same
      # number, so the ordinal a click carries is this list's position
      # rather than a count taken in a different walk.
      Burl::MarkdownTasks.ordinals(
        "- [ ] parent\n  - [x] child\n    - [ ] grandchild\n- [ ] sibling\n", 512)
        .should eq({0 => 0, 1 => 1, 2 => 2, 3 => 3})
    end

    it "numbers tasks and skips everything that is not one" do
      # Prose, a plain bullet and a fenced `- [ ]` all sit between the
      # two tasks, and none of them takes a number -- so the second task
      # is task 1 and not task 4. cmark decides what a task is here
      # exactly as it does in `.scan`, which is the only reason a
      # checkbox in a code fence cannot claim an ordinal.
      body = <<-MD
      # heading

      - [ ] first

      - a plain bullet

      ```
      - [ ] not a task
      ```

      - [x] second
      MD
      Burl::MarkdownTasks.ordinals(body, 512).should eq({2 => 0, 10 => 1})
    end

    it "stops at limit, and the task past it has no ordinal at all" do
      # `App::MAX_TODO_TOGGLES`' boundary, established rather than left
      # to be discovered (#522). The task at `limit` is still a task and
      # `.scan` still reports it; what it does not get is a number, so
      # the producer puts no action on its box and nothing is ever
      # looked up and missed.
      #
      # Asserted at three points around the edge rather than one,
      # because an off-by-one here is a task that silently stops
      # responding to clicks and a `>=` written as `>` looks right.
      body = (0...5).map { |i| "- [ ] task #{i}" }.join('\n')
      Burl::MarkdownTasks.scan(body).size.should eq(5)

      Burl::MarkdownTasks.ordinals(body, 5).should eq({0 => 0, 1 => 1, 2 => 2, 3 => 3, 4 => 4})
      Burl::MarkdownTasks.ordinals(body, 4).should eq({0 => 0, 1 => 1, 2 => 2, 3 => 3})
      Burl::MarkdownTasks.ordinals(body, 3).should eq({0 => 0, 1 => 1, 2 => 2})
    end

    it "is empty for a limit of zero and for a body with no tasks in it" do
      # Two different reasons for the same empty map, and both are
      # states a caller meets: a note of prose, and a bound of zero. The
      # producer reads a miss as "no action on this box" either way.
      Burl::MarkdownTasks.ordinals("- [ ] task", 0).should be_empty
      Burl::MarkdownTasks.ordinals("just prose\n\n- a bullet\n", 512).should be_empty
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

  # #292's sentinel: the cut between what markdown owns and what
  # todo.txt reads. Nothing here parses todo.txt -- the point of the
  # split living in this module is that this module still does not know
  # what a `+project` is.
  describe ".split_sentinel" do
    it "cuts after the checkbox and the whitespace behind it" do
      Burl::MarkdownTasks.split_sentinel("- [ ] Call Mom").should eq({"- [ ] ", "Call Mom"})
      Burl::MarkdownTasks.split_sentinel("- [x] x 2026-09-03 Call Mom")
        .should eq({"- [x] ", "x 2026-09-03 Call Mom"})
    end

    it "puts every character of the line on one side or the other" do
      # The cut is not a parse: it normalises nothing, so a caller that
      # rebuilds `sentinel + rest` gets the bytes it started with.
      # Markers, indents, wide gaps, tabs and trailing whitespace are
      # each a way that could stop being true one at a time.
      [
        "- [ ] plain",
        "  - [x] indented",
        "-   [ ] wide marker gap",
        "10. [X] ordered and shouted",
        "2) [ ] parenthesised",
        "* [ ] star",
        "+ [ ] plus",
        "- [ ]\tafter a tab",
        "- [ ]   three spaces",
        "- [ ] trailing spaces   ",
        "- [ ] ",
      ].each do |line|
        parts = Burl::MarkdownTasks.split_sentinel(line)
        parts.should_not be_nil
        parts = parts.not_nil!
        (parts[0] + parts[1]).should eq(line)
      end
    end

    it "hands all of the gap to the sentinel, so the rest starts at a real character" do
      # Either split round-trips -- `Todotxt` keeps a leading run as
      # `Layout#indent` -- and this one is chosen so the todo.txt half
      # is a line a caller can compare and re-emit without knowing it
      # came out of markdown.
      Burl::MarkdownTasks.split_sentinel("- [ ]   three spaces")
        .should eq({"- [ ]   ", "three spaces"})
      Burl::MarkdownTasks.split_sentinel("  - [x] indented")
        .should eq({"  - [x] ", "indented"})
      Burl::MarkdownTasks.split_sentinel("- [ ] ").should eq({"- [ ] ", ""})
    end

    it "refuses a line with no gap after the cell, because cmark refuses it too" do
      # Measured, and the measurement is what lets `SENTINEL` require
      # the whitespace rather than tolerate its absence: neither of
      # these is a tasklist item, so neither has a sentinel to report,
      # and a sentinel not ending in whitespace would splice a todo.txt
      # line straight onto the `]` for anything that rebuilds a line.
      Burl::MarkdownTasks.scan("- [ ]").should be_empty
      Burl::MarkdownTasks.scan("- [ ]x").should be_empty
      Burl::MarkdownTasks.split_sentinel("- [ ]").should be_nil
      Burl::MarkdownTasks.split_sentinel("- [ ]x").should be_nil
    end

    it "refuses the lines set_checked refuses, and no others" do
      # The two locators share `MARKER_SOURCE` so that this holds: a
      # line one of them will rewrite is a line the other can cut. The
      # quoted case is the one that matters -- `.scan` never addresses
      # it, and neither pattern may start pretending it does.
      ["just prose", "- a bullet with [ ] inside", "> - [ ] quoted", ""].each do |line|
        Burl::MarkdownTasks.set_checked(line, true).should be_nil
        Burl::MarkdownTasks.split_sentinel(line).should be_nil
      end
    end
  end

  describe "Item#sentinel" do
    it "reports the sentinel and the todo.txt line for every item scan finds" do
      body = "intro\n\n- [ ] (A) 2026-09-02 Call Mom @phone +family due:2026-09-10\n" \
             "  - [x] x 2026-09-03 2026-09-02 nested\n\n10. [X] ordered  "
      items = Burl::MarkdownTasks.scan(body)
      items.map(&.sentinel).should eq(["- [ ] ", "  - [x] ", "10. [X] "])
      items.map(&.after_sentinel).should eq([
        "(A) 2026-09-02 Call Mom @phone +family due:2026-09-10",
        "x 2026-09-03 2026-09-02 nested",
        "ordered  ",
      ])
      # The invariant, over the items rather than over hand-written
      # lines: nothing scan produces loses a byte to the cut.
      items.each { |item| (item.sentinel + item.after_sentinel).should eq(item.raw) }
    end

    it "is never the raising branch for an item scan produced" do
      # `Item#sentinel` raises rather than guesses, on `#todo!`'s
      # convention. The reason it is safe to raise is that cmark will
      # not flag an item whose cell has no gap after it, so this loop
      # over every shape the module claims to read is the assertion
      # that the raising branch is unreachable from `.scan`.
      body = "- [ ] dash\n* [x] star\n+ [ ] plus\n\n1. [ ] numbered\n2) [x] parenthesised\n" \
             "\n-   [ ] wide\n\n- [ ] outer\n  - [x] inner\n    - [ ] innermost\n" \
             "\n- [ ]\ttabbed\n\n- [ ] "
      items = Burl::MarkdownTasks.scan(body)
      items.size.should eq(11)
      items.each do |item|
        item.sentinel.should_not be_empty
        item.sentinel.should eq(item.raw[0, item.sentinel.size])
      end
    end

    it "does not read a code block or a quote, whatever todo.txt it carries" do
      # #292 changes what a task line *says*, never what a task is. Both
      # of these carry a perfectly good todo.txt line and neither is a
      # task, which is #273's ruling standing rather than being
      # re-litigated.
      body = "```\n- [ ] (A) fenced +project due:2026-09-10\n```\n\n" \
             "> - [ ] (B) quoted +project\n\n- [ ] real +project"
      items = Burl::MarkdownTasks.scan(body)
      items.map(&.after_sentinel).should eq(["real +project"])
    end
  end
end

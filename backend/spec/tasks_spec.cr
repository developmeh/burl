require "./spec_helper"

# A body with the shape that breaks a naive line index: a blank line
# between two tasks, a run of them, and a trailing newline. Every task in
# it names the line it is on, so a spec asserting the address does not
# have to count.
BLANK_LINE_BODY = <<-BODY
  Task on line 0


  Task on line 3

  x 2026-08-20 Task on line 5

  BODY

describe Burl::Tasks do
  it "names formats the schema knows by those names" do
    # `FORMAT` and `MARKDOWN_FORMAT` are strings in Crystal and a CHECK
    # constraint in SQL, and the failure mode when the two disagree is
    # an empty list rather than an error -- so assert the membership
    # instead of trusting it.
    Burl::Note::FORMATS.should contain(Burl::Tasks::FORMAT)
    Burl::Note::FORMATS.should contain(Burl::Tasks::MARKDOWN_FORMAT)
  end

  describe "addressing" do
    it "indexes into the body's own lines, not into Todotxt.parse's array" do
      # The whole point of this class in one assertion. `Todotxt.parse`
      # drops blanks, so the third task is element 2 there and line 5
      # here -- a writer using the first number edits a blank line and
      # leaves the task open.
      lines = BLANK_LINE_BODY.split('\n')
      tasks = Burl::Tasks.of_body(7_i64, "Chores", BLANK_LINE_BODY)

      Todotxt.parse(BLANK_LINE_BODY).size.should eq(3)
      tasks.map(&.line).should eq([0, 3, 5])
      tasks.map(&.note_id).should eq([7_i64, 7_i64, 7_i64])
      tasks.map(&.note_title).should eq(["Chores", "Chores", "Chores"])

      tasks.each do |task|
        lines[task.line].should eq(task.todo!.to_line)
      end
    end

    it "addresses a line a writer can replace without touching the rest" do
      # The write #180 and #181 will perform, done here to prove the
      # address is sufficient for it: replace one element, rejoin,
      # nothing else moves.
      task = Burl::Tasks.of_body(1_i64, "Chores", BLANK_LINE_BODY).first
      lines = Burl::Blocks.split(BLANK_LINE_BODY)
      lines[task.line] = "x 2026-08-23 #{task.todo!.to_line}"
      rewritten = Burl::Blocks.join(lines)

      rewritten.should eq(BLANK_LINE_BODY.sub("Task on line 0", "x 2026-08-23 Task on line 0"))
      # And the tasks that were not touched keep the lines they had.
      after = Burl::Tasks.of_body(1_i64, "Chores", rewritten)
      after.map(&.line).should eq([0, 3, 5])
      after.first.todo!.done.should be_true
    end

    it "is a block ordinal too, because a body is its blocks joined" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Chores", BLANK_LINE_BODY, format: "todotxt")
        blocks = notes.blocks.of(note.id)

        Burl::Tasks.new(db.db).of(note.id).each do |task|
          blocks[task.line].text.should eq(task.todo!.to_line)
        end
      end
    end

    it "keeps a CRLF line byte-identical, which String#lines would not" do
      # `Blocks.split` splits on '\n' and leaves the '\r' where it was;
      # `parse_line` captures it as trailing whitespace and `to_line`
      # puts it back. `String#lines` chomps it, and the round trip that
      # `Todotxt` promises would quietly stop holding on a file written
      # on Windows.
      body = "Call Mom\r\nPay rent\r\n"
      tasks = Burl::Tasks.of_body(1_i64, "n", body)
      tasks.map(&.line).should eq([0, 1])
      tasks.map(&.todo!.to_line).should eq(["Call Mom\r", "Pay rent\r"])
      Burl::Blocks.join(tasks.map(&.todo!.to_line) << "").should eq(body)
    end
  end

  describe "#all" do
    it "reads todotxt lines and markdown checkboxes, and nothing from any other format" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        chores = notes.create(nil, "Chores", "Call Mom +Family\nPay rent +Home", format: "todotxt")
        # Markdown prose is not a task list; a markdown *checkbox* is
        # (#273). Both in one note, so the scan has to tell them apart.
        plan = notes.create(nil, "Plan", "Call Mom +Family\n\n- [ ] Ship the plan", format: "markdown")
        # A checkbox-shaped line in a format neither grammar reads stays
        # invisible -- the WHERE is still excluding something.
        notes.create(nil, "Scratch", "- [ ] looks like a task", format: "plain")
        work = notes.create(nil, "Work", "Ship it +burl", format: "todotxt")

        tasks = Burl::Tasks.new(db.db).all
        tasks.map(&.note_id).should eq([chores.id, chores.id, plan.id, work.id])
        tasks.map(&.line).should eq([0, 1, 2, 0])
        tasks.map(&.text).should eq(["Call Mom +Family", "Pay rent +Home", "Ship the plan", "Ship it +burl"])
        tasks.map(&.source).should eq(["todotxt", "todotxt", "markdown", "todotxt"])

        # `source` narrows the scan to one grammar; nil is both.
        Burl::Tasks.new(db.db).all(source: Burl::Tasks::FORMAT).map(&.note_id)
          .should eq([chores.id, chores.id, work.id])
        Burl::Tasks.new(db.db).all(source: Burl::Tasks::MARKDOWN_FORMAT).map(&.note_id)
          .should eq([plan.id])
      end
    end

    it "returns nothing at all for a file with no task in it" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        # Markdown, and scanned -- but prose with no checkbox holds no
        # tasks, which is different from the format being skipped.
        notes.create(nil, "Prose", "Call Mom +Family")
        Burl::Tasks.new(db.db).all.should be_empty
      end
    end

    it "filters by +project and @context, on the bare tag" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Chores", <<-BODY, format: "todotxt")
          Call Mom +Family @phone
          Pay rent +Home @errands
          Book flights +Family @computer
          BODY
        tasks = Burl::Tasks.new(db.db)

        tasks.all(project: "Family").map(&.line).should eq([0, 2])
        tasks.all(context: "phone").map(&.line).should eq([0])
        tasks.all(project: "Family", context: "computer").map(&.line).should eq([2])
        # The sigil is part of the argument's *value*, not its syntax:
        # `+Family` names a project called "+Family", which nothing here
        # has.
        tasks.all(project: "+Family").should be_empty
        # A tag round-trips back through the filter it came out of.
        found = tasks.all.first
        tasks.all(project: found.todo!.projects.first).map(&.line).should eq([0, 2])
      end
    end

    it "does not match a tag the parser never saw" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Chores", <<-BODY, format: "todotxt")
          Email SoAndSo at soandso@example.com
          Learn how to add 2+2
          Ask about +Family dinner
          BODY
        tasks = Burl::Tasks.new(db.db)

        # A `LIKE '%@example%'` scan would find line 0 and a
        # `LIKE '%+2%'` line 1. The parser's word-start anchoring is what
        # keeps both out, which is why filtering happens after it.
        tasks.all(context: "example.com").should be_empty
        tasks.all(project: "2").should be_empty
        tasks.all(project: "Family").map(&.line).should eq([2])
      end
    end

    it "filters open from completed, and nil means both" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Chores", <<-BODY, format: "todotxt")
          x 2026-08-20 2026-08-01 Pay rent
          Call Mom
          BODY
        tasks = Burl::Tasks.new(db.db)

        tasks.all(done: true).map(&.line).should eq([0])
        tasks.all(done: false).map(&.line).should eq([1])
        tasks.all.map(&.line).should eq([0, 1])
      end
    end

    it "asks Todotxt.parse_date what a due date is, and drops what is not one" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Chores", <<-BODY, format: "todotxt")
          Pay rent due:2026-08-24
          Book flights due:tomorrow
          Renew passport due:2026-13-45
          Call Mom
          Ship it due:2026-09-30
          BODY
        tasks = Burl::Tasks.new(db.db)

        week = Time.utc(2026, 8, 30)
        tasks.all(due_before: week).map(&.line).should eq([0])
        # Not a partition: a task with no due date, a `due:tomorrow` and
        # a month-13 date are all absent from both halves, because none
        # of them has a day to compare.
        tasks.all(due_before: Time.utc(2100, 1, 1)).map(&.line).should eq([0, 4])

        all = tasks.all
        all.map(&.due_date).should eq([
          Time.utc(2026, 8, 24), nil, nil, nil, Time.utc(2026, 9, 30),
        ])
      end
    end

    it "orders by note id and then by line" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        first = notes.create(nil, "A", "a1\na2", format: "todotxt")
        second = notes.create(nil, "B", "b1\nb2", format: "todotxt")
        # Moved after B in the tree; the reader's order is by id, which
        # does not follow the tree and is not meant to.
        notes.move(first.id, nil, notes.next_sort_key(nil))

        Burl::Tasks.new(db.db).all.map { |t| {t.note_id, t.line} }.should eq([
          {first.id, 0}, {first.id, 1}, {second.id, 0}, {second.id, 1},
        ])
      end
    end

    it "sees a body written a line at a time, because the body is materialised" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Chores", "Call Mom", format: "todotxt")
        notes.set_body_lines(note.id, Array({String?, String}){
          {nil, "x 2026-08-23 Call Mom"}, {nil, "Pay rent"},
        })

        tasks = Burl::Tasks.new(db.db).all
        tasks.map(&.line).should eq([0, 1])
        tasks.first.todo!.done.should be_true
      end
    end
  end

  describe "#of" do
    it "reads one note's tasks with the same addresses #all gives them" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Other", "Ship it", format: "todotxt")
        note = notes.create(nil, "Chores", BLANK_LINE_BODY, format: "todotxt")
        tasks = Burl::Tasks.new(db.db)

        tasks.of(note.id).should eq(tasks.all.select { |t| t.note_id == note.id })
        tasks.of(note.id, done: true).map(&.line).should eq([5])
      end
    end

    it "is empty for a note with no tasks, and for one that is gone" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        # Markdown is scanned since #273; prose with no checkbox in it
        # is simply a note with no tasks.
        prose = notes.create(nil, "Prose", "Call Mom +Family")
        scratch = notes.create(nil, "Scratch", "- [ ] not read", format: "plain")
        tasks = Burl::Tasks.new(db.db)

        tasks.of(prose.id).should be_empty
        tasks.of(scratch.id).should be_empty
        tasks.of(9999_i64).should be_empty
      end
    end

    it "reads a markdown note's checkboxes with #all's addresses" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Plan", "intro\n\n- [ ] one\n- [x] two", format: "markdown")
        tasks = Burl::Tasks.new(db.db)

        tasks.of(note.id).should eq(tasks.all.select { |t| t.note_id == note.id })
        tasks.of(note.id, done: true).map(&.line).should eq([3])
      end
    end
  end

  # GFM task items out of markdown bodies (#273). The parse itself --
  # what is and is not a tasklist item -- is `markdown_tasks_spec.cr`'s
  # subject; this block is about the *addressing and filtering* contract
  # `Tasks` wraps around it, on the same terms as the todotxt specs
  # above.
  describe "markdown" do
    it "addresses an item by its body line, 0-based, blanks counted" do
      # The off-by-one trap, spelled out: cmark's source positions are
      # 1-based, a task's address is not, and the leading blank lines
      # are what catch a conversion that forgot -- the first checkbox
      # sits on line 4 of the body and nothing else is an acceptable
      # answer.
      body = "\n\nintro prose\n\n- [ ] first\n- [x] second\n"
      tasks = Burl::Tasks.of_body(7_i64, "Plan", body, "markdown")

      tasks.map(&.line).should eq([4, 5])
      tasks.map(&.done).should eq([false, true])
      tasks.map(&.source).should eq(["markdown", "markdown"])
      lines = Burl::Blocks.split(body)
      tasks.each { |task| lines[task.line].should eq(task.raw) }
    end

    it "addresses a wrapped item at the line carrying its checkbox" do
      # The continuation line is part of the item's text and has no
      # checkbox on it -- an address pointing there would hand
      # `set_checked` a line with nothing to toggle.
      body = "- [ ] a task whose text\n  wraps onto a second line"
      tasks = Burl::Tasks.of_body(1_i64, "Plan", body, "markdown")

      tasks.map(&.line).should eq([0])
      tasks.first.text.should eq("a task whose text wraps onto a second line")
      tasks.first.raw.should eq("- [ ] a task whose text")
    end

    it "lists nested items flat, each at its own line" do
      body = "- [ ] parent\n  - [x] child\n    - [ ] grandchild"
      tasks = Burl::Tasks.of_body(1_i64, "Plan", body, "markdown")

      tasks.map(&.line).should eq([0, 1, 2])
      tasks.map(&.done).should eq([false, true, false])
      # A parent's text is its own, not its children's.
      tasks.map(&.text).should eq(["parent", "child", "grandchild"])
    end

    it "never matches the todotxt filters, deliberately" do
      # The words are todotxt-shaped on purpose: parsed as todo.txt this
      # line carries +Family, @phone and a due date, and the whole point
      # is that in markdown they are ordinary prose. A filter that found
      # them would mint projects out of sentences.
      #
      # #292 does **not** change this, which is why the spec still reads
      # the way it did. `Task#sentinel_todo` can now parse that same
      # line and does find `+Family` in it -- the block below asserts so
      # -- and these filters keep answering nothing until #292's open
      # question has an answer: does the sentinel reinterpret checkbox
      # lines written before the rule existed? This spec failing is what
      # a change of that decision looks like, and it should be a
      # decision rather than a side effect.
      body = "- [ ] Call Mom +Family @phone due:2026-01-01"
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", project: "Family").should be_empty
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", context: "phone").should be_empty
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown",
        due_before: Time.utc(2100, 1, 1)).should be_empty

      # `done` is the one filter both grammars mean the same thing by.
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", done: false).map(&.line).should eq([0])
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", done: true).should be_empty
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown").first.due_date.should be_nil
    end
  end

  # #292's sentinel, read: `- [ ] ` in front, a complete todo.txt line
  # behind it. `markdown_tasks_spec.cr` owns where the cut falls; this
  # block owns what the half behind it says, and the identity that ties
  # the two grammars together.
  describe "#sentinel_todo" do
    it "reads the whole todo.txt vocabulary out of a markdown task line" do
      body = "- [ ] (A) 2026-09-02 Call Mom @phone +family due:2026-09-10 est:2h"
      task = Burl::Tasks.of_body(1_i64, "Plan", body, "markdown").first
      todo = task.sentinel_todo

      todo.priority.should eq('A')
      todo.creation_date.should eq("2026-09-02")
      todo.completion_date.should be_nil
      todo.projects.should eq(["family"])
      todo.contexts.should eq(["phone"])
      todo.due.should eq("2026-09-10")
      todo.pairs.should eq({"due" => "2026-09-10", "est" => "2h"})
      todo.text.should eq("Call Mom @phone +family due:2026-09-10 est:2h")
      # The parse is derived from the line and stored nowhere: the
      # record's own `todo` field is still nil, which is what keeps
      # `#source`, `#done` and the MCP shapes on the pre-#292 answer.
      task.todo.should be_nil
      task.source.should eq("markdown")
    end

    it "reads the x marker out of the line, whatever the box says" do
      # #292's flush is text to checkbox with no guard on the `x`, and
      # this is the reading it flushes from. Both disagreements are
      # here on purpose: an unticked box over a done line is what a
      # completion written into the text looks like before the flush,
      # and a ticked box over an open line is the legacy note the open
      # question is about.
      body = "- [ ] x 2026-09-03 2026-09-02 Call Mom\n- [x] Call Dad"
      tasks = Burl::Tasks.of_body(1_i64, "Plan", body, "markdown")

      tasks[0].sentinel_todo.done.should be_true
      tasks[0].sentinel_todo.completion_date.should eq("2026-09-03")
      tasks[0].sentinel_todo.creation_date.should eq("2026-09-02")
      tasks[1].sentinel_todo.done.should be_false

      # `#done` is still cmark's box, in both directions, because the
      # flush is not written yet.
      tasks.map(&.done).should eq([false, true])
    end

    it "parses `x marks the spot` as done, because the parser is the only opinion" do
      # #284's rule, and #292 restates it: the view says what the parser
      # read. The odd reading is visible rather than special-cased, and
      # nothing here touches the text to hide it.
      body = "- [ ] x marks the spot"
      task = Burl::Tasks.of_body(1_i64, "Plan", body, "markdown").first

      task.sentinel_todo.done.should be_true
      task.sentinel_todo.text.should eq("marks the spot")
      task.raw.should eq(body)
    end

    it "round-trips: sentinel + to_line is the line, in either grammar" do
      # The contract, and the reason the pair of accessors answers for
      # todotxt too: strip every sentinel and what is left is a valid
      # todo.txt file, line for line. A todotxt task's sentinel is
      # empty, so the identity is one statement rather than two.
      md = "intro\n\n- [ ] (A) 2026-09-02 Call Mom @phone +family\n" \
           "  - [x] x 2026-09-03 nested +family\n\n10. [X] shouted  \n\n- [ ] "
      txt = "x 2026-08-10 (A) Pay rent +Home\n\n  (B) 2026-08-01 indented  \nplain"

      [
        Burl::Tasks.of_body(1_i64, "Plan", md, "markdown"),
        Burl::Tasks.of_body(2_i64, "Chores", txt, "todotxt"),
      ].each do |tasks|
        tasks.should_not be_empty
        tasks.each do |task|
          (task.sentinel + task.sentinel_todo.to_line).should eq(task.raw)
        end
      end

      Burl::Tasks.of_body(2_i64, "Chores", txt, "todotxt").map(&.sentinel)
        .should eq(["", "", ""])
      Burl::Tasks.of_body(1_i64, "Plan", md, "markdown").map(&.sentinel)
        .should eq(["- [ ] ", "  - [x] ", "10. [X] ", "- [ ] "])
    end

    it "is the todotxt task's own line, not a re-parse of it" do
      # For a todotxt task the accessor is `#todo!` under another name,
      # so a caller writing grammar-agnostic code gets the identical
      # object rather than a second parse that could differ.
      task = Burl::Tasks.of_body(1_i64, "Chores", "x 2026-08-10 Pay rent +Home", "todotxt").first
      task.sentinel_todo.should eq(task.todo!)
    end
  end
end

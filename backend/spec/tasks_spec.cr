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

    it "never matches the todotxt filters on a line burl has not written" do
      # The words are todotxt-shaped on purpose: parsed as todo.txt this
      # line carries +Family, @phone and a due date, and the whole point
      # is that in markdown prose they are ordinary words. A filter that
      # found them would mint projects out of sentences.
      #
      # #292 keeps that answer for this line and moves the guard from
      # "no markdown task, ever" to "not a line burl has never written".
      # The difference is the creation date, which this line has not got
      # -- see `#adopted?` below for the same sentence with one.
      body = "- [ ] Call Mom +Family @phone due:2026-01-01"
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", project: "Family").should be_empty
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", context: "phone").should be_empty
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown",
        due_before: Time.utc(2100, 1, 1)).should be_empty

      # `done` is the one filter every task answers, adopted or not.
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", done: false).map(&.line).should eq([0])
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", done: true).should be_empty
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown").first.due_date.should be_nil
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown").first.adopted?.should be_false
    end
  end

  # #292's ruling, read: **the marker is the creation date** ADR-0031
  # stamps on every task line burl writes. A checkbox line carrying one
  # is a line burl wrote; every other checkbox line is prose with a box
  # on it. Nothing else is stored anywhere, which is the standing rule.
  describe "#adopted?" do
    it "is the creation date, and nothing else is consulted" do
      body = "- [ ] 2026-09-02 Call Mom +Family\n- [ ] Call Mom +Family"
      tasks = Burl::Tasks.of_body(1_i64, "Plan", body, "markdown")

      tasks.map(&.adopted?).should eq([true, false])
    end

    it "is always true for a todotxt task, which has nothing to adopt" do
      # Every non-blank line of a todotxt note is a task by the note's
      # own format, dated or not, so there is no second state for one to
      # be in and no line there that could be prose.
      Burl::Tasks.of_body(1_i64, "Chores", "Pay rent\nx 2026-08-10 Buy milk", "todotxt")
        .map(&.adopted?).should eq([true, true])
    end

    it "gives an adopted line the todotxt filters and its neighbour none" do
      # Near enough the same sentence twice, one line burl has written
      # and one it has not. Every vocabulary filter separates them,
      # which is the ruling in one assertion: a note is adopted line by
      # line, so a half-edited note is half-adopted.
      body = "- [ ] 2026-09-02 Call Mom +Family @phone due:2026-01-01\n" \
             "- [ ] Call Dad +Family @phone due:2026-01-01"

      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", project: "Family")
        .map(&.line).should eq([0])
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", context: "phone")
        .map(&.line).should eq([0])
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown",
        due_before: Time.utc(2100, 1, 1)).map(&.line).should eq([0])

      tasks = Burl::Tasks.of_body(1_i64, "Plan", body, "markdown")
      tasks[0].due_date.should eq(Time.utc(2026, 1, 1))
      tasks[1].due_date.should be_nil
    end

    it "reads done off an adopted line's text and off a prose line's box" do
      # Both halves of the ruling in the one accessor. The first line is
      # a completion burl wrote into the text and has not yet drawn; the
      # second is the legacy note the guard exists for -- a ticked box
      # with no `x` anywhere, which reading the text would silently
      # un-complete.
      body = "- [ ] x 2026-09-03 2026-09-02 Call Mom\n- [x] Call Dad"
      tasks = Burl::Tasks.of_body(1_i64, "Plan", body, "markdown")

      tasks.map(&.adopted?).should eq([true, false])
      tasks.map(&.done).should eq([true, true])

      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", done: true)
        .map(&.line).should eq([0, 1])
      Burl::Tasks.of_body(1_i64, "Plan", body, "markdown", done: false).should be_empty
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
      # `#source` and `#todo!` on the pre-#292 answer. #292's second
      # half moved `#done`, `#due_date` and the filters onto this
      # reading and deliberately left the field alone -- filling it in
      # would switch every caller that branches on it in one commit.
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

      # `#done` reads whichever half of each line means anything: the
      # text on the adopted first line, the box on the second, which
      # burl has never written. `#adopted?` above is where that split is
      # argued; here it is only the reading the flush flushes from.
      tasks.map(&.done).should eq([true, true])
    end

    it "reads #584's form -- the box as the done mark -- exactly as the old form" do
      # Paul, 2026-09-26: `- [x] <completed> <created> text`. The old
      # `- [x] x <completed> <created> text` is still stored in notes and
      # must read identically, which is what makes not rewriting it safe.
      body = "- [x] 2026-09-03 2026-09-02 Call Mom +family\n- [x] x 2026-09-03 2026-09-02 Call Mom +family"
      tasks = Burl::Tasks.of_body(1_i64, "Plan", body, "markdown")

      tasks.map(&.adopted?).should eq([true, true])
      tasks.map(&.done).should eq([true, true])
      tasks.map(&.sentinel_todo.completion_date).should eq(["2026-09-03", "2026-09-03"])
      tasks.map(&.sentinel_todo.creation_date).should eq(["2026-09-02", "2026-09-02"])
      tasks.map(&.sentinel_todo.text).should eq(["Call Mom +family", "Call Mom +family"])
      tasks.map(&.sentinel_todo.projects).should eq([["family"], ["family"]])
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

  # #291's reading of the indentation both grammars already carry: a
  # task is a child of the nearest task enclosing it, derived on every
  # scan and written into no line and no column.
  describe "nesting" do
    it "reads a todotxt task's parent off the indentation, and nothing else" do
      body = "Plan the trip\n    Book flights\n        Check passport\n    Pack\nBuy milk\n"
      tasks = Burl::Tasks.of_body(1_i64, "Chores", body)

      tasks.map(&.depth).should eq([0, 1, 2, 1, 0])
      tasks.map(&.parent_line).should eq([nil, 0, 1, 0, nil])
      # The roll-up counts *direct* children only, which is what makes
      # "3 of 5 subtasks done" a sentence about one row.
      tasks.map(&.children).should eq([2, 1, 0, 0, 0])
      tasks.map(&.open_children).should eq([2, 1, 0, 0, 0])
      # And nothing was written: the body is byte-identical after a scan
      # that found a three-level tree in it.
      Burl::Blocks.join(tasks.map(&.raw) << "").should eq(body)
    end

    it "counts a tab as an indent to the next multiple of four" do
      # todo.txt has no rule about whitespace at all, so burl uses
      # CommonMark's -- the one already in this tree, since cmark parses
      # the markdown half, and the width the editor's own Tab inserts.
      # What matters is that a tab and four spaces describe the same
      # tree rather than two different ones over the same file.
      tabbed = Burl::Tasks.of_body(1_i64, "Chores", "Parent\n\tChild\n\t\tGrandchild")
      spaced = Burl::Tasks.of_body(1_i64, "Chores", "Parent\n    Child\n        Grandchild")

      tabbed.map(&.depth).should eq([0, 1, 2])
      tabbed.map(&.depth).should eq(spaced.map(&.depth))
      tabbed.map(&.parent_line).should eq(spaced.map(&.parent_line))
      # A tab and four spaces at the same level are siblings, not a
      # parent and a child -- the case counting characters gets wrong.
      Burl::Tasks.of_body(1_i64, "Chores", "Parent\n\tOne\n    Two")
        .map(&.parent_line).should eq([nil, 0, 0])
    end

    it "does not let a blank line break the relation" do
      # A blank line is a paragraph break in somebody's file and says
      # nothing about structure; treating it as a terminator would make
      # an indent's meaning depend on something invisible.
      tasks = Burl::Tasks.of_body(1_i64, "Chores", "Plan the trip\n\n    Book flights\n")
      tasks.map(&.line).should eq([0, 2])
      tasks.map(&.parent_line).should eq([nil, 0])
    end

    it "rolls up the done children of a parent" do
      body = "Plan the trip\n    x 2026-08-01 Book flights\n    x 2026-08-02 Pack\n    Insure it\n"
      parent = Burl::Tasks.of_body(1_i64, "Chores", body).first

      parent.children.should eq(3)
      parent.open_children.should eq(1)
      # #291's implied dependency, named once so no caller restates the
      # rule -- and reported rather than enforced: nothing in burl
      # refuses to complete this task.
      parent.blocked?.should be_true
      parent.done.should be_false
    end

    it "keeps the nesting a fact about the note, not about the listing" do
      # The filters run *after* the nesting is computed, and this is the
      # assertion that pins the order: filtering to the open tasks drops
      # the parent, and the child that survives still knows it has one.
      # A listing that renested what it kept would report a structure
      # the file does not have.
      body = "x 2026-08-01 Plan the trip\n    Book flights\n"
      open = Burl::Tasks.of_body(1_i64, "Chores", body, done: false)

      open.map(&.line).should eq([1])
      open.first.parent_line.should eq(0)
      open.first.depth.should eq(1)
    end

    it "asks cmark for a markdown item's parent, not the leading whitespace" do
      body = "- [ ] parent\n  - [x] child\n    - [ ] grandchild\n- [ ] sibling\n"
      tasks = Burl::Tasks.of_body(1_i64, "Plan", body, "markdown")

      tasks.map(&.depth).should eq([0, 1, 2, 0])
      tasks.map(&.parent_line).should eq([nil, 0, 1, nil])
      tasks.map(&.children).should eq([1, 1, 0, 0])
      # The child is ticked, so the parent is not blocked by it.
      tasks.map(&.open_children).should eq([0, 1, 0, 0])
    end

    it "follows markdown's own rule where whitespace would disagree" do
      # One space of indent under a `- ` marker is a **sibling** in
      # CommonMark -- the marker's content column is two -- and cmark is
      # what draws this file in burl's reading view. Measuring the
      # indent here would answer 1 > 0 and call it a child, so this is
      # the case where the two rules actually differ, and burl reports
      # the one the screen shows.
      tasks = Burl::Tasks.of_body(1_i64, "Plan", "- [ ] one\n - [ ] two\n", "markdown")

      tasks.map(&.line).should eq([0, 1])
      tasks.map(&.parent_line).should eq([nil, nil])
      tasks.map(&.depth).should eq([0, 0])
    end

    it "gives a checkbox under a plain bullet no parent" do
      # The relation is between *tasks*. A plain list item is not one,
      # so nothing encloses this checkbox and it is a root -- which is
      # what "the nearest task enclosing it" says when there is none.
      tasks = Burl::Tasks.of_body(1_i64, "Plan", "- shopping\n  - [ ] milk\n", "markdown")

      tasks.map(&.line).should eq([1])
      tasks.first.parent_line.should be_nil
      tasks.first.depth.should eq(0)
    end

    it "puts the nesting on the wire for both front-ends" do
      # `Task#to_json` is the one spelling `burl_task_list` and
      # `burl-backend tasks` both write, so the fields are asserted here
      # rather than in either front-end's spec.
      tasks = Burl::Tasks.of_body(1_i64, "Chores", "Plan\n    Book\n")
      parent = JSON.parse(tasks[0].to_json)
      child = JSON.parse(tasks[1].to_json)

      parent["depth"].as_i.should eq(0)
      parent["parent_line"].raw.should be_nil
      parent["children"].as_i.should eq(1)
      parent["open_children"].as_i.should eq(1)
      # Reported for every task, never omitted: a key that comes and
      # goes reads as schema drift rather than as "no parent".
      child["parent_line"].as_i.should eq(0)
      child["depth"].as_i.should eq(1)
      child["children"].as_i.should eq(0)
      child["open_children"].as_i.should eq(0)
    end
  end
end

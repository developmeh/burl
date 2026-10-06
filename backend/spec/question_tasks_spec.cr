require "./spec_helper"
require "../src/burl/mcp"

# Plan 308, slice 2: a question is one task. A heading marked `{single}`
# or `{multi}` over a checkbox list is read by burl-md, listed as **one**
# task on its heading line and done once answered, and its options are
# not tasks of their own. Its options are never adopted: no task writer
# stamps a date on one.
#
# Every body here carries an ordinary checkbox beside the question. It is
# the positive control: a rule that stopped burl reading or stamping
# boxes at all would pass every absence assertion below, and fails the
# ordinary box's.
private QUESTION_BODY = <<-BODY
  ## Ship it? {single}

  - [ ] Yes
  - [ ] No
  - [ ] Later

  ## Also

  - [ ] write the ADR
  BODY

private def question_tasks(body : String) : Array(Burl::Tasks::Task)
  Burl::Tasks.of_body(7_i64, "Plan", body, "markdown")
end

describe "a question as a task (plan 308, slice 2)" do
  describe "Tasks.of_body" do
    it "lists a three-option question as one open task on its heading line" do
      tasks = question_tasks(QUESTION_BODY)

      tasks.map(&.line).should eq([0, 8])
      question = tasks[0]
      question.question.should_not be_nil
      question.done.should be_false
      question.text.should eq("Ship it?")
      question.raw.should eq("## Ship it? {single}")
      question.adopted?.should be_false
      # The options are its answer, not tasks.
      (2..4).each { |line| tasks.any? { |t| t.line == line }.should be_false }
      # The control: the ordinary box beside it is still a task.
      tasks[1].text.should eq("write the ADR")
      tasks[1].question.should be_nil
    end

    it "closes the question when an option is chosen" do
      question = BurlMd.questions(QUESTION_BODY).first
      body = BurlMd.apply(QUESTION_BODY, BurlMd.answer(QUESTION_BODY, question, 1))

      tasks = question_tasks(body)
      tasks.map(&.line).should eq([0, 8])
      tasks[0].done.should be_true
      tasks[1].done.should be_false
      # The answer line is written as burl-md writes it: no date.
      Burl::Blocks.split(body)[3].should eq("- [x] No")
    end

    it "lists every box under a heading with no marker, as before" do
      body = QUESTION_BODY.sub(" {single}", "")
      tasks = question_tasks(body)

      tasks.map(&.line).should eq([2, 3, 4, 8])
      tasks.all? { |t| t.question.nil? }.should be_true
    end

    it "keeps a box nested under an option, under the question, and the answered question done" do
      # The coordinator's ruling (B), 2026-10-05: a box a person wrote
      # never vanishes from the task list. cmark makes the option its
      # parent; the option is no longer a task, so the box is re-pointed
      # at the heading. The question is done because it is answered; the
      # subtask is open, and the question reports it as an open child.
      body = "## Ship it? {single}\n\n- [x] Yes\n  - [ ] tell the team\n- [ ] No\n"
      tasks = question_tasks(body)

      tasks.map(&.line).should eq([0, 3])
      question, subtask = tasks
      question.done.should be_true
      question.children.should eq(1)
      question.open_children.should eq(1)
      subtask.done.should be_false
      subtask.parent_line.should eq(0)
      subtask.depth.should eq(1)
    end

    # Slice 2 had this open; Paul ruled it done-and-labelled on
    # 2026-10-05 (plan 308, Q5c). The label is `question.state`.
    it "counts an invalid question as done, labelled invalid" do
      body = QUESTION_BODY.sub("- [ ] Yes", "- [x] Yes").sub("- [ ] No", "- [x] No")
      question = question_tasks(body).first

      question.question.not_nil!.question.state.should eq(BurlMd::State::Invalid)
      question.done.should be_true
    end

    it "answers the done filter and none of the vocabulary filters" do
      question = BurlMd.questions(QUESTION_BODY).first
      answered = BurlMd.apply(QUESTION_BODY, BurlMd.answer(QUESTION_BODY, question, 0))

      Burl::Tasks.of_body(7_i64, "Plan", answered, "markdown", done: true).map(&.line).should eq([0])
      Burl::Tasks.of_body(7_i64, "Plan", answered, "markdown", done: false).map(&.line).should eq([8])
      Burl::Tasks.of_body(7_i64, "Plan", "## Ship +it? {single}\n\n- [ ] Yes\n",
        "markdown", project: "it").should be_empty
    end

    it "never adopts a question, even one whose heading begins with a date" do
      # A `## ` heading never parses with a todo.txt creation date, so an
      # ATX question cannot test this. A setext heading's first line is
      # bare text, and `2026-10-01 Ship it? {single}` reads as created on
      # the 1st -- adopted, and open to the vocabulary filters, unless
      # `#adopted?` refuses a question outright.
      body = "2026-10-01 Ship it? +release {single}\n===\n\n- [ ] Yes\n- [ ] No\n"
      question = question_tasks(body).first

      question.question.should_not be_nil
      question.sentinel_todo.creation_date.should_not be_nil
      question.adopted?.should be_false
      Burl::Tasks.of_body(7_i64, "Plan", body, "markdown", project: "release").should be_empty
    end

    it "keeps the sentinel identity for a question" do
      question = question_tasks(QUESTION_BODY).first
      (question.sentinel + question.sentinel_todo.to_line).should eq(question.raw)
    end

    it "puts a question key on every row, null for an ordinary task" do
      rows = question_tasks(QUESTION_BODY).map { |t| JSON.parse(t.to_json) }

      rows[0]["question"]["kind"].should eq("single")
      rows[0]["question"]["state"].should eq("unanswered")
      rows[0]["question"]["problem"].raw.should be_nil
      rows[0]["adopted"].should be_false
      rows[1]["question"].raw.should be_nil
    end
  end

  describe "Tasks.answer_lines" do
    it "names the options and nothing else" do
      Burl::Tasks.answer_lines(QUESTION_BODY).to_a.sort.should eq([2, 3, 4])
    end
  end

  # Path 3 of the scan audit: a tick through an embed.
  describe "TaskWrite#complete_line" do
    it "refuses a question's option and writes nothing; an ordinary box is still stamped" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Plan", QUESTION_BODY, format: "markdown")
        ids = notes.blocks.of(note.id).map(&.stable_id)
        write = Burl::TaskWrite.new(notes)

        refused = write.complete_line(ids[3], "- [ ] No", "2026-10-05", infer_creation: false)
        refused.status.should eq(Burl::TaskWrite::Status::Missing)
        notes.find(note.id).not_nil!.body.should eq(QUESTION_BODY)

        control = write.complete_line(ids[8], "- [ ] write the ADR", "2026-10-05", infer_creation: false)
        control.status.should eq(Burl::TaskWrite::Status::Written)
        control.after.should eq("- [x] 2026-10-05 2026-10-05 write the ADR")
      end
    end
  end

  # Path 4 of the scan audit: the MCP write tools, all through `#task_at`.
  describe "burl_task_complete" do
    it "refuses a question's heading and its options, and writes nothing" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        tools = Burl::MCP::Tools.new(notes, db)
        note = notes.create(nil, "Plan", QUESTION_BODY, format: "markdown")

        expect_raises(Burl::MCP::Tools::ToolFailure, /Line 0 of note #{note.id} is the question "Ship it\?"/) do
          tools.call("burl_task_complete", JSON.parse(%({"note_id":#{note.id},"line":0})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /Line 3 of note #{note.id} is an option of the question on line 0/) do
          tools.call("burl_task_complete", JSON.parse(%({"note_id":#{note.id},"line":3})))
        end
        notes.find(note.id).not_nil!.body.should eq(QUESTION_BODY)
      end
    end

    it "still stamps an ordinary adopted box in the same note" do
      # MCP stamps a completion date only on an ADOPTED box
      # (`MarkdownFlush.set_done`); it ticks an unadopted one bare
      # (`MarkdownTasks.set_checked`). So the control is a dated box --
      # an undated one would show no stamp whether the rule held or not.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        tools = Burl::MCP::Tools.new(notes, db)
        body = QUESTION_BODY.sub("- [ ] write the ADR", "- [ ] 2026-10-01 write the ADR")
        note = notes.create(nil, "Plan", body, format: "markdown")

        tools.call("burl_task_complete", JSON.parse(%({"note_id":#{note.id},"line":8})))

        line = Burl::Blocks.split(notes.find(note.id).not_nil!.body)[8]
        line.should match(/\A- \[x\] \d{4}-\d{2}-\d{2} 2026-10-01 write the ADR\z/)
      end
    end
  end
end

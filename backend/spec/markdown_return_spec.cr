require "./spec_helper"
require "./support/recipe_wire"

# A carriage return inside a line is no line end to burl, so a task after
# one is read, and written, on its own line. Helpers are prefixed `mr_`.

private MR_BODY = "alpha\rbeta\n\n- [ ] one\n- [ ] two\n- [ ] three"

private def mr_with(&)
  with_wire do |_, notes, tools|
    note = notes.create(nil, "Return", body: MR_BODY, format: "markdown")
    yield notes, tools, note
  end
end

# The task lines of the note, each without its dates.
private def mr_lines(notes : Burl::Notes, note : Burl::Note) : Array(String)
  wire_body(notes, note.id).split('\n')[2..].map(&.gsub(/\d{4}-\d{2}-\d{2} /, ""))
end

describe "a markdown note with a carriage return inside a line" do
  it "lists each task on its own line, with its own words" do
    Burl::Tasks.of_body(1_i64, "N", MR_BODY, "markdown").map { |task| {task.line, task.text} }
      .should eq([{2, "one"}, {3, "two"}, {4, "three"}])
  end

  it "ticks the task asked for" do
    mr_with do |notes, tools, note|
      tools.call("burl_task_complete", JSON.parse(%({"note_id":#{note.id},"line":2})))
      mr_lines(notes, note).should eq(["- [x] one", "- [ ] two", "- [ ] three"])
    end
  end

  it "has a recipe change each task in its own words" do
    mr_with do |notes, tools, note|
      answer = wire_run(tools, wire_recipe("Tasks of [[Return]] as t", %(Set priority of t to "A")),
        base: wire_base(tools, note.id))
      answer.error.should be_false
      mr_lines(notes, note).should eq(["- [ ] (A) one", "- [ ] (A) two", "- [ ] (A) three"])
    end
  end

  it "reads a question after one on its own lines" do
    questions = BurlMd.questions("alpha\rbeta\n\n## Which? {single}\n\n- [ ] this\n- [ ] that")
    questions.map { |q| {q.line, q.items.map(&.line)} }.should eq([{2, [4, 5]}])
  end

  it "reads tasks and questions in a body that is not UTF-8" do
    {"\xFF\n\n- [ ] one", "\xFF\ralpha\n\n- [ ] one"}.each do |body|
      Burl::Tasks.of_body(1_i64, "N", body, "markdown").map { |task| {task.line, task.text} }.should eq([{2, "one"}])
      BurlMd.questions(body).should be_empty
    end
  end
end

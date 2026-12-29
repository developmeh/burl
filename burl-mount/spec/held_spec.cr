require "spec"
require "../src/burl_mount/held"

private alias Held = Burl::Mount::Held
private alias Line = Burl::Mount::Given::Line

private def note_of(*texts : String) : Array(Burl::Mount::SaveBase::Line)
  texts.to_a.map_with_index { |text, i| {"l#{i}", text} }
end

private def lines_of(note : Array(Burl::Mount::SaveBase::Line)) : Array(Line)
  note.map { |(id, text)| {id.as(String?), text} }
end

private def hold(saved : Array(Line), note, base) : Held::Result
  n = 0
  Held.questions(saved, note, base, -> { "new#{n += 1}" })
end

private def texts(result : Held::Result) : Array(String)
  result.lines.map(&.[1])
end

describe Burl::Mount::Held do
  open = note_of("## Tea? {single}", "", "- [ ] yes", "- [ ] no")
  answered = note_of("## Tea? {single}", "", "- [x] yes", "- [ ] no")

  it "takes a tick in an open question out, and the ticked line waits" do
    saved = lines_of(open)
    saved[2] = {"l2", "- [x] yes"}
    result = hold(saved, open, open)
    texts(result).should eq ["## Tea? {single}", "", "- [ ] yes", "- [ ] no"]
    result.waiting.should eq [Held::Waiting.new("l2", "- [ ] yes", "- [x] yes")]
  end

  it "lets the wording of an open question change" do
    saved = lines_of(open)
    saved[2] = {"l2", "- [ ] yes please"}
    result = hold(saved, open, open)
    texts(result)[2].should eq "- [ ] yes please"
    result.waiting.should be_empty
  end

  it "keeps an answered question as it is, whatever the file says" do
    saved = lines_of(answered)
    saved[0] = {"l0", "## Coffee? {single}"}
    saved[2] = {"l2", "- [ ] yes"}
    saved[3] = {"l3", "- [x] no"}
    result = hold(saved, answered, answered)
    texts(result).should eq answered.map(&.[1])
    result.waiting.map(&.text).should eq ["## Coffee? {single}", "- [ ] yes", "- [x] no"]
  end

  it "keeps an answer given since the saver read, with no card for what it left alone" do
    result = hold(lines_of(open), answered, open)
    texts(result).should eq answered.map(&.[1])
    result.waiting.should be_empty
  end

  it "puts back an answered option the file left out" do
    saved = lines_of(answered)
    saved.delete_at(2)
    result = hold(saved, answered, answered)
    texts(result).should eq answered.map(&.[1])
    result.restored.should eq 1
  end

  it "puts a line written inside an answered question above its heading" do
    saved = lines_of(answered)
    saved.insert(1, {nil.as(String?), "only the green one"})
    saved.insert(4, {nil.as(String?), "  - and no milk"})
    texts(hold(saved, answered, answered)).should eq [
      "only the green one", "  - and no milk", "## Tea? {single}", "", "- [x] yes", "- [ ] no",
    ]
    Held.kept(saved, answered, answered).lines.map(&.[1]).should eq texts(hold(saved, answered, answered))
  end

  it "holds every line of a heading that is wrapped over several" do
    note = note_of("Which tea", "do we want? {single}", "---", "", "- [x] green", "- [ ] black")
    saved = lines_of(note)
    saved[1] = {"l1", "do we not want? {single}"}
    result = hold(saved, note, note)
    texts(result).should eq note.map(&.[1])
    result.waiting.map(&.text).should eq ["do we not want? {single}"]
  end

  it "puts a ticked task the file moved into an answered question above its heading" do
    note = note_of("- [x] buy cups", "", "## Tea? {single}", "", "- [x] green", "- [ ] black")
    saved = lines_of(note)
    saved.push(saved.shift)
    result = hold(saved, note, note)
    texts(result).should eq ["", "- [x] buy cups", "## Tea? {single}", "", "- [x] green", "- [ ] black"]
    result.waiting.should be_empty
    result.options.should eq 0
    kept = Held.kept(saved, note, note)
    kept.lines.map(&.[1]).should eq texts(result)
    kept.dropped.should eq 0
  end

  it "logs a done task above a question that was answered after the file was read" do
    read = note_of("- [x] buy cups", "", "## Tea? {single}", "", "- [ ] green", "- [ ] black")
    now = note_of("- [x] buy cups", "", "## Tea? {single}", "", "- [x] green", "- [ ] black")
    saved = lines_of(read)
    saved.push(saved.shift)
    kept = Held.kept(saved, read, now)
    kept.lines.map(&.[1]).should eq ["", "- [x] buy cups", "## Tea? {single}", "", "- [ ] green", "- [ ] black"]
    kept.dropped.should eq 0
  end

  it "leaves a new option in an answered question unticked, and counts it" do
    saved = lines_of(answered) + [{nil.as(String?), "- [ ] later"}]
    result = hold(saved, answered, answered)
    texts(result).should eq answered.map(&.[1]) + ["- [ ] later"]
    result.options.should eq 1
    hold(lines_of(answered), answered, answered).options.should eq 0

    ticked = hold(lines_of(answered) + [{nil.as(String?), "- [x] later"}], answered, answered)
    texts(ticked).should eq answered.map(&.[1]) + ["- [ ] later"]
    ticked.options.should eq 1
    ticked.waiting.map(&.text).should eq ["- [x] later"]
  end

  it "lets the whole of an answered question go" do
    result = hold([{nil, "gone"}] of Line, answered, answered)
    texts(result).should eq ["gone"]
    result.restored.should eq 0
  end

  it "writes a new question that arrives ticked with an empty box" do
    note = note_of("hello")
    saved = [{"l0", "hello"}, {nil, "## Tea? {single}"}, {nil, "- [x] yes"}] of Line
    result = hold(saved, note, note)
    texts(result).should eq ["hello", "## Tea? {single}", "- [ ] yes"]
    result.lines[2][0].should eq "new1"
    result.waiting.should eq [Held::Waiting.new("new1", nil, "- [x] yes")]
  end

  it "holds a typed answer" do
    note = note_of("## Name? {single}", "", "- [ ] ___")
    saved = lines_of(note)
    saved[2] = {"l2", "- [x] Sam"}
    result = hold(saved, note, note)
    texts(result)[2].should eq "- [ ] ___"
    result.waiting.map(&.text).should eq ["- [x] Sam"]
  end

  it "does not make an answer of a ticked task" do
    note = note_of("## Chores", "", "- [x] dishes")
    saved = lines_of(note)
    saved[0] = {"l0", "## Chores {multi}"}
    result = hold(saved, note, note)
    texts(result).should eq note.map(&.[1])
    result.waiting.map(&.text).should eq ["## Chores {multi}"]
  end

  it "leaves a task list alone" do
    note = note_of("- [ ] dishes")
    result = hold([{"l0", "- [x] dishes"}] of Line, note, note)
    texts(result).should eq ["- [x] dishes"]
    result.waiting.should be_empty
  end

  describe ".keep_moves" do
    base = note_of("a", "b", "c")
    moved = [base[2], base[0], base[1]]

    it "keeps a move made elsewhere when the saver moved nothing" do
      saved = [{"l0", "a"}, {"l1", "B"}, {nil, "after b"}, {"l2", "c"}] of Line
      Held.keep_moves(saved, base, moved).map(&.[1]).should eq ["c", "a", "B", "after b"]
    end

    it "takes the saver's order when the saver moved a line" do
      saved = [{"l1", "b"}, {"l0", "a"}, {"l2", "c"}] of Line
      Held.keep_moves(saved, base, moved).should eq saved
    end
  end
end

describe "Burl::Mount::Held.kept" do
  answered = note_of("## Tea? {single}", "", "- [x] yes", "- [ ] no")
  open = note_of("## Tea? {single}", "", "- [ ] yes", "- [ ] no")

  it "puts every line of a question in as the saver was given it" do
    saved = [{"l0", "## Coffee? {single}"}, {"l1", ""}, {"l3", "- [ ] never"}] of Line
    kept = Held.kept(saved, open, answered)
    kept.lines.map(&.[1]).should eq open.map(&.[1])
    kept.dropped.should eq 0
  end

  it "carries no tick the saver was not given" do
    saved = lines_of(open)
    saved[2] = {"l2", "- [x] yes"}
    kept = Held.kept(saved, open, open)
    kept.lines.map(&.[1]).should eq open.map(&.[1])
    kept.dropped.should eq 1
  end

  it "gives a new question empty boxes" do
    note = note_of("hello")
    saved = [{"l0", "hello"}, {"n1", "## Tea? {single}"}, {"n2", "- [x] yes"}] of Line
    kept = Held.kept(saved, note, note)
    kept.lines.map(&.[1]).should eq ["hello", "## Tea? {single}", "- [ ] yes"]
    kept.dropped.should eq 1
  end

  it "with nothing known, takes the note's box for a line alike but for it" do
    saved = lines_of(answered)
    saved[3] = {"l3", "- [x] no"}
    kept = Held.kept(saved, nil, answered)
    kept.lines.map(&.[1]).should eq answered.map(&.[1])
    kept.dropped.should eq 1
  end

  it "with nothing known, empties a tick on other words" do
    saved = lines_of(answered)
    saved[2] = {"l2", "- [x] yes please"}
    kept = Held.kept(saved, nil, answered)
    kept.lines[2][1].should eq "- [ ] yes please"
    kept.dropped.should eq 1
  end
end

# The questions the lines read as answered, with their answers.
private def answered_in(lines : Array(Line)) : Array({String, Array(String)})
  BurlMd.questions(lines.map(&.[1]).join('\n')).compact_map do |question|
    {question.title, question.answers} unless question.answers.empty?
  end
end

describe "Burl::Mount::Held, a tick and the question it stands under" do
  note = note_of("## Tea? {single}", "- [x] yes", "- [ ] no", "## Dog? {single}",
    "- [ ] sure", "- [ ] never")
  lines = lines_of(note)
  new_heading = lines.dup.insert(1, {nil.as(String?), "## Cats? {single}"})
  moved_option = [0, 2, 3, 4, 1, 5].map { |i| lines[i] }
  moved_heading = [0, 3, 1, 2, 4, 5].map { |i| lines[i] }

  { {"a new heading above an answered option", new_heading},
   {"an answered option under another open question", moved_option},
   {"another question's heading above an answered option", moved_heading},
  }.each do |(what, saved)|
    it "leaves the answer with its own question: #{what}" do
      answered_in(hold(saved, note, note).lines).should eq [{"Tea?", ["yes"]}]
    end

    it "leaves the answer with its own question in the write log: #{what}" do
      answered_in(Held.kept(saved, note, note).lines).should eq [{"Tea?", ["yes"]}]
    end

    it "puts no answer under another question with nothing known of the read: #{what}" do
      others = answered_in(Held.kept(saved, nil, note).lines).reject { |(title, _)| title == "Tea?" }
      others.should be_empty
    end
  end

  it "makes no answer of a ticked task moved under an open question" do
    tasks = note_of("- [x] fed the cat", "", "## Dog? {single}", "- [ ] sure", "- [ ] never")
    saved = [1, 2, 3, 0, 4].map { |i| lines_of(tasks)[i] }
    answered_in(hold(saved, tasks, tasks).lines).should be_empty
    answered_in(Held.kept(saved, tasks, tasks).lines).should be_empty
  end
end

require "./spec_helper"

# A line that is not UTF-8 is no task and no question, and the lines beside
# it are read. Helpers are prefixed `mb_`.

private def mb_tasks(body : String, format : String = "markdown") : Array(Int32)
  Burl::Tasks.of_body(1_i64, "N", body, format).map do |task|
    task.sentinel_todo
    task.done
    task.line
  end
end

describe "a line that is not UTF-8" do
  {"- [ ] a\xFF", "- [x] \xFF b", "- [ ] a ___ \xFF"}.each do |line|
    it "is no task: #{line.scrub.inspect}" do
      mb_tasks("#{line}\n- [ ] two").should eq([1])
    end
  end

  it "keeps the task above bytes on a line under it" do
    mb_tasks("- [ ] one\n  \xFF more").should eq([0])
  end

  it "is no option, and the other options are read" do
    questions = BurlMd.questions("## Which? {single}\n\n- [ ] a\xFF\n- [ ] b")
    questions.map { |q| q.items.map(&.line) }.should eq([[3]])
    mb_tasks("## Which? {single}\n\n- [ ] a\xFF\n- [ ] b\n\n- [ ] later").should contain(5)
  end

  it "is no question's heading" do
    BurlMd.questions("## Which\xFF? {single}\n\n- [ ] a").should be_empty
    mb_tasks("## Which\xFF? {single}\n\n- [ ] a").should eq([2])
  end

  it "is no card and no board" do
    board = BurlMd.boards("## B {board: A}\n- [ ] a\xFF col:A\n- [ ] b col:A").first
    board.columns.first.cards.map(&.line).should eq([2])
    BurlMd.boards("## B\xFF {board: A}\n- [ ] a col:A").should be_empty
  end
end

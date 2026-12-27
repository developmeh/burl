require "./spec_helper"

# A markdown body's task is an item with its box on its own first line: the
# line a writer changes. Helpers are prefixed `mtl_`.

private def mtl_tasks(body : String) : Array({Int32, String})
  # A question is a task on its heading line, which holds no box.
  Burl::Tasks.of_body(1_i64, "N", body, "markdown").reject(&.question).map do |task|
    task.sentinel_todo
    task.done
    {task.line, task.raw}
  end
end

private MTL_PREFIXES = {"", "", "  ", "    ", "      ", "> "}
private MTL_MARKERS  = {"- ", "- ", "* ", "+ ", "1. ", "2) ", ""}
private MTL_BOXES    = {"[ ] ", "[x] ", "[X] ", "[ ]  ", "[ ]", ""}
private MTL_WORDS    = {"one", "**b**", "`", "``", "```", "~~~", "# h", "## Which? {single}", "> q", "|",
                        "| --- |", "<div>", "<!--", "-->", "=", "---", "- - -", "-", "+", "1.", "[a]",
                        "[x]", "[[P]]", "[a]: http://x", "[^1]: n", "a\\", "", "   ", "a\tb", "a\r",
                        "\v", "\f", "see [x]"}

private def mtl_line(random : Random) : String
  return MTL_WORDS.sample(random) if random.rand < 0.3
  "#{MTL_PREFIXES.sample(random)}#{MTL_MARKERS.sample(random)}#{MTL_BOXES.sample(random)}#{MTL_WORDS.sample(random)}"
end

describe "a markdown body's tasks" do
  # A box line under a quoted item is that quote's text.
  {
    "- > q\n      - [ ] ```", "* > q\n      - [ ] # h", "- > q\n      1. [ ] ~~~",
    "+ > q\n      - [ ]    ", "- > q\n      - [x] ## Which? {single}", "- > q\n      - [ ] one",
  }.each do |body|
    it "finds none in #{body.inspect}" do
      mtl_tasks(body).should be_empty
    end
  end

  it "finds the others beside such lines" do
    mtl_tasks("- [ ] first\n- > q\n      - [ ] ```\n- [x] last").map(&.[0]).should eq([0, 3])
  end

  {1_u64, 2_u64, 3_u64, 4_u64}.each do |seed|
    it "reads 2,000 random notes, each task on a line with its box, seed #{seed}" do
      random = Random.new(seed)
      read = 0
      2_000.times do
        body = Array.new(random.rand(1..7)) { mtl_line(random) }.join('\n')
        begin
          tasks = mtl_tasks(body)
        rescue ex
          fail "seed #{seed}: #{body.inspect} raised #{ex.message}"
        end
        tasks.each do |line, raw|
          {body, raw}.should eq({body, body.split('\n')[line]})
          {body, Burl::MarkdownTasks::SENTINEL.matches?(raw)}.should eq({body, true})
          read += 1
        end
      end
      read.should be > 500
    end
  end
end

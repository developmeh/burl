require "./spec_helper"
require "./support/recipe_wire"

# A list call keeps a todo.txt note's tasks, and the index of a table found
# by its name, so that a step does not read the whole note for each item.
# **A kept one that is wrong writes to the wrong task or table**, so every
# answer here is held beside one read afresh from the lines. Helpers are
# prefixed `wr_`.

private WR_TABLES = "## Suppliers\n\n| Who | Due |\n| --- | --- |\n| a |  |\n\n" \
                    "## Other\n\n| X |\n| --- |\n| b |"
private WR_NAMES = {"Suppliers", "suppliers", "Other", "Third"}

private WR_TASKS = "(A) one +p\n  sub a\n  (B) sub b\n(B) two\nthree\n\n(C) four"

private def wr_list(body : String, format : String, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "N", body: body, format: format)
    notes.atomically do
      notes.paging { yield notes, notes.pages.not_nil!, note }
    end
  end
end

# `count` lines at `at` give way to `texts`, as a step's write does.
private def wr_splice(pages : Burl::Verbs::Pages, note : Burl::Note, at : Int32, count : Int32, *texts : String) : Nil
  pages.splice(note.id, [{note.id, at, count, texts.to_a.map(&.as(String))}])
end

private def wr_cut(pages : Burl::Verbs::Pages, note : Burl::Note, at : Int32, count : Int32) : Nil
  pages.splice(note.id, [{note.id, at, count, [] of String}])
end

private def wr_at(pages : Burl::Verbs::Pages, note : Burl::Note, text : String) : Int32
  pages.index(note.id, text) || raise "no line reads #{text.inspect}"
end

private def wr_kept_table(notes : Burl::Notes, note : Burl::Note, name : String) : String
  Burl::Verbs.table_index(notes, note, Burl::Verbs::Args.new(JSON.parse({"tb" => name}.to_json))).to_s
rescue Burl::Verbs::Refused | Burl::Verbs::NotThere
  "none"
end

private def wr_fresh_table(pages : Burl::Verbs::Pages, note : Burl::Note, name : String) : String
  finding = Burl::TableNames.find(pages.lines(note.id), name)
  finding.status.found? ? finding.index.to_s : "none"
end

# Every name, asked twice: the second time of whatever the first one kept.
private def wr_tables_agree(notes, pages, note) : Nil
  2.times do
    WR_NAMES.each do |name|
      {name, wr_kept_table(notes, note, name)}.should eq({name, wr_fresh_table(pages, note, name)})
    end
  end
end

private def wr_said(tasks : Array(Burl::Tasks::Task))
  tasks.map do |t|
    {t.line, t.raw, t.depth, t.parent_line, t.children, t.open_children, t.done,
     t.markdown.try { |m| {m.text, m.checked, m.parent_line} }}
  end
end

# What `breaks?` has to answer, worked out from the whole level.
private def wr_breaks(all : Array(Burl::Tasks::Task), task : Burl::Tasks::Task, value : Char?) : Bool
  level = all.select { |other| other.parent_line == task.parent_line }
  before = level.compact_map(&.sentinel_todo.priority)
  after = level.compact_map { |other| other.line == task.line ? value : other.sentinel_todo.priority }
  Burl::Tasks.breaks_priority_order?(before, after)
end

# The kept order of each level beside the whole level, for every task.
private def wr_orders_agree(pages, note, all : Array(Burl::Tasks::Task)) : Nil
  kept = pages.priorities(note, all)
  all.each do |task|
    {'A', 'B', 'C', 'Z', nil}.each do |value|
      {task.line, value, kept.breaks?(task.parent_line, task.line, value)}.should eq(
        {task.line, value, wr_breaks(all, task, value)})
    end
  end
end

private def wr_tasks_agree(notes, pages, note) : Nil
  lines = pages.lines(note.id)
  all = Burl::Verbs::TaskLines.all(notes, note, lines)
  wr_said(all).should eq(wr_said(Burl::Verbs::TaskLines.tasks(note, Burl::Blocks.join(lines.map(&.[1])))))
  wr_orders_agree(pages, note, all)
end

private def wr_reads(&) : Int32
  before = Burl::Verbs::Pages.whole_reads
  yield
  Burl::Verbs::Pages.whole_reads - before
end

describe "a table named, kept through a list" do
  it "is not read again for a row under a table's last" do
    wr_list(WR_TABLES, "markdown") do |notes, pages, note|
      wr_tables_agree(notes, pages, note)
      pages.table_end(note.id, 0)
      reads = wr_reads do
        20.times do |i|
          index = wr_kept_table(notes, note, "Suppliers").to_i
          last = pages.table_end(note.id, index).not_nil!.last
          wr_splice(pages, note, last + 1, 0, "| row #{i} |  |")
        end
      end
      reads.should eq(0)
      wr_tables_agree(notes, pages, note)
    end
  end

  # Each change, made with every name already kept.
  {
    "a row that holds a heading's words" => ->(pages : Burl::Verbs::Pages, note : Burl::Note) {
      wr_splice(pages, note, wr_at(pages, note, "| a |  |") + 1, 0, "| ## Third | \\|---\\| |")
    },
    "a heading under a table's last row" => ->(pages : Burl::Verbs::Pages, note : Burl::Note) {
      wr_splice(pages, note, wr_at(pages, note, "| a |  |") + 1, 0, "## Third")
    },
    "a line like a table's rule under a row" => ->(pages : Burl::Verbs::Pages, note : Burl::Note) {
      wr_splice(pages, note, wr_at(pages, note, "| a |  |") + 1, 0, "|---|---|")
    },
    "a table renamed" => ->(pages : Burl::Verbs::Pages, note : Burl::Note) {
      wr_splice(pages, note, wr_at(pages, note, "## Other"), 1, "## Third")
    },
    "two tables of one name" => ->(pages : Burl::Verbs::Pages, note : Burl::Note) {
      wr_splice(pages, note, wr_at(pages, note, "## Other"), 1, "## Suppliers")
    },
    "a table added before the others" => ->(pages : Burl::Verbs::Pages, note : Burl::Note) {
      wr_splice(pages, note, 0, 0, "## Third", "", "| Y |", "| --- |", "")
    },
    "a table removed" => ->(pages : Burl::Verbs::Pages, note : Burl::Note) {
      wr_cut(pages, note, 0, 6)
    },
    "a heading removed" => ->(pages : Burl::Verbs::Pages, note : Burl::Note) {
      wr_cut(pages, note, wr_at(pages, note, "## Suppliers"), 1)
    },
  }.each do |what, change|
    it "agrees with a fresh read after #{what}" do
      wr_list(WR_TABLES, "markdown") do |notes, pages, note|
        wr_tables_agree(notes, pages, note)
        pages.table_end(note.id, 0)
        pages.table_end(note.id, 1)
        change.call(pages, note)
        wr_tables_agree(notes, pages, note)
      end
    end
  end
end

describe "a todo.txt note's tasks, kept through a list" do
  it "are not read again when one line replaces one at its indent" do
    wr_list(WR_TASKS, "todotxt") do |notes, pages, note|
      wr_tasks_agree(notes, pages, note)
      reads = wr_reads do
        {
          {"(B) two", "(A) two"},
          {"three", "another task altogether due:2026-12-31"},
          {"  sub a", "  x 2026-12-27 2026-12-01 sub a"},
          {"  x 2026-12-27 2026-12-01 sub a", "  sub a again"},
          {"(C) four", "x 2026-12-27 2026-12-01 (C) four"},
        }.each do |was, now|
          wr_splice(pages, note, wr_at(pages, note, was), 1, now)
          wr_said(pages.tasks(note)).should eq(
            wr_said(Burl::Verbs::TaskLines.tasks(note, Burl::Blocks.join(pages.lines(note.id).map(&.[1])))))
        end
      end
      reads.should eq(0)
    end
  end

  {
    "a task indented further"  => {"  (B) sub b", 1, ["    (B) sub b"]},
    "a subtask brought out"    => {"  sub a", 1, ["sub a"]},
    "a task made a blank line" => {"(B) two", 1, [""]},
    "a blank line made a task" => {"", 1, ["  five"]},
    "a task added"             => {"(B) two", 0, ["  five"]},
    "a task taken out"         => {"(A) one +p", 1, [] of String},
    "one task replaced by two" => {"three", 1, ["three", "  under three"]},
  }.each do |what, (at, count, texts)|
    it "agree with a fresh read after #{what}" do
      wr_list(WR_TASKS, "todotxt") do |notes, pages, note|
        wr_tasks_agree(notes, pages, note)
        pages.splice(note.id, [{note.id, wr_at(pages, note, at), count, texts}])
        wr_tasks_agree(notes, pages, note)
      end
    end
  end
end

private WR_LIST = "- [ ] one\n  - [ ] sub\n  - [x] other\n- [ ] two"

# What a change to `line` of `body` is, when the line comes to read `now`:
# whether the kept tasks follow it, after comparing them with a fresh read.
private def wr_follows(body : String, line : Int32, now : String) : Bool
  follows = false
  wr_list(body, "markdown") do |notes, pages, note|
    wr_tasks_agree(notes, pages, note)
    reads = wr_reads do
      wr_splice(pages, note, line, 1, now)
      wr_tasks_agree(notes, pages, note)
    end
    follows = reads == 0
  end
  follows
end

describe "a markdown checklist's tasks, kept through a list" do
  # The line `sub` of `WR_LIST` comes to read each of these.
  {
    "  - [ ] (A) sub",
    "  - [x] 2026-12-27 2026-12-01 sub",
    "  - [ ] sub with a [[Page]] and a [link](http://x)",
    "  - [ ] **bold** first",
    "  - [ ] *slanted* first",
    "  - [ ] `code` first",
    "  - [ ] ~~struck~~ first",
    "  - [ ] 12 eggs",
    "  - [ ] +project first",
    "  - [ ] [[Page]] first",
    "  - [ ] sub | with a bar",
    "  - [ ] sub <!-- and a comment",
  }.each do |now|
    it "follows #{now.strip.inspect}" do
      wr_follows(WR_LIST, 1, now).should be_true
    end
  end

  {
    "# a heading", "> a quote", "| a | table", "<div>", "```", "~~~", "= rule", "- a list", "---",
    "* a list", "+ a list", "***", "___", "1. one", "10. ten", "123) more", "", "   ", "a\tb", "a\r",
    "see [a]: http://x",
  }.each do |text|
    it "reads again for a box followed by #{text.inspect}" do
      wr_follows(WR_LIST, 1, "  - [ ] #{text}").should be_false
    end
  end

  {
    "a line indented further"      => "    - [ ] sub",
    "another marker"               => "  * [ ] sub",
    "more space after the box"     => "  - [ ]  sub",
    "a line that is no task"       => "  - sub",
    "a tab in the indent"          => "\t- [ ] sub",
    "a line end inside"            => "  - [ ] sub\n",
    "a task turned into a heading" => "## sub",
  }.each do |what, now|
    it "reads again for #{what}" do
      wr_follows(WR_LIST, 1, now).should be_false
    end
  end

  # The first task comes to read `(A) one`, above each of these.
  {
    {"", true}, {"- [ ] two", true}, {"+ two", true}, {"* two", true}, {"  - [ ] sub", true},
    {"    - deeper", true}, {"     - too deep to end it", false}, {"1. two", false},
    {"2. two", false}, {"more words", false}, {"  more words", false}, {"===", false},
    {"  ---", false}, {"| --- |", false}, {"-", false}, {"-\ttwo", false},
  }.each do |below, follows|
    it "#{follows ? "follows" : "reads again for"} a line above #{below.inspect}" do
      wr_follows("- [ ] one\n#{below}", 0, "- [ ] (A) one").should eq(follows)
    end
  end

  it "reads again for a line above one that is not UTF-8" do
    wr_follows("- [ ] one\n- #{String.new(Bytes[0xff])}", 0, "- [ ] (A) one").should be_false
  end

  it "reads again when the line it replaces held what could be a definition" do
    wr_follows("- [ ] [a]: http://x\n- [ ] see [a]", 0, "- [ ] one").should be_false
  end

  it "reads again in a note that holds a definition anywhere" do
    wr_follows("- [ ] see [a]\n\n[a]: http://x", 0, "- [ ] (A) see [a]").should be_false
  end

  it "reads again in a note that holds a carriage return inside a line" do
    wr_follows("a\rb\n\n- [ ] one\n- [ ] two", 2, "- [ ] (A) one").should be_false
  end

  it "reads again for an item of more than one paragraph" do
    wr_follows("- [ ] one\n\n  and more of it\n- [ ] two", 0, "- [ ] (A) one").should be_false
  end

  it "reads again for a question's option" do
    wr_follows("## Which? {single}\n\n- [ ] this\n- [ ] that", 2, "- [ ] (A) this").should be_false
  end

  # Random notes of awkward lines, one line replaced at a time: each kept
  # answer beside a fresh read. The seed is fixed, so a red run repeats.
  {1_u64, 2_u64, 3_u64, 4_u64}.each do |seed|
    it "agrees with a fresh read through 1,000 random changes, seed #{seed}" do
      random = Random.new(seed)
      kept = 0
      replaced = 0
      while replaced < 1_000
        lines = Array.new(random.rand(1..9)) { wr_line(random) }
        wr_list(lines.join('\n'), "markdown") do |notes, pages, note|
          10.times do
            before = Burl::Verbs::Pages.whole_reads
            begin
              all = Burl::Verbs::TaskLines.all(notes, note, pages.lines(note.id))
              count = pages.lines(note.id).size
              # Mostly a task's own line, with its marker kept: what a recipe
              # does, and where a kept answer can be wrong.
              task = all.sample(random) if !all.empty? && random.rand < 0.8
              at = task.try(&.line) || random.rand(count)
              now = task && random.rand < 0.7 ? wr_reworded(random, task.raw) : wr_line(random)
              replaced += 1
              wr_splice(pages, note, at, 1, now)
              before = Burl::Verbs::Pages.whole_reads
              wr_tasks_agree(notes, pages, note)
              kept += 1 if Burl::Verbs::Pages.whole_reads == before
            rescue ex : Spec::AssertionFailed
              fail "seed #{seed}: #{pages.lines(note.id).map(&.[1]).inspect}\n#{ex.message}"
            rescue ex
              # A fresh read raises on some notes: a box line under a quoted
              # item, which cmark gives to the item above. No kept answer
              # may stand where it does.
              raise ex unless ex.message.to_s.starts_with?("markdown task line has no")
              fail "seed #{seed}: kept for #{pages.lines(note.id).map(&.[1]).inspect}" if Burl::Verbs::Pages.whole_reads == before
              break
            end
          end
        end
      end
      # The comparison says nothing about a rule that never applies.
      kept.should be > 100
    end
  end
end

private WR_PREFIXES = {"", "", "  ", "    ", "      ", "\t", "> "}
private WR_MARKERS  = {"- ", "- ", "- ", "* ", "+ ", "1. ", "10. ", "2) ", ""}
private WR_BOXES    = {"[ ] ", "[ ] ", "[x] ", "[X] ", "[ ]  ", "[ ]", ""}
private WR_WORDS    = {"one", "(A) two", "2026-12-27 three", "**bold**", "*a*", "`code`", "`", "``",
                       "```", "~~~", "~~no~~", "# h", "## Which? {single}", "> q", "|", "| --- |", "a | b",
                       "<div>", "<!--", "-->", "</div>", "=", "===", "---", "- - -", "***", "-", "+",
                       "1.", "10. x", "123) y", "[a]", "[[Page]]", "[a]: http://x", "[^1]: n", "a\\",
                       "a  ", "", "   ", "a\tb", "a\r", "{single}", "&amp;", "![i](u)", "e_f", "x done",
                       "+p @c due:2026-12-31"}

# Half are ordinary words and ordinary lines, so that the rule applies often
# enough to be tried.
private def wr_words(random : Random) : String
  return "(A) two words" if random.rand < 0.5

  Array.new(random.rand(1..3)) { WR_WORDS.sample(random) }.join(' ')
end

private def wr_line(random : Random) : String
  return WR_WORDS.sample(random) if random.rand < 0.15
  return "#{{"", "", "  "}.sample(random)}- [ ] one" if random.rand < 0.5
  "#{WR_PREFIXES.sample(random)}#{WR_MARKERS.sample(random)}#{WR_BOXES.sample(random)}#{wr_words(random)}"
end

# `raw` with other words after its box, and its box at times ticked.
private def wr_reworded(random : Random, raw : String) : String
  head = raw.match(/\A.*?\[[ xX]\] +/).try(&.[0]) || return wr_line(random)
  head = head.sub("[ ]", "[x]") if random.rand < 0.2
  head + wr_words(random)
end

# A level's order, kept while priorities come, go and change: nothing is
# read again, and each answer is the whole level's.
describe "the priorities of a todo.txt note, kept through a list" do
  {5_u64, 6_u64}.each do |seed|
    it "agree with the whole level through 1,000 random changes, seed #{seed}" do
      random = Random.new(seed)
      indents = Array.new(30) { {"", "", "  ", "    "}.sample(random) }
      body = indents.map_with_index { |indent, i| "#{indent}task #{i}" }.join('\n')
      wr_list(body, "todotxt") do |notes, pages, note|
        wr_tasks_agree(notes, pages, note)
        reads = wr_reads do
          1_000.times do
            at = random.rand(indents.size)
            # Mostly in order already, which is when the answer is in doubt.
            letter = random.rand < 0.7 ? 'A' + at // 8 : 'A' + random.rand(4)
            done = random.rand < 0.1 ? "x 2026-12-27 2026-12-01 " : ""
            mark = random.rand < 0.6 ? "(#{letter}) " : ""
            wr_splice(pages, note, at, 1, "#{indents[at]}#{done.empty? ? mark : done}task #{at}")
            wr_tasks_agree(notes, pages, note)
          end
        end
        reads.should eq(0)
      end
    end
  end
end

# The recipes `mcp_recipe_answer_spec` runs on 2,000 items.
describe "whether a note could hold a question, kept through a list" do
  it "follows the lines as they change" do
    wr_list("## Which\n\n- [ ] one", "markdown") do |_, pages, note|
      pages.marked?(note.id).should be_false
      wr_splice(pages, note, 2, 1, "- [ ] (A) one")
      pages.marked?(note.id).should be_false
      wr_splice(pages, note, 0, 1, "## Which {single}")
      pages.marked?(note.id).should be_true
      wr_splice(pages, note, 0, 1, "## Which {multi}")
      pages.marked?(note.id).should be_true
      wr_splice(pages, note, 0, 1, "## Which")
      pages.marked?(note.id).should be_false
    end
  end

  it "still refuses a list that would change one" do
    with_wire do |db, notes, _|
      now = Time.instant
      tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(clock: -> { now }))
      note = notes.create(nil, "Nn", "## Which? {single}\n\n- [ ] this\n  - [ ] under it")
      answer = wire_run(tools, wire_recipe("Tasks of [[Nn]] as t", %(Set status of t to "done")))
      answer.error.should be_true
      answer.json.to_json.should contain("does not change a question")
      notes.find(note.id).not_nil!.body.should eq(note.body)
    end
  end
end

describe "the tasks a list's step is given" do
  {
    {"todotxt", "one\ntwo"},
    {"markdown", "- [ ] one\n- [ ] two"},
  }.each do |format, body|
    it "are the kept ones and no copy of them, in a #{format} note" do
      wr_list(body, format) do |notes, pages, note|
        all = Burl::Verbs::TaskLines.all(notes, note, pages.lines(note.id))
        all.size.should eq(2)
        all.same?(pages.tasks(note)).should be_true
      end
    end
  end

  it "leave a question out" do
    wr_list("- [ ] one\n\n## Which? {single}\n\n- [ ] this", "markdown") do |notes, pages, note|
      Burl::Verbs::TaskLines.all(notes, note, pages.lines(note.id)).map(&.text).should eq(["one"])
    end
  end
end

describe "a recipe that goes through a list" do
  it "does not read a checklist once an item to set each task's priority" do
    with_wire do |db, notes, _|
      now = Time.instant
      tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(clock: -> { now }))
      notes.create(nil, "Nn", (1..60).map { |i| "- [ ] item #{i}" }.join('\n'))
      reads = wr_reads do
        answer = wire_run(tools, wire_recipe("Tasks of [[Nn]] as t", %(Set priority of t to "A")), preview: true)
        answer.error.should be_false
      end
      reads.should be > 0
      reads.should be <= 4
    end
  end

  {
    {"adds rows to a table it names", %(Add rows to table named "Suppliers" in [[Budget]] from t)},
    {"sets each task's priority", %(Set priority of t to "A")},
  }.each do |what, step|
    it "reads the whole note a few times, not once an item, when it #{what}" do
      with_wire do |db, notes, _|
        now = Time.instant
        tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(clock: -> { now }))
        notes.create(nil, "Nn", (1..60).map { |i| "item #{i}" }.join('\n'), format: "todotxt")
        notes.create(nil, "Budget", "## Suppliers\n\n| Who | Due |\n| --- | --- |")
        reads = wr_reads do
          answer = wire_run(tools, wire_recipe(%(Tasks of [[Nn]] with status "open" as t), step), preview: true)
          answer.error.should be_false
        end
        reads.should be > 0
        reads.should be <= 4
      end
    end
  end
end

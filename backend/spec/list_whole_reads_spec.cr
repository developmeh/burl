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
  tasks.map { |t| {t.line, t.raw, t.depth, t.parent_line, t.children, t.open_children, t.done} }
end

private def wr_tasks_agree(notes, pages, note) : Nil
  lines = pages.lines(note.id)
  wr_said(Burl::Verbs::TaskLines.all(notes, note, lines)).should eq(
    wr_said(Burl::Verbs::TaskLines.tasks(note, Burl::Blocks.join(lines.map(&.[1])))))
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

  it "keeps nothing for a markdown checklist, which is read each time" do
    wr_list("- [ ] one\n  - [ ] sub\n\nwords\n\n- [ ] two", "markdown") do |notes, pages, note|
      reads = wr_reads do
        wr_tasks_agree(notes, pages, note)
        wr_splice(pages, note, wr_at(pages, note, "  - [ ] sub"), 1, "  - [x] sub")
        wr_tasks_agree(notes, pages, note)
        wr_splice(pages, note, wr_at(pages, note, "words"), 1, "```")
        wr_tasks_agree(notes, pages, note)
      end
      reads.should eq(0)
    end
  end
end

# The recipes `mcp_recipe_answer_spec` runs on 2,000 items.
describe "a recipe that goes through a list" do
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

require "./spec_helper"

# Where the lines one copy added land when both copies changed the note
# (plan 2622, LINEORDER). A pull rebuilds home's note with line keys of its
# own, so home's keys and the desk's number the same lines differently, and
# the merge once compared the two: three lines added at home came out one by
# one between the desk's lines, with nothing said. Helpers are prefixed
# `lo_`, since every backend spec shares one binary.

LO_OLD = (1..8).map { |i| "old #{i}" }

private def lo_as(device : String, &)
  saved = ENV["BURL_DEVICE_ID"]?
  ENV["BURL_DEVICE_ID"] = device
  begin
    yield
  ensure
    saved ? (ENV["BURL_DEVICE_ID"] = saved) : ENV.delete("BURL_DEVICE_ID")
  end
end

private def lo_id(db : Burl::Database) : Int64
  db.db.query_one("SELECT id FROM notes WHERE title = 'P'", as: Int64)
end

private def lo_blocks(db : Burl::Database) : Array(Burl::Blocks::Block)
  Burl::Blocks.new(db.db).of(lo_id(db))
end

private def lo_order(db : Burl::Database) : Array(String)
  lo_blocks(db).map(&.text)
end

# Rewrites the note's lines on `device`, each kept line by its id.
private def lo_edit(db : Burl::Database, device : String,
                    & : Array({String?, String}) -> Array({String?, String})) : Nil
  lo_as(device) do
    lines = lo_blocks(db).map { |b| {b.stable_id.as(String?), b.text} }
    Burl::Notes.new(db.db).set_body_lines(lo_id(db), yield lines)
    db.save
  end
end

# Adds `texts` under the line `under`, or at the top when it is nil.
private def lo_add(db : Burl::Database, device : String, under : String?, *texts : String) : Nil
  lo_edit(db, device) do |lines|
    at = under ? lines.index! { |line| line[1] == under } + 1 : 0
    lines.insert_all(at, texts.map { |text| {nil.as(String?), text} }.to_a)
  end
end

private def lo_change(db : Burl::Database, device : String, line : String, text : String) : Nil
  lo_edit(db, device) { |lines| lines.map { |(id, was)| {id, was == line ? text : was} } }
end

private def lo_delete(db : Burl::Database, device : String, *texts : String) : Nil
  lo_edit(db, device) { |lines| lines.reject { |line| texts.includes?(line[1]) } }
end

private def lo_rows(db : Burl::Database) : Array(Burl::SyncExchange::RootRow)
  db.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
end

# `burl-backend pull` on the desk, into `dest`.
private def lo_pull(home : Burl::Database, desk : Burl::Database, dest : String) : Nil
  lo_as("desk") do
    plan = Burl::SyncExchange.plan_pull(desk, lo_rows(home))
    tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
    Burl::SyncExchange.rebuild!(desk, tree, plan, dest) { |hash| raise "fetched #{hash}" }
  end
end

# `burl-backend merge` on the desk. Answers the number of conflicts.
private def lo_merge(desk : Burl::Database, dest : String) : Int32
  lo_as("desk") do
    result = desk.import_from!(dest)
    Burl::SyncExchange.keep_pulled!(desk, dest)
    desk.save
    result.conflict_count.to_i
  end
end

private def lo_sync(home : Burl::Database, desk : Burl::Database) : Int32
  with_scratch_path do |dest|
    lo_pull(home, desk, dest)
    return lo_merge(desk, dest)
  end
  raise "not reached"
end

# The desk's send by objects, drained at home as the route drains it.
private def lo_send(home : Burl::Database, desk : Burl::Database) : Int32
  held = Burl::SyncExchange.plan_pull(desk, lo_rows(home)).held
  up = Burl::SyncExchange.up(desk, held)
  lo_as("home") do
    pin = Burl::SyncExchange.ingest_up!(home, up)
    begin
      result = Burl::Import.apply_objects!(home, up, "desk")
    ensure
      Burl::SyncExchange.release_up!(home, pin)
    end
    home.save
    result.conflict_count.to_i
  end
end

# A home with the note P, `LO_OLD` or what `seed` made of it, and a desk
# that is a plain copy of it.
private def lo_pair(seed : Proc(Burl::Database, Nil)? = nil, &)
  with_test_db do |home|
    lo_as("home") do
      Burl::Notes.new(home.db).create(nil, "P", body: LO_OLD.join('\n'))
      home.save
    end
    seed.try &.call(home)
    with_scratch_path do |path|
      home.publish_snapshot_to(path)
      desk = Burl::Database.open(path)
      begin
        yield home, desk
      ensure
        desk.close
      end
    end
  end
end

# Pull and merge on the desk, then its send: both sides end with `expected`,
# the same root and no question.
private def lo_settles(home : Burl::Database, desk : Burl::Database, expected : Array(String)) : Nil
  lo_sync(home, desk).should eq(0)
  lo_order(desk).should eq(expected)
  lo_send(home, desk).should eq(0)
  lo_order(home).should eq(expected)
  home.merkle.root_hash.should eq(desk.merkle.root_hash)
end

# `LO_OLD` with `added` under "old `after`" and the lines in `changed` replaced.
private def lo_with(after : Int32, *added : String, changed = {} of String => String) : Array(String)
  (LO_OLD[0, after] + added.to_a + LO_OLD[after..]).map { |text| changed[text]? || text }
end

# A note of `lines`, where home adds `at_home` and the desk `at_desk`, each
# under the line it names. Ends in `want` whichever of them wrote first. A nil
# `want` is for an order that depends on who did: then `whole`, or else every
# table row, must stand together.
private def lo_both_add(lines : Array(String), at_home : {String, Array(String)}, at_desk : {String, Array(String)},
                        want : Array(String)?, whole : Array(String)? = nil) : Nil
  seed = ->(home : Burl::Database) { lo_edit(home, "home") { lines.map { |text| {nil.as(String?), text} } } }
  {true, false}.each do |home_first|
    lo_pair(seed) do |home, desk|
      writes = [{home, "home", at_home}, {desk, "desk", at_desk}]
      writes.reverse! unless home_first
      writes.each do |(db, device, (under, texts))|
        lo_edit(db, device) do |now|
          now.insert_all(now.index! { |line| line[1] == under } + 1, texts.map { |text| {nil.as(String?), text} })
        end
        sleep 2.milliseconds # so the ids say who wrote first
      end
      next lo_settles(home, desk, want) if want
      lo_sync(home, desk).should eq(0)
      lo_send(home, desk).should eq(0)
      lo_order(home).should eq(lo_order(desk))
      if whole
        lo_order(home).each_cons(whole.size).should contain(whole)
      else
        row = lo_order(home).map(&.starts_with?('|'))
        row.should eq(row.sort_by { |is| is ? 0 : 1 })
      end
    end
  end
end

describe "the lines a copy added, when both copies changed the note" do
  # The Mac try of 2026-12-22, with text in place of its blank line.
  it "keeps three lines added at home together, where home has them" do
    lo_pair do |home, desk|
      lo_add(home, "home", "old 2", "new a", "new b", "new c")
      lo_change(desk, "desk", "old 8", "desk 8")
      lo_settles(home, desk, lo_with(2, "new a", "new b", "new c", changed: {"old 8" => "desk 8"}))
    end
  end

  it "keeps one added line where home has it" do
    lo_pair do |home, desk|
      lo_add(home, "home", "old 2", "new a")
      lo_change(desk, "desk", "old 8", "desk 8")
      lo_settles(home, desk, lo_with(2, "new a", changed: {"old 8" => "desk 8"}))
    end
  end

  # The desk took the note whole at the first sync, so from then on its
  # keys are not home's for any line.
  it "keeps lines the desk added together when home changed the note before the send" do
    lo_pair do |home, desk|
      lo_add(home, "home", "old 1", "first a", "first b", "first c")
      lo_sync(home, desk).should eq(0)
      lo_add(desk, "desk", "old 5", "desk a", "desk b", "desk c")
      lo_change(home, "home", "old 8", "home 8")
      lo_send(home, desk).should eq(0)
      expected = ["old 1", "first a", "first b", "first c"] + LO_OLD[1, 4] +
                 ["desk a", "desk b", "desk c", "old 6", "old 7", "home 8"]
      lo_order(home).should eq(expected)
      lo_sync(home, desk).should eq(0)
      lo_order(desk).should eq(expected)
      desk.merkle.root_hash.should eq(home.merkle.root_hash)
    end
  end

  it "keeps each side's lines together when both added at one place" do
    lo_pair do |home, desk|
      lo_add(home, "home", "old 2", "home a", "home b", "home c")
      sleep 2.milliseconds
      lo_add(desk, "desk", "old 2", "desk a", "desk b")
      lo_settles(home, desk, lo_with(2, "home a", "home b", "home c", "desk a", "desk b"))
    end
  end

  it "puts the lines written first above, whichever side they are on" do
    lo_pair do |home, desk|
      lo_add(desk, "desk", "old 2", "desk a", "desk b")
      sleep 2.milliseconds
      lo_add(home, "home", "old 2", "home a", "home b")
      lo_settles(home, desk, lo_with(2, "desk a", "desk b", "home a", "home b"))
    end
  end

  it "keeps added lines in place when the other side deleted the line above them" do
    lo_pair do |home, desk|
      lo_add(home, "home", "old 3", "new a", "new b")
      lo_delete(desk, "desk", "old 3")
      lo_settles(home, desk, ["old 1", "old 2", "new a", "new b"] + LO_OLD[3..])
    end
  end

  it "keeps added lines in place when the other side deleted the lines around them" do
    lo_pair do |home, desk|
      lo_add(home, "home", "old 3", "new a", "new b")
      lo_delete(desk, "desk", "old 2", "old 3", "old 4")
      lo_add(desk, "desk", "old 5", "desk a", "desk b")
      lo_settles(home, desk, ["old 1", "new a", "new b", "old 5", "desk a", "desk b", "old 6", "old 7", "old 8"])
    end
  end

  # As a row or a card added under one the other copy dragged away stays
  # (table_drag_merge_spec, board_move_merge_spec).
  it "leaves added lines where they are when the other side moved the line above them" do
    lo_pair do |home, desk|
      lo_add(home, "home", "old 3", "new a", "new b")
      lo_edit(desk, "desk") { |lines| lines + [lines.delete_at(2)] }
      lo_settles(home, desk, ["old 1", "old 2", "new a", "new b"] + LO_OLD[3..] + ["old 3"])
    end
  end

  it "keeps lines added at the very top at the top" do
    lo_pair do |home, desk|
      lo_add(home, "home", nil, "new a", "new b", "new c")
      lo_change(desk, "desk", "old 4", "desk 4")
      lo_settles(home, desk, lo_with(0, "new a", "new b", "new c", changed: {"old 4" => "desk 4"}))
    end
  end

  it "keeps lines added at the end at the end" do
    lo_pair do |home, desk|
      lo_add(home, "home", "old 8", "new a", "new b", "new c")
      lo_change(desk, "desk", "old 4", "desk 4")
      lo_settles(home, desk, lo_with(8, "new a", "new b", "new c", changed: {"old 4" => "desk 4"}))
    end
  end

  # Forty lines written one under another at one place and then deleted
  # leave the lines beside them with keys far from an even row's.
  it "keeps added lines in place in a note whose keys are uneven" do
    seed = ->(home : Burl::Database) do
      40.times { |i| lo_add(home, "home", i.even? ? "old 2" : "old 6", "gone #{i}") }
      lo_edit(home, "home") { |lines| lines.reject { |line| line[1].starts_with?("gone") && line[1] != "gone 0" && line[1] != "gone 39" } }
    end
    lo_pair(seed) do |home, desk|
      was = lo_order(home)
      was.should eq(["old 1", "old 2", "gone 0", "old 3", "old 4", "old 5", "old 6", "gone 39", "old 7", "old 8"])
      lo_add(home, "home", "old 4", "new a", "new b", "new c")
      lo_add(home, "home", "gone 39", "new d", "new e")
      lo_change(desk, "desk", "old 1", "desk 1")
      lo_settles(home, desk, ["desk 1", "old 2", "gone 0", "old 3", "old 4", "new a", "new b", "new c",
                              "old 5", "old 6", "gone 39", "new d", "new e", "old 7", "old 8"])
    end
  end

  # Neither computer has seen the other's merge. Different orders here
  # would be two versions of one note that each sync trades again.
  it "ends in one order and one root when both computers merge the same two versions" do
    lo_pair do |home, desk|
      lo_add(home, "home", "old 2", "home a", "home b", "home c")
      lo_add(home, "home", nil, "home top")
      lo_delete(home, "home", "old 6")
      lo_add(desk, "desk", "old 2", "desk a", "desk b")
      lo_add(desk, "desk", "old 6", "desk c", "desk d")
      lo_delete(desk, "desk", "old 3")
      with_scratch_path do |dest|
        lo_pull(home, desk, dest)
        lo_send(home, desk).should eq(0)
        lo_merge(desk, dest).should eq(0)
      end
      lo_order(home).should eq(lo_order(desk))
      home.merkle.root_hash.should eq(desk.merkle.root_hash)
      lo_order(home).each_cons(3).should contain(["home a", "home b", "home c"])
      lo_order(home).each_cons(2).should contain(["desk a", "desk b"])
      lo_order(home).each_cons(4).should contain(["old 5", "desk c", "desk d", "old 7"])
    end
  end

  # A copy file merged by hand keeps its own keys, so this was right for
  # keys both files share and wrong once one side had taken a note whole.
  it "keeps lines together when a copy file is merged by hand" do
    lo_pair do |home, desk|
      lo_add(home, "home", "old 1", "first a", "first b", "first c")
      lo_sync(home, desk).should eq(0)
      lo_add(desk, "desk", "old 5", "desk a", "desk b", "desk c")
      lo_change(home, "home", "old 8", "home 8")
      with_scratch_path do |file|
        desk.publish_snapshot_to(file)
        lo_as("home") { home.import_from!(file) }.conflict_count.should eq(0)
      end
      lo_order(home).should eq(["old 1", "first a", "first b", "first c"] + LO_OLD[1, 4] +
                               ["desk a", "desk b", "desk c", "old 6", "old 7", "home 8"])
    end
  end

  it "leaves remarks and line ids on the lines they were on" do
    lo_pair do |home, desk|
      lo_add(home, "home", "old 2", "new a", "## Which? {single}", "- [ ] this one")
      ids = lo_blocks(home).to_h { |b| {b.text, b.stable_id} }
      lo_as("home") do
        remarks = Burl::Annotations.new(home.db)
        remarks.annotate(lo_id(home), ids["old 3"], "about old 3")
        remarks.annotate(lo_id(home), ids["## Which? {single}"], "about the question")
        home.save
      end
      lo_change(desk, "desk", "old 8", "desk 8")
      lo_settles(home, desk, lo_with(2, "new a", "## Which? {single}", "- [ ] this one", changed: {"old 8" => "desk 8"}))
      {home, desk}.each do |db|
        now = lo_blocks(db).to_h { |b| {b.stable_id, b.text} }
        ids.each { |text, id| now[id].should eq(text == "old 8" ? "desk 8" : text) }
        Burl::Annotations.new(db.db).of(lo_id(db)).map { |r| {now[r.line_stable_id], r.text} }.sort!
          .should eq([{"## Which? {single}", "about the question"}, {"old 3", "about old 3"}])
      end
    end
  end

  describe "when both sides added at one place" do
    it "keeps a row in its table" do
      table = ["| a | b |", "|---|---|", "| 1 | 2 |"]
      lo_both_add(["Top"] + table + ["", "End"], {"| 1 | 2 |", ["", "Text", "More"]}, {"| 1 | 2 |", ["| 3 | 4 |"]},
        ["Top"] + table + ["| 3 | 4 |", "", "Text", "More", "", "End"])
    end

    it "keeps a row in its table when the other side added a row and then text" do
      table = ["| a | b |", "|---|---|", "| 1 | 2 |"]
      lo_both_add(table + ["", "End"], {"| 1 | 2 |", ["| 5 | 6 |", "", "Text"]}, {"| 1 | 2 |", ["| 3 | 4 |"]}, nil)
    end

    it "keeps a nested line under its task" do
      lo_both_add(["- [ ] food", "- [ ] rent"], {"- [ ] food", ["- [ ] call"]}, {"- [ ] food", ["  - [ ] milk"]},
        ["- [ ] food", "  - [ ] milk", "- [ ] call", "- [ ] rent"])
      lo_both_add(["- [ ] food", "  - [ ] milk", "- [ ] rent"], {"  - [ ] milk", ["- [ ] call"]}, {"  - [ ] milk", ["  - [ ] eggs"]},
        ["- [ ] food", "  - [ ] milk", "  - [ ] eggs", "- [ ] call", "- [ ] rent"])
    end

    it "keeps an option with its question" do
      ask = ["## Which? {single}", "- [ ] one", "- [ ] two"]
      other = ["", "## When? {single}", "- [ ] now", "- [ ] later"]
      lo_both_add(ask + ["", "End"], {"- [ ] two", other}, {"- [ ] two", ["- [ ] three"]},
        ask + ["- [ ] three"] + other + ["", "End"])
    end

    it "keeps a card in its lane" do
      board = ["## Board {board}", "", "### Todo {swimlane}", "- [ ] a", "### Done {swimlane}", "- [x] z"]
      lo_both_add(board, {"- [ ] a", ["### New {swimlane}", "- [ ] n"]}, {"- [ ] a", ["- [ ] b"]},
        board[0, 4] + ["- [ ] b", "### New {swimlane}", "- [ ] n"] + board[4..])
    end

    it "does not split what one side wrote inside a code fence" do
      wrote = ["one", "# two", "  three"]
      lo_both_add(["```", "start", "```"], {"start", wrote}, {"start", ["desk"]}, nil, wrote)
    end
  end

  it "leaves a card the other side dragged in its lane when a lane was added at that place" do
    board = ["## Board {board}", "", "### Todo {swimlane}", "- [ ] a", "- [ ] b", "### Doing {swimlane}", "- [ ] d", "### Done {swimlane}", "- [x] z"]
    seed = ->(home : Burl::Database) { lo_edit(home, "home") { board.map { |text| {nil.as(String?), text} } } }
    lo_pair(seed) do |home, desk|
      lo_add(home, "home", "- [ ] d", "### New {swimlane}", "- [ ] n")
      lo_edit(desk, "desk") do |lines|
        card = lines.delete_at(3)
        lines.insert(lines.index! { |line| line[1] == "- [ ] d" } + 1, card)
      end
      lo_sync(home, desk).should eq(0)
      lo_order(desk).should eq(board[0, 3] + ["- [ ] b", "### Doing {swimlane}", "- [ ] d", "- [ ] a",
                                              "### New {swimlane}", "- [ ] n", "### Done {swimlane}", "- [x] z"])
    end
  end
end

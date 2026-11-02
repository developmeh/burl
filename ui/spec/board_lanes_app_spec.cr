require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 1009, BOARD-GRAMMAR and BOARD-HEADINGS-DRAG (slices 15 and 16),
# through the app: a bare `{board}` draws its `{swimlane}` sub-headings as
# columns, and every drop on it moves lines and rewrites none (Paul,
# REVIEW 1100 item 4). The gestures are BOARD-VIEW's, so the steps are
# board_drag_app_spec.cr's; helpers here are prefixed `bla_`, because
# every UI spec file shares one binary.
class Burl::UI::App
  def bla_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def bla_step(step : String) : Nil
    run_script(step)
    bla_window!
  end

  def bla_drawn : Array(String)
    (structured_body_lines || [] of StyledLine).map { |line| line.spans.map(&.text).join }
  end

  def bla_actions : Array(String)
    (structured_body_lines || [] of StyledLine).flat_map { |line| line.spans.compact_map(&.action) }
  end

  # One frame of the real mouse, with no button down.
  def bla_mouse_frame! : Nil
    handle_board_mouse(0, 0)
  end

  # A 1280x800 window, as board_drag_app_spec.cr's `bda_window!`.
  def bla_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @visible_rows = {(content_h - PANEL_Y - views_band_h) // ROW_HEIGHT, 1}.max
  end
end

private BLA_BODY = <<-MD
## Release v1.69 {board}

### Todo {swimlane}
- [ ] cut the v1.69 notes
- [ ] tables: burl-md reads rows

### Doing {swimlane}
- [ ] boards: draw the lanes
  - [x] column headers
  - [ ] cards
- [ ] record the goldens

### Done {swimlane}
- [x] fork guidance read-only
- [x] audit-drains
MD

# REVIEW 1119's frames: a prose heading inside the Doing lane.
private BLA_PROSE = <<-MD
## Release {board}

### Todo {swimlane}

- [ ] cut the notes
- [ ] record the goldens

### Doing {swimlane}

- [ ] draw the lanes

### Notes

Ask Paul about the sync story.

- [ ] measure the drain
MD

# Card ordinals, as the board draws them: Todo's, then Doing's, then Done's.
private BLA_BOARDS = 2
private BLA_RECORD = 3
# Column ordinals.
private BLA_DOING = 1

private def with_bla_app(body = BLA_BODY, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Release", body, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.bla_window!
        app.bla_select!(note.id)
        app.bla_drawn
        yield app, notes, note.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def bla_body(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

# Every line with its identity, in order.
private def bla_lines(notes : Burl::Notes, id : Int64) : Array({String, String})
  notes.blocks.of(id).map { |b| {b.stable_id, b.text} }
end

# *body*'s lines with *count* from *from* moved to start at *to*.
private def bla_moved(body : String, from : Int32, count : Int32, to : Int32) : String
  lines = body.split('\n')
  block = lines[from, count]
  lines[from, count] = [] of String
  lines[to, 0] = block
  lines.join('\n')
end

describe "a headings board in the reading view (plan 1009, BOARD-GRAMMAR)" do
  it "draws each {swimlane} sub-heading as a column, and not as a heading" do
    with_bla_app do |app, _notes, _id|
      drawn = app.bla_drawn
      app.boards_summary.should eq("Todo[cut the v1.69 notes; tables: burl-md reads rows] " \
                                   "Doing[boards: draw the lanes; record the goldens] " \
                                   "Done[fork guidance read-only; audit-drains]")
      drawn.none?(&.includes?("{swimlane}")).should be_true
      # Each name once, on the board's header row, beside its count.
      drawn.count(&.includes?("Doing")).should eq(1)
      app.bla_actions.count(&.starts_with?("board-card:")).should be > 0
    end
  end

  it "draws an empty lane as a column counting 0" do
    with_bla_app("## R {board}\n\n### Todo {swimlane}\n- [ ] x\n\n### Done {swimlane}") do |app, _notes, _id|
      app.boards_summary.should eq("Todo[x] Done[]")
      app.bla_drawn.any? { |l| l.includes?("Done") && l.includes?("0") }.should be_true
    end
  end

  it "draws a prose sub-heading below the board, its card still in the lane (REVIEW 1117 item 4)" do
    with_bla_app(BLA_PROSE) do |app, _notes, _id|
      app.boards_summary.should eq("Todo[cut the notes; record the goldens] Doing[draw the lanes; measure the drain]")
      drawn = app.bla_drawn
      notes_at = drawn.index("Notes").not_nil!
      board_at = drawn.index { |l| l.includes?("draw the lanes") }.not_nil!
      notes_at.should be > board_at
      drawn.index("Ask Paul about the sync story.").not_nil!.should be > notes_at
      # The card under ### Notes is on the board, not drawn again below it.
      drawn.count(&.includes?("measure the drain")).should eq(1)
    end
  end

  it "draws a checkbox above the first lane as a checklist line above the board (REVIEW 1100 item 3)" do
    body = BLA_BODY.sub("### Todo {swimlane}", "- [ ] an early card\n\n### Todo {swimlane}")
    with_bla_app(body) do |app, _notes, _id|
      drawn = app.bla_drawn
      early = drawn.index { |l| l.includes?("an early card") }.not_nil!
      early.should be < drawn.index { |l| l.includes?("cut the v1.69 notes") }.not_nil!
      app.boards_summary.should_not contain("an early card")
    end
  end

  it "starts the board at its first lane, so text inside a lane draws below it (Paul, 2026-11-01: \"A: below the board\")" do
    # Every lane empty: the checklist above the first lane is still above
    # the board (REVIEW 1100 item 3); a board started at its first card
    # would have drawn at once, above it.
    body = "## R {board}\n\n- [ ] an early card\n\n### Todo {swimlane}\n\nNotes about todo.\n\n### Done {swimlane}"
    with_bla_app(body) do |app, _notes, _id|
      drawn = app.bla_drawn
      header = drawn.index { |l| l.includes?("Todo") && l.includes?("Done") }.not_nil!
      drawn.index { |l| l.includes?("an early card") }.not_nil!.should be < header
      drawn.index("Notes about todo.").not_nil!.should be > header
    end
  end

  it "says how a column is made, over an ordinary checklist, when a bare {board} has no lane (REVIEW 1117 item 1)" do
    body = "## Release v1.69 {board}\n\n- [ ] cut the v1.69 notes col:Todo\n- [ ] boards: draw the lanes col:Doing"
    with_bla_app(body) do |app, _notes, _id|
      app.boards_summary.should eq("(no columns)")
      drawn = app.bla_drawn
      sentence = drawn.index("No columns yet. Mark a heading under this one {swimlane} to make one.").not_nil!
      drawn.index { |l| l.includes?("cut the v1.69 notes col:Todo") }.not_nil!.should be > sentence
      app.bla_actions.none?(&.starts_with?("board-card:")).should be_true
    end
  end

  it "draws a {swimlane} under a list board as written (REVIEW 1117 item 3)" do
    body = "## R {board: Todo, Done}\n\n### Doing {swimlane}\n\n- [ ] x col:Done"
    with_bla_app(body) do |app, _notes, _id|
      app.boards_summary.should eq("Todo[] Done[x]")
      app.bla_drawn.should contain("Doing {swimlane}")
    end
  end
end

describe "dragging on a headings board (plan 1009, BOARD-HEADINGS-DRAG)" do
  it "moves a card to another lane above the card it was dropped over, rewriting no line" do
    with_bla_app do |app, notes, id|
      before = bla_lines(notes, id)
      app.bla_step("board-card-drag-hover:#{BLA_RECORD}:2:0")
      app.bla_drawn.should contain(%(moving 1 card to Done, above "fork guidance read-only" - release to drop, Esc to cancel))
      bla_body(notes, id).should eq(BLA_BODY)
      app.bla_step("board-card-drop")
      bla_body(notes, id).should eq(bla_moved(BLA_BODY, 10, 1, 12))
      bla_lines(notes, id).sort.should eq(before.sort)
      app.board_dragging?.should be_false
    end
  end

  it "moves a card and its subtasks to the end of another lane" do
    with_bla_app do |app, notes, id|
      before = bla_lines(notes, id)
      app.bla_step("board-card-drag:#{BLA_BOARDS}:0")
      bla_body(notes, id).should eq(bla_moved(BLA_BODY, 7, 3, 5))
      bla_lines(notes, id).sort.should eq(before.sort)
    end
  end

  it "reorders a card within its lane" do
    with_bla_app do |app, notes, id|
      app.bla_step("board-card-drag-hover:#{BLA_RECORD}:1:0")
      app.bla_drawn.should contain(%(moving 1 card above "boards: draw the lanes" in Doing - release to drop, Esc to cancel))
      app.bla_step("board-card-drop")
      bla_body(notes, id).should eq(bla_moved(BLA_BODY, 10, 1, 7))
    end
  end

  it "puts a card dropped above a card under a prose heading just above that card (REVIEW 1119 item 1)" do
    with_bla_app(BLA_PROSE) do |app, notes, id|
      # "record the goldens" (card 1) over Doing, above "measure the drain".
      app.bla_step("board-card-drag-hover:1:1:1")
      app.bla_drawn.should contain(%(moving 1 card to Doing, above "measure the drain" - release to drop, Esc to cancel))
      app.bla_step("board-card-drop")
      bla_body(notes, id).should eq(bla_moved(BLA_PROSE, 5, 1, 14))
      app.boards_summary.should eq("Todo[cut the notes] Doing[draw the lanes; record the goldens; measure the drain]")
    end
  end

  it "moves a lane, its heading and every line up to the next lane, as one block (frame headings-column-drag)" do
    with_bla_app do |app, notes, id|
      before = bla_lines(notes, id)
      app.bla_step("board-column-drag-hover:#{BLA_DOING}:0")
      app.bla_drawn.should contain(%(moving column "Doing" before "Todo" - release to drop, Esc to cancel))
      app.bla_step("board-column-drop")
      bla_body(notes, id).should eq(bla_moved(BLA_BODY, 6, 6, 2))
      bla_lines(notes, id).sort.should eq(before.sort)
      # The board's own heading is untouched.
      bla_body(notes, id).lines.first.should eq("## Release v1.69 {board}")
    end
  end

  it "moves a lane with its prose sub-heading" do
    with_bla_app(BLA_PROSE) do |app, notes, id|
      app.bla_step("board-column-drag:1:0")
      bla_body(notes, id).should eq(bla_moved(BLA_PROSE, 7, 9, 2))
    end
  end

  it "makes a lane from the \"+\" target: a {swimlane} heading after the last lane, the card's lines under it" do
    with_bla_app do |app, notes, id|
      before = bla_lines(notes, id)
      app.bla_step("board-card-drag:#{BLA_RECORD}:new")
      app.board_naming?.should be_true
      bla_body(notes, id).should eq(BLA_BODY)
      app.bla_step("type:Blocked")
      app.bla_step("board-name-commit")
      app.board_naming?.should be_false
      lines = bla_moved(BLA_BODY, 10, 1, 14).split('\n')
      lines.insert(14, "### Blocked {swimlane}")
      bla_body(notes, id).should eq(lines.join('\n'))
      after = bla_lines(notes, id)
      # Every old line kept its identity; one line, the heading, is new.
      (after.map(&.[0]) - before.map(&.[0])).size.should eq(1)
      (after - before).map(&.[1]).should eq(["### Blocked {swimlane}"])
      app.boards_summary.should end_with("Blocked[record the goldens]")
    end
  end

  it "drops a card into, and drags, the lane it was given when two lanes share a name (burl-support's H1)" do
    body = "# B {board}\n\n## Todo {swimlane}\n- [ ] t1\n\n## Doing {swimlane}\n- [ ] d1\n\n## Todo {swimlane}\n- [ ] t2"
    with_bla_app(body) do |app, notes, id|
      # Card 1 is d1; column 2 is the second Todo.
      app.bla_step("board-card-drag:1:2")
      bla_body(notes, id).should eq(bla_moved(body, 6, 1, 9))
    end
    with_bla_app(body) do |app, notes, id|
      app.bla_step("board-column-drag-hover:2:0")
      app.bla_drawn.should contain(%(moving column "Todo" before "Todo" - release to drop, Esc to cancel))
      app.bla_step("board-column-drop")
      bla_body(notes, id).should eq(bla_moved(body, 8, 2, 2))
    end
  end

  it "keeps the name field open and writes nothing for a lane name the board already has" do
    with_bla_app do |app, notes, id|
      app.bla_step("board-card-drag:#{BLA_RECORD}:new")
      app.bla_step("type:done")
      app.bla_step("board-name-commit")
      app.board_naming?.should be_true
      bla_body(notes, id).should eq(BLA_BODY)
    end
  end

  it "writes nothing when Esc ends a card drag, a lane drag or the name field" do
    with_bla_app do |app, notes, id|
      app.bla_step("board-card-drag-hover:#{BLA_RECORD}:2")
      app.bla_step("escape")
      app.board_dragging?.should be_false
      app.bla_step("board-column-drag-hover:#{BLA_DOING}:0")
      app.bla_step("escape")
      app.board_dragging?.should be_false
      app.bla_step("board-card-drag:#{BLA_RECORD}:new")
      app.bla_step("type:Blocked")
      app.bla_step("escape")
      app.bla_step("board-name-commit")
      bla_body(notes, id).should eq(BLA_BODY)
    end
  end

  it "keeps a scripted card drag and lane drag held through a frame of the real mouse, and drops them" do
    # Table drag's combined check 1101q: a scripted step that armed the
    # mouse's press was cancelled by the next frame's mouse handler.
    with_bla_app do |app, notes, id|
      app.bla_step("board-card-drag-hover:#{BLA_RECORD}:2:0")
      app.bla_mouse_frame!
      app.board_dragging?.should be_true
      app.bla_drawn.should contain(%(moving 1 card to Done, above "fork guidance read-only" - release to drop, Esc to cancel))
      app.bla_step("escape")
      app.bla_step("board-column-drag-hover:#{BLA_DOING}:0")
      app.bla_mouse_frame!
      app.board_dragging?.should be_true
      app.bla_step("board-column-drop")
      bla_body(notes, id).should eq(bla_moved(BLA_BODY, 6, 6, 2))
    end
  end
end

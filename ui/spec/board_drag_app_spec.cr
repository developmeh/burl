require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 1009, BOARD-VIEW, through the app: a card dragged to another column
# rewrites only its col: pair (B2); a card dragged within its column moves
# its lines, subtasks and all, keeping their identity (BD1); a column
# dragged by its name rewrites only the heading (BD2); Esc, a release off
# the board, and (until review 1098 rules its name field) a release on
# the "+" target write nothing.
class Burl::UI::App
  # A frame's notice of a notebook replaced on disk.
  def bda_poll! : Nil
    notice_replaced_on_disk!
  end

  def bda_db_path : String
    @db.path
  end

  def bda_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  # A step, then the window put back: a script step re-reads the window
  # from Raylib, which is 0 x 0 with none.
  def bda_step(step : String) : Nil
    run_script(step)
    bda_window!
  end

  def bda_drawn : Array(String)
    (structured_body_lines || [] of StyledLine).map { |line| line.spans.map(&.text).join }
  end

  def bda_reload! : Nil
    reload_from_disk!
  end

  # One frame of the real mouse, with no button down: what every frame of
  # a scripted render sees.
  def bda_mouse_frame! : Nil
    handle_board_mouse(0, 0)
  end

  def bda_editing? : Bool
    @mode == Mode::EditBody
  end

  def bda_caret : RaylibWidgets::TextEditor::Pos
    @body_editor.cursor
  end

  def bda_actions : Array(String)
    (structured_body_lines || [] of StyledLine).flat_map { |line| line.spans.compact_map(&.action) }
  end

  # Board 0 as this pass laid it out.
  def bda_geo : BoardGeo
    structured_body_lines
    @board_geo.find! { |g| g.index == 0 }
  end

  # What a release at window x *mx*, on the board's first card row,
  # would drop the held card on.
  def bda_slot_at(mx : Int32) : BoardSlot?
    geo = bda_geo
    board_card_slot_at(mx, board_row_y(geo.header + 1) + 4)
  end

  # *frames* frames of the held card at *side* of its board's visible
  # part, through the handler a real mouse frame calls (`#board_edge_frame!`),
  # each laid out afresh.
  def bda_edge!(side : Symbol, frames : Int32) : Nil
    frames.times do
      geo = bda_geo
      left = body_text_x + geo.indent
      board_edge_frame!(side == :right ? left + geo.avail - 1 : left)
    end
  end

  # The slot at window x *mx*, *dy* pixels below the top of the board's
  # first card row.
  def bda_slot_at_dy(mx : Int32, dy : Int32) : BoardSlot?
    geo = bda_geo
    board_card_slot_at(mx, board_row_y(geo.header + 1) + dy)
  end

  # Board *index* as this pass laid it out.
  def bda_geo_at(index : Int32) : BoardGeo
    structured_body_lines
    @board_geo.find! { |g| g.index == index }
  end

  def bda_kept_scrolls : Array(Int32)
    @board_scroll.values
  end

  def bda_left : Int32
    body_text_x + bda_geo.indent
  end

  # The action under window pixel (*x*, *y*), as a click would find it.
  def bda_action_at(x : Int32, y : Int32) : String?
    structured_body_lines
    body_action_at(x, y)
  end

  def bda_card_row_y : Int32
    board_row_y(bda_geo.header + 1) + 4
  end

  def bda_bar_y : Int32
    board_row_y(bda_geo.bottom) + 8
  end

  def bda_press_bar!(x : Int32) : Nil
    structured_body_lines
    press_board_bar!(0, x)
    @board_bar = nil
  end

  # Shift held, as the keyboard would say it, for the wheel.
  def bda_shift! : Nil
    @shift_down = -> { true }
  end

  # A 1280x800 window, the size the frames and goldens are drawn at; on
  # guidance_scrollbar_spec's precedent, not `#recompute_layout!`, which
  # reads 0 x 0 back from Raylib with no window.
  def bda_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    # `#recompute_layout!`'s rows, by its own formula, so the hit test
    # places every row a 1280x800 window would.
    @visible_rows = {(content_h - PANEL_Y - views_band_h) // ROW_HEIGHT, 1}.max
  end
end

private BDA_BODY = <<-MD
## Release v1.69 {board: Todo, Doing, Done}

- [ ] cut the v1.69 notes col:Todo
- [ ] tables: burl-md reads rows col:Todo
- [ ] boards: draw the lanes col:Doing
  - [x] column headers
  - [ ] cards
- [ ] record the goldens col:Doing
- [x] fork guidance read-only col:Done
- [x] audit-drains col:Done
MD

# Card ordinals, as the board draws them: Todo's, then Doing's, then Done's.
private BDA_RECORD = 3
private BDA_BOARDS = 2
# Column ordinals.
private BDA_DOING = 1

private def with_bda_app(body = BDA_BODY, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Release", body, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.bda_window!
        app.bda_select!(note.id)
        app.bda_drawn
        yield app, notes, note.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def bda_body(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

# Each line's block identity, by its text with any col: pair and any
# column list cut off, so a line a drop rewrote is still found.
private def bda_ids(notes : Burl::Notes, id : Int64) : Hash(String, String)
  notes.blocks.of(id).reject(&.text.empty?).to_h { |b| {b.text.sub(/ col:\S+\z/, "").sub(/ \{board[^}]*\}\z/, ""), b.stable_id} }
end

describe "dragging a board's cards and columns (plan 1009, BOARD-VIEW)" do
  it "moves a card to another column by rewriting only its pair, keeping every id (B2)" do
    with_bda_app do |app, notes, id|
      ids = bda_ids(notes, id)
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:2:0")
      app.bda_drawn.should contain(%(moving 1 card to Done, above "fork guidance read-only" - release to drop, Esc to cancel))
      bda_body(notes, id).should eq(BDA_BODY)

      app.bda_step("board-card-drop")
      bda_body(notes, id).should eq(BDA_BODY.sub("- [ ] record the goldens col:Doing", "- [ ] record the goldens col:Done"))
      bda_ids(notes, id).should eq(ids)
      app.board_dragging?.should be_false
    end
  end

  it "lands a card under the pointer in another column: its pair rewritten, its line moved (review 1098 item 1)" do
    # Paul: "A: under the pointer; the pair is written and the card's
    # lines move there". Held over the top of Todo, whose cards' lines
    # are all above it, so the line moves as well as its pair changing.
    with_bda_app do |app, notes, id|
      ids = bda_ids(notes, id)
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:0:0")
      app.bda_drawn.should contain(%(moving 1 card to Todo, above "cut the v1.69 notes" - release to drop, Esc to cancel))
      app.bda_step("board-card-drop")
      l = BDA_BODY.split('\n')
      bda_body(notes, id).should eq((l[0, 2] + ["- [ ] record the goldens col:Todo"] + l[2, 5] + l[8..]).join('\n'))
      bda_ids(notes, id).should eq(ids)
    end
  end

  it "lands a card last in another column when held below its last card, its subtasks with it" do
    with_bda_app do |app, notes, id|
      app.bda_step("board-card-drag-hover:#{BDA_BOARDS}:2")
      app.bda_drawn.should contain("moving 1 card to Done - release to drop, Esc to cancel")
      app.bda_step("board-card-drop")
      l = BDA_BODY.split('\n')
      bda_body(notes, id).should eq((l[0, 4] + [l[7], l[8], l[9], "- [ ] boards: draw the lanes col:Done", l[5], l[6]]).join('\n'))
    end
  end

  it "reorders a card within its column, moving its line and nothing else (BD1)" do
    with_bda_app do |app, notes, id|
      ids = bda_ids(notes, id)
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:1:0")
      app.bda_drawn.should contain(%(moving 1 card above "boards: draw the lanes" in Doing - release to drop, Esc to cancel))
      app.bda_step("board-card-drop")
      lines = BDA_BODY.split('\n')
      lines.insert(4, lines.delete_at(7))
      bda_body(notes, id).should eq(lines.join('\n'))
      bda_ids(notes, id).should eq(ids)
    end
  end

  it "reorders a card with subtasks as one block, its pair untouched (BD1)" do
    with_bda_app do |app, notes, id|
      ids = bda_ids(notes, id)
      app.bda_step("board-card-drag:#{BDA_BOARDS}:1")
      # To the end of Doing: below "record the goldens", subtasks with it.
      l = BDA_BODY.split('\n')
      bda_body(notes, id).should eq((l[0, 4] + [l[7]] + l[4, 3] + l[8..]).join('\n'))
      bda_ids(notes, id).should eq(ids)
    end
  end

  it "drags a column by rewriting only the heading's list (BD2)" do
    with_bda_app do |app, notes, id|
      ids = bda_ids(notes, id)
      app.bda_step("board-column-drag-hover:#{BDA_DOING}:0")
      app.bda_drawn.should contain(%(moving column "Doing" before "Todo" - release to drop, Esc to cancel))
      app.bda_step("board-column-drop")
      bda_body(notes, id).should eq(BDA_BODY.sub("{board: Todo, Doing, Done}", "{board: Doing, Todo, Done}"))
      bda_ids(notes, id).should eq(ids)
    end
  end

  it "writes a column only cards name into the heading when a column is dragged (BD2, BR1)" do
    body = BDA_BODY.sub("- [x] audit-drains col:Done", "- [x] audit-drains col:Blocked")
    with_bda_app(body) do |app, notes, id|
      # Blocked is the fourth column, drawn after the listed ones.
      app.bda_step("board-column-drag:3:0")
      bda_body(notes, id).should eq(body.sub("{board: Todo, Doing, Done}", "{board: Blocked, Todo, Doing, Done}"))
    end
  end

  # BR3, and its name field as review 1098 item 6 rules it: "in the
  # target's place, widened into a lane, the card under it".
  it "opens a name field on a release on the \"+\" target, writing nothing yet" do
    with_bda_app do |app, notes, id|
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:new")
      app.bda_drawn.should contain("moving 1 card to a new column - release to name it, Esc to cancel")
      app.bda_step("board-card-drop")
      app.board_naming?.should be_true
      app.bda_drawn.should contain("name the new column - Enter to make it, Esc to cancel")
      app.bda_drawn.any?(&.includes?("column name")).should be_true
      bda_body(notes, id).should eq(BDA_BODY)
    end
  end

  # burl-support2, on lane-quitspecs: the fresh slot's arm of
  # `#drop_board!` opened the name field before any gate, so a notebook
  # replaced on disk (or held elsewhere) took a name that its write would
  # then refuse. It asks `#gesture_refused?` first, as the other arms do.
  it "opens no name field on the \"+\" target when the notebook was replaced on disk" do
    with_bda_app do |app, _notes, _id|
      other = "#{app.bda_db_path}.y"
      Burl::Database.create(other).close
      File.rename(other, app.bda_db_path)
      begin
        app.bda_poll!
        app.replaced_on_disk?.should be_true # the fixture fired
        app.bda_step("board-card-drag-hover:#{BDA_RECORD}:new")
        app.bda_step("board-card-drop")
        app.board_naming?.should be_false
      ensure
        {"-wal", "-shm"}.each { |ext| File.delete("#{app.bda_db_path}#{ext}") if File.exists?("#{app.bda_db_path}#{ext}") }
      end
    end
  end

  it "writes the card's pair with the typed name on Enter, keeping every id" do
    with_bda_app do |app, notes, id|
      ids = bda_ids(notes, id)
      app.bda_step("board-card-drag:#{BDA_RECORD}:new")
      app.bda_step("type:Blocked")
      app.bda_drawn.any?(&.includes?("Blocked")).should be_true
      bda_body(notes, id).should eq(BDA_BODY)
      app.bda_step("board-name-commit")
      app.board_naming?.should be_false
      bda_body(notes, id).should eq(BDA_BODY.sub("- [ ] record the goldens col:Doing", "- [ ] record the goldens col:Blocked"))
      bda_ids(notes, id).should eq(ids)
    end
  end

  it "leaves a new column's only card on its own line, rewriting just its pair" do
    # A new column holds one card, so there is no order to put it in:
    # BurlMd.place makes no block move, and the line stays where it was
    # (here the first card's, above every other column's).
    with_bda_app do |app, notes, id|
      app.bda_step("board-card-drag:0:new")
      app.bda_step("type:Blocked")
      app.bda_step("board-name-commit")
      bda_body(notes, id).should eq(BDA_BODY.sub("- [ ] cut the v1.69 notes col:Todo", "- [ ] cut the v1.69 notes col:Blocked"))
    end
  end

  it "keeps the field open and writes nothing for a name a pair cannot carry, or none" do
    with_bda_app do |app, notes, id|
      app.bda_step("board-card-drag:#{BDA_RECORD}:new")
      app.bda_step("board-name-commit")
      app.board_naming?.should be_true
      bda_body(notes, id).should eq(BDA_BODY)
      app.bda_step("type:[[Blocked]]")
      app.bda_step("board-name-commit")
      app.board_naming?.should be_true
      bda_body(notes, id).should eq(BDA_BODY)
    end
  end

  it "draws each character the real keyboard types into the name field" do
    # The keyboard's path (`#update_board_naming_keys` ->
    # `#board_naming_type_char`), not a script's `type:` step: the
    # board's layout is memoised, and only a key that names the field's
    # text re-lays it out after a keystroke.
    with_bda_app do |app, _notes, _id|
      app.bda_step("board-card-drag:#{BDA_RECORD}:new")
      app.bda_drawn
      "Blk".each_char { |ch| app.board_naming_type_char(ch) }
      app.bda_drawn.any?(&.includes?("Blk")).should be_true
    end
  end

  # Review 1098 item 2, "b with a scroll bar", and item 9: 9a "Build it
  # as drawn", 9b "Yes, scroll at the edge".
  it "gives a board that fits its pane no scroll bar" do
    with_bda_app do |app, _notes, _id|
      app.bda_actions.should_not contain(Burl::UI::App.board_scroll_action(0))
      geo = app.bda_geo
      (geo.total <= geo.avail).should be_true
    end
  end

  it "gives a board wider than its pane a scroll bar, and scrolls it no further than its end" do
    body = BDA_BODY.sub("{board: Todo, Doing, Done}", "{board: Todo, Doing, Done, Shipped}")
    with_bda_app(body) do |app, _notes, _id|
      geo = app.bda_geo
      (geo.total > geo.avail).should be_true
      app.bda_actions.should contain(Burl::UI::App.board_scroll_action(0))
      geo.scroll.should eq(0)
      app.bda_step("board-scroll-to:0:100000")
      app.bda_geo.scroll.should eq(geo.total - geo.avail)
      app.bda_geo.col_x.first.should eq(-(geo.total - geo.avail))
      app.bda_step("board-scroll-to:0:-5")
      app.bda_geo.scroll.should eq(0)
    end
  end

  it "scrolls the board while a card is held at the pane's edge, until the \"+\" target can take it" do
    # At 1280x800 three columns fit (616 of the pane's 624px), but a held
    # card adds the 24px target, so it starts out past the edge, where no
    # release can reach it.
    with_bda_app do |app, _notes, _id|
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:2:0")
      geo = app.bda_geo
      (geo.total > geo.avail).should be_true
      geo.scroll.should eq(0)
      target = geo.col_x.last + Burl::UI::App::BOARD_COL_W + 4
      (target + Burl::UI::App::BOARD_PLUS_W > geo.avail).should be_true
      app.bda_slot_at(app.bda_left + target + 10).should be_nil

      app.bda_edge!(:right, 10)
      geo = app.bda_geo
      geo.scroll.should eq(geo.total - geo.avail)
      target = geo.col_x.last + Burl::UI::App::BOARD_COL_W + 4
      (target + Burl::UI::App::BOARD_PLUS_W <= geo.avail).should be_true
      app.bda_slot_at(app.bda_left + target + 10).not_nil!.fresh.should be_true

      app.bda_edge!(:left, 10)
      app.bda_geo.scroll.should eq(0)
    end
  end

  it "keeps the drag and the scroll through a frame of the real mouse with no button down" do
    with_bda_app do |app, _notes, _id|
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:2:0")
      app.bda_edge!(:right, 10)
      scrolled = app.bda_geo.scroll
      scrolled.should be > 0
      app.bda_mouse_frame!
      app.board_dragging?.should be_true
      app.bda_geo.scroll.should eq(scrolled)
    end
  end

  it "draws a section's text before the first card above the board, and the rest below (review 1098 item 3)" do
    body = "## Release v1.69 {board: Todo, Doing}\n\nWhat ships.\n\n- [ ] cut col:Todo\n- [ ] draw col:Doing\n\nAfter the board."
    with_bda_app(body) do |app, _notes, _id|
      drawn = app.bda_drawn
      intro = drawn.index! { |l| l.includes?("What ships.") }
      lanes = drawn.index! { |l| l.includes?("Todo") && l.includes?("Doing") }
      after = drawn.index! { |l| l.includes?("After the board.") }
      (intro < lanes < after).should be_true
    end
  end

  it "draws a board whose only card's words are raw HTML, last in the note (burl-support's V1)" do
    # An html_inline node carries no source range, so the card's list has
    # no last leaf to place it by; the board must still be drawn.
    with_bda_app("## B {board: Todo}\n\n- [ ] <br>") do |app, _notes, _id|
      app.bda_drawn.any? { |l| l.includes?("Todo") }.should be_true
      app.bda_geo.cards.size.should eq(1)
    end
  end

  it "keeps a board's scroll when another board is added above it (burl-support's L1)" do
    wide = BDA_BODY.sub("{board: Todo, Doing, Done}", "{board: Todo, Doing, Done, Shipped}")
    with_bda_app(wide) do |app, notes, id|
      app.bda_step("board-scroll-to:0:100")
      app.bda_geo_at(0).scroll.should eq(100)
      blocks = notes.blocks
      first = blocks.of(id).first
      blocks.insert(id, "## Other {board: A}", after: nil, before: first.ordinal)
      blocks.insert(id, "- [ ] one col:A", after: blocks.of(id).first.ordinal, before: first.ordinal)
      app.bda_reload!
      app.bda_window!
      app.bda_geo_at(0).scroll.should eq(0)
      app.bda_geo_at(1).scroll.should eq(100)
    end
  end

  it "leaves no \"to the end\" scroll kept after the name field closes (burl-support's L2)" do
    with_bda_app do |app, _notes, _id|
      app.bda_step("board-card-drag:#{BDA_RECORD}:new")
      app.bda_kept_scrolls.should contain(Int32::MAX)
      app.bda_step("escape")
      app.bda_geo # settled by the next layout
      app.bda_kept_scrolls.should_not contain(Int32::MAX)
    end
  end

  it "leaves no \"to the end\" scroll kept when another writer deletes the held card while it is named (burl-support, on the L2 fix)" do
    # The board can no longer be found by its card when the field closes;
    # it is found by the key taken when the field opened.
    with_bda_app do |app, notes, id|
      app.bda_step("board-card-drag:#{BDA_RECORD}:new")
      app.bda_kept_scrolls.should contain(Int32::MAX)
      blocks = notes.blocks
      blocks.delete(blocks.of(id).find! { |b| b.text.starts_with?("- [ ] record the goldens") }.stable_id)
      app.bda_reload!
      app.bda_window!
      app.bda_step("escape")
      app.board_naming?.should be_false
      app.bda_geo # settled by the next layout
      app.bda_kept_scrolls.should_not contain(Int32::MAX)
    end
  end

  it "keeps, after Enter, the scroll the board is drawn at, not the one it had while the column was named (burl-support's L3)" do
    # Named after a column that exists, the card joins it, and the board
    # is back to three columns that fit: drawn at 0, where it was scrolled
    # to its end while named. Nothing is kept for a board that fits.
    with_bda_app do |app, _notes, _id|
      app.bda_step("board-card-drag:#{BDA_RECORD}:new")
      app.bda_geo.scroll.should be > 0
      app.bda_step("type:Done")
      app.bda_step("board-name-commit")
      app.bda_geo.scroll.should eq(0)
      app.bda_geo
      app.bda_kept_scrolls.should be_empty
    end
  end

  it "answers no click on the part of a card scrolled out past the text's left edge" do
    # Scrolled 100px, the first card spans 100px left of the text's edge
    # to 96px right of it. A click inside the edge still finds it; one in
    # the margin left of the edge, where only the scrolled-out part is,
    # finds nothing. (Mutant R11, the clip removed, survived the first
    # version of this, which clicked where another visible card was.)
    body = BDA_BODY.sub("{board: Todo, Doing, Done}", "{board: Todo, Doing, Done, Shipped}")
    with_bda_app(body) do |app, _notes, _id|
      y = app.bda_card_row_y
      app.bda_action_at(app.bda_left - 10, y).should be_nil
      app.bda_step("board-scroll-to:0:100")
      app.bda_action_at(app.bda_left + 20, y).should eq("board-card:0")
      app.bda_action_at(app.bda_left - 10, y).should be_nil
    end
  end

  it "jumps the thumb to a press on the bar's track, and scrolls the board to match" do
    body = BDA_BODY.sub("{board: Todo, Doing, Done}", "{board: Todo, Doing, Done, Shipped}")
    with_bda_app(body) do |app, _notes, _id|
      geo = app.bda_geo
      app.bda_action_at(app.bda_left + geo.avail - 2, app.bda_bar_y).should eq(Burl::UI::App.board_scroll_action(0))
      app.bda_press_bar!(app.bda_left + geo.avail - 1)
      app.bda_geo.scroll.should eq(geo.total - geo.avail)
      app.bda_press_bar!(app.bda_left)
      app.bda_geo.scroll.should eq(0)
    end
  end

  it "scrolls a wide board by Shift and the wheel over it, and not without Shift" do
    body = BDA_BODY.sub("{board: Todo, Doing, Done}", "{board: Todo, Doing, Done, Shipped}")
    with_bda_app(body) do |app, _notes, _id|
      y = app.bda_card_row_y
      app.handle_board_wheel(app.bda_left + 50, y, -1.0_f32).should be_false
      app.bda_geo.scroll.should eq(0)
      app.bda_shift!
      app.handle_board_wheel(app.bda_left + 50, y, -1.0_f32).should be_true
      app.bda_geo.scroll.should eq(Burl::UI::App::BOARD_WHEEL_STEP)
    end
  end

  it "finds the card under the pointer in another column, as the mouse would (review 1098 item 1)" do
    with_bda_app do |app, _notes, _id|
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:2:0")
      slot = app.bda_slot_at(app.bda_left + 20).not_nil!
      slot.column.should eq(0)
      slot.before.should eq(2)
    end
  end

  it "puts a card above another when the pointer is above that card's box's middle, not its row band's" do
    # A real display found it: 12px into a one-line card's 34px box (y 88
    # at 1280x800) landed the card below it, the middle having counted
    # the 10px gap under the box.
    with_bda_app do |app, _notes, _id|
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:2:0")
      app.bda_slot_at_dy(app.bda_left + 20, 12).not_nil!.before.should eq(2)
      app.bda_slot_at_dy(app.bda_left + 20, 20).not_nil!.before.should eq(3)
    end
  end

  it "scrolls the board to the name field when it opens, and keeps the new column in view after Enter" do
    with_bda_app do |app, _notes, _id|
      app.bda_step("board-card-drag:#{BDA_RECORD}:new")
      geo = app.bda_geo
      (geo.total > geo.avail).should be_true
      geo.scroll.should eq(geo.total - geo.avail)
      app.bda_step("type:Blocked")
      app.bda_step("board-name-commit")
      geo = app.bda_geo
      geo.scroll.should eq(geo.total - geo.avail)
      (geo.col_x.last + Burl::UI::App::BOARD_COL_W <= geo.avail).should be_true
    end
  end

  it "writes nothing when Esc gives the name up" do
    with_bda_app do |app, notes, id|
      app.bda_step("board-card-drag:#{BDA_RECORD}:new")
      app.bda_step("type:Blocked")
      app.bda_step("escape")
      app.board_naming?.should be_false
      app.bda_step("board-name-commit")
      bda_body(notes, id).should eq(BDA_BODY)
    end
  end

  it "writes nothing when Esc ends a card drag or a column drag" do
    with_bda_app do |app, notes, id|
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:2")
      app.board_dragging?.should be_true
      app.bda_step("escape")
      app.board_dragging?.should be_false
      app.bda_step("board-column-drag-hover:#{BDA_DOING}:0")
      app.board_dragging?.should be_true
      app.bda_step("escape")
      app.board_dragging?.should be_false
      bda_body(notes, id).should eq(BDA_BODY)
    end
  end

  it "writes nothing for a release off the board, and says where to release" do
    with_bda_app do |app, notes, id|
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:9")
      app.bda_drawn.should contain("moving 1 card - release over the board to drop, Esc to cancel")
      app.bda_step("board-card-drop")
      bda_body(notes, id).should eq(BDA_BODY)
    end
  end

  it "keeps a scripted card drag held through a frame of the real mouse with no button down" do
    # Table drag's combined check 1101q: a scripted step that armed the
    # mouse's press was cancelled by the next frame's mouse handler.
    with_bda_app do |app, _notes, _id|
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:2:0")
      app.bda_mouse_frame!
      app.board_dragging?.should be_true
      app.bda_drawn.should contain(%(moving 1 card to Done, above "fork guidance read-only" - release to drop, Esc to cancel))
    end
  end

  it "keeps a scripted column drag held through a frame of the real mouse with no button down" do
    with_bda_app do |app, _notes, _id|
      app.bda_step("board-column-drag-hover:#{BDA_DOING}:0")
      app.bda_mouse_frame!
      app.board_dragging?.should be_true
      app.bda_drawn.should contain(%(moving column "Doing" before "Todo" - release to drop, Esc to cancel))
    end
  end

  it "moves the card it was holding when a line is written above it mid-drag" do
    # Table drag's T1: keyed by position, the drop moved whatever slid
    # into the held row's place.
    with_bda_app do |app, notes, id|
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:2")
      blocks = notes.blocks
      lines = blocks.of(id)
      blocks.insert(id, "- [ ] hotfix col:Doing", after: lines[2].ordinal, before: lines[3].ordinal)
      app.bda_reload!
      app.bda_drawn
      app.bda_step("board-card-drop")
      body = bda_body(notes, id)
      body.should contain("- [ ] record the goldens col:Done")
      body.should contain("- [ ] hotfix col:Doing")
      body.should contain("- [ ] boards: draw the lanes col:Doing")
    end
  end

  it "opens the note's text at a card's line on a double click, writing nothing (review 1098 item 7)" do
    # Paul: "double click to B", B being "open the source view at the
    # card's line".
    with_bda_app do |app, notes, id|
      app.bda_editing?.should be_false
      app.bda_step("board-card-open:#{BDA_RECORD}")
      app.bda_editing?.should be_true
      app.bda_caret.should eq(RaylibWidgets::TextEditor::Pos.new(7, 0))
      bda_body(notes, id).should eq(BDA_BODY)
    end
  end

  it "drops nothing in another note when the drag is carried there" do
    # Table drag's T2.
    with_bda_app do |app, notes, id|
      other = notes.create(nil, "Other", BDA_BODY, format: "markdown")
      app.bda_step("board-card-drag-hover:#{BDA_RECORD}:2")
      app.bda_select!(other.id)
      app.bda_drawn
      app.bda_step("board-card-drop")
      bda_body(notes, other.id).should eq(BDA_BODY)
      bda_body(notes, id).should eq(BDA_BODY)
      app.board_dragging?.should be_false
    end
  end
end

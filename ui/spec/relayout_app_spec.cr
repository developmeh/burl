require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285 N1 (note 1523, part two): when the open note is laid out again
# with no reload, the caret's line keeps its row on screen
# (app_caret_relayout.cr). One example per trigger, plus the cases a keep
# must leave alone.
#
# **How a trigger is shown to count, headless.** With no window there is
# no font, every glyph measures 0 and nothing wraps, so a narrower window
# does not move the caret's line here the way it does on screen. Each
# trigger is paired with a push the keep deliberately ignores: line 10's
# remark card opened above the caret (N2, a question for Paul), which
# moves the caret's line down with no layout input changing. The control
# example opens the card alone and the line stays pushed. With the
# trigger as well, the keep fires and puts the line back on row 10. If the
# trigger is not in `#relayout_layout_key`, the push stands and its
# example goes red. That the trigger re-wraps the text on a real display
# is measured by the trace runs in note 1523 and the render scenarios.
#
# Headless geometry: `rl_geometry!` sets what `#recompute_layout!` would
# read off a window (its width and its rows) and lays the panes and the
# wrap out through the same methods. `rl_frame!` is one frame's body
# layout point: `#scroll_body_to_caret!` in the editor, and
# `#keep_read_caret_across_relayout!` in the reading view.
class Burl::UI::App
  def rl_open!(url : String) : Nil
    follow_burl_link!(url)
  end

  def rl_action!(name : String) : Nil
    @actions[name].call
  end

  def rl_geometry!(window_w : Int32, rows : Int32 = 30, tree : Int32 = 300) : Nil
    @window_w = window_w
    # `rows` is how many rows of the body the examples mean to have, so the
    # path row above an open note (DESK-TREENAV) is added back: the window
    # is one row taller, and `#body_visible_rows` still comes out at `rows`.
    @visible_rows = rows + path_row_rows
    apply_pane_row!(tree)
    recompute_body_wrap!
  end

  def rl_body_width : Int32
    body_text_width
  end

  def rl_context!(width : Int32) : Nil
    x = @window_w - width
    drive_context_divider!(@window_w - effective_context_pane_w, true, true)
    drive_context_divider!(x, false, true)
    drive_context_divider!(x, false, false)
    apply_pane_row!(@splitter.position)
    recompute_body_wrap!
  end

  def rl_frame! : Nil
    if editing_body?
      # What `#draw_body_pane` does before it lays the editor out.
      refresh_recipe_lint!
      refresh_remark_cards!
      layout = body_layout
      wrapped = layout.wrapped_lines(@body_wrap)
      scroll_body_to_caret!(body_rows(wrapped), layout.visual_index_of(display_pos(@body_editor.cursor), wrapped) || 0)
    else
      apply_deferred_caret_screen_row!
      structured_body_lines || return
      keep_read_caret_across_relayout!
    end
  end

  def rl_jump!(line : Int32) : Nil
    jump_to_line!(line)
  end

  def rl_editor_to!(row : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, 0))
  end

  def rl_screen_row : Int32?
    caret_screen_row
  end

  def rl_visual_row : Int32?
    caret_visual_row.try(&.[0])
  end

  def rl_visible_rows : Int32
    body_visible_rows
  end

  def rl_scroll : Int32
    @body_scroll.offset
  end

  # The scrollbar told the layout's row count first, as a draw tells it:
  # after a mode change (Escape out of the editor) it still holds the last
  # count it heard, and would clamp the offset to that.
  def rl_scroll_to!(offset : Int32) : Nil
    caret_visual_row.try { |(_, rows)| @body_scroll.update(rows, body_visible_rows) }
    @body_scroll.scroll_to(offset)
  end

  def rl_wheel!(delta : Int32) : Nil
    @body_scroll.scroll(delta)
  end

  def rl_set_font!(size : Int32) : Nil
    set_font_size!(size)
    recompute_body_wrap!
  end

  def rl_settings : Burl::UI::Settings
    @settings
  end

  def rl_attachment_count : Int32
    @attachments.size
  end

  def rl_svg_landed! : Nil
    @svg_generation += 1
  end

  def rl_changes_view? : Bool
    changes_view?
  end

  def rl_body_view : String?
    @body_view
  end

  # Another program sets the note's view, and the app adopts it as it
  # adopts any outside write (`#reload_from_disk!`).
  def rl_outside_view!(id : Int64, view : String?) : Nil
    @notes.set_view(id, view)
    reload_from_disk!
  end

  # Another program renames the note, which leaves its view alone; the
  # count of body loads says whether the reload rebuilt the body.
  def rl_outside_rename!(id : Int64, title : String) : UInt64
    before = @body_loads
    @notes.rename(id, title)
    reload_from_disk!
    @body_loads - before
  end

  # The reading view's line whose spans carry `action`, or nil.
  def rl_action_row(action : String) : Int32?
    (structured_body_lines || [] of StyledLine).index { |line| line.spans.any? { |span| span.action == action } }
  end

  def rl_table_filter : Int32?
    @table_filter
  end

  def rl_read_caret : Int32?
    read_caret
  end

  def rl_read_kept : Int32?
    read_kept
  end

  def rl_mode : Mode
    @mode
  end

  # Another process's write, adopted the way the poll adopts it.
  def rl_reload! : Nil
    reload_from_disk!
  end
end

private RL_LINES = 60
private RL_TEXT  = "The quick brown fox jumps over the lazy dog while the long sentence keeps going."
# The remark whose card is the push (see the header). Row 9 is line 10.
private RL_REMARK_ROW = 9

private def rl_app(lines : Array(String)? = nil, format = "markdown", &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        lines ||= (1..RL_LINES).map { |i| "- Line #{i}. #{RL_TEXT}" }
        note = notes.create(nil, "Lines", body: lines.join('\n'), format: format)
        db.save
        app = Burl::UI::App.new(notes, db)
        app.rl_open!("burl://note/#{note.stable_id}")
        app.script_annotate!(RL_REMARK_ROW, "A remark on line ten.")
        app.rl_geometry!(1280)
        yield app, notes, note
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# The caret on line 30 (row 29) at screen row 10 in the chosen view, with
# a frame drawn there, so the next frame has something to keep. Returns
# the scroll.
private def rl_place(app, editing : Bool) : Int32
  if editing
    app.rl_action!("edit-body")
    app.rl_editor_to!(29)
  else
    app.rl_jump!(30)
  end
  app.rl_frame!
  visual = app.rl_visual_row.not_nil!
  app.rl_scroll_to!(visual - 10)
  app.rl_frame!
  # The fixture fired: on screen, mid-pane.
  {app.rl_screen_row, app.rl_visible_rows}.should eq({10, 30})
  app.rl_scroll
end

# The push, then the frame that lays it out.
private def rl_push_and_draw(app) : Nil
  app.script_remark_toggle!(RL_REMARK_ROW)
  app.rl_frame!
end

private def rl_view(editing : Bool) : String
  editing ? "editor" : "reading view"
end

# One trigger in both views (or the views named): with the trigger and the
# push together, the caret's line ends where it started.
private def rl_trigger(name : String, views = [false, true], &change : Burl::UI::App -> Nil)
  views.each do |editing|
    it "#{name} keeps the caret's row (#{rl_view(editing)})" do
      rl_app do |app, _notes, _note|
        rl_place(app, editing)
        before = app.rl_visual_row.not_nil!
        change.call(app)
        rl_push_and_draw(app)
        app.rl_visual_row.not_nil!.should be > before # the push fired
        app.rl_screen_row.should eq 10
      end
    end
  end
end

describe "plan 285 N1: the control -- a push with no re-layout is not compensated" do
  [false, true].each do |editing|
    it "leaves the line pushed down by a remark card opened above (#{rl_view(editing)})" do
      rl_app do |app, _notes, _note|
        scroll = rl_place(app, editing)
        before = app.rl_visual_row.not_nil!
        rl_push_and_draw(app)
        app.rl_visual_row.not_nil!.should be > before # the push fired
        app.rl_scroll.should eq scroll
        app.rl_screen_row.should eq 10 + app.rl_visual_row.not_nil! - before
      end
    end
  end
end

describe "plan 285 N1: each re-layout without a reload keeps the caret's row" do
  rl_trigger("a window made narrower") do |app|
    width = app.rl_body_width
    app.rl_geometry!(1000)
    app.rl_body_width.should be < width # the trigger fired
  end

  rl_trigger("the tree divider dragged right") do |app|
    width = app.rl_body_width
    app.rl_geometry!(1280, tree: 600)
    app.rl_body_width.should be < width
  end

  rl_trigger("the context pane widened") do |app|
    width = app.rl_body_width
    app.rl_context!(500)
    app.rl_body_width.should be < width
  end

  rl_trigger("a smaller font") do |app|
    size = app.rl_settings.font_size
    app.rl_set_font!(size - 4)
    app.rl_settings.font_size.should eq size - 4
  end

  # The reading view wraps at the pane's width whatever wrap-at says.
  rl_trigger("a wrap-at change", views: [true]) do |app|
    before = app.rl_settings.wrap_at
    app.rl_action!("wrap-at-next")
    app.rl_settings.wrap_at.should_not eq before
  end

  rl_trigger("a tab size change") do |app|
    before = app.rl_settings.tab_size_clamped
    app.rl_action!("tab-size-increase")
    app.rl_settings.tab_size_clamped.should eq before + 1
  end

  rl_trigger("an image scale change") do |app|
    before = app.rl_settings.image_scale_percent_clamped
    app.rl_action!("image-scale-decrease")
    app.rl_settings.image_scale_percent_clamped.should_not eq before
  end

  # A file the example writes itself: the ui-spec derivation's source has
  # no render fixtures, and the keep reads only that the list changed.
  rl_trigger("a file attached") do |app|
    count = app.rl_attachment_count
    file = File.tempfile("relayout-attach", ".txt", &.print("attached"))
    begin
      app.attach_file!(file.path).should_not be_nil
    ensure
      file.delete
    end
    app.rl_attachment_count.should eq count + 1
  end

  rl_trigger("an SVG's raster landing") { |app| app.rl_svg_landed! }

  # The window made shorter: the caret's row is kept, here row 10 of 25.
  rl_trigger("a window made shorter") do |app|
    app.rl_geometry!(1280, rows: 25)
    app.rl_visible_rows.should eq 25
  end

  # Shorter than the caret's row: it stays on the pane's last row rather
  # than below it.
  [false, true].each do |editing|
    it "a window shorter than the caret's row keeps it on the last row (#{rl_view(editing)})" do
      rl_app do |app, _notes, _note|
        rl_place(app, editing)
        app.rl_geometry!(1280, rows: 8)
        rl_push_and_draw(app)
        app.rl_screen_row.should eq 7
      end
    end
  end

  # A transclusion card above the caret whose quoted line, in another
  # note, another process rewrites (note 1523: the card grows).
  it "a quoted line rewritten in another note keeps the caret's row (reading view)" do
    rl_app do |app, notes, note|
      source = notes.create(nil, "Quoted", body: "The quoted line, short.", format: "markdown")
      quoted = notes.blocks.of(source.id).first
      lines = notes.blocks.of(note.id)
      notes.blocks.set_text(lines[1].stable_id, "![[Quoted::#{quoted.stable_id}|quoted]]")
      app.rl_reload!
      app.rl_geometry!(1280)
      rl_place(app, false)
      before = app.rl_visual_row.not_nil!
      notes.blocks.set_text(quoted.stable_id, "The quoted line, now rewritten longer.")
      app.rl_reload!
      rl_push_and_draw(app)
      app.rl_visual_row.not_nil!.should be > before # the push fired
      app.rl_screen_row.should eq 10
    end
  end
end

# View toggles (Paul, 2026-11-18, relayed by burl-coordinator; note 1523
# item 2). Unlike a width change, each of these moves the caret's line
# headless too: it hides or shows rows above it. So each example toggles,
# checks that the line really moved in the layout, and that a frame puts
# it back on row 10. A sort only reorders rows, so it is paired with the
# remark-card push like the re-wraps above.
private RL_TABLE = ["| Version | Status |", "| --- | --- |", "| v1 | open |", "| v2 | done |",
                    "| v3 | open |", "| v4 | done |", "| v5 | open |", ""]

private def rl_toggle_keeps(app, &toggle : -> Nil) : Nil
  rl_place(app, false)
  before = app.rl_visual_row.not_nil!
  toggle.call
  app.rl_visual_row.not_nil!.should_not eq before # the toggle fired: the line moved in the layout
  app.rl_frame!
  app.rl_screen_row.should eq 10
end

describe "plan 285 N1: a view toggle keeps the caret's row (reading view)" do
  it "a table filter above the caret" do
    rl_app(RL_TABLE + (1..RL_LINES).map { |i| "- Line #{i}. #{RL_TEXT}" }) do |app, _notes, _note|
      rl_toggle_keeps(app) do
        app.run_script("#{Burl::UI::App.table_filter_action(0)},type:open,table-filter-leave")
        app.rl_geometry!(1280) # `run_script` lays the window out again: headless, one row
      end
    end
  end

  it "a table sort above the caret" do
    rl_app(RL_TABLE + (1..RL_LINES).map { |i| "- Line #{i}. #{RL_TEXT}" }) do |app, _notes, _note|
      rl_place(app, false)
      before = app.rl_visual_row.not_nil!
      app.run_script(Burl::UI::App.table_sort_action(1, Burl::UI::TableView::Direction::Rising))
      app.rl_geometry!(1280)
      rl_push_and_draw(app)
      app.rl_visual_row.not_nil!.should be > before # the push fired
      app.rl_screen_row.should eq 10
    end
  end

  it "hiding done tasks above the caret" do
    done = (1..10).map { |i| "- [x] Done #{i}. #{RL_TEXT}" }
    rl_app(done + (1..RL_LINES).map { |i| "- Line #{i}. #{RL_TEXT}" }) do |app, _notes, _note|
      rl_toggle_keeps(app) { app.rl_action!("toggle-completed-tasks") }
    end
  end

  it "the changes view, showing a changed line's old version above the caret" do
    rl_app do |app, _notes, _note|
      app.run_script("enable-changes,remote-set:4:- Line 5 was changed by another program.")
      app.rl_geometry!(1280)
      rl_toggle_keeps(app) do
        app.rl_action!("toggle-changes")
        app.rl_changes_view?.should be_true
      end
    end
  end

  # The matrix lays no caret out and scrolls the body to the top, so the
  # caret's row is kept across the round trip: list, matrix, list again.
  it "switching a todo.txt note to the matrix view and back" do
    tasks = (1..RL_LINES).map { |i| "(#{i.even? ? 'A' : 'B'}) Task #{i} #{RL_TEXT}" }
    rl_app(tasks, format: "todotxt") do |app, _notes, _note|
      rl_place(app, false)
      app.rl_action!("toggle-matrix-view")
      app.rl_frame!
      app.rl_body_view.should eq "matrix"
      app.rl_visual_row.should be_nil # the fixture fired: the matrix has no caret
      app.rl_action!("toggle-matrix-view")
      app.rl_body_view.should be_nil
      app.rl_frame!
      app.rl_screen_row.should eq 10
    end
  end

  # RELAYOUT-VIEWLEAK (plan 285 backlog, burl-support2 on 959f30d0): the
  # row noted on leaving the list is used up only by a switch back. When
  # another program puts the note back in the list instead, the row stays
  # noted, and a later trip from the list -- one that notes nothing,
  # because the caret is off screen -- comes back to that old row. So the
  # trip must end where the same trip ends with no history before it.
  it "a view an outside write changed does not leave its noted row behind" do
    tasks = (1..RL_LINES).map { |i| "(#{i.even? ? 'A' : 'B'}) Task #{i} #{RL_TEXT}" }
    trip = ->(app : Burl::UI::App) do
      # The caret scrolled off the top, then list, matrix, list.
      app.rl_scroll_to!(app.rl_visual_row.not_nil! + 5)
      app.rl_frame!
      app.rl_screen_row.should be_nil # the fixture fired: nothing to note
      app.rl_action!("toggle-matrix-view")
      app.rl_frame!
      app.rl_action!("toggle-matrix-view")
      app.rl_frame!
      {app.rl_scroll, app.rl_screen_row}
    end
    plain = after_outside = nil
    rl_app(tasks, format: "todotxt") do |app, _notes, _note|
      rl_place(app, false)
      plain = trip.call(app)
    end
    rl_app(tasks, format: "todotxt") do |app, _notes, note|
      rl_place(app, false)
      app.rl_action!("toggle-matrix-view")
      app.rl_frame!
      app.rl_body_view.should eq "matrix"
      app.rl_outside_view!(note.id, nil)
      app.rl_body_view.should be_nil # the fixture fired: back in the list, not by a switch
      app.rl_frame!
      after_outside = trip.call(app)
    end
    plain.should_not be_nil
    after_outside.should eq plain
  end

  # The other side of the rule above: a reload that leaves the note in the
  # matrix (here another program renames it) keeps the noted row, and the
  # switch back still puts the caret's line where it was.
  it "a reload while the note is still in the matrix keeps the row for the switch back" do
    tasks = (1..RL_LINES).map { |i| "(#{i.even? ? 'A' : 'B'}) Task #{i} #{RL_TEXT}" }
    rl_app(tasks, format: "todotxt") do |app, _notes, note|
      rl_place(app, false)
      app.rl_action!("toggle-matrix-view")
      app.rl_frame!
      app.rl_outside_rename!(note.id, "Renamed elsewhere").should be > 0 # the fixture fired: the body reloaded
      app.rl_body_view.should eq "matrix"
      app.rl_frame!
      app.rl_action!("toggle-matrix-view")
      app.rl_frame!
      app.rl_screen_row.should eq 10
    end
  end
end

# Plan 285 D1 merged first (f6a62a28): after Escape out of the editor the
# reading caret stays drawn, dimmed, where the editor's caret was, and
# REVIEW 1539 Q4 has it keep its height like the live caret. So a
# re-layout holds it too (agreed with burl-readkept: whichever of D1 and
# N1 merged second adds this).
describe "plan 285 N1 with D1: the dimmed caret Escape leaves keeps its row" do
  it "keeps the dimmed caret's row across a narrower window" do
    rl_app do |app, _notes, _note|
      app.rl_action!("edit-body")
      app.rl_editor_to!(29)
      app.rl_action!("escape")
      app.rl_mode.should eq Burl::UI::App::Mode::Tree # the fixture fired: the editor was left
      app.rl_read_caret.should be_nil                 # no live caret,
      app.rl_read_kept.should_not be_nil              # only the dimmed one
      app.rl_frame!
      app.rl_scroll_to!(app.rl_visual_row.not_nil! - 10)
      app.rl_frame!
      app.rl_screen_row.should eq 10
      before = app.rl_visual_row.not_nil!
      app.rl_geometry!(1000)
      rl_push_and_draw(app)
      app.rl_visual_row.not_nil!.should be > before # the push fired
      app.rl_screen_row.should eq 10
    end
  end
end

# What holds the keys is your place (burl-coordinator, 2026-11-18,
# recorded on note 1523 for Paul's review). A table's filter is drawn on
# the strip over the table, so the rows it hides lie between the field
# and a caret below the table. Typing in it keeps the FIELD still. Kept
# by the caret, the field would slide down by the rows each keystroke
# hides (burl-support2's re-read of 959f30d0).
describe "plan 285 N1: a focused field is held, not the caret" do
  it "keeps a table's filter field still while you type in it, with the caret below the table" do
    pre = (1..20).map { |i| "- Before #{i}. #{RL_TEXT}" }
    post = (1..40).map { |i| "- After #{i}. #{RL_TEXT}" }
    rl_app(pre + [""] + RL_TABLE + post) do |app, _notes, _note|
      filter = Burl::UI::App.table_filter_action(0)
      app.rl_jump!(pre.size + 1 + RL_TABLE.size + 10)
      app.rl_frame!
      field = app.rl_action_row(filter).not_nil!
      app.rl_scroll_to!(field - 3)
      app.rl_frame!
      app.rl_screen_row.should_not be_nil # the fixture fired: the caret is on screen below the field
      app.run_script(filter)
      app.rl_geometry!(1280) # `run_script` lays the window out again: headless, one row
      app.rl_frame!
      app.rl_table_filter.should eq 0 # the filter has the keys
      scroll = app.rl_scroll
      caret_before = app.rl_visual_row.not_nil!
      app.run_script("type:open")
      app.rl_geometry!(1280)
      app.rl_frame!
      app.rl_visual_row.not_nil!.should be < caret_before # the fixture fired: rows above the caret were hidden
      (app.rl_action_row(filter).not_nil! - app.rl_scroll).should eq 3
      app.rl_scroll.should eq scroll
    end
  end
end

describe "plan 285 N1: what the keep leaves alone" do
  it "does not undo a wheel turn" do
    rl_app do |app, _notes, _note|
      scroll = rl_place(app, false)
      app.rl_geometry!(1000)
      app.rl_wheel!(1)
      rl_push_and_draw(app)
      app.rl_scroll.should eq scroll + 1
    end
  end

  it "does not hold the row when the caret itself moved" do
    rl_app do |app, _notes, _note|
      scroll = rl_place(app, true)
      app.rl_editor_to!(30)
      app.rl_geometry!(1000)
      rl_push_and_draw(app)
      app.rl_scroll.should eq scroll
    end
  end
end

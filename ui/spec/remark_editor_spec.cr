require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 185 S2d: typing a remark under a line (frames C3 and C5), on a real
# `App` with no window, on `question_field_spec.cr`'s precedent.
#
# **The invariant** (the coordinator's brief): while a remark has the
# keyboard, nothing moves the body's caret or edits its buffer, and a
# click outside hands the keyboard back. A windowless spec cannot press a
# key -- raylib's polls answer "nothing" -- so an assertion that the
# body's caret "did not move" would be BLIND: with no events nothing
# moves, whatever the routing says. So the routing is asserted where it
# decides:
#
# * the frame's dispatch, with spies on the body's own update methods
#   (`#update_edit_body`, `#update_link_picker`);
# * each `input_*` arm of the shared input core, which the keys and the
#   pointer reach through, with a spy on the body's cursor placers and a
#   comparison of BOTH editors' text and carets;
# * the two body mutators guarded by `#editing_body?` (Tab, Shift+Tab),
#   which is true while a remark has the keyboard;
# * `PressRoute`'s two new arms, by coordinates, as `press_route_spec.cr`
#   does for the rest of the table.
#
# Each of those was shown red with its arm removed (see the commit).
#
# Not fit for: where the editor draws or how the card grows -- that is
# S2c's, and the integration's real-display pass.
class Burl::UI::App
  @spec_spy : Array(String)? = nil
  @spec_rect : {Int32, Int32, Int32, Int32}? = nil

  def spec_spy=(@spec_spy : Array(String)?) : Array(String)?
  end

  def spec_rect=(@spec_rect : {Int32, Int32, Int32, Int32}?) : {Int32, Int32, Int32, Int32}?
  end

  private def update_edit_body : Nil
    if spy = @spec_spy
      spy << "update_edit_body"
      return
    end
    previous_def
  end

  private def update_link_picker : Nil
    if spy = @spec_spy
      spy << "update_link_picker"
      return
    end
    previous_def
  end

  # The remark's own frame polls raylib; the dispatch test only needs to
  # know it was the one asked.
  private def update_edit_remark : Nil
    if spy = @spec_spy
      spy << "update_edit_remark"
      return
    end
    previous_def
  end

  private def position_body_cursor(mx : Int32, my : Int32, extending : Bool) : Nil
    @spec_spy.try &.<<("position_body_cursor")
    previous_def
  end

  def add_body_cursor(px : Int32, py : Int32) : Nil
    @spec_spy.try &.<<("add_body_cursor")
    previous_def
  end

  def close_remark_card!(line : String) : Nil
    @spec_spy.try &.<<("close_remark_card:#{line}")
    previous_def
  end

  def remark_editor_rect(line_id : String) : {Int32, Int32, Int32, Int32}?
    @spec_rect || previous_def
  end

  def spec_re_reload! : Bool
    reload_from_disk!
  end

  def spec_re_select!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def spec_re_edit! : Nil
    @actions["edit-body"].call
  end

  def spec_re_mode : Mode
    @mode
  end

  def spec_re_dispatch! : Nil
    update_mode_answer
  end

  def spec_re_body : RaylibWidgets::TextEditor
    @body_editor
  end

  def spec_re_editor : RaylibWidgets::TextEditor
    @remark_editor
  end

  def spec_re_input_editor : RaylibWidgets::TextEditor
    input_editor
  end

  def spec_re_position!(mx : Int32, my : Int32) : Nil
    input_position_cursor(mx, my, extending: false)
  end

  def spec_re_add_cursor!(mx : Int32, my : Int32) : Nil
    input_add_cursor(mx, my)
  end

  def spec_re_move!(kind : Symbol) : Nil
    input_move_visual(kind, false)
  end

  def spec_re_action!(name : String) : Nil
    @actions[name].call
  end

  # Typed characters through `#type_char`, the path every keystroke takes;
  # a "\n" is Enter, which the shared core answers with `insert_newline`
  # on the input editor (`#type_char` would insert the character).
  def spec_re_type!(text : String) : Nil
    text.each_char { |ch| ch == '\n' ? input_editor.insert_newline : type_char(ch) }
  end

  def spec_re_drafts : Hash(String, String)
    @remark_drafts
  end
end

private BODY = "first line\nsecond line of the note\nthird"

# A note open in the body editor, with every line flushed so each has an id.
private def with_remark_app(body : String = BODY, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  device = ENV["BURL_DEVICE_ID"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["BURL_DEVICE_ID"] = "0123456789abcdef0123456789abcdef"
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "remarks", body)
        other = notes.create(nil, "elsewhere", "another note")
        app = Burl::UI::App.new(notes, db)
        app.spec_re_reload!
        app.spec_re_select!(note.id)
        app.spec_re_edit!
        app.spec_re_mode.should eq Burl::UI::App::Mode::EditBody
        app.spec_re_body.line_id(1).should_not be_nil
        yield app, notes, note, other
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      device ? (ENV["BURL_DEVICE_ID"] = device) : ENV.delete("BURL_DEVICE_ID")
    end
  end
end

# The body's text and every caret, the two things the invariant protects.
private def body_state(app) : {String, Array(RaylibWidgets::TextEditor::Pos)}
  {app.spec_re_body.text, app.spec_re_body.cursors.map(&.cursor)}
end

# The editor's box: four text rows tall plus the button row, wide enough
# that nothing typed here wraps.
private RECT = {440, 200, 600, 5 * Burl::UI::App::ROW_HEIGHT}

describe "the remark editor (plan 185 S2d)" do
  describe "PressRoute.remark_press" do
    add = {440, 290, 40, 20}
    cancel = {488, 290, 64, 20}

    it "answers the buttons before the box they sit on" do
      Burl::UI::PressRoute.remark_press(450, 295, RECT, add, cancel)
        .should eq Burl::UI::PressRoute::RemarkPress::Add
      Burl::UI::PressRoute.remark_press(500, 295, RECT, add, cancel)
        .should eq Burl::UI::PressRoute::RemarkPress::Cancel
    end

    it "keeps a press on the text for the editor" do
      Burl::UI::PressRoute.remark_press(500, 210, RECT, add, cancel)
        .should eq Burl::UI::PressRoute::RemarkPress::InEditor
    end

    it "calls everything else outside, the body's text included" do
      Burl::UI::PressRoute.remark_press(500, 150, RECT, add, cancel)
        .should eq Burl::UI::PressRoute::RemarkPress::Outside
      Burl::UI::PressRoute.remark_press(1100, 210, RECT, add, cancel)
        .should eq Burl::UI::PressRoute::RemarkPress::Outside
    end

    it "ends the box at its right and bottom edges" do
      x, y, w, h = RECT
      Burl::UI::PressRoute.remark_press(x + w - 1, y + h - 1, RECT, nil, nil)
        .should eq Burl::UI::PressRoute::RemarkPress::InEditor
      Burl::UI::PressRoute.remark_press(x + w, y + h - 1, RECT, nil, nil)
        .should eq Burl::UI::PressRoute::RemarkPress::Outside
      Burl::UI::PressRoute.remark_press(x + w - 1, y + h, RECT, nil, nil)
        .should eq Burl::UI::PressRoute::RemarkPress::Outside
    end

    it "calls every press outside when the card has no box on screen" do
      Burl::UI::PressRoute.remark_press(500, 210, nil, nil, nil)
        .should eq Burl::UI::PressRoute::RemarkPress::Outside
    end
  end

  describe "PressRoute.body_gesture's add row" do
    panes = Burl::UI::Layout.pane_row(window_w: 1280, content_h: 700,
      tree_pane_width: 320, divider_gap: 20, context_pane_w: 170)

    # The row hangs under a line inside the body pane, so without its arm
    # a press there is a caret press on the buffer line behind the card.
    it "answers a press on `+ add remark` before the caret sees it" do
      Burl::UI::PressRoute.body_gesture(500, 300, left_pressed: true, right_pressed: false,
        panes: panes, in_body_pane: true, on_toolbar: false, in_context_controls: false,
        on_remark_add: true).should eq Burl::UI::PressRoute::Gesture::ClickRemarkAdd
    end

    it "leaves an ordinary press in the body to the caret" do
      Burl::UI::PressRoute.body_gesture(500, 300, left_pressed: true, right_pressed: false,
        panes: panes, in_body_pane: true, on_toolbar: false, in_context_controls: false)
        .should eq Burl::UI::PressRoute::Gesture::Ignore
    end
  end

  describe "the keyboard, while a remark has it" do
    it "is dispatched to the remark's frame and never the body's" do
      with_remark_app do |app|
        app.remark_editing?.should be_false
        app.begin_remark!(app.spec_re_body.line_id(1).not_nil!)
        app.spec_re_mode.should eq Burl::UI::App::Mode::EditRemark
        app.remark_editing?.should be_true
        spy = [] of String
        app.spec_spy = spy
        app.spec_re_dispatch!
        app.spec_spy = nil
        spy.should eq ["update_edit_remark"]
      end
    end

    # The positive control: the same dispatch in `EditBody` reaches the
    # body, so the spy above can see a body frame when there is one.
    it "reaches the body's frame in EditBody (the spy's control)" do
      with_remark_app do |app|
        spy = [] of String
        app.spec_spy = spy
        app.spec_re_dispatch!
        app.spec_spy = nil
        spy.should eq ["update_edit_body"]
      end
    end

    it "hands the shared input core the remark's buffer" do
      with_remark_app do |app|
        app.begin_remark!(app.spec_re_body.line_id(1).not_nil!)
        app.spec_re_input_editor.should be(app.spec_re_editor)
        app.spec_re_input_editor.should_not be(app.spec_re_body)
      end
    end

    it "types into the remark and leaves the body's text and carets alone" do
      with_remark_app do |app|
        before = body_state(app)
        app.begin_remark!(app.spec_re_body.line_id(1).not_nil!)
        app.spec_re_type!("is this true?")
        app.spec_re_editor.text.should eq "is this true?"
        body_state(app).should eq before
      end
    end

    it "indents and outdents the remark, never the body behind it" do
      with_remark_app do |app|
        before = body_state(app)
        app.begin_remark!(app.spec_re_body.line_id(1).not_nil!)
        # Tab with no selection inserts the indent at the caret, as it
        # does in the guidance box; Shift+Tab takes leading indent off.
        app.spec_re_type!("x")
        app.indent_body_lines!
        # The body first: it is what the invariant is about, and so what a
        # failure here should name.
        body_state(app).should eq before
        app.spec_re_editor.text.should eq "x    "
        app.spec_re_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row: 0, col: 0))
        app.indent_body_lines!
        app.spec_re_editor.text.should eq "    x    "
        app.outdent_body_lines!
        app.spec_re_editor.text.should eq "x    "
        body_state(app).should eq before
      end
    end

    it "selects all, and moves by word, in the remark" do
      with_remark_app do |app|
        before = body_state(app)
        app.begin_remark!(app.spec_re_body.line_id(1).not_nil!)
        app.spec_re_type!("two words")
        app.spec_re_action!("word-left")
        app.spec_re_editor.cursor.col.should eq 4
        app.spec_re_action!("select-all")
        app.spec_re_editor.selection_ranges.should_not be_empty
        body_state(app).should eq before
      end
    end

    it "moves by visual row in the remark" do
      with_remark_app do |app|
        app.spec_rect = RECT
        before = body_state(app)
        app.begin_remark!(app.spec_re_body.line_id(1).not_nil!)
        app.spec_re_type!("one\ntwo")
        # Not vacuous: the caret starts on the second row.
        app.spec_re_editor.cursor.row.should eq 1
        app.spec_re_move!(:up)
        app.spec_re_editor.cursor.row.should eq 0
        app.spec_re_move!(:home)
        app.spec_re_editor.cursor.col.should eq 0
        body_state(app).should eq before
      end
    end
  end

  describe "the pointer, while a remark has it" do
    it "places the remark's caret, and never asks the body's placers" do
      with_remark_app do |app|
        app.spec_rect = RECT
        app.begin_remark!(app.spec_re_body.line_id(1).not_nil!)
        app.spec_re_type!("abcdef")
        before = body_state(app)
        spy = [] of String
        app.spec_spy = spy
        app.spec_re_position!(RECT[0] + 1, RECT[1] + 2)
        app.spec_re_add_cursor!(RECT[0] + 1, RECT[1] + 2)
        app.spec_spy = nil
        spy.should be_empty
        app.spec_re_editor.cursor.col.should eq 0
        body_state(app).should eq before
      end
    end

    # The control: in `EditBody` the same calls reach the body's placers.
    it "asks the body's placers in EditBody (the spy's control)" do
      with_remark_app do |app|
        spy = [] of String
        app.spec_spy = spy
        app.spec_re_position!(500, 300)
        app.spec_re_add_cursor!(500, 300)
        app.spec_spy = nil
        spy.should eq ["position_body_cursor", "add_body_cursor"]
      end
    end

    it "hands the keyboard back on a click outside, and keeps the draft" do
      with_remark_app do |app|
        app.spec_rect = RECT
        line = app.spec_re_body.line_id(1).not_nil!
        app.begin_remark!(line)
        app.spec_re_type!("half a thought")
        app.blur_remark!
        app.spec_re_mode.should eq Burl::UI::App::Mode::EditBody
        app.remark_editing_line.should eq line
        app.spec_re_editor.text.should eq "half a thought"
        # Back in: the editor's box is a press that reopens it, text and all.
        app.remark_press_line(RECT[0] + 5, RECT[1] + 5).should eq line
        app.begin_remark!(line)
        app.spec_re_mode.should eq Burl::UI::App::Mode::EditRemark
        app.spec_re_editor.text.should eq "half a thought"
      end
    end
  end

  describe "[add] and [cancel]" do
    it "writes the remark under the line, by this device, with the line as on screen" do
      with_remark_app do |app, notes, note|
        line = app.spec_re_body.line_id(1).not_nil!
        # An edit the autosave has not taken yet: the snapshot must be it.
        app.spec_re_body.move_to(RaylibWidgets::TextEditor::Pos.new(row: 1, col: 0))
        app.spec_re_body.insert_text("EDITED ")
        app.begin_remark!(line)
        app.spec_re_type!("is this still true?")
        app.commit_remark!.should be_true
        row = notes.annotations(note.id).find! { |a| a.line_stable_id == line }
        row.text.should eq "is this still true?"
        row.author.should eq "0123456789abcdef0123456789abcdef"
        row.line_text.should eq "EDITED second line of the note"
        app.spec_re_mode.should eq Burl::UI::App::Mode::EditBody
        app.remark_editing_line.should be_nil
      end
    end

    # Plan 185 slice 5: with no harness clock pins, the editor leaves `at`
    # to `Annotations#annotate`, which never stamps a reply before a remark
    # already on its line. A remark from a clock far ahead stands in for
    # this machine's clock running behind.
    it "stamps a reply after a later remark already on the line" do
      with_remark_app do |app, notes, note|
        line = app.spec_re_body.line_id(1).not_nil!
        notes.annotate(note.id, line, "from a clock ahead", "fedcba9876543210fedcba9876543210",
          "2999-01-01T00:00:00.000Z")
        app.begin_remark!(line)
        app.spec_re_type!("a reply")
        app.commit_remark!.should be_true
        notes.annotations(note.id).map { |a| {a.text, a.at} }.should eq [
          {"from a clock ahead", "2999-01-01T00:00:00.000Z"},
          {"a reply", "2999-01-01T00:00:00.001Z"},
        ]
      end
    end

    it "refuses an empty remark and keeps the editor open" do
      with_remark_app do |app, notes, note|
        app.begin_remark!(app.spec_re_body.line_id(1).not_nil!)
        app.spec_re_type!("   ")
        app.commit_remark!.should be_false
        app.remark_notice.should_not be_nil
        app.spec_re_mode.should eq Burl::UI::App::Mode::EditRemark
        notes.annotations(note.id).should be_empty
      end
    end

    it "discards the draft on cancel, and closes the card of a line with no remarks" do
      with_remark_app do |app|
        line = app.spec_re_body.line_id(1).not_nil!
        app.begin_remark!(line)
        app.spec_re_type!("never mind")
        spy = [] of String
        app.spec_spy = spy
        app.cancel_remark!
        app.spec_spy = nil
        spy.should eq ["close_remark_card:#{line}"]
        app.remark_editing_line.should be_nil
        app.spec_re_drafts.has_key?(line).should be_false
        app.begin_remark!(line)
        app.spec_re_editor.text.should eq ""
      end
    end

    it "keeps the card open on cancel when the line already has remarks" do
      with_remark_app do |app, notes, note|
        line = app.spec_re_body.line_id(1).not_nil!
        notes.annotate(note.id, line, "an earlier remark")
        app.begin_remark!(line)
        spy = [] of String
        app.spec_spy = spy
        app.cancel_remark!
        app.spec_spy = nil
        spy.should be_empty
      end
    end
  end

  describe "a draft, leaving the note" do
    it "keeps a non-empty draft for the session and brings it back" do
      with_remark_app do |app, notes, note, other|
        line = app.spec_re_body.line_id(1).not_nil!
        app.begin_remark!(line)
        app.spec_re_type!("come back to this")
        app.spec_re_select!(other.id)
        app.remark_editing_line.should be_nil
        notes.annotations(note.id).should be_empty
        app.spec_re_select!(note.id)
        app.spec_re_edit!
        app.begin_remark!(line)
        app.spec_re_editor.text.should eq "come back to this"
      end
    end

    it "drops an empty draft" do
      with_remark_app do |app, _notes, _note, other|
        line = app.spec_re_body.line_id(1).not_nil!
        app.begin_remark!(line)
        app.spec_re_select!(other.id)
        app.spec_re_drafts.has_key?(line).should be_false
      end
    end
  end

  describe "a line the database does not know yet" do
    it "is flushed so the remark has a line to hang on" do
      with_remark_app do |app|
        app.spec_re_body.move_to(RaylibWidgets::TextEditor::Pos.new(row: 2, col: 5))
        app.spec_re_body.insert_newline
        app.spec_re_body.insert_text("typed just now")
        app.spec_re_body.line_id(3).should be_nil
        app.begin_remark_at_row!(3)
        app.spec_re_body.line_id(3).should_not be_nil
        app.remark_editing_line.should eq app.spec_re_body.line_id(3)
        app.spec_re_mode.should eq Burl::UI::App::Mode::EditRemark
      end
    end
  end

  describe "#remark_editor_rows" do
    it "is 0 with no editor open, and the button row plus at least two text rows with one" do
      with_remark_app do |app|
        app.remark_editor_rows(600).should eq 0
        app.begin_remark!(app.spec_re_body.line_id(1).not_nil!)
        app.remark_editor_rows(600).should eq 3
        app.spec_re_type!("one\ntwo\nthree\nfour")
        app.remark_editor_rows(600).should eq 5
      end
    end
  end
end

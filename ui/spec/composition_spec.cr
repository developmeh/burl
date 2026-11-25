require "./spec_helper"
require "../src/burl_ui/*"

# Plan 186, REVIEW 1532 RV4: the composition view's rows and switches
# (Paul: Q3 "Approved as drawn", Q4 "This session only").
private alias Log = Burl::UI::CompositionLog
private alias CStats = Burl::UI::CompositionStats
private alias Draw = Burl::UI::AnimationGate::Draw

private def draw(region, shader, ms, moves = false) : Draw
  Draw.new(shader, region, ms, moves)
end

describe Burl::UI::CompositionLog do
  it "averages each pair over the last 10 s and drops older samples" do
    log = Log.new
    log.observe!(0.0, [draw("divider", "grain", 1.0)])
    log.observe!(5.0, [draw("divider", "grain", 3.0)])
    log.average_ms({"divider", "grain"}).should eq(2.0)
    log.observe!(12.0, [draw("divider", "grain", 5.0)]) # the 0.0 sample is now older than 10 s
    log.average_ms({"divider", "grain"}).should eq(4.0)
  end

  it "switches a pair off and back on, for this session only (nothing is saved)" do
    log = Log.new
    log.muted?("tree", "diamond").should be_false
    log.toggle!("tree", "diamond")
    log.muted?("tree", "diamond").should be_true
    log.all_on?.should be_false
    log.toggle!("tree", "diamond")
    log.all_on?.should be_true
  end
end

describe Burl::UI::CompositionStats do
  it "has one row per pair the last redraw painted, costliest first, with its 10 s average" do
    log = Log.new
    draws = [draw("divider", "grain", 0.04), draw("tree", "diamond", 0.31, moves: true),
             draw("context.rule", "inkpool", 0.27, moves: true)]
    log.observe!(1.0, draws)
    stats = CStats.from(log, draws, 4.1, 15.0)
    stats.rows.map { |r| {r.region, r.shader} }.should eq([{"tree", "diamond"}, {"context.rule", "inkpool"}, {"divider", "grain"}])
    stats.rows.first.moves.should be_true
    stats.rows.first.avg_ms.should eq(0.31)
    stats.rows.all?(&.on).should be_true
  end

  it "keeps a row for a pair switched off, with no cost, so it can be switched back on" do
    log = Log.new
    log.toggle!("tree", "diamond")
    stats = CStats.from(log, [draw("divider", "grain", 0.04)], 4.1, 0.0)
    off = stats.rows.find!(&.shader.==("diamond"))
    {off.on, off.last_ms}.should eq({false, nil})
  end

  it "says the total as RV4 does: decoration of draw, its share, and the forced rate" do
    draws = [draw("tree", "diamond", 0.31), draw("context.rule", "inkpool", 0.27),
             draw("divider", "grain", 0.04), draw("footer.rule", "grain", 0.04)]
    CStats.from(Log.new, draws, 4.1, 15.0).total_line.should eq("0.66 ms of 4.1 ms draw (16%) - forced 15/s")
  end

  it "switches every row off when all on is unticked" do
    log = Log.new
    draws = [draw("divider", "grain", 0.04), draw("tree", "diamond", 0.31)]
    CStats.from(log, draws, 4.1, 0.0).all_off!(log)
    log.muted?("divider", "grain").should be_true
    log.muted?("tree", "diamond").should be_true
    log.all_on!
    log.all_on?.should be_true
  end
end

class Burl::UI::App
  def cv_mode : Mode
    @mode
  end

  def cv_run(action : String) : Nil
    @actions[action].call
  end

  def cv_set_body!(x : Int32, width : Int32) : Nil
    @body_pane_x = x
    @body_pane_width = width
  end

  def cv_set_window!(w : Int32, h : Int32) : Nil
    @window_w = w
    @window_h = h
  end

  def cv_type(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def cv_reset_to!(notes : Burl::Notes, db : Burl::Database) : Nil
    reset_to!(notes, db)
  end

  def cv_open_note!(title : String, body : String) : Int64
    note = @notes.create(nil, title, body)
    @tree.replace_items(@notes.all)
    @tree.select_item(note.id)
    sync_body_to_selection!
    note.id
  end

  def cv_set_composition_regions!(regions : Array(Burl::UI::Regions::Region)) : Nil
    @composition_regions = regions
  end

  def cv_body_stored(id : Int64) : String
    @notes.find(id).not_nil!.body
  end
end

private def with_cv_app(klass = Burl::UI::App, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        app = klass.new(Burl::Notes.new(db.db), db)
        app.cv_set_body!(400, 640) # a laid-out body, as at 1280x800 (a spec app never lays out)
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "Burl::UI::App's composition view" do
  it "opens from the composition-view action and leaves by escape" do
    with_cv_app do |app|
      app.cv_run("composition-view")
      app.cv_mode.should eq(Burl::UI::App::Mode::Composition)
      app.cv_run("escape")
      app.cv_mode.should eq(Burl::UI::App::Mode::Tree)
    end
  end

  it "opens from the frame view's details, and only while the view is drawn" do
    with_cv_app do |app|
      x, y, w, h = app.frame_view_details_rect
      app.frame_view_details_click?(x + w // 2, y + h // 2).should be_false # the view is off
      app.cv_run("frame-view-toggle")
      app.frame_view_details_click?(x - 40, y + h // 2).should be_false # beside details, not on it
      app.frame_view_details_click?(x + w // 2, y + h // 2).should be_true
      app.cv_mode.should eq(Burl::UI::App::Mode::Composition)
    end
  end

  it "has no rows and a footer when nothing is bound, so it is head plus foot tall" do
    with_cv_app do |app|
      app.composition_panel_bounds[3].should eq(Burl::UI::App::COMP_HEAD_H + Burl::UI::App::COMP_FOOT_H)
    end
  end

  it "switches a row, and every row through all on, by clicking their boxes" do
    with_cv_app do |app|
      app.load_composition_fixture!
      app.cv_run("composition-view")
      x, y, _, _ = app.composition_panel_bounds
      box_x = x + Burl::UI::App::COMP_W - Burl::UI::App::COMP_PAD - Burl::UI::App::COMP_BOX + 2
      row0_y = y + Burl::UI::App::COMP_HEAD_H + 6
      log = app.animation_gate.composition
      app.composition_click(box_x, row0_y)
      log.muted?("tree", "diamond").should be_true
      app.composition_click(box_x, row0_y)
      log.muted?("tree", "diamond").should be_false
      app.composition_click(box_x, y + 12) # all on, while all are on: every row off
      log.muted?("divider", "grain").should be_true
      log.all_on?.should be_false
      app.composition_click(box_x, y + 12) # and back on
      log.all_on?.should be_true
      app.cv_mode.should eq(Burl::UI::App::Mode::Composition)
    end
  end

  it "closes on a click outside, as the bell does" do
    with_cv_app do |app|
      app.cv_run("composition-view")
      app.composition_click(5, 5)
      app.cv_mode.should eq(Burl::UI::App::Mode::Tree)
    end
  end
end

# A stand-in shader, so the switch can be asked about without a GL context.
# A subclass, not a reopen: every spec shares one binary, and the real
# `#icon_shader` must stay real for the others.
class CvShaderApp < Burl::UI::App
  def icon_shader(name : String) : Raylib::Shader?
    Raylib::Shader.new
  end
end

describe "Burl::UI::App#tree_icon_shader" do
  it "draws no shader on a tree icon switched off in the composition view, and draws it again when on" do
    with_cv_app(CvShaderApp) do |app|
      app.tree_icon_shader("diamond").should_not be_nil
      app.animation_gate.composition.toggle!("tree", "diamond")
      app.tree_icon_shader("diamond").should be_nil
      app.tree_icon_shader("grain").should_not be_nil # only the row switched off
      app.animation_gate.composition.toggle!("tree", "diamond")
      app.tree_icon_shader("diamond").should_not be_nil
    end
  end
end

describe "Burl::UI::App#frame_view_details_click?" do
  it "leaves a click to a dialog drawn over the frame view" do
    with_cv_app do |app|
      app.cv_run("frame-view-toggle")
      app.cv_run("settings")
      x, y, w, h = app.frame_view_details_rect
      app.frame_view_details_click?(x + w // 2, y + h // 2).should be_false
      app.cv_mode.should eq(Burl::UI::App::Mode::Settings)
    end
  end
end

describe "Burl::UI::App#composition_tag_at" do
  it "keeps every cost tag in the window and off the footer" do
    with_cv_app do |app|
      app.cv_set_window!(1280, 800)
      app.composition_tag_at({8, 10, 14, 18}, 50).should eq({30, 19})      # a tree icon: beside it
      app.composition_tag_at({380, 0, 4, 780}, 50).should eq({392, 140})   # a tall rule: 140 down
      app.composition_tag_at({0, 780, 1280, 1}, 50).should eq({1230, 758}) # footer.rule: in, and above
    end
  end
end

# burl-support2's break pass on RV4 (F1-F3, and a switch that ignored its mute).
describe "Burl::UI::App's composition view, after the break pass" do
  it "leaves the body editor, flushing what was typed, before it opens over it" do
    with_cv_app do |app|
      id = app.cv_open_note!("Typed", "A line.\n")
      app.cv_run("edit-body")
      app.cv_type("Changed ")
      app.cv_run("frame-view-toggle")
      x, y, w, h = app.frame_view_details_rect
      app.frame_view_details_click?(x + w // 2, y + h // 2).should be_true
      app.cv_mode.should eq(Burl::UI::App::Mode::Composition)
      app.cv_body_stored(id).should eq("Changed A line.\n")
    end
  end

  it "switches every row back on when another file opens: a shader name is per file" do
    with_cv_app do |app|
      app.animation_gate.composition.toggle!("tree", "glow")
      with_test_db do |other|
        app.cv_reset_to!(Burl::Notes.new(other.db), other)
        app.animation_gate.composition.all_on?.should be_true
      end
    end
  end
end

describe "Burl::UI::CompositionStats's rows, after the break pass" do
  it "carries the cells a shader painted, so the outline is not the region of its name" do
    cells = [{8, 10, 14, 18}, {8, 54, 14, 18}]
    draws = [Draw.new("diamond", "tree", 0.2, true, [cells[0]]), Draw.new("diamond", "tree", 0.1, true, [cells[1]])]
    row = CStats.from(Log.new, draws, 4.0, 0.0).rows.first
    row.rects.should eq(cells)
    row.last_ms.not_nil!.should be_close(0.3, 1e-9)
  end

  it "shows a drawn pair's mute on its switch, though its paint site did not honour it" do
    log = Log.new
    log.toggle!("divider", "grain")
    CStats.from(log, [draw("divider", "grain", 0.04)], 4.1, 0.0).rows.first.on.should be_false
  end
end

describe "Burl::UI::App#composition_rects" do
  it "outlines a row's painted cells, a rule at its region, and a tree row with no cells nowhere, never at the pane" do
    with_cv_app do |app|
      app.cv_set_composition_regions!([
        Burl::UI::Regions::Region.new("tree", 0, 0, 376, 780),
        Burl::UI::Regions::Region.new("divider", 380, 0, 4, 780),
      ])
      row = ->(region : String, cells : Array(Burl::UI::AnimationGate::Rect)) do
        Burl::UI::CompositionStats::Row.new(region, "s", false, 0.1, 0.1, true, cells)
      end
      none = [] of Burl::UI::AnimationGate::Rect
      app.composition_rects(row.call("tree", [{8, 10, 14, 18}])).should eq([{8, 10, 14, 18}])
      app.composition_rects(row.call("tree", none)).should eq(none) # the frame the view opens on
      app.composition_rects(row.call("divider", none)).should eq([{380, 0, 4, 780}])
    end
  end
end

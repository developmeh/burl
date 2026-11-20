require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285 BUG GUTTERCLICK (burl-recipekind, found measuring CLIPLINK,
# 2026-11-18): a click in the gutter between the body pane and the
# CONTEXT column fell to `#handle_click`'s bare `else`, which is
# `#handle_tree_click`, and that hit-tests the y alone -- so it selected
# the tree row level with the click. A tree click is now only a click in
# the tree pane.
class Burl::UI::App
  def gc_selected_title : String?
    @tree.selected_row.try(&.item.title)
  end

  # The y of tree row `index`'s middle, and an x in each place asked about.
  def gc_row_y(index : Int32) : Int32
    PANEL_Y + views_band_h + index * ROW_HEIGHT + ROW_HEIGHT // 2
  end

  def gc_tree_x : Int32
    @panes.tree.x + @panes.tree.w // 2
  end

  def gc_gutter_x : Int32
    gap = @panes.context.x - (@panes.body.x + @panes.body.w)
    raise "no gutter between body and CONTEXT (#{gap} px)" unless gap > 2
    @panes.body.x + @panes.body.w + gap // 2
  end

  def gc_divider_x : Int32
    gap = @panes.body.x - (@panes.tree.x + @panes.tree.w)
    raise "no gap between tree and body (#{gap} px)" unless gap > 2
    @panes.tree.x + @panes.tree.w + gap // 2
  end
end

private def gc_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "First", body: "one")
        notes.create(nil, "Second", body: "two")
        notes.create(nil, "Third", body: "three")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.handle_click(app.gc_tree_x, app.gc_row_y(0))
        app.gc_selected_title.should eq("First") # the fixture: First is selected
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "a click outside the tree pane (plan 285 BUG GUTTERCLICK)" do
  it "selects nothing when it lands in the gutter between the body and CONTEXT" do
    gc_app do |app|
      app.handle_click(app.gc_gutter_x, app.gc_row_y(2))
      app.gc_selected_title.should eq("First")
    end
  end

  it "selects nothing when it lands in the gap between the tree and the body" do
    gc_app do |app|
      app.handle_click(app.gc_divider_x, app.gc_row_y(2))
      app.gc_selected_title.should eq("First")
    end
  end

  # The control: the same y inside the tree pane is a tree click.
  it "still selects the row when the same click lands in the tree pane" do
    gc_app do |app|
      app.handle_click(app.gc_tree_x, app.gc_row_y(2))
      app.gc_selected_title.should eq("Third")
    end
  end
end

require "./spec_helper"
require "./support/app_helpers"

# The pane draws a bound `[[Text::id]]` with its id hidden, so the hover
# card is placed on the buffer as it is drawn. Helpers are prefixed `hl_`.

class Burl::UI::App
  def hl_window!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @settings.wrap_at = "60"
    # With no window the pane has one row; every line must be on screen.
    @visible_rows = 20
    recompute_body_wrap!
  end

  def hl_anchor(row : Int32) : {Int32, Int32}?
    recipe_hover_anchor(row)
  end

  # The bottom of the last drawn row of buffer line `row`, on screen.
  def hl_drawn_bottom(row : Int32) : Int32
    layout = body_layout
    wrapped = layout.wrapped_lines(@body_wrap)
    last = wrapped.rindex!(&.logical_row.== row)
    rows = body_rows(wrapped)
    visual = rows.visual_of(last)
    while rows.slot_at(visual + 1)
      visual += 1
    end
    rows.y_of(visual, @body_scroll.offset, body_text_top) + ROW_HEIGHT
  end
end

private def hl_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Fieldwork", body: "a target")
        body = "Recipe: Tidy\n  Rename [[Fieldwork::#{target.stable_id}]] to \"Field notes\"\n  Rename [[Fieldwork]] to \"Done\""
        recipe = notes.create(nil, "Tidy", body, format: "recipe")
        db.save
        app = Burl::UI::App.new(notes, db).spec_without_queue!
        app.hl_window!(recipe.id)
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the recipe hover card under a bound link" do
  it "sits under the last drawn line of its step, and of the step after" do
    hl_app do |app|
      {1, 2}.each do |row|
        app.hl_anchor(row).not_nil![1].should eq(app.hl_drawn_bottom(row))
      end
    end
  end
end

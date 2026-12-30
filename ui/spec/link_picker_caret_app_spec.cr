require "./spec_helper"
require "./support/app_helpers"

# Plan 185 backlog, row 49 of note 2441: the pane draws a bound
# `[[Text::id]]` with its id hidden, so it wraps the buffer without the ids.
# The `[[` dropdown wrapped the buffer with them and opened rows below the
# caret, under any such link that reached a wrap. Helpers are prefixed `pc_`.

class Burl::UI::App
  def pc_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def pc_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @settings.wrap_at = "60"
    # With no window the pane has one row; the caret must be on screen.
    @visible_rows = 20
    recompute_body_wrap!
  end

  def pc_step(step : String) : Nil
    run_script(step)
  end

  def pc_picker : {Int32, Int32}?
    link_picker_caret_pixel
  end

  # Where the draw pass puts the caret (`#draw_body_pane`'s caret loop):
  # the drawn buffer's wrap and the drawn column.
  def pc_drawn_caret : {Int32, Int32}
    layout = body_layout
    wrapped = layout.wrapped_lines(@body_wrap)
    pos = display_pos(@body_editor.cursor)
    index = layout.visual_index_of(pos, wrapped).not_nil!
    wl = wrapped[index]
    rows = body_rows(wrapped)
    col = (pos.col - wl.start_col).clamp(0, wl.text.size)
    {body_text_x + prefix_width(wl.text, segment_face_ranges(wl), col),
     rows.y_of(rows.visual_of(index), @body_scroll.offset, body_text_top)}
  end
end

private def pc_app(body : String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Fieldwork", body: "a target")
        link = "[[Fieldwork::#{target.stable_id}]]"
        host = notes.create(nil, "Host", body: body.gsub("LINK", link))
        db.save
        app = Burl::UI::App.new(notes, db).spec_without_queue!
        app.pc_select!(host.id)
        app.pc_window!
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the [[ dropdown under a bound link" do
  it "opens at the caret under a link that wraps only with its id shown" do
    pc_app("notes on LINK today\nsee ") do |app|
      ["edit-body", "editor-down", "editor-end", "type:[[Fie", "wait:0"].each { |step| app.pc_step(step) }
      app.pc_window!
      app.link_picker_open?.should be_true
      app.pc_picker.should eq(app.pc_drawn_caret)
    end
  end

  it "opens at the caret after a link on its own line" do
    pc_app("notes on LINK see ") do |app|
      ["edit-body", "editor-end", "type:[[Fie", "wait:0"].each { |step| app.pc_step(step) }
      app.pc_window!
      app.link_picker_open?.should be_true
      app.pc_picker.should eq(app.pc_drawn_caret)
    end
  end
end

require "./spec_helper"
require "../src/burl_ui/*"

# PAIR-STRIP-NAV (plan 3239): every control in `App::PaneChrome`, in both
# views that draw it. For each, the route a real press takes (nav's
# `#tree_press_route`, the editor's `#edit_body_press`) sends the press on, and
# `#pane_chrome_at`, which `#handle_click` asks, names that control. The
# `case ... in` below does not compile with a member left out. The specs have
# no window, so the rectangles a draw would record are set by hand. Helpers
# are prefixed `pc_`, since every ui spec shares one binary.
class Burl::UI::App
  def pc_layout! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(INITIAL_TREE_PANE_WIDTH)
  end

  def pc_open(id : Int64) : Nil
    # 7 px a character: a headless App has no font, so its own measure is 0.
    @path_row_measure = ->(s : String) { s.size * 7 }
    @tree.replace_items(@notes.all)
    @tree.reveal(id)
    sync_body_to_selection!
  end

  # Puts `control` on screen and returns a point on it.
  def pc_present!(control : PaneChrome) : {Int32, Int32}
    x = @body_pane_x + 100
    case control
    in .path_row?
      {@body_pane_x + 14, 11}
    in .link_search?
      @link_search = LinkSearch.new("burl://note/01a2c9bf8bb87f5887ff7ee72e5be676", nil)
      @link_search_hits << {x, 400, 120, 24, nil}
      {x + 5, 405}
    in .empty_recent?
      @empty_recent_rows << EmptyRecentRow.new(x, 400, 120, 0, "/nowhere/a.burl")
      {x + 5, 405}
    in .pairing_strip?
      offer_pairing!("nixos", "http://10.0.0.5:7373")
      pc_layout!
      @pairing_strip_hits << {x, content_h + 3, 70, GET_ROW_BUTTON_H, "get-pair-not-now"}
      {x + 5, content_h + 7}
    in .empty_get?
      @empty_get_rect = {x, 400, 200, 28}
      {x + 5, 405}
    in .footer?
      @footer_not_now_rect = RaylibCompose::Rect.new(x, footer_y, 60, FOOTER_H)
      {x + 5, footer_y + 4}
    in .recipe_run?
      {x, content_h - 4}
    in .recipe_fix?
      @drawn_fix_buttons << {x, 300, 60, 20, 0}
      {x + 5, 305}
    in .recipe_example?
      @drawn_example_frame = @frame
      @drawn_example_buttons << {x, 300, 60, 20, 0}
      {x + 5, 305}
    end
  end

  # Whether a real left press at (x, y) reaches the controls.
  def pc_sent_on?(x : Int32, y : Int32) : Bool
    if @mode.edit_body?
      gesture = edit_body_press(x, y, true, false).gesture
      gesture.leave_and_click? || gesture.leave_and_press_footer? || gesture.click_recipe_run?
    else
      route = tree_press_route(x, y, true, false)
      route.click_footer? || route.click_body?
    end
  end

  def pc_edit! : Nil
    @actions["edit-body"].call
  end
end

# The views that draw `control`: the empty page's controls have no note to
# edit.
private def pc_views(control : Burl::UI::App::PaneChrome) : Array(Symbol)
  case control
  in .link_search?, .empty_recent?, .empty_get?
    [:nav]
  in .path_row?, .pairing_strip?, .footer?, .recipe_run?, .recipe_fix?, .recipe_example?
    [:nav, :src]
  end
end

# The window each control needs: an empty one, or one with a note open.
private def pc_window(control : Burl::UI::App::PaneChrome, view : Symbol, &)
  with_test_dir do |dir|
    db = Burl::Database.in_memory(File.join(dir, "untitled.burl"))
    begin
      notes = Burl::Notes.new(db.db)
      note = nil
      if pc_views(control).includes?(:src)
        parent = notes.create(nil, "Work", "")
        recipe = control.recipe?
        note = notes.create(parent.id, "Plans", recipe ? "Recipe: a\n  Add text \"x\" to [[Work]]" : "text",
          format: recipe ? "recipe" : "markdown")
      end
      app = Burl::UI::App.new(notes, db)
      app.pc_layout!
      if note
        app.pc_open(note.id)
        app.pc_edit! if view == :src
      end
      yield app
    ensure
      db.close
    end
  end
end

describe "Burl::UI::App::PaneChrome" do
  Burl::UI::App::PaneChrome.values.each do |control|
    pc_views(control).each do |view|
      it "takes a press on #{control} in #{view}" do
        pc_window(control, view) do |app|
          x, y = app.pc_present!(control)
          app.pane_chrome_at(x, y).should eq(control)
          app.pc_sent_on?(x, y).should be_true
        end
      end
    end
  end
end

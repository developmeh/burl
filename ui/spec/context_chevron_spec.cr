require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285, the chevron on the mode-gated CONTEXT sections (coordinator's
# ruling, 2026-11-25): a press on the REFLOW, EXTENSION or TODO header while
# the caret is in the body is the section's own control, so it collapses the
# section without leaving the editor. Before, `#in_context_controls?` started
# each band one row below the header, the press was a click-away, and the
# section it was meant for stopped being drawn. Helpers are prefixed `cch_`,
# since every ui spec shares one binary.
class Burl::UI::App
  def cch_setup(id : Int64) : Nil
    @path_row_measure = ->(s : String) { s.size * 7 }
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(INITIAL_TREE_PANE_WIDTH)
    @tree.replace_items(@notes.all)
    @tree.reveal(id)
    sync_body_to_selection!
    @actions["edit-body"].call
  end

  def cch_header_point(which : Symbol) : {Int32, Int32}
    top = case which
          when :reflow    then context_reflow_top
          when :extension then context_extension_top
          else                 context_todo_top
          end
    {@panes.context.x + 20, top + ROW_HEIGHT // 2}
  end

  def cch_collapsed?(which : Symbol) : Bool
    case which
    when :reflow    then reflow_section.collapsed?
    when :extension then extension_section.collapsed?
    else                 todo_section.collapsed?
    end
  end

  def cch_mode : Mode
    @mode
  end

  def cch_gesture(x : Int32, y : Int32) : Burl::UI::PressRoute::Gesture
    edit_body_press(x, y, true, false).gesture
  end

  def cch_click(x : Int32, y : Int32) : Nil
    scripted_click(x, y)
  end
end

private def cch_app(format : String, extension : String? = nil, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Subject", "text", format: format, extension: extension)
        app = Burl::UI::App.new(notes, db)
        app.cch_setup(note.id)
        app.cch_mode.should eq Burl::UI::App::Mode::EditBody # the fixture fired
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "a press on a mode-gated CONTEXT section's header while editing" do
  {% for which, args in {reflow: {"markdown", nil}, extension: {"code", ".cr"}, todo: {"todotxt", nil}} %}
    it "is the {{ which }} section's own control, and collapses it without leaving the editor" do
      cch_app({{ args[0] }}, {{ args[1] }}) do |app|
        x, y = app.cch_header_point({{ which.symbolize }})
        app.cch_collapsed?({{ which.symbolize }}).should be_false
        app.cch_gesture(x, y).should eq Burl::UI::PressRoute::Gesture::ClickContextControls
        app.cch_click(x, y)
        app.cch_collapsed?({{ which.symbolize }}).should be_true
        app.cch_mode.should eq Burl::UI::App::Mode::EditBody
      end
    end
  {% end %}
end

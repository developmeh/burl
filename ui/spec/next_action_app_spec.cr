require "./spec_helper"
require "../src/burl_ui/*"

# Plan 1501, NEXTACTION, the App half: in the body editor the caret goes
# to the item and the footer says when the search wrapped or found
# nothing. The reading view needs a laid-out frame, so its half is in
# render scenarios (next-action-*). Helpers are prefixed, since every ui
# spec shares one binary.
class Burl::UI::App
  # Selects the note and loads its body, as the next frame would.
  def nxa_select!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def nxa_step(step : String) : Nil
    run_script(step)
  end

  def nxa_mode : Mode
    @mode
  end

  def nxa_row : Int32
    @body_editor.cursor.row
  end

  def nxa_put_caret!(row : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, 0))
  end

  def nxa_status : String?
    @link_status
  end
end

private def with_next_action_app(body : String, format : String = "markdown", &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Open items", body, format: format)
        db.save
        app = Burl::UI::App.new(notes, db)
        app.nxa_select!(note.id)
        app.nxa_step("edit-body")
        app.nxa_mode.should eq(Burl::UI::App::Mode::EditBody) # the fixture fired
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# 1 open, 3 the question (5 and 6 its options), 9 open. The prose at 8
# ends the options list; without it "last" would be another option.
private BODY = "intro\n- [ ] first\n- [x] done\n## Ship? {single}\n\n- [ ] Yes\n- [ ] No\n\nafter\n- [ ] last"

describe "NEXTACTION in the body editor (plan 1501)" do
  it "steps forward through the open items, skipping done ones and options" do
    with_next_action_app(BODY) do |app|
      app.nxa_put_caret!(0)
      app.nxa_step("next-action")
      app.nxa_row.should eq 1
      app.nxa_step("next-action")
      app.nxa_row.should eq 3
      app.nxa_step("next-action")
      app.nxa_row.should eq 9
      # The editor always shows its caret, so a step there is never
      # announced as unseen (burl-bellcaret's rule for the shared helper).
      (app.nxa_status || "").should_not start_with("open item on")
      app.nxa_status.should_not eq "wrapped to the first open item"
    end
  end

  it "wraps past the last item to the first, and says so" do
    with_next_action_app(BODY) do |app|
      app.nxa_put_caret!(9)
      app.nxa_step("next-action")
      app.nxa_row.should eq 1
      app.nxa_status.should eq "wrapped to the first open item"
    end
  end

  it "goes back, and wraps past the first to the last" do
    with_next_action_app(BODY) do |app|
      app.nxa_put_caret!(9)
      app.nxa_step("prev-action")
      app.nxa_row.should eq 3
      app.nxa_put_caret!(1)
      app.nxa_step("prev-action")
      app.nxa_row.should eq 9
      app.nxa_status.should eq "wrapped to the last open item"
    end
  end

  it "says there is nothing, and leaves the caret, in a note with no open item" do
    with_next_action_app("all\n- [x] done\nhere") do |app|
      app.nxa_put_caret!(2)
      app.nxa_step("next-action")
      app.nxa_row.should eq 2
      app.nxa_status.should eq "No open questions or tasks in this note"
    end
  end

  it "steps through a todo.txt note's open lines" do
    with_next_action_app("x 2026-11-18 done\ncall\n\nwrite", "todotxt") do |app|
      app.nxa_put_caret!(0)
      app.nxa_step("next-action")
      app.nxa_row.should eq 1
      app.nxa_step("next-action")
      app.nxa_row.should eq 3
    end
  end
end

# K1 (burl-support's break pass on d96567e4): a view with no reading
# caret -- here a todo.txt calendar -- moves only the editor's cursor,
# so each press has to start from the line the last one landed on, in
# that note only, and the footer names the item the view cannot show.
private def with_next_action_calendar(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "Calendar A", "call the printer due:2026-11-20\nx 2026-11-18 done\nwrite it up due:2026-11-21", format: "todotxt")
        b = notes.create(nil, "Calendar B", "first in B\nsecond in B", format: "todotxt")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.nxa_select!(a.id)
        app.nxa_step("set-view-calendar")
        app.nxa_calendar?.should be_true # the fixture fired: no reading caret here
        yield app, a, b
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

class Burl::UI::App
  def nxa_calendar? : Bool
    calendar_view?
  end
end

describe "NEXTACTION in a view with no reading caret (plan 1501, K1)" do
  it "cycles, and names each item in the footer, because the calendar cannot show it" do
    with_next_action_calendar do |app, _, _|
      app.nxa_mode.should eq(Burl::UI::App::Mode::Tree)
      app.nxa_step("next-action")
      app.nxa_row.should eq 0
      app.nxa_status.should eq "open item on line 1: call the printer due:2026-11-20"
      app.nxa_step("next-action")
      app.nxa_row.should eq 2 # the second press differs from the first
      app.nxa_status.should eq "open item on line 3: write it up due:2026-11-21"
      app.nxa_step("next-action")
      app.nxa_row.should eq 0
      app.nxa_status.should eq "wrapped to the first open item, line 1: call the printer due:2026-11-20"
    end
  end

  it "starts in another note from that note's own top, not the line remembered in the first" do
    with_next_action_calendar do |app, _, b|
      app.nxa_step("next-action")
      app.nxa_step("next-action")
      app.nxa_row.should eq 2
      app.nxa_select!(b.id)
      app.nxa_step("set-view-calendar")
      app.nxa_calendar?.should be_true
      app.nxa_step("next-action")
      app.nxa_row.should eq 0
      # Keyed by note: started from A's line 2 it would wrap, and say
      # "wrapped to the first open item, line 1: first in B".
      app.nxa_status.should eq "open item on line 1: first in B"
    end
  end
end

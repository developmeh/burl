require "./spec_helper"
require "./support/app_helpers"

# A list that writes 1000 times or more says the window will pause, on one drawn frame
# before it is written (note 2897 unit 7). Every `wline_` helper is this
# file's own.
class Burl::UI::App
  def wline_start!(id : Int64) : Nil
    @window_w = 1280
    @window_h = 800
    self.lists_shown_first = true
    apply_pane_row!(@splitter.position)
    @tree.select_item(id)
    reload_body_from_tree!
    spec_accept_recipe! || raise "the recipe of the fixture was not accepted"
    recipe_run!
    recipe_frame_drawn!
    recipe_frame_shown!(false)
    recipe_start_shown_list!
  end

  # Turns until the list is worked out: it has landed, or says it will.
  def wline_work_out! : Nil
    1000.times do
      break if @recipe_kept.working.empty? || footer_file_details.starts_with?("Writing ")
      recipe_turn!(1.second)
    end
  end

  def wline_turn! : Nil
    recipe_turn!(1.second)
  end

  def wline_frame!(minimized = false) : Nil
    recipe_frame_drawn! unless minimized
    recipe_frame_shown!(minimized)
  end

  def wline_footer : String
    footer_file_details
  end
end

# `tasks` in Inbox for the list, the first `there` of them in Today already.
private def wline_app(tasks : Int32, there = 0, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    inbox = String.build { |io| tasks.times { |i| io << (i.zero? ? "" : "\n") << "Task " << i << " +home" } }
    notes.create(nil, "Inbox", inbox, format: "todotxt")
    held = (0...there).map { |i| "\nTask #{i} +home" }.join
    today = notes.create(nil, "Today", "Walk +health#{held}", format: "todotxt").id
    recipe = notes.create(nil, "R", "Recipe: R\n  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]",
      format: "recipe").id
    db.save
    app = Burl::UI::App.new(notes, db)
    written = -> { notes.find(today).not_nil!.body.lines.size - 1 - there }
    begin
      yield app, recipe, written
    ensure
      app.close_database!
    end
  end
end

# No number: the writes held are lines and steps, not the items given.
private WLINE = "Writing the tasks. The window pauses until they are written."

describe "the line before a long write" do
  # Predicted: the list is worked out, the line shows, and nothing lands
  # until a frame has been drawn and shown; then all lands and the line goes.
  it "is on a drawn frame before anything is written, and gone after" do
    wline_app(1000) do |app, recipe, written|
      app.wline_start!(recipe)
      app.wline_work_out!
      app.wline_footer.should eq(WLINE)
      app.wline_turn!
      written.call.should eq(0)
      app.wline_frame!
      app.wline_turn!
      written.call.should eq(1000)
      app.wline_footer.should_not eq(WLINE)
    end
  end

  # Predicted: a minimized window draws nothing, so nothing waits for it.
  it "waits for no frame while the window is minimized" do
    wline_app(1000) do |app, recipe, written|
      app.wline_start!(recipe)
      app.wline_work_out!
      app.wline_frame!(minimized: true)
      app.wline_turn!
      written.call.should eq(1000)
    end
  end

  # Predicted: 1002 given with 2 there already is 1000 writes, so the line.
  it "is said for 1000 writes of a longer list" do
    wline_app(1002, there: 2) do |app, recipe, written|
      app.wline_start!(recipe)
      app.wline_work_out!
      app.wline_footer.should eq(WLINE)
      app.wline_frame!
      app.wline_turn!
      written.call.should eq(1000)
    end
  end

  # Predicted: 1000 given with 1 there already is 999 writes, and no line.
  it "is not said under 1000 writes" do
    wline_app(1000, there: 1) do |app, recipe, written|
      app.wline_start!(recipe)
      app.wline_work_out!
      written.call.should eq(999)
      app.wline_footer.should_not start_with("Writing ")
    end
  end
end

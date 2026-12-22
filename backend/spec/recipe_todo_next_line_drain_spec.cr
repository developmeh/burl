require "./spec_helper"

# Plan 430 backlog from slice 6, ruled a defect by burl-coordinator: the
# next todo.txt line is written twice when two copies each tick the same
# occurrence while apart. AC: two copies that each tick the same
# occurrence while apart, drained both ways, end with exactly one next
# line.
#
# Predicted before the fix: each copy appends its next line under a fresh
# line id, so the drain sees two different lines and keeps both.

private NEXT_LINE = "Run [[Tidy]] due:2099-01-06 rec:1d"

private def tnl_tick(db : Burl::Database, device : String) : Nil
  notes = Burl::Notes.new(db.db)
  recipe = notes.all.find { |n| n.title == "Tidy" }.not_nil!
  acceptance = Burl::Recipe::Acceptance.new(db.db, notes, device)
  acceptance.accept!(recipe.id)
  spec_typed!(notes, acceptance, notes.all.find! { |n| n.title == "Todo" }.id)
  log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
  Burl::Recipe::TodoSchedule.run_due!(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 0), device)
  db.save
end

# Home and a published copy each tick the line while apart; then
# `home_drains` says which side imports the other. Returns the todo
# note's lines on the side that imported.
private def tnl_lines_after(home_drains : Bool) : Array(String)
  lines = [] of String
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    notes.create(nil, "Tidy", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
    notes.create(nil, "Inbox")
    todo = notes.create(nil, "Todo", body: "Call Mom\nRun [[Tidy]] due:2099-01-05 rec:1d", format: "todotxt")
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      open = true
      begin
        tnl_tick(copy, "device-b")
        tnl_tick(home, "device-a")
        if home_drains
          copy.close
          open = false
          home.import_from!(copy_path)
          lines = Burl::Notes.new(home.db).find(todo.id).not_nil!.body.split('\n')
        else
          copy.import_from!(home.path)
          lines = Burl::Notes.new(copy.db).find(todo.id).not_nil!.body.split('\n')
        end
      ensure
        copy.close if open
      end
    end
  end
  lines
end

describe "the next todo.txt line, written by two copies apart" do
  it "is one line when home drains the copy" do
    lines = tnl_lines_after(true)
    lines.count(NEXT_LINE).should eq(1)
    lines.count(&.ends_with?("Run [[Tidy]] due:2099-01-05 rec:1d")).should eq(1)
  end

  it "is one line when the copy drains home" do
    lines = tnl_lines_after(false)
    lines.count(NEXT_LINE).should eq(1)
    lines.count(&.ends_with?("Run [[Tidy]] due:2099-01-05 rec:1d")).should eq(1)
  end
end

describe "Burl::Recipe::TodoSchedule.next_line_id" do
  it "is the same for the same occurrence and line, different otherwise, and dated by the occurrence" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = notes.create(nil, "Tidy", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
      other = notes.create(nil, "Other", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
      id = Burl::Recipe::TodoSchedule.next_line_id(recipe, "2099-01-05", "line-a")
      id.size.should eq(32)
      Burl::Recipe::TodoSchedule.next_line_id(recipe, "2099-01-05", "line-a").should eq(id)
      Burl::Recipe::TodoSchedule.next_line_id(recipe, "2099-01-06", "line-a").should_not eq(id)
      Burl::Recipe::TodoSchedule.next_line_id(recipe, "2099-01-05", "line-b").should_not eq(id)
      Burl::Recipe::TodoSchedule.next_line_id(other, "2099-01-05", "line-a").should_not eq(id)
      Burl::TaskDates.minted_on?(id).should eq("2099-01-05")
    end
  end
end

describe "Burl::TaskWrite#append" do
  it "takes over a trailing blank line and gives the new line the id it is handed" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      todo = notes.create(nil, "Todo", body: "Call Mom\n", format: "todotxt")
      db.save
      id = Burl::Blocks.new_stable_id
      Burl::TaskWrite.new(notes).append(todo.id, "Water plants", id).status.written?.should be_true
      notes.find(todo.id).not_nil!.body.should eq("Call Mom\nWater plants")
      notes.blocks.of(todo.id).map(&.stable_id).last.should eq(id)
    end
  end
end

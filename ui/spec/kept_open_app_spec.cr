require "./spec_helper"
require "./support/app_helpers"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan SAVEKEEPS slice 4 (Paul, REVIEW 2026-12-24, A): the next open of a
# notebook offers the text kept when a save failed. "Open it" makes a note
# with the whole kept text beside the one it came from and never changes
# that one; "Not now" asks again at the next open.
class Burl::UI::App
  def ko_open!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def ko_type!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def ko_shown : Int64?
    @body_note_id
  end
end

private OFFER = %(text of "Typed" was kept when it could not be saved  [ Open it ]  [ Not now ])

private record Ko, notes : Burl::Notes, db : Burl::Database, id : Int64, recovered : String do
  def window : Burl::UI::App
    app = Burl::UI::App.new(notes, db)
    app.spec_without_queue!
    app.action_failure_io = IO::Memory.new
    app
  end

  def copies : Array(String)
    Dir.glob(File.join(recovered, "*.md"))
  end

  def asks : Array(String)
    Dir.glob(File.join(recovered, "*.md.ask"))
  end

  def titles : Array(String)
    notes.children(nil).map(&.title)
  end

  def body : String
    notes.find(id).not_nil!.body
  end

  # A window whose save fails and which is then gone, as after a kill.
  def fail_a_save! : Burl::UI::App
    app = window
    app.ko_open!(id)
    app.spec_run_script_step("save-fails:full")
    app.ko_type!("typed ")
    app.spec_run_script_step("save")
    app
  end
end

private def with_kept_notebook(&)
  saved = {"BURL_UI_SETTINGS", "BURL_UI_RECOVERED_DIR", "BURL_UI_CRASH_DIR"}.map { |name| {name, ENV[name]?} }
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["BURL_UI_RECOVERED_DIR"] = recovered = File.join(dir, "recovered")
    ENV["BURL_UI_CRASH_DIR"] = File.join(dir, "crashes")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Typed", "first line", format: "markdown")
        notes.create(nil, "Other", "other line", format: "markdown")
        db.save
        yield Ko.new(notes, db, note.id, recovered)
      end
    ensure
      saved.each { |(name, value)| value ? (ENV[name] = value) : ENV.delete(name) }
    end
  end
end

describe "text kept when a save failed, at the next open" do
  it "is not offered by the window that kept it" do
    with_kept_notebook do |t|
      app = t.fail_a_save!
      t.asks.size.should eq 1
      app.footer_file_tail.should be_nil
    end
  end

  it "is offered by the next window, naming the note" do
    with_kept_notebook do |t|
      t.fail_a_save!
      app = t.window

      app.footer_file_details.should eq OFFER
      app.footer_file_tail.should eq "  [ Open it ]  [ Not now ]"
    end
  end

  it "makes a note with the whole kept text beside the original on Open it" do
    with_kept_notebook do |t|
      t.fail_a_save!
      text = File.read(t.copies.first)
      app = t.window
      app.kept_open!

      t.titles.size.should eq 3
      t.titles[0].should eq "Typed"
      t.titles[1].should start_with "Typed - kept "
      t.titles[2].should eq "Other"
      made = t.notes.children(nil)[1]
      made.body.should eq text
      made.body.should contain "typed first line"
      app.ko_shown.should eq made.id
      t.body.should eq "first line"
      t.copies.should be_empty
      t.asks.should be_empty
      app.footer_file_tail.should be_nil
    end
  end

  it "keeps the copy on Not now, and asks again at the open after" do
    with_kept_notebook do |t|
      t.fail_a_save!
      app = t.window
      app.kept_not_now!

      app.footer_file_tail.should be_nil
      t.copies.size.should eq 1
      t.asks.size.should eq 1
      t.window.footer_file_details.should eq OFFER
    end
  end

  it "is not offered once the same window saved the text" do
    with_kept_notebook do |t|
      app = t.fail_a_save!
      app.spec_run_script_step("save-works")
      app.spec_run_script_step("save")

      t.body.should eq "typed first line"
      t.asks.should be_empty
      t.copies.size.should eq 1
      t.window.footer_file_tail.should be_nil
    end
  end

  it "puts the new note at the end of the top level when the original is in Deleted" do
    with_kept_notebook do |t|
      t.fail_a_save!
      Burl::Deleted.trash!(t.notes, t.id)
      app = t.window
      app.kept_open!

      made = t.notes.find(app.ko_shown.not_nil!).not_nil!
      made.parent_id.should be_nil
      made.title.should start_with "Typed - kept "
      t.notes.children(nil).last.id.should eq made.id
      t.copies.should be_empty
    end
  end

  it "keeps the copy when the note cannot be made" do
    with_kept_notebook do |t|
      t.fail_a_save!
      app = t.window
      app.spec_run_script_step("save-fails:full")
      app.kept_open!

      t.copies.size.should eq 1
      t.asks.size.should eq 1
      app.footer_file_details.should start_with "could not make the note - the text is still in "
    end
  end
end

# What a person types can hold fences and boxes; the note made of it keeps
# them as text.
describe "the note made of kept text" do
  it "holds text that has a fence of its own whole, in one block" do
    with_kept_notebook do |t|
      app = t.window
      app.ko_open!(t.id)
      app.spec_run_script_step("save-fails:full")
      app.ko_type!("```\ninside\n```\n")
      app.spec_run_script_step("save")
      later = t.window
      later.kept_open!

      made = t.notes.children(nil)[1]
      made.body.should contain "````\n```\ninside\n```\nfirst line\n````\n"
      made.body.lines.count(&.starts_with?("````")).should eq 2
    end
  end

  it "adds no task for an unchecked box in the kept text" do
    with_kept_notebook do |t|
      app = t.window
      app.ko_open!(t.id)
      app.spec_run_script_step("save-fails:full")
      app.ko_type!("- [ ] buy bread\n")
      app.spec_run_script_step("save")
      later = t.window
      later.kept_open!

      made = t.notes.children(nil)[1]
      made.body.should contain "- [ ] buy bread"
      Burl::Tasks.of_body(made.id, made.title, made.body, made.format).should be_empty
      # The control: the same line in a note of its own is a task.
      Burl::Tasks.of_body(made.id, made.title, "- [ ] buy bread", made.format).size.should eq 1
    end
  end
end

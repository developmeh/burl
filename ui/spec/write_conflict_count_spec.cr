require "./spec_helper"
require "../src/burl_ui/*"

# #587: the conflict count the footer reads is refreshed by a flush that
# could change it -- one that collided, and one made while a conflict
# was standing, since your own edit can retire it.
#
# The render scenarios `write-conflict-own-delete` and
# `write-conflict-other-edit` make their conflict with `remote-write:`,
# which refreshes the count itself. So neither reaches the other half of
# the condition, a collision found by the person's own flush. This is
# where that half is pinned: a second writer changes a line behind the
# app's back, and Esc flushes the person's different edit of it.
class Burl::UI::App
  def wcc_spec_step(step : String) : Nil
    run_script(step)
  end

  # Retype one line in place, keeping its block id -- what typing over a
  # line does, and what no script step can do (a paste replaces blocks).
  def wcc_retype_line(row : Int32, text : String) : Nil
    @body_editor.replace_line(row, text)
  end
end

private def with_wcc_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "book.burl"))
    begin
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Only", "")
      db.save
      app = Burl::UI::App.new(notes, db)
      # Mint the blocks the merge is three-way about: the body is
      # materialised from blocks, never the other way.
      {"edit-body", "select-all", "clipboard:line one\\nline two", "paste", "escape"}.each { |s| app.wcc_spec_step(s) }
      yield app, db, note
    ensure
      db.close
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# The person retypes line 2 -- the same block, not a paste, which would
# delete it and insert a new one, and not an append, which Diff3 merges;
# a second writer changes that line in `blocks` without telling the
# app; Esc flushes, and collides.
private def collide_on_line_two(app : Burl::UI::App, db : Burl::Database, note : Burl::Note) : Nil
  app.wcc_spec_step("edit-body")
  app.wcc_retype_line(1, "mine at the desk")
  second = Burl::Blocks.new(db.db, "second-writer")
  second.set_text(second.of(note.id)[1].stable_id, "theirs on the train")
  app.wcc_spec_step("escape")
end

describe "the write-conflict count after a flush (#587)" do
  it "counts a collision the person's own flush finds, with nothing standing before it" do
    with_wcc_app do |app, db, note|
      app.queued_write_conflicts.should eq(0)
      collide_on_line_two(app, db, note)
      db.write_conflict_count.should eq(1)
      app.queued_write_conflicts.should eq(1)
      app.body_conflict_marks.should eq(1)
    end
  end

  it "drops the count when your own edit deletes the conflicted line" do
    with_wcc_app do |app, db, note|
      collide_on_line_two(app, db, note)
      app.queued_write_conflicts.should eq(1)
      {"edit-body", "select-all", "clipboard:line one", "paste", "escape"}.each { |s| app.wcc_spec_step(s) }
      db.write_conflict_count.should eq(0)
      app.queued_write_conflicts.should eq(0)
      app.body_conflict_marks.should eq(0)
    end
  end
end

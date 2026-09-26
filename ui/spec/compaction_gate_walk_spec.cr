require "./spec_helper"
require "../src/burl_ui/*"

# The first-edit autosave stall (2026-09-26): the compaction gate's full
# garbage walk ran on the frame, 847.7 ms on a copy of burl.burl, on a
# session's first autosave. Paul's ruling moved it to the quit, after the
# window has gone. These examples pin both halves by counting
# `Merkle#garbage_walks` on the handle the app holds, which is the count
# `merkle_spec.cr` already trusts for #573.

class Burl::UI::App
  def spec_autosave_now! : Nil
    save_or_compact!
  end
end

# An App over an on-disk notebook the example owns outright. Not
# `with_test_db`: `#close_database!` closes the handle itself, and the
# helper's `ensure` would close it a second time.
private def with_gate_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "gate.burl"))
    begin
      notes = Burl::Notes.new(db.db)
      yield Burl::UI::App.new(notes, db), db, notes
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the compaction gate's garbage walk (first-edit autosave stall)" do
  it "is not taken by the autosave on a cold handle" do
    with_gate_app do |app, db, notes|
      notes.create(nil, "a note", "a body")
      db.merkle.garbage_walks.should eq(0)
      app.spec_autosave_now!
      db.merkle.garbage_walks.should eq(0)
      db.close
    end
  end

  # The memo is warm, then a root goes away with the rewalk window
  # already spent -- exactly the case `Merkle#garbage_bytes` answers with
  # a full walk. The autosave must not.
  it "is not taken by the autosave after a root loss, even past the rewalk window" do
    with_gate_app do |app, db, notes|
      note = notes.create(nil, "Churn")
      5.times { |i| notes.set_body(note.id, "revision #{i}") }
      db.garbage_bytes(at: Time.utc - Burl::Merkle::GARBAGE_REWALK_WINDOW - 1.minute)
      walks = db.merkle.garbage_walks
      walks.should eq(1)

      db.merkle.prune_checkpoints!(0, 0, 0).should be > 0
      app.spec_autosave_now!
      db.merkle.garbage_walks.should eq(walks)
      db.close
    end
  end

  it "is taken at quit, by close_database!" do
    with_gate_app do |app, db, notes|
      notes.create(nil, "a note", "a body")
      db.merkle.garbage_walks.should eq(0)
      app.close_database!
      db.merkle.garbage_walks.should eq(1)
    end
  end
end

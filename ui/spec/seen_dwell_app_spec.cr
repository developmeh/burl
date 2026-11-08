require "./spec_helper"
require "../src/burl_ui/*"

# burl-ff's finding on f90d562a, burl-fb's ruling: the dwell is keyed on
# a note id, and ids are per file. A file switch (`App#reset_to!`) cleared
# the open note but not the dwell, so after 2 s on note 1 in one file,
# opening another whose selection lands on ITS note 1 made `arrive` a
# no-op with the time already past the dwell -- that note recorded as
# looked at on its first leave, never having been open. The clock is the
# script's `wait:`, pinned; no real time passes.
class Burl::UI::App
  def sd_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def sd_sync! : Nil
    refresh_db_file_size
    sync_body_to_selection!
  end

  def sd_step(step : String) : Nil
    run_script(step)
  end

  def sd_looked?(id : Int64) : Bool
    @seen_dwell.looked?(id)
  end
end

describe "the seen dwell across a file switch (plan 409 slice 4, burl-ff)" do
  it "does not let the next file's note with the same id inherit the time" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          first = notes.create(nil, "In the first file")
          db.save
          other = File.join(dir, "other.burl")
          other_db = Burl::Database.create(other)
          second = Burl::Notes.new(other_db.db).create(nil, "In the other file")
          other_db.save
          other_db.close
          second.id.should eq(first.id) # the premise: one id, two notes

          app = Burl::UI::App.new(notes, db)
          app.sd_select!(first.id)
          app.sd_sync!
          app.sd_step("wait:3")
          app.sd_looked?(first.id).should be_true # the control: the dwell counts in one file

          app.open_database!(other)
          app.sd_select!(second.id)
          app.sd_sync!
          app.sd_looked?(second.id).should be_false
        ensure
          # The switch leaves the window on a connection only this closes.
          app.try { |a| a.db.close unless a.db.same?(db) }
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end

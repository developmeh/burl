require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# Plan 285's backlog (lane-smallfix; burl-ff's pass on lane-busy2): Save
# As saves home a second time on its way to the copy, because writing the
# copy commits home's fork row and pin after home's first save, and only a
# save rewrites home's zip tail to match. Skipping that save was tried on
# lane-busy2 and left home's tail 2.1 KB behind on every Save As, which
# only render goldens (12 of them) noticed. This is the test of its own:
# after Save As, home on disk is exactly what saving it again would
# leave, so nothing about home is owed.

describe "Save As leaves home saved (plan 285 backlog, lane-smallfix)" do
  it "leaves home's file as a fresh save of it would" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Mine", "body")
          db.save
          app = Burl::UI::App.new(notes, db)
          app.spec_select!(note.id)
          # Something owed, so Save As has a first save to make as well.
          app.spec_step("create-sibling")
          app.spec_step("escape")
          home = db.path
          target = File.join(dir, "copy.burl")

          app.save_as!(target)
          # The fixture fired: the window is on the copy now.
          app.db.path.should eq(target)
          after_save_as = File.read(home).to_slice.dup
          size_after_save_as = File.size(home)

          again = Burl::Database.open(home)
          begin
            again.save
          ensure
            again.close
          end
          # The size first: a stale tail is a different length, and that
          # reads as a number rather than as two byte dumps.
          File.size(home).should eq(size_after_save_as)
          File.read(home).to_slice.should eq(after_save_as)
        ensure
          # Save As leaves the window on a connection only this closes.
          app.try { |a| a.db.close unless a.db.same?(db) }
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end

require "./spec_helper"
require "./support/app_helpers"

# A link for a note this copy does not have yet: while the footer says
# that a sync may bring it, its Sync button is outlined.

private def mls_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    begin
      yield Burl::UI::App.new(Burl::Notes.new(db.db), db)
    ensure
      db.close
    end
  end
ensure
  previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
end

private MLS_LINK = "burl://note/0de00000000000000000000000000000"

describe "Sync beside a link to a note this copy does not have" do
  it "is not outlined before such a link arrives" do
    mls_app do |app|
      app.pin_sync!("ready")
      app.sync_asked_for?.should be_false
    end
  end

  it "is outlined while the footer says a sync may bring the note" do
    mls_app do |app|
      app.pin_sync!("ready")
      app.arrive_missing_note_link!(MLS_LINK)
      app.sync_asked_for?.should be_true
    end
  end

  it "stops being outlined when the footer says something else" do
    mls_app do |app|
      app.pin_sync!("ready")
      app.arrive_missing_note_link!(MLS_LINK)
      app.pin_sync!("done")
      app.sync_asked_for?.should be_false
    end
  end

  it "has nothing to outline with no computer to sync with" do
    mls_app do |app|
      app.arrive_missing_note_link!(MLS_LINK)
      app.sync_asked_for?.should be_false
    end
  end
end

require "./spec_helper"
require "./support/app_helpers"

# A history setting that cannot be saved says so in the footer, as every
# refused setting does (`#wire_settings_refusal!`). Helpers are prefixed `hr_`.

class Burl::UI::App
  def hr_refused(&) : String?
    @link_status = nil
    yield
    @link_status
  end

  def hr_readonly! : Nil
    run_script("settings-readonly")
  end
end

private def hr_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    path = File.join(dir, "settings.json")
    ENV["BURL_UI_SETTINGS"] = path
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Host", "text")
        db.save
        app = Burl::UI::App.new(notes, db).spec_without_queue!
        app.hr_readonly!
        yield app
      end
    ensure
      File.chmod(path, 0o600) if File.exists?(path)
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "a history setting that cannot be saved" do
  it "says so for the column's side and for the notes under it" do
    hr_app do |app|
      app.hr_refused { app.show_context_side!("history") }.to_s.should start_with("settings not saved - ")
      app.hr_refused { app.toggle_history_with_children! }.to_s.should start_with("settings not saved - ")
    end
  end
end

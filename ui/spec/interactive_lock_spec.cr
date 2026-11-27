require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/app_helpers"

# Plan 247, COMPACTMCP: a window that has a notebook holds its interactive
# lock, so burl-mcp's idle compactor in another process defers rather
# than freezing the window's next save (`Database#interactive_elsewhere?`).
# `App#reset_to!` takes it for every notebook a window comes to look at;
# `Database#close` lets it go.
describe "a window's interactive lock (plan 247)" do
  it "is held while the window has the notebook, and let go when it closes" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          compactor_side = Burl::Database.open(db.path)
          begin
            compactor_side.interactive_elsewhere?.should be_false # nothing holds it yet
            Burl::UI::App.new(Burl::Notes.new(db.db), db)
            compactor_side.interactive_elsewhere?.should be_true
            db.close
            compactor_side.interactive_elsewhere?.should be_false
          ensure
            compactor_side.close
          end
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end

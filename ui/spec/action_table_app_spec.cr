require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/app_helpers"

# burl's action table as a kit `ActionTable` (#571 slice 6), on a real
# `App` with no window.
#
# Building the App at all is the first assertion: the kit table refuses a
# name registered twice, so the literal tables, the two chained ones
# (`import_pick_actions`, `read_actions`) and every minted family
# (`open-recent:N`, `todo-toggle:N`, ...) registering with no collision
# is what `App.new` returning proves. A Hash had let a collision replace
# the earlier verb in silence.
#
# The script route is driven here. A key and a menu entry are read from
# raylib, which a windowless App cannot press; those two are shown on a
# real display with `BURL_UI_ACTION_LOG` (see the commit).

private def with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield Burl::UI::App.new(Burl::Notes.new(db.db), db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "burl's action table (#571 slice 6)" do
  it "builds as one kit table, every verb under exactly one name" do
    with_app do |app|
      table = app.spec_actions
      table.should be_a RaylibCompose::ActionTable
      names = [] of String
      table.each_key { |n| names << n }
      names.size.should eq table.size
      names.uniq.size.should eq names.size
      # The chained tables arrived, not only build_actions' own.
      table.has_key?("find").should be_true
      table.has_key?("import-pick-cancel").should be_true
    end
  end

  # BUG ACTIONLOG (plan 285, 2026-11-18). This example used to set its own
  # observer, which replaced the App's, so it passed while the App's
  # action log wrote nothing from 2026-11-05. It now reads the log the App
  # writes, through the App's one observer, and the kit refuses a second
  # observer outright.
  it "writes a script step's verb name to BURL_UI_ACTION_LOG, through the App's one observer" do
    previous = ENV["BURL_UI_ACTION_LOG"]?
    with_test_dir do |dir|
      log = File.join(dir, "actions.log")
      ENV["BURL_UI_ACTION_LOG"] = log
      begin
        with_app do |app|
          app.spec_run_script_step("find")
          File.read(log).lines.should eq ["find"]
          expect_raises(RaylibCompose::ActionTable::ObserverAlreadySet) do
            app.spec_actions.observe { |_| nil }
          end
        end
      ensure
        previous ? (ENV["BURL_UI_ACTION_LOG"] = previous) : ENV.delete("BURL_UI_ACTION_LOG")
      end
    end
  end

  it "refuses an unknown verb by name rather than returning something" do
    with_app do |app|
      expect_raises(RaylibCompose::ActionTable::UnknownAction, /"no-such-verb"/) do
        app.spec_actions["no-such-verb"]
      end
    end
  end
end

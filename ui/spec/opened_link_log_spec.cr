require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# What burl writes on standard error for a link or a file it was asked to
# open and did not: the link, and the path in it, as `inspect` shows them.

class Burl::UI::App
  def spec_oll_status : String?
    @link_status
  end
end

private def with_oll_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.open_log = IO::Memory.new
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "a link burl did not open, on standard error" do
  it "is printed by the window as inspect shows it" do
    with_oll_app do |app|
      app.receive_os_open!("/nonexistent/a\e[2J.burl")
      app.open_log.to_s.should eq(%(burl: "/nonexistent/a\\e[2J.burl": not a burl database, so it was not opened\n))
    end
  end

  it "is called unreadable when its path holds a zero byte" do
    with_oll_app do |app|
      app.receive_os_open!("burl://open/nonexistent/x%00.burl")
      app.open_log.to_s.should eq(%(burl: "burl://open/nonexistent/x%00.burl": #{Burl::UI::App::PULL_UNREADABLE_LINK}\n))
    end
  end

  # A path the link reader never sees, so this holds whatever it refuses.
  it "fails as an action does when opening it raises, and the window stays" do
    with_oll_app do |app|
      io = IO::Memory.new
      app.action_failure_io = io
      app.receive_os_open!("/nonexistent/x\u0000.burl")
      io.to_s.should start_with(%(burl: action "open-link" failed and burl kept running: ))
      app.spec_oll_status.should eq("open-link failed - see stderr")
    end
  end

  it "is printed at start as inspect shows it, and so is the path in it" do
    source = File.read(File.join(__DIR__, "..", "src", "ui.cr"))
    source.should contain("no such file: \#{candidate.inspect}")
    source.should contain("not a burl database: \#{candidate.inspect}")
    source.should contain("burl: \#{path.inspect} is a directory")
    source.lines.select(&.matches?(/STDERR\.puts .*#\{(argument|candidate)\}/))
      .reject(&.includes?("has no path")).should be_empty
  end
end

require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# REVIEW 2939: Start shows the first code for 5 minutes; after Hide the
# panel and the footer have none until somebody asks again.

class Burl::UI::App
  def sca_host : Burl::Serve::Host
    @serve_host.not_nil!
  end

  def sca_footer : String?
    serving_status_text
  end

  def sca_stop! : Nil
    stop_serving!
  end
end

private def with_serving_app(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "BURL_UI_SETTINGS"}.map { |name| {name, ENV[name]?} }
  with_test_dir do |dir|
    ENV["HOME"] = dir
    ENV["XDG_CONFIG_HOME"] = File.join(dir, "xdg")
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.start_serving!
        begin
          yield app
        ensure
          app.sca_stop!
        end
      end
    ensure
      saved.each { |name, value| value ? (ENV[name] = value) : ENV.delete(name) }
    end
  end
end

describe "the Serve panel's code, only when asked (REVIEW 2939)" do
  it "shows the first code at Start, for 5 minutes" do
    with_serving_app do |app|
      gate = app.sca_host.gate
      gate.on_demand?.should be_true
      left = gate.showing_seconds_left.not_nil!
      left.should be > 295
      left.should be <= 300
      app.sca_footer.not_nil!.should match(/ - code \d{6} \(\d+s\)\z/)
    end
  end

  it "has no code in the footer after Hide, and one again after Show" do
    with_serving_app do |app|
      app.hide_serve_code!
      app.sca_host.gate.showing?.should be_false
      app.sca_footer.not_nil!.should match(/\Aserving 127\.0\.0\.1:\d+\z/)
      app.show_serve_code!
      app.sca_footer.not_nil!.should contain(" - code ")
    end
  end

  it "names who wants to connect with the address and the time" do
    with_serving_app do |app|
      asked = Burl::Serve::Host::CodeAsk.new("192.168.1.77", Time.local(2026, 12, 23, 14, 31, 0))
      app.serve_asked_line(asked).should eq("192.168.1.77 wants to connect, asked at 14:31.")
    end
  end

  it "says the minutes left rounded up" do
    with_serving_app do |app|
      app.serve_shows_line(300).should eq("Shows for 5 more minutes, then no code works.")
      app.serve_shows_line(181).should eq("Shows for 4 more minutes, then no code works.")
      app.serve_shows_line(60).should eq("Shows for 1 more minute, then no code works.")
    end
  end
end

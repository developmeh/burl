require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/app_helpers"

# A click on a Serve panel field gives that field the keyboard (plan 281,
# SERVECLICKFOCUS). Before, only Tab and a click on a row of the list moved
# it, so a person who clicked the code field typed into the address.
#
# Driven through `#serve_scripted_click`, where a render scenario's `click:x:y`
# goes, on a real `App` with no window. Not through `click:` itself: every
# script step lays the window out again from the screen, which is 0x0 here,
# so `#srvclk_click` sizes it first. The `serve-click-*` scenarios drive
# `click:`. A frame records where it drew each field; with no
# frame here, `#srvclk_fields_drawn` records them where a frame would, inside
# the scroll band. Helpers are prefixed `srvclk_`, since every ui spec shares
# one binary.
class Burl::UI::App
  def srvclk_window : Nil
    @window_w = 1000
    @window_h = 700
  end

  def srvclk_click(at : {Int32, Int32}) : Nil
    srvclk_window
    serve_scripted_click(*at)
  end

  # The address field 40 px into the band and the code field 100 px in, as
  # `#draw_pull_ask` would record them.
  def srvclk_fields_drawn : Nil
    x, _, _, _ = serve_panel_bounds
    top, _ = serve_scroll_band
    @pull_url_rect = {x + 20, top + 40, 300, PULL_FIELD_H}
    @pull_code_rect = {x + 20, top + 100, 120, PULL_FIELD_H}
  end

  # The address field drawn above the band, where the scroll has taken it.
  def srvclk_url_scrolled_away : Nil
    srvclk_window
    x, _, _, _ = serve_panel_bounds
    top, _ = serve_scroll_band
    @pull_url_rect = {x + 20, top - 30, 300, PULL_FIELD_H}
  end

  def srvclk_url_point : {Int32, Int32}
    r = @pull_url_rect.not_nil!
    {r[0] + 10, r[1] + r[3] // 2}
  end

  def srvclk_code_point : {Int32, Int32}
    r = @pull_code_rect.not_nil!
    {r[0] + 10, r[1] + r[3] // 2}
  end

  # Inside the band, between the two fields.
  def srvclk_between_point : {Int32, Int32}
    srvclk_window
    x, _, _, _ = serve_panel_bounds
    top, _ = serve_scroll_band
    {x + 20 + 10, top + 80}
  end

  def srvclk_keyboard : String
    field = focused_field
    if field.same?(@pull_url_field)
      "url"
    elsif field.same?(@pull_code_field)
      "code"
    else
      "other"
    end
  end

  def srvclk_fetching! : Nil
    @pull_stage = "fetching"
  end

  def srvclk_unlocking! : Nil
    @pair_unlock_id = "fixture"
  end

  def srvclk_unlocking_done! : Nil
    @pair_unlock_id = nil
  end

  # Which of the address and the code a click chose, read past whatever
  # else holds the keyboard.
  def srvclk_pull_focus : String
    @pull_focus
  end
end

# A fresh database and a throwaway settings file, as every App spec here
# builds its own (`clean_leave_spec.cr`).
private def srvclk_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.spec_step("serve")
        app.srvclk_window
        app.srvclk_fields_drawn
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "a click on a Serve panel field" do
  it "gives the code field the keyboard" do
    srvclk_app do |app|
      app.srvclk_keyboard.should eq("url")
      app.srvclk_click(app.srvclk_code_point)
      app.srvclk_keyboard.should eq("code")
      app.mode.should eq(Burl::UI::App::Mode::Serve)
    end
  end

  it "gives the address field the keyboard back" do
    srvclk_app do |app|
      app.spec_step("pull-focus-next")
      app.srvclk_keyboard.should eq("code")
      app.srvclk_click(app.srvclk_url_point)
      app.srvclk_keyboard.should eq("url")
    end
  end

  # The absence control for the two above: a click in the panel that lands
  # on no field moves nothing and closes nothing.
  it "leaves the keyboard where it was when it lands between the fields" do
    srvclk_app do |app|
      app.spec_step("pull-focus-next")
      app.srvclk_click(app.srvclk_between_point)
      app.srvclk_keyboard.should eq("code")
      app.mode.should eq(Burl::UI::App::Mode::Serve)
    end
  end

  # A field scrolled out of the band has no ink there, so a click where its
  # rect still reaches is a click on the title, not on the field.
  it "does nothing on a field scrolled out of the band" do
    srvclk_app do |app|
      app.spec_step("pull-focus-next")
      app.srvclk_url_scrolled_away
      app.srvclk_click(app.srvclk_url_point)
      app.srvclk_keyboard.should eq("code")
    end
  end

  # The fields take no keys while a fetch or a send runs, and the
  # passphrase field keeps the keyboard while it is open, so a click must
  # not seem to hand it over.
  it "moves nothing while a fetch runs" do
    srvclk_app do |app|
      app.srvclk_fetching!
      app.srvclk_click(app.srvclk_code_point)
      app.srvclk_pull_focus.should eq("url")
    end
  end

  it "moves nothing while the passphrase field is open" do
    srvclk_app do |app|
      app.srvclk_unlocking!
      app.srvclk_click(app.srvclk_code_point)
      app.srvclk_keyboard.should eq("other")
      app.srvclk_unlocking_done!
      app.srvclk_keyboard.should eq("url")
    end
  end

  # A click outside the panel still leaves it, as a real press does.
  it "leaves the panel when it lands outside it" do
    srvclk_app do |app|
      app.srvclk_click({2, 2})
      app.mode.should_not eq(Burl::UI::App::Mode::Serve)
    end
  end
end

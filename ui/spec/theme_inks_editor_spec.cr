require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# The theme editor's third row on a real `App` with no window (plan 1857,
# "Decoration review, item 5c", A): burl01, burl02 and burl03 are swatches
# 17 to 19, each captioned with what it draws and whether the scheme sets
# it, edited and reset like a slot, and burl03 stored as burl01 and burl02
# are.
private alias Theme = Burl::UI::Theme
private alias RGB = Burl::UI::Theme::RGB

class Burl::UI::App
  def ti_settings : Settings
    @settings
  end

  def ti_set!(index : Int32, colour : Theme::RGB) : Nil
    set_theme_slot!(index, colour)
  end
end

private def with_ti_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  palette = Burl::UI::Palette.current
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield Burl::UI::App.new(Burl::Notes.new(db.db), db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      Burl::UI::Palette.current = palette
    end
  end
end

describe "the theme editor's inks row" do
  it "captions each ink with what it draws, set or derived, and its contrast" do
    with_ti_app do |app|
      Burl::UI::Palette.current = Theme::BURL
      app.select_theme_slot!(17)
      app.theme_caption_text.should eq "burl01   chrome ink"
      app.theme_contrast_text.should eq "set -- 7.4:1 against base00 -- ok"
      app.theme_hex.should eq "#505050"
      app.select_theme_slot!(19)
      app.theme_caption_text.should eq "burl03   remark ink"
      app.theme_contrast_text.should eq "set -- 2.6:1 against base00 -- low"
      app.theme_hex.should eq "#d08a1a"

      # One Light sets none of the three, so each follows its slot.
      Burl::UI::Palette.current = Theme::ONE_LIGHT
      app.select_theme_slot!(18)
      app.theme_caption_text.should eq "burl02   error ink"
      app.theme_contrast_text.should start_with "derived -- "
      app.theme_hex.should eq Theme::ONE_LIGHT.chrome_error.to_hex
    end
  end

  it "stores an edited burl03 in settings.json and reads it as set" do
    with_ti_app do |app|
      Burl::UI::Palette.current = Theme::ONE_LIGHT
      app.ti_settings.theme = "one-light"
      app.select_theme_slot!(19)
      app.ti_set!(19, RGB.hex("#112233"))
      Burl::UI::Palette.current.id.should eq Theme::CUSTOM_ID
      Burl::UI::Palette.current.remark_ink.should eq RGB.hex("#112233")
      app.ti_settings.custom_theme_burl03_hex.should eq "#112233"
      app.ti_settings.custom_theme_parent.should eq "one-light"
      app.theme_contrast_text.should start_with "set -- "
      # The other two inks are still the parent's: derived.
      app.ti_settings.custom_theme_burl01.should be_nil
      app.select_theme_slot!(17)
      app.theme_contrast_text.should start_with "derived -- "

      # Reset slot puts burl03 back to what One Light stores: nothing.
      app.select_theme_slot!(19)
      app.reset_theme_slot!
      Burl::UI::Palette.current.burl03.should be_nil
      app.ti_settings.custom_theme_burl03_hex.should be_nil
      app.theme_contrast_text.should start_with "derived -- "
    end
  end

  # The picker hands back the color on screen every frame it is up. For a
  # derived ink that is the derived color, and taking it as an edit would
  # fork the scheme just by looking at the swatch.
  it "does not fork the scheme when handed the derived ink it already draws" do
    with_ti_app do |app|
      Burl::UI::Palette.current = Theme::ONE_LIGHT
      app.ti_settings.theme = "one-light"
      app.select_theme_slot!(19)
      app.ti_set!(19, Theme::ONE_LIGHT.remark_ink)
      Burl::UI::Palette.current.id.should eq "one-light"
      app.ti_settings.theme.should eq "one-light"
    end
  end

  it "steps through the inks with the keys, and wraps" do
    with_ti_app do |app|
      Burl::UI::Palette.current = Theme::BURL
      app.select_theme_slot!(19)
      app.spec_step("theme-slot-next")
      app.theme_caption_text.should start_with "burl04"
      app.spec_step("theme-slot-prev")
      app.theme_caption_text.should start_with "burl03"
      app.spec_step("theme-slot:17")
      app.theme_caption_text.should start_with "burl01"
    end
  end
end

describe "Burl::UI::App.theme_swatch_row_step" do
  it "moves down and up a column through four uneven rows, wrapping" do
    step = ->(i : Int32, s : Int32) { Burl::UI::App.theme_swatch_row_step(i, s) }
    step.call(0, 1).should eq 8    # base00 down to base08
    step.call(8, 1).should eq 17   # base08 down to burl01
    step.call(17, 1).should eq 20  # burl01 down to burl04 (the controls row)
    step.call(20, 1).should eq 0   # burl04 down wraps to base00
    step.call(0, -1).should eq 20  # base00 up wraps to burl04
    step.call(21, -1).should eq 18 # burl05 up to burl02
    step.call(18, -1).should eq 9  # burl02 up to base09
    step.call(16, -1).should eq 7  # burl00 up clamps to base07
    step.call(16, 1).should eq 19  # burl00 down clamps to burl03
    step.call(7, -1).should eq 22  # base07 up clamps to burl06
  end

  it "puts the inks on a third row" do
    Burl::UI::App.theme_swatch_cell(17).should eq({2, 0})
    Burl::UI::App.theme_swatch_cell(19).should eq({2, 2})
    Burl::UI::App.theme_swatch_cell(16).should eq({1, 8})
  end
end

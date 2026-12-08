require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# The control colors as burl04, burl05 and burl06 (plan 1857, "Decoration
# review, item 5b", B; REVIEW 2356 item 1, B): the fill, outline and text
# raygui draws a control with at rest. BURL sets them to raygui's own
# grays, so its buttons do not move. They are the theme editor's fourth row,
# swatches 20 to 22, and settings.json stores them as it stores the inks.
private alias Theme = Burl::UI::Theme
private alias RGB = Burl::UI::Theme::RGB

class Burl::UI::App
  def t5b_settings : Settings
    @settings
  end

  def t5b_set!(index : Int32, colour : Theme::RGB) : Nil
    set_theme_slot!(index, colour)
  end
end

private def with_t5b_app(&)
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

private def t5b_hexes(theme : Theme) : Array(String)
  [theme.control_fill, theme.control_outline, theme.control_text].map(&.to_hex)
end

describe "the control colors, burl04 to burl06" do
  it "are raygui's own grays under BURL, set rather than derived" do
    Theme::BURL.burl04.should eq RGB.hex("#c9c9c9")
    Theme::BURL.burl05.should eq RGB.hex("#838383")
    Theme::BURL.burl06.should eq RGB.hex("#686868")
    t5b_hexes(Theme::BURL).should eq ["#c9c9c9", "#838383", "#686868"]
  end

  # REVIEW 2381 (plan 1857, 2026-12-08): a scheme that does not set them
  # follows its own slots -- fill base01, outline base04, text base05
  # halfway toward base04. The values are the ones that review showed.
  it "follow the scheme's own slots in a scheme that does not set them" do
    [Theme::ONE_LIGHT, Theme::SOLARIZED_LIGHT].each do |theme|
      3.times { |i| theme.stored_ink(Theme::INK_ROW + i).should be_nil }
    end
    t5b_hexes(Theme::SOLARIZED_LIGHT).should eq ["#eee8d5", "#657b83", "#5f757c"]
    t5b_hexes(Theme::ONE_LIGHT).should eq ["#f0f0f1", "#696c77", "#51535d"]
  end

  it "follow the inks as the editor's indices 20 to 22" do
    Theme::INK_NAMES.should eq %w[burl01 burl02 burl03 burl04 burl05 burl06]
    Theme.editor_name(20).should eq "burl04"
    Theme.editor_name(22).should eq "burl06"
    Theme.slot_words(20).should eq "control fill"
    Theme.slot_words(21).should eq "control outline"
    Theme.slot_words(22).should eq "control text"
    t = Theme::BURL
    t.editor_color(20).should eq t.control_fill
    t.editor_color(21).should eq t.control_outline
    t.editor_color(22).should eq t.control_text
  end

  it "sets one and leaves the rest, and nil derives it again" do
    set = Theme::ONE_LIGHT.with_ink(4, RGB.hex("#112233"))
    set.id.should eq Theme::CUSTOM_ID
    set.control_outline.should eq RGB.hex("#112233")
    set.burl04.should be_nil
    set.burl06.should be_nil
    set.slots.should eq Theme::ONE_LIGHT.slots
    set.with_ink(4, nil).burl05.should be_nil
    # Setting an ink keeps the controls a scheme set, and the other way round.
    Theme::BURL.with_ink(0, RGB.hex("#203040")).burl05.should eq RGB.hex("#838383")
    Theme::BURL.with_ink(5, RGB.hex("#203040")).burl01.should eq Theme::BURL.burl01
  end

  # REVIEW 2356's frames: the text reads against the fill, 3.4:1 for
  # burl's own buttons, so the editor says "low" rather than hiding it.
  it "reads the fill and the text against each other, the outline against the page" do
    Theme::BURL.ink_contrast(3).should be_close(3.4, 0.05)
    Theme::BURL.ink_contrast(5).should be_close(3.4, 0.05)
    Theme::BURL.ink_contrast(4).should eq Theme::BURL.control_outline.contrast(Theme::BURL.base00)
  end

  it "survive #with_slot and .derive, and a custom scheme restores its parent's" do
    Theme::BURL.with_slot(1, RGB.hex("#000000")).burl04.should eq RGB.hex("#c9c9c9")
    Theme.derive(Theme::BURL).burl06.should eq RGB.hex("#686868")
    Theme.restore("burl", Theme::BURL.slots.map(&.to_hex), nil).burl05.should eq RGB.hex("#838383")
    # Never BURL's by fallback: an unresolvable parent stores none.
    Theme.restore("no-such-scheme", Theme::BURL.slots.map(&.to_hex), nil).burl04.should be_nil
  end
end

describe "a custom scheme's control colors on disk" do
  it "round-trip through settings.json" do
    settings = Burl::UI::Settings.new
    settings.set_custom_theme!(Theme::ONE_LIGHT.slots.map(&.to_hex), "one-light",
      controls: ["#010203", nil, "#0a0b0c"] of String?)
    back = Burl::UI::Settings.from_json(settings.to_json)
    back.custom_theme_control_hexes.should eq ["#010203", nil, "#0a0b0c"]
    restored = Theme.restore(back.custom_theme_parent, back.custom_theme_hexes, nil,
      control_hexes: back.custom_theme_control_hexes)
    restored.control_fill.should eq RGB.hex("#010203")
    restored.burl05.should be_nil
    restored.control_text.should eq RGB.hex("#0a0b0c")
  end

  it "read as the parent's in a file written before they were stored" do
    settings = Burl::UI::Settings.new
    settings.set_custom_theme!(Theme::BURL.slots.map(&.to_hex), "burl", "#505050")
    json = settings.to_json
    {"custom_theme_burl04", "custom_theme_burl05", "custom_theme_burl06"}.each { |k| json.should_not contain k }
    back = Burl::UI::Settings.from_json(json)
    back.custom_theme_control_hexes.should eq [nil, nil, nil]
    t5b_hexes(Theme.restore(back.custom_theme_parent, back.custom_theme_hexes, nil,
      control_hexes: back.custom_theme_control_hexes)).should eq ["#c9c9c9", "#838383", "#686868"]
  end

  it "ignore a stored control color that is not one #rrggbb" do
    settings = Burl::UI::Settings.new
    settings.custom_theme_burl05 = "gray"
    settings.custom_theme_control_hexes.should eq [nil, nil, nil]
  end
end

describe "the theme editor's controls row" do
  it "captions each control color and words its contrast as the frames do" do
    with_t5b_app do |app|
      Burl::UI::Palette.current = Theme::BURL
      app.select_theme_slot!(20)
      app.theme_caption_text.should eq "burl04   control fill"
      app.theme_contrast_text.should eq "text on it 3.4:1 -- low"
      app.theme_hex.should eq "#c9c9c9"
      app.select_theme_slot!(22)
      app.theme_caption_text.should eq "burl06   control text"
      app.theme_contrast_text.should eq "3.4:1 against burl04 -- low"
      app.theme_hex.should eq "#686868"
      app.select_theme_slot!(21)
      app.theme_caption_text.should eq "burl05   control outline"
      app.theme_contrast_text.should end_with " against base00 -- low"
    end
  end

  it "stores an edited control color in settings.json, and Reset slot puts it back" do
    with_t5b_app do |app|
      Burl::UI::Palette.current = Theme::BURL
      app.t5b_settings.theme = "burl"
      app.select_theme_slot!(21)
      app.t5b_set!(21, RGB.hex("#112233"))
      Burl::UI::Palette.current.id.should eq Theme::CUSTOM_ID
      Burl::UI::Palette.current.control_outline.should eq RGB.hex("#112233")
      app.t5b_settings.custom_theme_control_hexes.should eq ["#c9c9c9", "#112233", "#686868"]
      app.reset_theme_slot!
      Burl::UI::Palette.current.control_outline.should eq RGB.hex("#838383")
      app.t5b_settings.custom_theme_control_hexes.should eq ["#c9c9c9", "#838383", "#686868"]
    end
  end

  it "does not fork the scheme when handed the derived color it already draws" do
    with_t5b_app do |app|
      Burl::UI::Palette.current = Theme::ONE_LIGHT
      app.t5b_settings.theme = "one-light"
      app.select_theme_slot!(20)
      app.t5b_set!(20, Theme::ONE_LIGHT.control_fill)
      Burl::UI::Palette.current.id.should eq "one-light"
    end
  end

  it "puts the control colors on a fourth row, reached by the keys" do
    Burl::UI::App.theme_swatch_cell(20).should eq({3, 0})
    Burl::UI::App.theme_swatch_cell(22).should eq({3, 2})
    Burl::UI::App.theme_swatch_cell(19).should eq({2, 2})
    with_t5b_app do |app|
      Burl::UI::Palette.current = Theme::BURL
      app.select_theme_slot!(22)
      app.spec_step("theme-slot-next")
      app.theme_caption_text.should start_with "base00"
      app.spec_step("theme-slot:20")
      app.theme_caption_text.should start_with "burl04"
    end
  end
end

describe "Burl::UI::RayguiControls.push" do
  it "hands raygui the live scheme's control colors, for every control" do
    palette = Burl::UI::Palette.current
    begin
      Burl::UI::Palette.current = Theme::BURL.with_ink(3, RGB.hex("#102030")).with_ink(5, RGB.hex("#405060"))
      Burl::UI::RayguiControls.push
      fill = Raylib.color_to_int(Raylib::Color.new(r: 16, g: 32, b: 48, a: 255))
      text = Raylib.color_to_int(Raylib::Color.new(r: 64, g: 80, b: 96, a: 255))
      outline = Raylib.color_to_int(Raylib::Color.new(r: 0x83, g: 0x83, b: 0x83, a: 255))
      {Raygui::Control::Default, Raygui::Control::Button}.each do |control|
        Raygui.get_style(control.value, Raygui::ControlProperty::BaseColorNormal.value).should eq fill
        Raygui.get_style(control.value, Raygui::ControlProperty::BorderColorNormal.value).should eq outline
        Raygui.get_style(control.value, Raygui::ControlProperty::TextColorNormal.value).should eq text
      end
    ensure
      Burl::UI::Palette.current = palette
      Burl::UI::RayguiControls.push
    end
  end
end

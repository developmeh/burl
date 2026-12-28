require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# The selection band reads the scheme's base02 (plan 1857, "Decoration
# review, item 5d", A, Paul 2026-11-26). BURL's base02 is raylib's
# SKYBLUE to the byte, so burl's own frames do not move; every other
# scheme's selection is its own "Selection Background". What drew the
# old fixed `HIGHLIGHT` and is not a selection stays SKYBLUE as
# `Chrome.accent` (`selection_sites_spec.cr` names where).
private alias Theme = Burl::UI::Theme
private alias RGB = Burl::UI::Theme::RGB
private alias Chrome = Burl::UI::Chrome
private alias Palette = Burl::UI::Palette

private def with_t5d_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  palette = Palette.current
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield Burl::UI::App.new(Burl::Notes.new(db.db), db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      Palette.current = palette
    end
  end
end

private def t5d_rgb(c : Raylib::Color) : {UInt8, UInt8, UInt8}
  {c.r, c.g, c.b}
end

private def t5d_under(theme : Theme, &)
  saved = Palette.current
  begin
    Palette.current = theme
    yield
  ensure
    Palette.current = saved
  end
end

describe "Chrome.selection" do
  it "is burl's SKYBLUE under BURL, so burl's frames do not move" do
    t5d_under(Theme::BURL) do
      t5d_rgb(Chrome.selection).should eq t5d_rgb(Raylib::SKYBLUE)
    end
  end

  it "is each shipped scheme's own base02" do
    t5d_under(Theme::SOLARIZED_LIGHT) do
      Chrome.selection.should eq Raylib::Color.new(r: 0x93, g: 0xa1, b: 0xa1, a: 255)
    end
    t5d_under(Theme::ONE_LIGHT) do
      Chrome.selection.should eq Raylib::Color.new(r: 0xe5, g: 0xe5, b: 0xe6, a: 255)
    end
  end

  it "follows an edit to base02 on the next read" do
    t5d_under(Theme::BURL.with_slot(2, RGB.hex("#2f5f8f"))) do
      Chrome.selection.should eq Raylib::Color.new(r: 0x2f, g: 0x5f, b: 0x8f, a: 255)
    end
  end
end

describe "Chrome.accent" do
  it "stays SKYBLUE in every scheme, edited base02 included" do
    [Theme::BURL, Theme::SOLARIZED_LIGHT, Theme::ONE_LIGHT,
     Theme::BURL.with_slot(2, RGB.hex("#2f5f8f"))].each do |theme|
      t5d_under(theme) { Chrome.accent.should eq Raylib::SKYBLUE }
    end
  end
end

describe "the theme editor's base02 (item 5d)" do
  it "captions base02 as the selection and measures it as a fill" do
    with_t5d_app do |app|
      Palette.current = Theme::BURL
      app.select_theme_slot!(2)
      app.theme_caption_text.should eq "base02   selection"
      app.theme_contrast_text.should eq "text on it 4.0:1 -- low"
      Palette.current = Theme::SOLARIZED_LIGHT
      app.theme_contrast_text.should eq "text on it 2.0:1 -- low"
      Palette.current = Theme::ONE_LIGHT
      app.theme_contrast_text.should eq "text on it 9.0:1 -- ok"
    end
  end

  it "leaves base06 the one slot captioned unused" do
    with_t5d_app do |app|
      Palette.current = Theme::BURL
      app.select_theme_slot!(6)
      app.theme_caption_text.should eq "base06   (unused)"
    end
  end
end

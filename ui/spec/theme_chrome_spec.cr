require "./spec_helper"
require "../src/burl_ui/theme"
require "../src/burl_ui/settings"

# The data half of "the chrome follows the theme" (#250). `chrome.cr`
# itself cannot be required here -- it builds `Raylib::Color`s and this
# binary vendors no raylib-cr (#272) -- but every colour it returns is
# one of four `Theme` reads, and those are plain data.
private alias Theme = Burl::UI::Theme
private alias RGB = Burl::UI::Theme::RGB

describe "the chrome's slots" do
  # **The zero-pixel property of every BURL frame rests on these four
  # values, not on `chrome.cr`.** The roles read these slots, and these
  # are exactly the stock greys the roles replaced. If one is retuned,
  # every BURL golden that draws that role moves.
  it "puts BURL's chrome slots on the stock greys the roles replaced" do
    Theme::BURL.base01.should eq RGB.new(200, 200, 200)   # LIGHTGRAY: rule, control, faint, selection_dim
    Theme::BURL.base04.should eq RGB.new(130, 130, 130)   # GRAY: hint, border_quiet, thumb
    Theme::BURL.chrome_dark.should eq RGB.new(80, 80, 80) # DARKGRAY: border, text, control_on
    Theme::BURL.base07.should eq RGB.new(0, 0, 0)         # BLACK: ink
  end
end

describe Theme do
  describe "#chrome_dark" do
    it "is burl01 where the scheme sets it" do
      Theme::BURL.burl01.should eq RGB.new(80, 80, 80)
      Theme::BURL.chrome_dark.should eq Theme::BURL.burl01
    end

    # The values drawn in note 181's option B and ruled on: base05 moved
    # 30% toward base00, rounded per channel.
    it "derives base05 30% toward base00 for a scheme that does not" do
      Theme::SOLARIZED_LIGHT.burl01.should be_nil
      Theme::SOLARIZED_LIGHT.chrome_dark.to_hex.should eq "#8a9796"
      Theme::ONE_LIGHT.burl01.should be_nil
      Theme::ONE_LIGHT.chrome_dark.to_hex.should eq "#727479"
    end

    # The reason BURL needs the slot: the bare formula would move every
    # BURL border from #505050 to #828282.
    it "is not what the bare formula gives under BURL" do
      Theme::BURL.base05.toward(Theme::BURL.base00, Theme::CHROME_DARK_MIX).to_hex.should eq "#828282"
    end
  end

  describe "RGB#toward" do
    it "mixes per channel in byte space, halves rounding up" do
      RGB.new(0, 0, 0).toward(RGB.new(255, 255, 255), 30).should eq RGB.new(77, 77, 77) # 76.5 -> 77
      RGB.new(10, 20, 30).toward(RGB.new(10, 20, 30), 30).should eq RGB.new(10, 20, 30)
    end

    it "is the colour itself at 0 and the other at 100" do
      a = RGB.new(88, 110, 117)
      b = RGB.new(253, 246, 227)
      a.toward(b, 0).should eq a
      a.toward(b, 100).should eq b
    end
  end

  describe "burl01 through an edit" do
    it "survives #with_slot, so an edited BURL keeps BURL's borders" do
      edited = Theme::BURL.with_slot(5, RGB.hex("#f0f0f0"))
      edited.chrome_dark.should eq RGB.new(80, 80, 80)
    end

    # theme-editor-illegible's shape: a custom scheme forked from BURL,
    # with base05 retyped. The borders stay put because the fork carries
    # BURL's choice.
    it "passes through .derive from its parent" do
      custom = Theme.derive(Theme::BURL, Theme::BURL.with_slot(5, RGB.hex("#f0f0f0")).slots)
      custom.burl01.should eq RGB.new(80, 80, 80)
      custom.chrome_dark.should eq RGB.new(80, 80, 80)
    end

    it "follows the edited base05 in a scheme that never set it" do
      custom = Theme.derive(Theme::ONE_LIGHT, Theme::ONE_LIGHT.with_slot(5, RGB.new(0, 0, 0)).slots)
      custom.burl01.should be_nil
      custom.chrome_dark.should eq RGB.new(0, 0, 0).toward(Theme::ONE_LIGHT.base00, 30)
    end
  end
end

# A custom scheme's `burl01` through settings.json (#250). It is not
# among the seventeen stored hexes, so it is stored beside them; and a
# parent id that no longer resolves must not hand a fork of another
# scheme BURL's #505050 borders.
describe "a custom scheme's burl01 on disk" do
  it "round-trips through settings.json" do
    edited = Theme::BURL.with_slot(5, RGB.hex("#f0f0f0"))
    settings = Burl::UI::Settings.new
    settings.set_custom_theme!(edited.slots.map(&.to_hex), "burl", "#123456")
    back = Burl::UI::Settings.from_json(settings.to_json)
    back.custom_theme_burl01_hex.should eq "#123456"
    restored = Theme.restore(back.custom_theme_parent, back.custom_theme_hexes, back.custom_theme_burl01_hex)
    restored.chrome_dark.should eq RGB.hex("#123456")
  end

  it "derives from the scheme's OWN colours when the parent id does not resolve" do
    hexes = Theme::ONE_LIGHT.slots.map(&.to_hex)
    restored = Theme.restore("a-scheme-renamed-since", hexes, nil)
    restored.chrome_dark.to_hex.should eq "#727479" # One Light's own mix, not BURL's #505050
  end

  it "derives from the scheme's own colours for a file written before burl01 existed" do
    hexes = Theme::SOLARIZED_LIGHT.slots.map(&.to_hex)
    restored = Theme.restore("solarized-light", hexes, nil)
    restored.chrome_dark.to_hex.should eq "#8a9796"
  end

  # A fork of BURL written before burl01 existed had #505050 borders,
  # because the chrome was fixed; its parent still resolves, so it keeps
  # BURL's choice rather than jumping to the bare mix.
  it "keeps a resolvable BURL parent's burl01 for an old file" do
    hexes = Theme::BURL.with_slot(5, RGB.hex("#f0f0f0")).slots.map(&.to_hex)
    Theme.restore("burl", hexes, nil).chrome_dark.should eq RGB.new(80, 80, 80)
  end

  it "ignores a stored burl01 that is not one #rrggbb" do
    settings = Burl::UI::Settings.new
    settings.set_custom_theme!(Theme::ONE_LIGHT.slots.map(&.to_hex), "one-light", "teal")
    settings.custom_theme_burl01_hex.should be_nil
  end
end

# `burl02`, the chrome's error ink (note 203; Paul, 2026-09-26: "a NEW
# 'error' chrome role, a muted red derived per theme like the other chrome
# roles"). The same shape as `burl01` above, and the expected hexes below
# are worked by hand from `RGB#toward`'s arithmetic, not read back from it.
describe "Theme#chrome_error" do
  it "is BURL's burl02, its maroon softened, because BURL's base08 is a link blue" do
    Theme::BURL.base08.should eq RGB.new(0, 121, 241)
    Theme::BURL.burl02.should eq RGB.new(207, 97, 112)
    Theme::BURL.chrome_error.to_hex.should eq "#cf6170"
    Theme::BURL.base09.toward(Theme::BURL.base00, 30).should eq Theme::BURL.burl02
  end

  it "derives base08 30% toward base00 for a scheme that does not set it" do
    Theme::SOLARIZED_LIGHT.burl02.should be_nil
    Theme::SOLARIZED_LIGHT.chrome_error.to_hex.should eq "#e66d65"
    Theme::ONE_LIGHT.burl02.should be_nil
    Theme::ONE_LIGHT.chrome_error.to_hex.should eq "#d8587a"
  end

  it "survives #with_slot and passes through .derive, as burl01 does" do
    Theme::BURL.with_slot(8, RGB.hex("#000000")).burl02.should eq RGB.new(207, 97, 112)
    Theme.derive(Theme::BURL).burl02.should eq RGB.new(207, 97, 112)
    Theme.derive(Theme::ONE_LIGHT).burl02.should be_nil
  end
end

describe "a custom scheme's burl02 on disk" do
  it "round-trips through settings.json" do
    settings = Burl::UI::Settings.new
    settings.set_custom_theme!(Theme::BURL.slots.map(&.to_hex), "burl", "#123456", "#abcdef")
    back = Burl::UI::Settings.from_json(settings.to_json)
    back.custom_theme_burl02_hex.should eq "#abcdef"
    restored = Theme.restore(back.custom_theme_parent, back.custom_theme_hexes,
      back.custom_theme_burl01_hex, back.custom_theme_burl02_hex)
    restored.chrome_error.should eq RGB.hex("#abcdef")
  end

  it "keeps a resolvable BURL parent's burl02 for a file written before burl02 existed" do
    hexes = Theme::BURL.slots.map(&.to_hex)
    Theme.restore("burl", hexes, nil).chrome_error.to_hex.should eq "#cf6170"
  end

  it "derives from the scheme's OWN base08 when the parent id does not resolve" do
    hexes = Theme::ONE_LIGHT.slots.map(&.to_hex)
    Theme.restore("a-scheme-renamed-since", hexes, nil).chrome_error.to_hex.should eq "#d8587a"
  end

  it "ignores a stored burl02 that is not one #rrggbb" do
    settings = Burl::UI::Settings.new
    settings.custom_theme_burl02 = "red"
    settings.custom_theme_burl02_hex.should be_nil
  end
end

# `burl03`, the remark ink (plan 185 S2a; coordinator, 2026-10-06): the
# amber of an annotation's gutter mark. BURL sets it because its base09
# is the maroon of strings and errors; every other scheme derives base09,
# which base16 means as orange.
describe "Theme#remark_ink" do
  it "is BURL's burl03, the frames' amber, because BURL's base09 is maroon" do
    Theme::BURL.burl03.should eq RGB.new(208, 138, 26)
    Theme::BURL.remark_ink.to_hex.should eq "#d08a1a"
    Theme::BURL.remark_ink.should_not eq Theme::BURL.base09
  end

  it "derives base09 for a scheme that does not set it" do
    Theme::SOLARIZED_LIGHT.burl03.should be_nil
    Theme::SOLARIZED_LIGHT.remark_ink.should eq Theme::SOLARIZED_LIGHT.base09
    Theme::ONE_LIGHT.burl03.should be_nil
    Theme::ONE_LIGHT.remark_ink.should eq Theme::ONE_LIGHT.base09
  end

  it "survives #with_slot and .derive, and a custom scheme restores its parent's" do
    Theme::BURL.with_slot(9, RGB.hex("#000000")).burl03.should eq RGB.new(208, 138, 26)
    Theme.derive(Theme::BURL).burl03.should eq RGB.new(208, 138, 26)
    Theme.restore("burl", Theme::BURL.slots.map(&.to_hex), nil).burl03.should eq RGB.new(208, 138, 26)
    # Never BURL's by fallback: an unresolvable parent derives its own.
    Theme.restore("no-such-scheme", Theme::ONE_LIGHT.slots.map(&.to_hex), nil).burl03.should be_nil
  end
end

# The theme editor's third row (plan 1857, "Decoration review, item 5c",
# A): burl01, burl02 and burl03 as editor indices 17 to 19, each set or
# derived, and burl03 stored in settings.json as burl01 and burl02 are.
describe "the three inks as the theme editor's third row" do
  it "follows the seventeen slots, in burl01, burl02, burl03 order" do
    Theme::EDITOR_COUNT.should eq Theme::SLOT_COUNT + 6
    Theme::INK_NAMES.first(3).should eq %w[burl01 burl02 burl03]
    Theme.editor_name(17).should eq "burl01"
    Theme.editor_name(19).should eq "burl03"
    Theme.editor_name(16).should eq "burl00"
    Theme.slot_words(17).should eq "chrome ink"
    Theme.slot_words(18).should eq "error ink"
    Theme.slot_words(19).should eq "remark ink"
    t = Theme::BURL
    t.editor_color(17).should eq t.chrome_dark
    t.editor_color(18).should eq t.chrome_error
    t.editor_color(19).should eq t.remark_ink
    t.editor_color(5).should eq t.base05
  end

  it "says whether each ink is set or derived" do
    3.times { |i| Theme::BURL.stored_ink(i).should_not be_nil }
    3.times { |i| Theme::ONE_LIGHT.stored_ink(i).should be_nil }
    # Derived, it is what the ink draws with all the same.
    Theme::ONE_LIGHT.ink(2).should eq Theme::ONE_LIGHT.base09
  end

  it "sets one ink and leaves the other two, and nil derives it again" do
    set = Theme::ONE_LIGHT.with_ink(2, RGB.hex("#112233"))
    set.id.should eq Theme::CUSTOM_ID
    set.burl03.should eq RGB.hex("#112233")
    set.remark_ink.should eq RGB.hex("#112233")
    set.burl01.should be_nil
    set.burl02.should be_nil
    set.slots.should eq Theme::ONE_LIGHT.slots
    back = set.with_ink(2, nil)
    back.burl03.should be_nil
    back.remark_ink.should eq Theme::ONE_LIGHT.base09
    Theme::BURL.with_ink(0, RGB.hex("#203040")).chrome_dark.should eq RGB.hex("#203040")
    Theme::BURL.with_ink(0, RGB.hex("#203040")).burl03.should eq Theme::BURL.burl03
  end

  # burl's own remark ink is a mark, not text: the editor reads it as
  # 2.6:1, "low", as item 5c's frame shows, and the shipped-schemes
  # guard on `#illegible_slots` does not count it.
  it "reads each ink against the page, as the frames do" do
    Theme::BURL.ink_contrast(0).should be_close(7.4, 0.1)
    Theme::BURL.ink_contrast(2).should be_close(2.6, 0.1)
    Theme::BURL.illegible_slots.should be_empty
  end
end

describe "a custom scheme's burl03 on disk" do
  it "round-trips through settings.json" do
    settings = Burl::UI::Settings.new
    settings.set_custom_theme!(Theme::ONE_LIGHT.slots.map(&.to_hex), "one-light", nil, nil, nil, "#112233")
    back = Burl::UI::Settings.from_json(settings.to_json)
    back.custom_theme_burl03_hex.should eq "#112233"
    restored = Theme.restore(back.custom_theme_parent, back.custom_theme_hexes,
      back.custom_theme_burl01_hex, back.custom_theme_burl02_hex,
      back.custom_theme_behaviour, back.custom_theme_burl03_hex)
    restored.remark_ink.should eq RGB.hex("#112233")
    restored.stored_ink(2).should eq RGB.hex("#112233")
  end

  it "reads as the parent's in a file written before burl03 was stored" do
    settings = Burl::UI::Settings.new
    settings.set_custom_theme!(Theme::BURL.slots.map(&.to_hex), "burl", "#505050", "#cf6170")
    settings.to_json.should_not contain "custom_theme_burl03"
    back = Burl::UI::Settings.from_json(settings.to_json)
    back.custom_theme_burl03_hex.should be_nil
    Theme.restore(back.custom_theme_parent, back.custom_theme_hexes, back.custom_theme_burl01_hex,
      back.custom_theme_burl02_hex, back.custom_theme_behaviour,
      back.custom_theme_burl03_hex).burl03.should eq RGB.new(208, 138, 26)
  end

  it "ignores a stored burl03 that is not one #rrggbb" do
    settings = Burl::UI::Settings.new
    settings.custom_theme_burl03 = "amber"
    settings.custom_theme_burl03_hex.should be_nil
  end
end

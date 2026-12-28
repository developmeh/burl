require "./spec_helper"
require "../src/burl_ui/chrome"

# `Theme::CHROME_SLOTS` names the base16 slots the chrome reads, and the
# theme editor captions and measures them from it (plan 1857, theme item
# 5a, A). This checks the table against what each `Chrome` role actually
# draws with, by giving every slot a color of its own and asking each
# role which one it returns. A role moved to another slot in `chrome.cr`
# and not in the table fails here, and so does a slot dropped from the
# table while a role still reads it: that slot would be struck and
# captioned "(unused)" in the editor while the chrome draws with it.
private alias Theme = Burl::UI::Theme
private alias Chrome = Burl::UI::Chrome
private alias Palette = Burl::UI::Palette

# Every public role on `Chrome`, by name, so a role added later is
# checked without anyone remembering to list it here.
private CHROME_ROLES = Hash(String, Proc(Raylib::Color)).new.tap do |roles|
  {% for m in Burl::UI::Chrome.class.methods %}
    {% if m.visibility == :public %}
      roles[{{ m.name.stringify }}] = ->{ Burl::UI::Chrome.{{ m.name }} }
    {% end %}
  {% end %}
end

# The roles that read no base16 slot: `Theme#chrome_dark` (`burl01`) and
# `Theme#chrome_error` (`burl02`), which are theme item 5c's inks, and
# `accent`, the SKYBLUE that item 5d left fixed for what is not a
# selection (`selection_sites_spec.cr`).
private NOT_A_SLOT = %w[border text control_on error accent]

# BURL with each of the seventeen slots a color no other slot, and
# neither burl ink, holds.
private def distinct_theme : Theme
  t = Theme::BURL
  Theme::SLOT_COUNT.times { |i| t = t.with_slot(i, Theme::RGB.new((i * 9 + 3).to_u8, 11_u8, 230_u8)) }
  t
end

private def slot_of(c : Raylib::Color, t : Theme) : Int32?
  (0...Theme::SLOT_COUNT).find do |i|
    s = t.slot(i)
    s.r == c.r && s.g == c.g && s.b == c.b
  end
end

describe "Theme::CHROME_SLOTS" do
  it "finds every Chrome role" do
    CHROME_ROLES.keys.sort.should eq(
      (Theme::CHROME_SLOTS.values.flat_map(&.roles) + NOT_A_SLOT).sort)
  end

  it "names each role under the slot it reads" do
    saved = Palette.current
    t = distinct_theme
    begin
      Palette.current = t
      Theme::CHROME_SLOTS.each do |index, chrome|
        chrome.roles.each do |role|
          {role, slot_of(CHROME_ROLES[role].call, t)}.should eq({role, index})
        end
      end
      NOT_A_SLOT.each do |role|
        {role, slot_of(CHROME_ROLES[role].call, t)}.should eq({role, nil})
      end
    ensure
      Palette.current = saved
    end
  end

  it "leaves no slot a role reads captioned unused" do
    saved = Palette.current
    t = distinct_theme
    begin
      Palette.current = t
      CHROME_ROLES.each do |role, read|
        next if NOT_A_SLOT.includes?(role)
        index = slot_of(read.call, t).not_nil!
        {role, Theme.slot_words(index)}.should_not eq({role, nil})
      end
    ensure
      Palette.current = saved
    end
  end
end

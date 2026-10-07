require "./spec_helper"
require "../src/burl_ui/kit_colours"

# Which of burl's colour calls each kit role reads, pinned by name (#571).
# Border and Label coincide in colour today (`chrome_dark`), so a swap
# between them would move no pixel anywhere; this is the only place such
# a swap is named. Exhaustive over `Role`: a role added without a line
# here fails the first example.
private EXPECTED = {
  RaylibCompose::Role::Background => Burl::UI::KitColours::Source::PaletteBackground,
  RaylibCompose::Role::Text       => Burl::UI::KitColours::Source::PaletteText,
  RaylibCompose::Role::Border     => Burl::UI::KitColours::Source::ChromeBorder,
  RaylibCompose::Role::Rule       => Burl::UI::KitColours::Source::ChromeRule,
  RaylibCompose::Role::Label      => Burl::UI::KitColours::Source::ChromeText,
  RaylibCompose::Role::Hint       => Burl::UI::KitColours::Source::ChromeHint,
  RaylibCompose::Role::Ink        => Burl::UI::KitColours::Source::ChromeInk,
  RaylibCompose::Role::Highlight  => Burl::UI::KitColours::Source::Highlight,
  RaylibCompose::Role::Error      => Burl::UI::KitColours::Source::ChromeError,
}

describe Burl::UI::KitColours do
  it "pins every role" do
    EXPECTED.keys.sort_by(&.value).should eq RaylibCompose::Role.values
  end

  EXPECTED.each do |role, source|
    it "resolves #{role} to #{source}" do
      Burl::UI::KitColours.source(role).should eq source
    end
  end

  # The pair the colours cannot tell apart, named on its own so the
  # failure says which swap happened.
  it "keeps Border (a panel's outline) and Label (chrome's text) on their own calls" do
    Burl::UI::KitColours.source(RaylibCompose::Role::Border).should eq Burl::UI::KitColours::Source::ChromeBorder
    Burl::UI::KitColours.source(RaylibCompose::Role::Label).should eq Burl::UI::KitColours::Source::ChromeText
  end
end

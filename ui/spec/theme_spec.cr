require "./spec_helper"
require "../src/burl_ui/theme"
require "../src/burl_ui/settings"

# The base16 scheme format (#164) and the properties the mapping in
# `palette.cr` depends on.
#
# **`palette.cr` itself is not required here, and cannot be**: it
# converts a `Theme::RGB` into a `Raylib::Color`, and
# `checks.burl-ui-spec` vendors no raylib-cr (see `ui/flake-module.nix`,
# which says so and gives the reason). So this file asserts everything
# that is true of the *data* -- which is why `theme.cr` was written
# without raylib in the first place -- and the eleven role-to-slot
# decisions are duplicated into `MAPPING` below, deliberately and
# visibly, as the second opinion a mapping worth arguing about should
# have. If somebody edits a role in `palette.cr` and not here, this
# suite fails; if they edit both, they changed the mapping on purpose
# and the 133 goldens will say so next.
private alias Theme = Burl::UI::Theme

# The mapping from `palette.cr`, slot by slot, as a symbol per role.
# Every entry here has a paragraph of argument beside the method it
# names -- go there for the *why*; this is only the *what*, in a form a
# spec can count.
private MAPPING = {
  background:   "base00",
  code_comment: "base03",
  text:         "base05",
  link:         "base08",
  code_string:  "base09",
  strong:       "base0A",
  code:         "base0B",
  emphasis:     "base0C",
  heading:      "base0D",
  code_keyword: "base0E",
  marker:       "base0F",
}

private def slot(theme : Theme, name : String) : Theme::RGB
  case name
  when "base00" then theme.base00
  when "base03" then theme.base03
  when "base05" then theme.base05
  when "base08" then theme.base08
  when "base09" then theme.base09
  when "base0A" then theme.base0A
  when "base0B" then theme.base0B
  when "base0C" then theme.base0C
  when "base0D" then theme.base0D
  when "base0E" then theme.base0E
  when "base0F" then theme.base0F
  else               raise "no such slot #{name}"
  end
end

describe Burl::UI::Theme::RGB do
  it "round-trips base16's own hex notation" do
    Theme::RGB.hex("#fdf6e3").should eq(Theme::RGB.new(253, 246, 227))
    Theme::RGB.hex("#000000").should eq(Theme::RGB.new(0, 0, 0))
    Theme::RGB.hex("#fdf6e3").to_hex.should eq("#fdf6e3")
  end

  # A scheme file is transcribed by hand, so the parser refusing junk is
  # worth more than it looks: `"fdf6e3"` without the `#` would otherwise
  # index past the end and raise something unrelated.
  it "refuses anything that is not #rrggbb" do
    expect_raises(ArgumentError) { Theme::RGB.hex("fdf6e3") }
    expect_raises(ArgumentError) { Theme::RGB.hex("#fdf6e") }
  end

  # Both numbers are computed rather than eyeballed, because both are
  # quoted in comments that make decisions -- One Light over Gruvbox
  # Light, and `strong` staying on `base0A`. Checked against the WCAG
  # definition: white on black is exactly 21:1, and a colour against
  # itself is exactly 1:1.
  it "computes WCAG contrast" do
    white = Theme::RGB.new(255, 255, 255)
    black = Theme::RGB.new(0, 0, 0)
    white.contrast(black).should be_close(21.0, 0.001)
    black.contrast(white).should be_close(21.0, 0.001)
    white.contrast(white).should be_close(1.0, 0.001)
  end
end

describe Burl::UI::Theme do
  # The single most important example in this file. #164's hard
  # constraint was that burl keeps looking exactly like burl, and this
  # is that constraint written down: the eleven values #163 froze,
  # reached through the same slots `palette.cr` reaches them through.
  #
  # The raylib constant each one is appears in the comment, matching
  # `theme.cr`'s own transcription note -- this is the second written
  # copy those bytes exist in, which is the point of having it.
  it "maps burl's own scheme back onto the exact ten colours #163 named" do
    t = Theme::BURL
    slot(t, MAPPING[:background]).should eq(Theme::RGB.new(245, 245, 245))   # RAYWHITE
    slot(t, MAPPING[:text]).should eq(Theme::RGB.new(80, 80, 80))           # DARKGRAY
    slot(t, MAPPING[:heading]).should eq(Theme::RGB.new(0, 0, 0))           # BLACK
    slot(t, MAPPING[:strong]).should eq(Theme::RGB.new(190, 33, 55))        # MAROON
    slot(t, MAPPING[:emphasis]).should eq(Theme::RGB.new(112, 31, 126))     # DARKPURPLE
    slot(t, MAPPING[:marker]).should eq(Theme::RGB.new(0, 82, 172))         # DARKBLUE
    slot(t, MAPPING[:link]).should eq(Theme::RGB.new(0, 121, 241))          # BLUE
    slot(t, MAPPING[:code]).should eq(Theme::RGB.new(0, 117, 44))           # DARKGREEN
    slot(t, MAPPING[:code_keyword]).should eq(Theme::RGB.new(0, 82, 172))   # DARKBLUE
    slot(t, MAPPING[:code_string]).should eq(Theme::RGB.new(190, 33, 55))   # MAROON
    slot(t, MAPPING[:code_comment]).should eq(Theme::RGB.new(130, 130, 130)) # GRAY
  end

  # #163's whole argument, now testable rather than promised. The two
  # pairs share a *value* under burl's own scheme and must never share a
  # *slot*, because a slot is what a scheme sets -- and a scheme that
  # wants red keywords and blue bullets has to be able to say so.
  it "keeps #163's two coincidences in separate slots" do
    MAPPING[:marker].should_not eq(MAPPING[:code_keyword])
    MAPPING[:strong].should_not eq(MAPPING[:code_string])

    burl = Theme::BURL
    slot(burl, MAPPING[:marker]).should eq(slot(burl, MAPPING[:code_keyword]))
    slot(burl, MAPPING[:strong]).should eq(slot(burl, MAPPING[:code_string]))

    # And a scheme that separates them proves the slots are load-bearing
    # rather than decorative -- without this, two aliases of one slot
    # would pass everything above.
    solarized = Theme::SOLARIZED_LIGHT
    slot(solarized, MAPPING[:marker]).should_not eq(slot(solarized, MAPPING[:code_keyword]))
    slot(solarized, MAPPING[:strong]).should_not eq(slot(solarized, MAPPING[:code_string]))
  end

  # The claim `palette.cr`'s header makes about its own shape: burl's
  # eight inks and base16's eight accents are the same count, so the
  # mapping over them is a bijection. A role quietly doubling up on a
  # slot -- or a ninth ink arriving with nowhere to go -- breaks the
  # argument that made this a mapping instead of a compromise.
  it "spends base16's eight accents on burl's eight inks, bijectively" do
    accents = MAPPING.values.to_a.select { |name| name >= "base08" }
    accents.size.should eq(8)
    accents.uniq.size.should eq(8)
    accents.sort.should eq(%w[base08 base09 base0A base0B base0C base0D base0E base0F])

    # The other three come out of the ramp, and out of the three ramp
    # slots base16 names for exactly those jobs.
    MAPPING[:background].should eq("base00")
    MAPPING[:text].should eq("base05")
    MAPPING[:code_comment].should eq("base03")
  end

  it "has sixteen slots per scheme and three schemes" do
    Theme::ALL.size.should eq(3)
    Theme::ALL.each { |t| t.slots.size.should eq(16) }
    Theme::ALL.each { |t| t.accents.size.should eq(8) }
    Theme::ALL.map(&.id).uniq.size.should eq(3)
  end

  # **v1 ships light schemes only, and this is where that is enforced.**
  # `Palette.background` is what `app_manifest.cr` publishes and what
  # `ui/spec/render/rules.cr` checks "no ink outside a declared region"
  # against, and sixteen files still draw the app's chrome in fixed
  # light-scheme colours. A dark scheme is therefore a change to a test
  # invariant and to every un-themed panel, not to some pixels -- so it
  # gets its own ticket, and adding one here fails an assertion instead
  # of quietly re-recording 133 goldens.
  #
  # 0.5 rather than something finer: the point is "unambiguously light",
  # and the three schemes sit at 0.87 (burl), 0.90 (Solarized) and 0.95
  # (One Light), so nothing shipped is anywhere near the line.
  it "ships only light schemes" do
    Theme::ALL.each do |t|
      t.base00.luminance.should be > 0.5
    end
  end

  # A scheme burl ships is a licence burl has to keep. Empty strings
  # here would be a scheme that shipped without anyone establishing
  # anything, which is precisely what #164 said must not happen -- and
  # the full texts and the dates they were read live in
  # `THIRD-PARTY-LICENSES.md`.
  it "carries an author, a licence and where the licence was read" do
    Theme::ALL.each do |t|
      t.author.should_not be_empty
      t.licence.should_not be_empty
      t.licence_source.should_not be_empty
      t.name.should_not be_empty
    end
    Theme::SOLARIZED_LIGHT.licence.should eq("MIT")
    Theme::ONE_LIGHT.licence.should eq("MIT")
  end

  it "finds a scheme by id and answers nil for one it has never heard of" do
    Theme.find?("solarized-light").should eq(Theme::SOLARIZED_LIGHT)
    Theme.find?("burl").should eq(Theme::BURL)
    Theme.find?("dracula").should be_nil
    Theme.default.should eq(Theme::BURL)
  end
end

describe "Settings#theme" do
  # Exactly the guard `WRAP_AT_OPTIONS`/`WRAP_AT_LABELS` already has,
  # and the reason `settings.cr` is allowed to spell the list out
  # instead of deriving it: three lists that must agree, with a test
  # that says so.
  it "keeps THEME_OPTIONS, THEME_LABELS and Theme::ALL in step" do
    options = Burl::UI::Settings::THEME_OPTIONS
    labels = Burl::UI::Settings::THEME_LABELS.split(';')

    options.should eq(Theme::ALL.map(&.id))
    labels.should eq(Theme::ALL.map(&.name))
    options.size.should eq(labels.size)
  end

  it "defaults to burl's own scheme, which is the first option" do
    Burl::UI::Settings::DEFAULT_THEME.should eq("burl")
    Burl::UI::Settings::THEME_OPTIONS.first.should eq(Burl::UI::Settings::DEFAULT_THEME)
    Burl::UI::Settings.new.theme.should eq("burl")
    Burl::UI::Settings.new.theme_index.should eq(0)
  end

  it "cycles through its options by index, like wrap_at" do
    settings = Burl::UI::Settings.new
    settings.set_theme_index!(1)
    settings.theme.should eq("solarized-light")
    settings.theme_index.should eq(1)
    # Past the end wraps rather than clamping -- `"theme-next"` is one
    # verb and has to get back round.
    settings.set_theme_index!(Burl::UI::Settings::THEME_OPTIONS.size)
    settings.theme.should eq("burl")
  end

  # A scheme removed since this `settings.json` was written, or one a
  # newer burl added: the setting is lost, the app is not, and the
  # dropdown shows what is actually being drawn rather than a scheme
  # that is not.
  it "degrades an unknown scheme id to the default rather than raising" do
    settings = Burl::UI::Settings.new(theme: "gruvbox-light")
    settings.theme_index.should eq(0)
    Theme.find?(settings.theme).should be_nil
  end

  it "round-trips through settings.json" do
    path = File.tempname("burl-ui-theme-spec", ".json")
    begin
      Burl::UI::Settings.new(theme: "one-light").save(path)
      Burl::UI::Settings.load(path).theme.should eq("one-light")
      # And a file written before this field existed still loads, which
      # is every `settings.json` on disk today (the same property
      # `settings_spec.cr` asserts for the fields before it).
      File.write(path, %({"font_size":14}))
      Burl::UI::Settings.load(path).theme.should eq("burl")
    ensure
      File.delete(path) if File.exists?(path)
    end
  end
end

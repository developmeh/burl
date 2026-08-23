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

  # --- #172: the dimming rule --------------------------------------
  #
  # `LINK_DANGLING` used to be `Raylib::Color.new(120, 140, 170)`, a
  # blue-grey chosen by eye to be `BLUE` drained and still readable on
  # `RAYWHITE`. Its own comment said what it was supposed to be --
  # "whatever `Palette.link` becomes under a theme, this has to become
  # the same thing dimmed, which is a rule and not a constant" -- and
  # under Solarized Light the link went red while it stayed blue-grey,
  # so the half of the sentence that says *this is a link* was simply
  # false. `RGB#dimmed` is that rule, and these examples are the reason
  # to trust it over the number it replaced: the old value was legible
  # because somebody looked at it on one page, and this one is legible
  # because it cannot be otherwise.

  # The property the whole formula is built around, and the answer to
  # "is a dangling link still readable under a scheme nobody here has
  # seen?" -- it is exactly as readable as the link it came from, on
  # any page, for any scheme, by construction rather than by
  # inspection. The tolerance is byte rounding at the end of the
  # conversion and nothing else; the arithmetic itself is exact.
  it "preserves relative luminance, and so contrast, at every strength" do
    [Theme::RGB.hex("#0079f1"), Theme::RGB.hex("#dc322f"), Theme::RGB.hex("#ca1243"),
     Theme::RGB.hex("#50a14f"), Theme::RGB.hex("#b58900"), Theme::RGB.new(17, 0, 0)].each do |c|
      [0.0, 0.25, Theme::RGB::DIMMED, 0.75, 1.0].each do |t|
        c.desaturated(t).luminance.should be_close(c.luminance, 0.002)
      end
    end
  end

  it "reaches grey at 1.0, changes nothing at 0.0, and clamps outside" do
    red = Theme::RGB.hex("#dc322f")
    red.desaturated(0.0).should eq(red)

    grey = red.desaturated(1.0)
    grey.r.should eq(grey.g)
    grey.g.should eq(grey.b)

    red.desaturated(-1.0).should eq(red)
    red.desaturated(5.0).should eq(grey)
  end

  # A colour with no colour in it has nothing to take out, which is the
  # one input where the rule cannot say "it goes nowhere" *and* stay
  # readable -- see `Palette.link_dangling` for why that is a limit
  # worth naming rather than a bug worth patching.
  it "leaves a grey alone" do
    [Theme::RGB.new(0, 0, 0), Theme::RGB.new(255, 255, 255), Theme::RGB.new(124, 124, 124)].each do |c|
      c.dimmed.should eq(c)
    end
  end

  # Blending the sRGB bytes instead of the linear values is the
  # plausible one-line version of this, and it is darker than it should
  # be -- which would drop the contrast by a different amount for every
  # hue. Asserted rather than argued so that anyone "simplifying"
  # `#desaturated` back into byte space fails here instead of in the
  # goldens.
  it "is not a byte-space average" do
    blue = Theme::RGB.hex("#0079f1")
    grey = blue.desaturated(1.0)
    naive = Theme::RGB.new(
      ((blue.r.to_i + grey.r.to_i) // 2).to_u8,
      ((blue.g.to_i + grey.g.to_i) // 2).to_u8,
      ((blue.b.to_i + grey.b.to_i) // 2).to_u8)
    blue.dimmed.should_not eq(naive)
    naive.luminance.should be < blue.luminance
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

  # **The check that keeps #166's swatch captions honest.**
  # `Theme::SLOT_ROLES` is the reverse of the eleven decisions in
  # `palette.cr` and the editor labels its sixteen swatches with it, so
  # it has to agree with `MAPPING` above -- which is itself the declared
  # second opinion on those decisions. Three copies, one of which is a
  # spec: move a role in `palette.cr` and not here and this fails.
  #
  # The `nil`s are asserted as hard as the names are, and they are the
  # half the editor most needs right: five slots draw nothing at all,
  # and a swatch that does not say so is ten minutes of somebody's
  # afternoon spent tuning a colour that cannot appear.
  it "names the role each slot draws, and says when nothing draws it" do
    Theme::SLOT_NAMES.size.should eq(16)
    Theme::SLOT_ROLES.size.should eq(16)

    MAPPING.each do |role, slot_name|
      index = Theme::SLOT_NAMES.index(slot_name)
      index.should_not be_nil
      Theme::SLOT_ROLES[index.not_nil!].should eq(role.to_s)
    end

    # Eleven roles, so eleven named slots and five that nothing reads.
    Theme::SLOT_ROLES.compact.size.should eq(MAPPING.size)
    Theme::SLOT_ROLES.compact.uniq.size.should eq(MAPPING.size)
    unused = (0...16).reject { |i| Theme::SLOT_ROLES[i] }.map { |i| Theme::SLOT_NAMES[i] }
    unused.should eq(%w[base01 base02 base04 base06 base07])
  end

  # #166 edits a scheme by replacing one slot at a time, and `Theme` is
  # a struct -- so this is a copy, and the other fifteen have to come
  # through it untouched. The identity check is the interesting half: a
  # `#with_slot` that rebuilt from `#slots` in the wrong order would
  # pass a spot check on one slot and scramble the rest.
  it "replaces one slot and leaves the other fifteen alone" do
    red = Theme::RGB.new(255, 0, 0)
    edited = Theme::BURL.with_slot(13, red)

    edited.slot(13).should eq(red)
    edited.base0D.should eq(red)
    16.times do |i|
      next if i == 13
      edited.slot(i).should eq(Theme::BURL.slot(i))
    end
    # ...and the original is untouched, which is what makes a struct
    # the right shape for a live palette.
    Theme::BURL.base0D.should eq(Theme::RGB.new(0, 0, 0))
  end

  # **A derived scheme must not lose its attribution**, which is the
  # failure `theme.cr` says `#author`/`#licence` exist to design out.
  # The licence travels verbatim, the name records the derivation, and
  # deriving a derived scheme does not grow "after Custom (after ...)".
  it "carries attribution through a fork" do
    forked = Theme.derive(Theme::SOLARIZED_LIGHT)
    forked.id.should eq(Theme::CUSTOM_ID)
    forked.licence.should eq("MIT")
    forked.licence_source.should eq(Theme::SOLARIZED_LIGHT.licence_source)
    forked.author.should eq(Theme::SOLARIZED_LIGHT.author)
    forked.name.should contain("Solarized Light")
    forked.slots.should eq(Theme::SOLARIZED_LIGHT.slots)

    again = Theme.derive(forked.with_slot(0, Theme::RGB.new(1, 2, 3)))
    again.name.should eq(forked.name)
    again.author.should eq(forked.author)
    again.slot(0).should eq(Theme::RGB.new(1, 2, 3))
  end

  # The contrast reading #166's editor puts under the swatch grid.
  # `nil` for the five slots nothing draws and for `base00` itself,
  # because a contrast reading against the page for the page is a number
  # about nothing.
  it "reports a slot's contrast against the page, and nothing for a slot nothing draws" do
    t = Theme::BURL
    t.slot_contrast(0).should be_nil  # base00 is the page
    t.slot_contrast(1).should be_nil  # nothing reads base01
    t.slot_contrast(2).should be_nil
    t.slot_contrast(4).should be_nil
    t.slot_contrast(6).should be_nil
    t.slot_contrast(7).should be_nil

    # BLACK on RAYWHITE, which is burl's heading on burl's page --
    # nearly the 21:1 maximum, and computed rather than eyeballed for
    # the reason the WCAG examples next door are.
    t.slot_contrast(13).not_nil!.should be_close(19.3, 0.1)
    t.slot_contrast(13).should eq(t.base0D.contrast(t.base00))
  end

  # **The guard that kept base16-gruvbox-light out**, now expressed as
  # a property of the shipped set rather than as a sentence in a
  # comment: nothing burl distributes may have ink a person cannot read
  # on its own page. `theme.cr`'s note about gruvbox quotes 1.9:1 for
  # its comment slot -- below `LOW_CONTRAST`, which is where that
  # number put the line -- while One Light's 2.5:1 comment slot is
  # above it and ships. Both halves matter: a threshold that failed a
  # scheme burl already ships would make the editor's warning noise.
  it "ships no scheme with an illegible slot" do
    Theme::ALL.each do |t|
      t.illegible_slots.should be_empty
    end

    # ...including the two that come closest to the line, which is what
    # makes the assertion above about this threshold rather than about
    # some threshold.
    Theme::ONE_LIGHT.slot_contrast(3).not_nil!.should be_close(2.5, 0.1)
    Theme::SOLARIZED_LIGHT.slot_contrast(10).not_nil!.should be < Theme::MIN_CONTRAST

    # And it is not vacuous: a scheme whose body text is nearly its own
    # page really is reported.
    broken = Theme::BURL.with_slot(5, Theme::RGB.new(244, 244, 244))
    broken.illegible_slots.should eq([5])
  end

  # **The #172 assertion, and the one worth more than the formula.**
  # `Palette.link_dangling` is `Palette.link` dimmed, so what a
  # `[[wiki link]]` pointing at nothing is drawn in is now a function of
  # whatever slot `base08` holds. This is that function checked against
  # every scheme burl ships rather than against the one page its old
  # hand-picked value was eyeballed on.
  #
  # `palette.cr` cannot be required here (no raylib in this suite -- see
  # the file header), so the role's *slot* comes from `MAPPING`, which
  # is this file's standing second opinion about the mapping. `link` is
  # `base08`, and `base08` dimmed is what the pixels get.
  #
  # Three claims, in the order they matter:
  #
  #   1. It is **exactly as legible as the link**, on each scheme's own
  #      page. Not "legible enough" against a threshold picked here --
  #      the same number, because `#dimmed` cannot move luminance. That
  #      is what makes the answer hold for a scheme edited in #166 that
  #      nobody has seen.
  #   2. It clears `LOW_CONTRAST` on all three, which follows from (1)
  #      and `illegible_slots` above but is worth stating where a reader
  #      is asking about legibility. Nothing here asserts
  #      `MIN_CONTRAST`: burl's own link is 3.8:1 and Solarized's is
  #      4.3:1, so a 4.5 floor would be an assertion about which schemes
  #      ship, which is the job above, not about this rule.
  #   3. It is **still visibly the link, and visibly not the link** --
  #      it differs from `link` in bytes, and it is not the flat grey
  #      that `#desaturated(1.0)` would give. Both halves of "this is a
  #      link, and it goes nowhere" survive on every scheme.
  it "draws a dangling link exactly as legibly as a live one, on every scheme" do
    Theme::ALL.each do |t|
      link = slot(t, MAPPING[:link])
      dangling = link.dimmed

      # (1) -- the tolerance is the round back to bytes, nothing else.
      dangling.contrast(t.base00).should be_close(link.contrast(t.base00), 0.03)

      # (2)
      dangling.contrast(t.base00).should be > Theme::LOW_CONTRAST

      # (3)
      dangling.should_not eq(link)
      dangling.should_not eq(link.desaturated(1.0))
    end

    # The three schemes' actual numbers, so that a scheme moving is a
    # deliberate edit here rather than a silent drift. burl's own is the
    # one #163 hand-picked `(120, 140, 170)` for, and the old value
    # measured 3.14:1 -- the rule reads *better* on the page it was
    # tuned by eye against, which is the clearest evidence that the eye
    # was not the right instrument.
    Theme::BURL.base08.dimmed.to_hex.should eq("#597ac2")
    Theme::SOLARIZED_LIGHT.base08.dimmed.to_hex.should eq("#b25b5a")
    Theme::ONE_LIGHT.base08.dimmed.to_hex.should eq("#a24b57")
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
  #
  # Since #166 the list is the shipped schemes **plus `"custom"`**,
  # which is not one of them: `Theme::ALL` is what burl distributes and
  # a scheme somebody edited is not distributed by anybody. So the
  # assertion is that the options are `ALL` followed by exactly that one
  # extra, in that order -- `"theme-next"` steps this array and #164's
  # three render scenarios step it from `"burl"`, so an entry inserted
  # anywhere but the end would move a golden to say nothing.
  it "keeps THEME_OPTIONS, THEME_LABELS and Theme::ALL in step" do
    options = Burl::UI::Settings::THEME_OPTIONS
    labels = Burl::UI::Settings::THEME_LABELS.split(';')

    options[0, Theme::ALL.size].should eq(Theme::ALL.map(&.id))
    labels[0, Theme::ALL.size].should eq(Theme::ALL.map(&.name))
    options.size.should eq(labels.size)

    options.last.should eq(Theme::CUSTOM_ID)
    options.size.should eq(Theme::ALL.size + 1)
    Theme.find?(Theme::CUSTOM_ID).should be_nil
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

  # #166's storage. Sixteen hex strings and a parent id, and the
  # all-or-nothing reading of them: a scheme with one bad slot is a file
  # somebody hand-edited and got wrong, and half-applying it would hand
  # them a palette that is *nearly* what they wrote.
  it "stores a custom scheme as sixteen hex strings, or not at all" do
    settings = Burl::UI::Settings.new
    settings.custom_theme_hexes.should be_nil # never edited

    hexes = Theme::SOLARIZED_LIGHT.slots.map(&.to_hex)
    settings.set_custom_theme!(hexes, "solarized-light")
    settings.custom_theme_hexes.should eq(hexes)
    settings.custom_theme_parent.should eq("solarized-light")

    settings.set_custom_theme!(hexes[0, 15], "solarized-light")
    settings.custom_theme_hexes.should be_nil # fifteen is not a scheme

    broken = hexes.dup
    broken[3] = "blue"
    settings.set_custom_theme!(broken, "solarized-light")
    settings.custom_theme_hexes.should be_nil # and neither is this
  end

  it "round-trips a custom scheme through settings.json" do
    path = File.tempname("burl-ui-custom-spec", ".json")
    begin
      settings = Burl::UI::Settings.new(theme: Theme::CUSTOM_ID)
      settings.set_custom_theme!(Theme::ONE_LIGHT.slots.map(&.to_hex), "one-light")
      settings.save(path)

      loaded = Burl::UI::Settings.load(path)
      loaded.theme.should eq(Theme::CUSTOM_ID)
      loaded.custom_theme_parent.should eq("one-light")
      loaded.custom_theme_hexes.should eq(Theme::ONE_LIGHT.slots.map(&.to_hex))
      # The dropdown points at the last entry, which is what makes it
      # agree with what is on screen rather than at `"burl"`.
      loaded.theme_index.should eq(Burl::UI::Settings::THEME_OPTIONS.size - 1)

      # And a file written before #166 still loads, which is every
      # `settings.json` on disk today -- the same property the fields
      # before it assert.
      File.write(path, %({"font_size":14,"theme":"one-light"}))
      Burl::UI::Settings.load(path).custom_theme_hexes.should be_nil
    ensure
      File.delete(path) if File.exists?(path)
    end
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

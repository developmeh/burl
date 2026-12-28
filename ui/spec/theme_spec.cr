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
  muted:        "base03",
  text:         "base05",
  link:         "base08",
  code_string:  "base09",
  strong:       "base0A",
  code:         "base0B",
  emphasis:     "base0C",
  heading:      "base0D",
  code_keyword: "base0E",
  marker:       "base0F",
  # The twelfth, and the only one whose slot base16 does not define
  # (#173). `theme.cr`'s header argues the format; what matters to a
  # spec is that it is a slot like any other and therefore counted,
  # contrast-checked and editable like any other.
  qualifier: "burl00",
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
  when "burl00" then theme.burl00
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
  # **One of them has moved, by ruling rather than by drift**: the
  # heading is navy `#1d4e89`, not `BLACK` (Paul, 2026-09-24, note 83
  # entry 7b, with h3 and below losing the bold face). This example is
  # still the written copy of the scheme, so it moved in the same
  # commit and says so, which is what it exists to force.
  #
  # The raylib constant each one is appears in the comment, matching
  # `theme.cr`'s own transcription note -- this is the second written
  # copy those bytes exist in, which is the point of having it.
  it "maps burl's own scheme onto #163's ten colours, the heading's ruled navy aside" do
    t = Theme::BURL
    slot(t, MAPPING[:background]).should eq(Theme::RGB.new(245, 245, 245)) # RAYWHITE
    slot(t, MAPPING[:text]).should eq(Theme::RGB.new(80, 80, 80))          # DARKGRAY
    slot(t, MAPPING[:heading]).should eq(Theme::RGB.new(29, 78, 137))      # #1d4e89, was BLACK
    slot(t, MAPPING[:strong]).should eq(Theme::RGB.new(190, 33, 55))       # MAROON
    slot(t, MAPPING[:emphasis]).should eq(Theme::RGB.new(112, 31, 126))    # DARKPURPLE
    slot(t, MAPPING[:marker]).should eq(Theme::RGB.new(0, 82, 172))        # DARKBLUE
    slot(t, MAPPING[:link]).should eq(Theme::RGB.new(0, 121, 241))         # BLUE
    slot(t, MAPPING[:code]).should eq(Theme::RGB.new(0, 117, 44))          # DARKGREEN
    slot(t, MAPPING[:code_keyword]).should eq(Theme::RGB.new(0, 82, 172))  # DARKBLUE
    slot(t, MAPPING[:code_string]).should eq(Theme::RGB.new(190, 33, 55))  # MAROON
    slot(t, MAPPING[:muted]).should eq(Theme::RGB.new(130, 130, 130))      # GRAY
    # The eleventh slot to be filled and the twelfth role, added by
    # #173. Still one of burl's ten raylib pigments -- `DARKBLUE`,
    # which the scheme already held twice -- so it adds no colour.
    slot(t, MAPPING[:qualifier]).should eq(Theme::RGB.new(0, 82, 172)) # DARKBLUE
  end

  # #163's whole argument, now testable rather than promised. The pairs
  # share a *value* under burl's own scheme and must never share a
  # *slot*, because a slot is what a scheme sets -- and a scheme that
  # wants red keywords and blue bullets has to be able to say so.
  #
  # There were two pairs; #173 made the second a triple by giving
  # `qualifier` the `DARKBLUE` a `@context` has always been drawn in.
  # Same shape, same reason, one more slot.
  it "keeps #163's coincidences in separate slots" do
    MAPPING[:marker].should_not eq(MAPPING[:code_keyword])
    MAPPING[:strong].should_not eq(MAPPING[:code_string])
    MAPPING[:qualifier].should_not eq(MAPPING[:marker])
    MAPPING[:qualifier].should_not eq(MAPPING[:code_keyword])

    burl = Theme::BURL
    slot(burl, MAPPING[:marker]).should eq(slot(burl, MAPPING[:code_keyword]))
    slot(burl, MAPPING[:strong]).should eq(slot(burl, MAPPING[:code_string]))
    slot(burl, MAPPING[:qualifier]).should eq(slot(burl, MAPPING[:marker]))

    # And a scheme that separates them proves the slots are load-bearing
    # rather than decorative -- without this, two aliases of one slot
    # would pass everything above.
    solarized = Theme::SOLARIZED_LIGHT
    slot(solarized, MAPPING[:marker]).should_not eq(slot(solarized, MAPPING[:code_keyword]))
    slot(solarized, MAPPING[:strong]).should_not eq(slot(solarized, MAPPING[:code_string]))
    slot(solarized, MAPPING[:qualifier]).should_not eq(slot(solarized, MAPPING[:marker]))
  end

  # The claim `palette.cr`'s header makes about its own shape: burl's
  # eight prose/code inks and base16's eight accents are the same count,
  # so the mapping over them is a bijection.
  #
  # **This is the assertion #173 had to get past rather than around.**
  # A twelfth ink turned up (`qualifier`) and there was no accent left
  # to give it, so it took a slot base16 does not define -- which is why
  # the filter below is `starts_with?("base")` and not "everything from
  # the twelfth entry on". If `qualifier` ever quietly acquired an
  # accent, the count here would go to nine and this would fail, which
  # is the point: the bijection is a claim about base16 and it stays
  # exactly as true as it was.
  it "spends base16's eight accents on burl's eight inks, bijectively" do
    accents = MAPPING.values.to_a.select { |name| name.starts_with?("base") && name >= "base08" }
    accents.size.should eq(8)
    accents.uniq.size.should eq(8)
    accents.sort.should eq(%w[base08 base09 base0A base0B base0C base0D base0E base0F])

    # The other three come out of the ramp, and out of the three ramp
    # slots base16 names for exactly those jobs.
    MAPPING[:background].should eq("base00")
    MAPPING[:text].should eq("base05")
    MAPPING[:muted].should eq("base03")

    # ...and exactly one role reads a slot base16 never heard of. One,
    # because `theme.cr`'s header makes the count an argument rather
    # than an accident: every burl slot is a sentence burl says on a
    # scheme author's behalf, so a second one arriving without that
    # argument being made again should fail something.
    burl_slots = MAPPING.values.to_a.reject(&.starts_with?("base"))
    burl_slots.should eq(["burl00"])
  end

  it "has seventeen slots per scheme and three schemes" do
    Theme::ALL.size.should eq(3)
    Theme::ALL.each { |t| t.slots.size.should eq(Theme::SLOT_COUNT) }
    Theme::SLOT_COUNT.should eq(17)
    Theme::BASE16_SLOTS.should eq(16)
    # base16's sixteen are still the first sixteen and still in base16's
    # order, which is the whole of what makes a sixteen-long array from
    # anywhere a *prefix* of a burl scheme rather than a different
    # thing. `.derive` and `Settings#custom_theme_hexes` both lean on it.
    Theme::ALL.each { |t| t.slots[0, Theme::BASE16_SLOTS].size.should eq(16) }
    Theme::SLOT_NAMES[0, Theme::BASE16_SLOTS].each { |n| n.should start_with("base") }
    # And the accents stayed eight. A ninth would mean `burl00` had
    # quietly been folded in, which would erase the reason it exists.
    Theme::ALL.each { |t| t.accents.size.should eq(8) }
    Theme::ALL.each { |t| t.accents.should eq(t.slots[8, 8]) }
    Theme::ALL.map(&.id).uniq.size.should eq(3)
  end

  # **The format's compatibility rule, which is the whole of what
  # "base16 plus" buys over base24** (#173). A scheme that says nothing
  # about `burl00` is still a scheme, and what it gets is `base09` --
  # base16's "XML Attributes" slot, which is what a qualifier is.
  #
  # Asserted on the two shipped schemes that really are plain base16
  # transcriptions, so this is a property of the schemes burl actually
  # distributes rather than of a fixture written to pass.
  it "derives burl00 from base09 for a scheme that carries none" do
    Theme::SOLARIZED_LIGHT.burl00.should eq(Theme::SOLARIZED_LIGHT.base09)
    Theme::ONE_LIGHT.burl00.should eq(Theme::ONE_LIGHT.base09)
    Theme::SOLARIZED_LIGHT.burl00.to_hex.should eq("#cb4b16")
    Theme::ONE_LIGHT.burl00.to_hex.should eq("#d75f00")

    # And burl's own scheme *carries* it instead, which is what keeps
    # the default from moving: derived it would be `MAROON`, and a
    # `@context` has been `DARKBLUE` since the todo.txt view existed.
    Theme::BURL.burl00.should_not eq(Theme::BURL.base09)
    Theme::BURL.burl00.should eq(Theme::RGB.new(0, 82, 172))

    # The derivation is not merely present, it is *useful*: a
    # `+project` (`link`, base08) and a `@context` (`qualifier`) have to
    # be tellable apart, which is the distinction #164 refused to trade
    # away and the reason a seventeenth slot exists at all.
    Theme::SOLARIZED_LIGHT.burl00.should_not eq(Theme::SOLARIZED_LIGHT.base08)
    Theme::ONE_LIGHT.burl00.should_not eq(Theme::ONE_LIGHT.base08)
    Theme::BURL.burl00.should_not eq(Theme::BURL.base08)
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
  # `Theme::SLOT_ROLES` is the reverse of `palette.cr`'s slot decisions
  # and the editor labels its swatches with it, so it has to agree with
  # `MAPPING` above -- which is itself the declared second opinion on
  # those decisions. Three copies, one of which is a spec: move a role
  # in `palette.cr` and not here and this fails.
  #
  # The `nil`s are asserted as hard as the names are, and they are the
  # half the editor most needs right: five slots draw nothing at all,
  # and a swatch that does not say so is ten minutes of somebody's
  # afternoon spent tuning a colour that cannot appear.
  it "names the role each slot draws, and says when nothing draws it" do
    Theme::SLOT_NAMES.size.should eq(Theme::SLOT_COUNT)
    Theme::SLOT_ROLES.size.should eq(Theme::SLOT_COUNT)

    MAPPING.each do |role, slot_name|
      index = Theme::SLOT_NAMES.index(slot_name)
      index.should_not be_nil
      Theme::SLOT_ROLES[index.not_nil!].should eq(role.to_s)
    end

    # A dozen roles, so a dozen named slots and five that no page role reads.
    Theme::SLOT_ROLES.compact.size.should eq(MAPPING.size)
    Theme::SLOT_ROLES.compact.uniq.size.should eq(MAPPING.size)
    no_page_role = (0...Theme::SLOT_COUNT).reject { |i| Theme::SLOT_ROLES[i] }.map { |i| Theme::SLOT_NAMES[i] }
    # All five are base16's. A burl slot with no role would be a color
    # burl asked a scheme author for and then drew nothing with, which
    # is the one thing an extension format must not do.
    no_page_role.should eq(%w[base01 base02 base04 base06 base07])
    Theme::SLOT_ROLES.last.should eq("qualifier")

    # Four of those five are the chrome's, named in `CHROME_SLOTS` as
    # Paul ruled them (plan 1857, theme items 5a and 5d, A), and never a
    # slot a page role already has. Only base06 is captioned unused.
    Theme::CHROME_SLOTS.keys.each { |i| Theme::SLOT_ROLES[i].should be_nil }
    Theme.slot_words(1).should eq("rules, fills")
    Theme.slot_words(2).should eq("selection")
    Theme.slot_words(4).should eq("hints, outlines")
    Theme.slot_words(7).should eq("chrome ink")
    unused = (0...Theme::SLOT_COUNT).reject { |i| Theme.slot_words(i) }.map { |i| Theme::SLOT_NAMES[i] }
    unused.should eq(%w[base06])
  end

  # #166 edits a scheme by replacing one slot at a time, and `Theme` is
  # a struct -- so this is a copy, and the others have to come through
  # it untouched. The identity check is the interesting half: a
  # `#with_slot` that rebuilt from `#slots` in the wrong order would
  # pass a spot check on one slot and scramble the rest.
  it "replaces one slot and leaves the rest alone" do
    red = Theme::RGB.new(255, 0, 0)
    edited = Theme::BURL.with_slot(13, red)

    edited.slot(13).should eq(red)
    edited.base0D.should eq(red)
    Theme::SLOT_COUNT.times do |i|
      next if i == 13
      edited.slot(i).should eq(Theme::BURL.slot(i))
    end
    # ...and the original is untouched, which is what makes a struct
    # the right shape for a live palette.
    Theme::BURL.base0D.should eq(Theme::RGB.new(29, 78, 137))

    # The seventeenth is editable like any other, which is the whole
    # reason it is a slot and not a constant somewhere. **And editing it
    # must not fall back to the derivation**: `#with_slot` rebuilds
    # through `#initialize`, whose `burl00` argument is nilable, so a
    # rebuild that dropped the value would silently reset the slot to
    # `base09` and look like the editor ignoring a drag.
    green = Theme::RGB.new(0, 255, 0)
    moved = Theme::BURL.with_slot(16, green)
    moved.burl00.should eq(green)
    moved.slot(16).should eq(green)
    moved.base09.should eq(Theme::BURL.base09)
    Theme::BURL.burl00.should eq(Theme::RGB.new(0, 82, 172))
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

  # **A `settings.json` written before #173 stores sixteen, and it is
  # still a scheme.** The other half of the format's compatibility rule
  # -- `#initialize` covers a scheme file, this covers stored values --
  # and the reason it is worth a spec is that the failure would be
  # silent and total: sixteen values arriving at a seventeen-slot
  # `.derive` either raise or, worse, quietly become the parent's
  # colours, and either way somebody's edited scheme is gone.
  it "accepts sixteen stored values and derives the seventeenth" do
    base16 = Theme::ONE_LIGHT.slots[0, Theme::BASE16_SLOTS]
    base16.size.should eq(16)

    restored = Theme.derive(Theme::ONE_LIGHT, base16)
    restored.slots.size.should eq(Theme::SLOT_COUNT)
    restored.slots[0, Theme::BASE16_SLOTS].should eq(base16)
    restored.burl00.should eq(restored.base09)

    # A seventeen-long array is taken as written, including a `burl00`
    # that is deliberately nothing like `base09` -- otherwise "stored"
    # and "derived" would be the same code path and the round trip
    # would prove nothing.
    edited = Theme::ONE_LIGHT.slots.dup
    edited[16] = Theme::RGB.new(1, 2, 3)
    Theme.derive(Theme::ONE_LIGHT, edited).burl00.should eq(Theme::RGB.new(1, 2, 3))
  end

  # The contrast reading #166's editor puts under the swatch grid.
  # `nil` for the slot nothing draws (base06) and for `base00` itself,
  # because a contrast reading against the page for the page is a number
  # about nothing.
  it "reports a slot's contrast against the page, and nothing for a slot nothing draws" do
    t = Theme::BURL
    t.slot_contrast(0).should be_nil # base00 is the page
    # base02 is the selection band (item 5d), a fill: burl's body text
    # #505050 on its skyblue, 4.0:1, the "low" the ruling's frame showed.
    t.slot_contrast(2).not_nil!.should be_close(4.0, 0.1)
    t.slot_contrast(6).should be_nil

    # The chrome's inks answer against the page, as the editor's frames
    # for item 5a read them: base04 #828282 on RAYWHITE 3.5:1, base07
    # BLACK 19.3:1.
    t.slot_contrast(4).not_nil!.should be_close(3.5, 0.1)
    t.slot_contrast(7).not_nil!.should be_close(19.3, 0.1)

    # base01 is a fill, so it answers with the body text on it: DARKGRAY
    # #505050 on LIGHTGRAY #c8c8c8, 4.8:1 (luminances 0.0802 and 0.5776;
    # 0.6276 / 0.1302 = 4.82), not its 1.5:1 against the page, which
    # would call burl's own rule color unreadable.
    t.slot_contrast(1).not_nil!.should be_close(4.8, 0.1)
    t.slot_contrast(1).should eq(t.base05.contrast(t.base01))
    Theme.fill_slot?(1).should be_true
    Theme.fill_slot?(4).should be_false
    Theme.fill_slot?(5).should be_false

    # Navy #1d4e89 on RAYWHITE, which is burl's heading on burl's page
    # since 2026-09-24 (it was BLACK, 19.3:1) -- 7.7:1, well above the
    # 4.5:1 WCAG line for body text, and computed rather than eyeballed
    # for the reason the WCAG examples next door are.
    #
    # **A pin of the exact value, not a readability floor.** The line
    # below compares the slot's contrast with the same formula, so this
    # is the only assertion that checks the COMPUTATION against a number
    # known independently; a floor would pass a wrong computation that
    # happened to land above it. A change to burl's heading colour is
    # meant to trip it, and that is the cost of the independence.
    # 7.7 was worked by hand from WCAG's formula, not read off a run:
    # #1d4e89 has luminance 0.0752, RAYWHITE 0.9130, and
    # (0.9130 + 0.05) / (0.0752 + 0.05) = 7.69.
    t.slot_contrast(13).not_nil!.should be_close(7.7, 0.1)
    t.slot_contrast(13).should eq(t.base0D.contrast(t.base00))

    # And the seventeenth answers like the rest, which is #173's
    # legibility argument in one line: a `@context` nobody can read is
    # caught by the mechanism that already exists rather than by a
    # second one somebody has to remember to write.
    t.slot_contrast(16).should_not be_nil
    t.slot_contrast(16).should eq(t.burl00.contrast(t.base00))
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
    # base01 goes with it: a fill is measured by the body text on it
    # (`Theme::CHROME_SLOTS`, plan 1857 theme item 5a), and body text
    # this pale cannot be read on a button either, nor on the selection
    # band (base02, item 5d): 1.8:1 on burl's skyblue.
    broken.illegible_slots.should eq([1, 2, 5])

    # And a fill is caught on its own: a button fill the color of body
    # text leaves its label unreadable, though it stands out on the page.
    dark_fill = Theme::BURL.with_slot(1, Theme::RGB.new(80, 80, 80))
    dark_fill.illegible_slots.should eq([1])

    # ...including the seventeenth, which is the assertion #173 owes.
    # The ticket's constraint was that a todo.txt ink illegible under
    # some scheme is caught "the same way rather than by a second
    # mechanism", and this is that sentence executable: a `burl00`
    # nobody can read is reported by the check that kept
    # base16-gruvbox-light out, with no todotxt-specific code involved.
    faint = Theme::BURL.with_slot(16, Theme::RGB.new(244, 244, 244))
    faint.illegible_slots.should eq([16])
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
  # Plan note 188's embed card: `Palette.embed_band` is the page 7% toward
  # the link, `Palette.embed_band_dangling` the page 3% toward prose. The
  # two percentages are this file's second opinion on `palette.cr`'s
  # `EMBED_BAND_MIX` and `EMBED_BAND_DANGLING_MIX`, as `MAPPING` is on the
  # roles. Under `BURL` they must be the bytes the frames were read into,
  # and on every page -- a dark one included -- both bands must be
  # visible and distinct.
  it "tints an embed card's band off the page, on light and dark pages" do
    band = ->(t : Theme) { t.base00.toward(slot(t, MAPPING[:link]), 7) }
    dangling = ->(t : Theme) { t.base00.toward(slot(t, MAPPING[:text]), 3) }

    band.call(Theme::BURL).should eq(Theme::RGB.new(228, 236, 245))
    dangling.call(Theme::BURL).should eq(Theme::RGB.new(240, 240, 240))

    # No shipped scheme has a dark page, so one is made here: BURL's
    # page and prose swapped.
    dark = Theme::BURL.with_slot(0, Theme::RGB.new(30, 30, 30))
      .with_slot(5, Theme::RGB.new(220, 220, 220))
    (Theme::ALL + [dark]).each do |t|
      band.call(t).should_not eq(t.base00)
      dangling.call(t).should_not eq(t.base00)
      band.call(t).should_not eq(dangling.call(t))
    end
    # On the dark page the bands lighten: toward a lighter ink, not black.
    band.call(dark).luminance.should be > dark.base00.luminance
    dangling.call(dark).luminance.should be > dark.base00.luminance
  end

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

  # `settings.cr` spells its slot counts out rather than reading
  # `theme.cr`, exactly as `THEME_OPTIONS` spells out `Theme::ALL`'s
  # ids, and this is the guard that makes that allowed -- the same
  # bargain the wrap pair already has. A `CUSTOM_THEME_SLOTS` that
  # disagreed with the format would reject every scheme the editor
  # wrote, silently, on the next launch.
  it "keeps Settings' slot counts in step with the format" do
    Burl::UI::Settings::CUSTOM_THEME_SLOTS.should eq(Theme::SLOT_COUNT)
    Burl::UI::Settings::CUSTOM_THEME_SLOTS_BASE16.should eq(Theme::BASE16_SLOTS)
  end

  # #166's storage. A scheme's hex strings and a parent id, and the
  # all-or-nothing reading of them: a scheme with one bad slot is a file
  # somebody hand-edited and got wrong, and half-applying it would hand
  # them a palette that is *nearly* what they wrote.
  it "stores a custom scheme as hex strings, or not at all" do
    settings = Burl::UI::Settings.new
    settings.custom_theme_hexes.should be_nil # never edited

    hexes = Theme::SOLARIZED_LIGHT.slots.map(&.to_hex)
    hexes.size.should eq(17)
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

  # **Sixteen is a length, not a hand-edit** (#173). It is what this app
  # itself wrote until `burl00` existed, so every custom scheme on disk
  # today is sixteen long, and rejecting them would throw all of them
  # away to enforce a rule about a slot their owners never saw.
  #
  # Worth its own example rather than a line in the one above, because
  # the two lengths are accepted for opposite reasons -- seventeen
  # because it is current, sixteen because it is history -- and a later
  # tidy-up that collapsed them to `>= 16` would take fifteen with it.
  it "still accepts the sixteen a settings.json written before #173 holds" do
    settings = Burl::UI::Settings.new
    base16 = Theme::ONE_LIGHT.slots[0, Theme::BASE16_SLOTS].map(&.to_hex)

    settings.set_custom_theme!(base16, "one-light")
    settings.custom_theme_hexes.should eq(base16)

    # And what comes out the other side is a whole scheme, with the
    # seventeenth derived -- the path `app_theme_editor.cr`'s
    # `#settings_theme` takes on the first launch after this ticket.
    stored = settings.custom_theme_hexes.not_nil!.map { |h| Theme::RGB.hex(h) }
    restored = Theme.derive(Theme::ONE_LIGHT, stored)
    restored.slots.size.should eq(Theme::SLOT_COUNT)
    restored.burl00.should eq(Theme::ONE_LIGHT.base09)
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
      # A save also leaves its lock file beside the settings (`Settings.locked`).
      lock = File.join(File.dirname(path), ".#{File.basename(path)}.lock")
      {path, lock}.each { |f| File.delete(f) if File.exists?(f) }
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
      # A save also leaves its lock file beside the settings (`Settings.locked`).
      lock = File.join(File.dirname(path), ".#{File.basename(path)}.lock")
      {path, lock}.each { |f| File.delete(f) if File.exists?(f) }
    end
  end
end

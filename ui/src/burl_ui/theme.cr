require "./theme_behaviour"

module Burl
  module UI
    # A colour scheme: base16's sixteen colours plus burl's own
    # `burl00` (#173), a name, and the licence that lets burl ship them
    # (ticket #164).
    #
    # #163 turned ten anonymous `Raylib::` constants into ten named
    # roles. This gives those roles a **format**, so a palette can be
    # data rather than code -- and the format is base16 rather than a
    # shape invented here, for one reason: base16's sixteen slots carry
    # *documented semantic roles*, so mapping burl onto them is a
    # mapping rather than a guess. `palette.cr` holds that mapping and
    # is where the interesting half lives; this file is the container
    # and the schemes.
    #
    # ## Why base16 and not a TextMate/Pygments grammar
    #
    # Burl draws thirteen kinds of ink and `body_tokens.cr` emits four
    # code token kinds. Editor themes in the TextMate lineage (VSCode,
    # Sublime, Pygments) define scopes burl cannot render at all --
    # `entity.name.function` against `entity.name.type`, `variable`
    # against `variable.parameter` -- so porting one means inventing an
    # answer for every scope burl has no opinion about, which is a guess
    # dressed as a mapping. base16 asks for sixteen colours with stated
    # jobs; hundreds of schemes share that one structure; and the
    # mapping burl has to write is a dozen decisions, eleven of which can
    # cite a sentence from the spec.
    #
    # ## The sixteen slots, quoted from the styling guidelines
    #
    # These comments are base16's own words, not a paraphrase --
    # <https://github.com/chriskempson/base16/blob/main/styling.md>, the
    # file every scheme in `tinted-theming/schemes` is written against.
    # `palette.cr` argues with them by name, so they have to be here
    # verbatim to be argued with.
    #
    # A scheme is *not* eight backgrounds and eight foregrounds. It is a
    # **ramp** (`base00`-`base07`, running from the page to maximum
    # contrast) plus **eight accents** (`base08`-`base0F`). That split
    # is what makes the mapping in `palette.cr` land the way it does:
    # burl had exactly eight roles that are neither the page, the body
    # text, nor the receding grey -- so the accents and burl's ink were
    # the same count, and the mapping over them is a bijection with no
    # slot spare and none doubled up.
    #
    # **No slot spare is the whole reason `burl00` exists.** That
    # bijection was never a comfortable margin; it is a full box, and
    # the twelfth role burl found -- `qualifier`, #173 -- had nowhere in
    # base16 to go.
    #
    # ## The seventeenth slot, and why it is burl's rather than base24's
    #
    # todo.txt arrived wanting two inks base16 had no room for: a
    # `+project` and a `@context`. #163 recorded that
    # `app_todotxt.cr`'s six colours all collided with a `Palette`
    # value and that none of the collisions was meant; #164 read them as
    # roles and hit the wall above. #173 is the format decision that
    # gets past it, and the two candidates were **base24** and an
    # extension of burl's own. base24 lost, on evidence read out of its
    # own specification rather than out of its reputation.
    #
    # **base24 adds eight slots and not one semantic role.** Its
    # `styling.md` (<https://github.com/tinted-theming/base24>, read
    # 2026-08-23) is a table of ANSI terminal indices, and it *retracts*
    # the sentences burl's mapping is argued from: `base08` stops being
    # "Variables, XML Tags, Markup Link Text" and becomes "1 -- Red";
    # `base03` stops being "Comments, Invisibles" and becomes "8 --
    # Bright Black (Gray)"; `base0F` stops being "Opening/Closing
    # Embedded Language Tags" and becomes "17 -- (Dark Red or Brown)".
    # What it adds is two more background shades (`base10` "Darker
    # Black", `base11` "Darkest Black") and six *bright* ANSI variants
    # of accents burl already has -- and base24's own semantic column
    # gives every one of those six the description **"NA"**.
    #
    # That is fatal here for the reason this file opens with. burl chose
    # base16 over a TextMate grammar because base16's slots carry
    # documented semantic roles, "so mapping burl onto them is a mapping
    # rather than a guess", and `palette.cr`'s decisions are that many
    # arguments, each quoting a base16 sentence. base24 takes the
    # sentences away and hands back "Bright Red" -- choosing a
    # `@context`'s colour by hue, which is the state #163 existed to get
    # out of, arriving from upstream with a version number on it. The
    # six bright slots are also the wrong *direction* for a light-only
    # v1: a bright variant is tuned to carry on a dark terminal, and on
    # a `#fafafa` page it is the half of a pair a reader sees less of.
    #
    # And the premise that the schemes already exist did not survive
    # checking. `tinted-theming/schemes`' `base24/` directory carries
    # neither `solarized-light.yaml` nor `one-light.yaml`, so two of the
    # three schemes burl ships have no base24 rendition to adopt: the
    # licence chain in `THIRD-PARTY-LICENSES.md` is for the *base16*
    # renditions and would have had to be established again for
    # renditions that are not there. `BURL` would have needed eight
    # invented values in any case, having no upstream at all.
    #
    # **So: base16, unchanged, plus one slot burl names itself.** The
    # sixteen below are still exactly base16's sixteen, still written
    # against `styling.md`, and every `.yaml` in `tinted-theming` is
    # still a scheme burl can read whole. `burl00` is appended after
    # them, and the format's compatibility rule is one sentence: *a
    # scheme that does not carry a burl slot gets it derived from the
    # sixteen it does*. Nothing that was a valid scheme before #173
    # stopped being one -- `SOLARIZED_LIGHT` and `ONE_LIGHT` below are
    # transcribed exactly as they were and say nothing about `burl00`,
    # and neither does a `settings.json` written before this ticket.
    # `#initialize` and `.derive` are the two doors that rule comes
    # through.
    #
    # The cost is stated rather than hidden: `burl00` is a slot only
    # burl speaks, and a base16 scheme's author never decided anything
    # about it. That is why its derivation has to be an argument (see
    # the getter) rather than an arithmetic convenience, and why there
    # is exactly **one** extra slot instead of a comfortable four --
    # each one is a sentence burl has to keep saying on some scheme
    # author's behalf.
    #
    # ## Light only, in v1, and it is a test invariant rather than taste
    #
    # Every scheme here has a light `base00`. `app_manifest.cr`
    # publishes `Palette.background` and `ui/spec/render/rules.cr` fails
    # any frame with a pixel outside a declared region that is not
    # exactly it -- and sixteen files under `ui/src/` still name a stock
    # `Raylib::` colour directly for panel fills, borders, toolbar
    # buttons and menu chrome (see `palette.cr`'s scope note). A dark
    # `base00` puts light-grey chrome on a dark page, which is a
    # rendering change the rules would *not* catch and a person would.
    # Light schemes leave all of that alone, which is why they are the
    # honest first cut and dark is its own ticket (#171, which is about
    # the chrome and raygui's style rather than about `base00`).
    #
    # ## A scheme is colour and nothing else, and since #96 that is a
    # ## boundary rather than a missing atlas
    #
    # base16 describes `base0E` as "Keywords, Storage, Selector, Markup
    # Italic, Diff Changed", and several schemes are authored expecting
    # comments or emphasis to be *slanted* as well as coloured. Burl
    # takes the colour and drops the slant.
    #
    # **This used to say there was no italic atlas to switch to, which
    # was true until #96 and is not now** -- `Fonts::Face::Oblique` and
    # `BoldOblique` are loaded. Left as it was, the paragraph would send
    # its next reader off to add a font that is already there.
    #
    # What a scheme cannot do is *choose a face*. `Theme` is colour
    # roles, `Palette` converts them, and which atlas a run draws from
    # is decided by the **markup** (`app_body.cr`'s `#token_face`) or by
    # the **span** (`app_rich_text.cr`'s `#rich_face`) -- never by the
    # theme. So burl's own `*emphasis*` is genuinely slanted now while
    # `base0E` still contributes only its colour: a narrower gap than
    # this paragraph used to describe, and a deliberate one.
    #
    # ## No raylib in this file, deliberately
    #
    # A `Theme` is three bytes seventeen times over plus some strings. It
    # holds `Theme::RGB`, not `Raylib::Color`, and `palette.cr` is where
    # the two meet -- once per theme change rather than once per glyph,
    # since `Palette.current=` converts every role up front.
    #
    # Two things fall out of that, and both are the reason rather than a
    # bonus. `ui/spec/theme_spec.cr` runs inside `checks.burl-ui-spec`,
    # which vendors no raylib-cr and has no GPU and no display -- so the
    # mapping and the licences are checked by an ordinary spec instead
    # of only by 133 goldens. And a scheme is *data*, which is what #145
    # needs: on the shader branch a theme lives in the `.burl` at schema
    # v8 and `burl-mcp` can extract one, and `burl-mcp` has never linked
    # raylib. This file can cross that line unchanged, which is what
    # makes #145 transport on top of this ticket rather than a competing
    # theme system.
    #
    # The cost is that `Theme::BURL` spells burl's ten colours as byte
    # triples instead of naming `Raylib::RAYWHITE` and friends, and a
    # transcribed value is exactly what `palette.cr`'s header warns
    # about. Two things answer it: the values are quoted in a comment
    # against the file they were read from
    # (`lib/raylib-cr/src/raylib-cr/raylib.cr`), and every one of the
    # 133 goldens fails on a single wrong byte, because `Theme::BURL` is
    # the default and the default is what they photograph.
    struct Theme
      # A colour, before raylib has an opinion about it. Opaque by
      # construction: burl draws no transparent text, `Raylib::Color`'s
      # `a` is 255 at every call site the palette feeds, and a scheme
      # format with an alpha channel would be inviting a value no burl
      # renderer knows what to do with.
      record RGB, r : UInt8, g : UInt8, b : UInt8 do
        # `#rrggbb` in, which is how base16 schemes are written. The
        # schemes below that come from a `.yaml` are transcribed as
        # their own hex strings rather than as decimal triples, so a
        # value can be diffed against the upstream file by eye -- a
        # transcription error in a colour is invisible in every other
        # way.
        def self.hex(value : String) : RGB
          raise ArgumentError.new("expected #rrggbb, got #{value.inspect}") unless value.size == 7 && value[0] == '#'
          new(value[1, 2].to_u8(16), value[3, 2].to_u8(16), value[5, 2].to_u8(16))
        end

        def to_hex : String
          "##{r.to_s(16).rjust(2, '0')}#{g.to_s(16).rjust(2, '0')}#{b.to_s(16).rjust(2, '0')}"
        end

        # One channel out of sRGB's transfer curve and into linear
        # light, and back. Split out of `#luminance` (where they were an
        # inline lambda) because `#desaturated` below needs the same two
        # conversions, and a second copy of this curve is the kind of
        # duplicate that stays right for years and then quietly is not.
        #
        # `0.03928`/`0.0031308` are the two ends of the same knee, which
        # is why they are not the same number: WCAG quotes the first,
        # the sRGB spec the second, and they disagree in the fourth
        # decimal. `#luminance` is a WCAG quantity so it keeps WCAG's.
        def self.to_linear(v : UInt8) : Float64
          s = v.to_f / 255.0
          s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4
        end

        def self.from_linear(f : Float64) : UInt8
          c = f.clamp(0.0, 1.0)
          s = c <= 0.0031308 ? c * 12.92 : 1.055 * (c ** (1.0 / 2.4)) - 0.055
          (s.clamp(0.0, 1.0) * 255.0).round.to_u8
        end

        # WCAG relative luminance, 0..1. Used for "is this scheme
        # light?" and for the contrast ratios `theme.cr` and
        # `palette.cr` quote at each other, so that both are computed
        # rather than eyeballed.
        def luminance : Float64
          0.2126 * RGB.to_linear(@r) + 0.7152 * RGB.to_linear(@g) + 0.0722 * RGB.to_linear(@b)
        end

        # WCAG contrast ratio against another colour, 1..21.
        def contrast(other : RGB) : Float64
          a, b = luminance, other.luminance
          a, b = b, a if b > a
          (a + 0.05) / (b + 0.05)
        end

        # This colour with `amount` of its colourfulness taken out:
        # `0.0` is unchanged, `1.0` is grey, and every step in between
        # keeps **exactly the relative luminance it started with**.
        #
        # That last clause is the whole point and it is a property, not
        # a coincidence. The target every channel moves toward is the
        # colour's own `#luminance`, held in linear light, and
        # `0.2126 + 0.7152 + 0.0722` is exactly `1.0` -- so a grey whose
        # three linear channels are all `L` has luminance `L`, and
        # blending each channel toward `L` by the same `amount` lands on
        # `L` again for any `amount`. `#contrast` is a function of
        # luminance alone, so **this operation cannot change how legible
        # a colour is against anything**; it can only change how
        # colourful it is. That is what makes it safe to apply to a
        # slot out of a scheme nobody here has seen (#166 lets a person
        # edit all seventeen), and it is the property `theme_spec.cr`
        # asserts rather than a table of expected bytes.
        #
        # Blended in **linear light** for that reason and no other.
        # Averaging the sRGB bytes instead is one line shorter and is
        # wrong: the transfer curve is not linear, so the byte-space
        # midpoint of a colour and its grey is measurably darker than
        # either, and the luminance -- and with it the contrast -- would
        # drift by a different amount for every hue. The rounding back
        # to bytes at the end still costs a little; it is under 0.03 of
        # a contrast ratio for all three shipped schemes, which is the
        # tolerance the spec uses.
        def desaturated(amount : Float64) : RGB
          t = amount.clamp(0.0, 1.0)
          grey = luminance
          mix = ->(v : UInt8) { RGB.from_linear(RGB.to_linear(v) + (grey - RGB.to_linear(v)) * t) }
          RGB.new(mix.call(@r), mix.call(@g), mix.call(@b))
        end

        # `#desaturated` at the one strength burl uses it: **halfway**.
        # What `Palette.link_dangling` draws a `[[wiki link]]` that
        # points at nothing in (#172) -- go there for why that role is
        # derived rather than a slot of its own. Here is only why the
        # number is `0.5`.
        #
        # The colour has two things to say at once -- *this is a link*
        # and *it goes nowhere* -- and the two ends of `#desaturated`
        # are each one of them said alone. At `0.0` nothing is dimmed
        # and the second half is silent; at `1.0` the hue is gone
        # entirely and a reader has no way left to tell a dead link from
        # ordinary grey text, so the first half is silent. Both
        # endpoints are excluded for a stated reason, and the midpoint
        # of the only interval left is the one value in it that is not
        # somebody's preference.
        #
        # It measures as the balance point too, which is worth recording
        # because it did not have to: in CIELAB the result sits about as
        # far from the link it came from as it does from a grey of the
        # same luminance -- 28 and 42 under `BURL`, 39 and 39 under
        # Solarized Light, 33 and 39 under One Light. Every one of those
        # gaps is an order of magnitude over the ~2.3 just-noticeable
        # difference, so both halves of the sentence are legible, which
        # is what balancing them was for.
        DIMMED = 0.5

        def dimmed : RGB
          desaturated(DIMMED)
        end

        # This colour moved `percent` of the way toward `other`, per
        # channel, in **sRGB byte space**: `round(v + (o - v) * p/100)`.
        #
        # Byte space, not linear light, and against `#desaturated`'s
        # argument above, on purpose. This is the formula Paul ruled on
        # for the chrome's dark roles (#250, 2026-09-25), and he ruled on
        # the swatches drawn with exactly this arithmetic in note 181. A
        # linear mix would give different bytes from the ones approved.
        # Integer arithmetic, with halves rounding up, so every channel
        # matches those frames exactly.
        def toward(other : RGB, percent : Int32) : RGB
          p = percent.clamp(0, 100)
          mix = ->(v : UInt8, o : UInt8) { ((v.to_i * (100 - p) + o.to_i * p + 50) // 100).to_u8 }
          RGB.new(mix.call(@r, other.r), mix.call(@g, other.g), mix.call(@b, other.b))
        end
      end

      # The settings value -- what `Settings#theme` stores and what
      # `Settings::THEME_OPTIONS` lists. Stable across renames of
      # `#name`, because it is what a `settings.json` on disk holds.
      getter id : String

      # What the settings dropdown shows. Kept identical to the scheme's
      # own `name:` field upstream wherever there is an upstream, so a
      # person who knows the scheme recognises it.
      getter name : String

      # Who to credit and under what terms. Carried on the struct rather
      # than only in `THIRD-PARTY-LICENSES.md` so #166's editor can show
      # it beside the colours it is about to let somebody edit -- a
      # derived scheme that loses its attribution on the way through an
      # editor is the failure worth designing out.
      getter author : String
      getter licence : String

      # Where that licence was read, verbatim, so the claim is
      # checkable rather than remembered. See `THIRD-PARTY-LICENSES.md`
      # for the full texts and the dates they were verified.
      getter licence_source : String

      # base00-base07: the ramp, page to maximum contrast.
      getter base00 : RGB # Default Background
      getter base01 : RGB # Lighter Background (status bars, line number, folding marks)
      getter base02 : RGB # Selection Background
      getter base03 : RGB # Comments, Invisibles, Line Highlighting
      getter base04 : RGB # Dark Foreground (status bars)
      getter base05 : RGB # Default Foreground, Caret, Delimiters, Operators
      getter base06 : RGB # Light Foreground
      getter base07 : RGB # Light Background

      # base08-base0F: the eight accents.
      getter base08 : RGB # Variables, XML Tags, Markup Link Text, Markup Lists, Diff Deleted
      getter base09 : RGB # Integers, Boolean, Constants, XML Attributes, Markup Link Url
      getter base0A : RGB # Classes, Markup Bold, Search Text Background
      getter base0B : RGB # Strings, Inherited Class, Markup Code, Diff Inserted
      getter base0C : RGB # Support, Regular Expressions, Escape Characters, Markup Quotes
      getter base0D : RGB # Functions, Methods, Attribute IDs, Headings
      getter base0E : RGB # Keywords, Storage, Selector, Markup Italic, Diff Changed
      getter base0F : RGB # Deprecated, Opening/Closing Embedded Language Tags

      # **burl's own slot, and the whole of what "base16 plus" means
      # here** (#173). Read by `Palette.qualifier`: a `@context` on a
      # todo.txt line, and anything later that is a *condition* on a
      # thing rather than a name for one.
      #
      # base16 has no word for it, which is not an oversight in base16 --
      # it is a syntax-highlighting format and a qualifier is not a
      # syntax. See this file's header for why the answer was one slot
      # of burl's rather than base24's eight.
      #
      # ## The derivation, for the schemes that carry no `burl00`
      #
      # A plain base16 scheme -- `SOLARIZED_LIGHT` and `ONE_LIGHT`
      # below, every `.yaml` in `tinted-theming/schemes`, and every
      # `settings.json` written before #173 -- says nothing about this
      # slot, and burl has to answer for it. The answer is **`base09`**,
      # and it is an argument rather than a spare-slot grab:
      #
      #   * base09's own words are "Integers, Boolean, Constants, **XML
      #     Attributes**, Markup Link Url". An attribute is precisely a
      #     qualifier -- a token that narrows the thing it hangs off
      #     without naming a thing itself -- and it sits in the same
      #     sentence as the tag slot (`base08`) that `+project` takes as
      #     `link`. base16 already draws this pair; it just draws it in
      #     an XML document instead of a task list.
      #   * It collides with `code_string`, which also has `base09`, and
      #     that collision is the shape `marker`/`code_keyword` already
      #     has and `palette.cr` already argues: a `@context` is only
      #     ever outside a fence and a string literal only ever inside
      #     one, so no view draws both. A scheme that wants them apart
      #     sets `burl00` and they are apart -- which is exactly what
      #     `BURL` does below.
      #
      # **Not derived from `base08`**, which was the tempting answer
      # since a `+project` and a `@context` are a pair. `link_dangling`
      # (#172) is already `base08` dimmed, so a dimmed-`base08`
      # qualifier would be a third ink inside one hue and two of them
      # would be the same colour. And a derived value is the right shape
      # only for a role *defined as* a relationship to another role --
      # `palette.cr`'s header draws that line for `link_dangling`, and a
      # `@context` is not defined in terms of a link. It is its own ink
      # that base16 has no slot for, which is the whole reason this slot
      # exists.
      #
      # Legibility is not a second mechanism: `burl00` is in
      # `SLOT_ROLES` and therefore in `#slot_contrast` and
      # `#illegible_slots`, so a qualifier a reader cannot see fails the
      # same assertion base16-gruvbox-light's comments failed.
      getter burl00 : RGB # burl: a qualifier -- @context (#173)

      # `burl01`: the chrome's dark ink, for borders, secondary chrome
      # text and a pressed control (`Chrome.border`, `.text` and
      # `.control_on`, #250).
      #
      # **Why a slot at all.** Those roles were `DARKGRAY` (80), and no
      # spare base16 slot holds 80 under `BURL`. The only one that does is
      # base05, which is body prose, and reading base05 would make every
      # panel border as heavy as the text in a scheme with dark prose
      # (One Light's #383a42). So the rule, as Paul ruled it on
      # 2026-09-25 (note 181's SVGs, option B), is **`burl01` if the
      # scheme sets it, else base05 moved 30% toward base00**. `BURL`
      # sets it to #505050, and that is what keeps every `BURL` frame
      # identical. The bare mix would give #828282 there and move every
      # border.
      #
      # Raw and nilable, unlike `burl00`: `nil` means "this scheme did
      # not choose", and `#chrome_dark` derives from the scheme's own
      # current base05 and base00. So an edited base05 in a scheme that
      # never set `burl01` carries its borders with it, while a fork of
      # `BURL` keeps `BURL`'s choice (`.derive` passes it through).
      #
      # **Not in `#slots`, `SLOT_NAMES` or `SLOT_COUNT`**, so nothing that
      # counts or stores the seventeen moves. The theme editor shows it in
      # a third row with `burl02` and `burl03` (`INK_NAMES`; plan 1857,
      # theme item 5c, A).
      getter burl01 : RGB?

      # The colour `Chrome.border`, `.text` and `.control_on` draw with:
      # `burl01`, or base05 30% of the way toward base00.
      def chrome_dark : RGB
        @burl01 || @base05.toward(@base00, CHROME_DARK_MIX)
      end

      # `burl02`: the chrome's error ink, a muted red (`Chrome.error`) --
      # first for the guidance editor's "Not saved" line (note 203).
      #
      # Paul, 2026-09-26: "a NEW 'error' chrome role, a muted red derived
      # per theme like the other chrome roles". **Why a slot, as for
      # `burl01`:** base16 puts red in base08, so every base16 scheme derives
      # it as `burl01` derives -- base08 moved 30% toward base00, the same
      # mix. But `BURL`'s base08 is a link BLUE, so the bare rule would draw
      # `BURL`'s error line in the colour of a link. `BURL` therefore sets
      # `burl02` explicitly (its maroon, base09, under the same mix), and
      # any other scheme may. The coordinator ruled the slot, 2026-09-26.
      #
      # Raw and nilable, and outside `#slots` like `burl01`, for the same
      # reasons: nil means "derive", and a fork keeps its parent's choice.
      # The theme editor's third row edits it (plan 1857, theme item 5c).
      getter burl02 : RGB?

      # The colour `Chrome.error` draws with: `burl02`, or base08 30% of
      # the way toward base00.
      def chrome_error : RGB
        @burl02 || @base08.toward(@base00, CHROME_ERROR_MIX)
      end

      # The same 30 as `CHROME_DARK_MIX`, on purpose: one rule for how a
      # chrome role softens its source slot.
      CHROME_ERROR_MIX = CHROME_DARK_MIX

      # The 30 in the ruled formula `round(0.7*base05 + 0.3*base00)`.
      CHROME_DARK_MIX = 30

      # `burl03`: the remark ink, the amber of an annotation's mark in the
      # body gutter (plan 185 S2a, frames A2/A3/C1).
      #
      # **Why a slot, as for `burl02`:** base16 puts orange in base09, so
      # every base16 scheme derives the ink from base09 unchanged. But
      # `BURL`'s base09 is MAROON (a string literal), which would draw a
      # remark in the colour `BURL` already uses for strings and errors,
      # so `BURL` sets `burl03` explicitly to the frames' amber. The
      # coordinator ruled the slot, 2026-10-06.
      #
      # Raw, nilable and outside `#slots` like `burl01`/`burl02`, for the
      # same reasons: nil means "derive", and a fork keeps its parent's
      # choice. Like them, the theme editor's third row edits it and
      # `settings.json` stores it (plan 1857, theme item 5c, A).
      getter burl03 : RGB?

      # `burl04`, `burl05` and `burl06`: the fill, outline and text raygui
      # draws a control with at rest (a button, dropdown, text box, spinner
      # or checkbox). Paul ruled them three slots of their own on 2026-11-26
      # (plan 1857, "Decoration review, item 5b", B) and a fourth editor
      # row on 2026-12-08 (REVIEW 2356, item 1, B). `BURL` sets them to
      # raygui's own grays, so burl's controls look as they always did.
      #
      # Raw, nilable and outside `#slots` like the three inks: nil means
      # "derive" (`#derived_control`), and a fork keeps its parent's choice.
      getter burl04 : RGB?
      getter burl05 : RGB?
      getter burl06 : RGB?

      # How the interface behaves under this theme (`theme_behaviour.cr`).
      getter behaviour : Behaviour

      # The colour `Palette.remark` draws with: `burl03`, or base09.
      def remark_ink : RGB
        @burl03 || @base09
      end

      # `burl00` defaults rather than being required, and that default
      # **is** the format's compatibility rule -- see the getter above
      # for the argument, and this file's header for why the rule has to
      # exist at all. Every `new(...)` written before #173 still
      # compiles and still describes a whole scheme.
      def initialize(@id, @name, @author, @licence, @licence_source,
                     @base00, @base01, @base02, @base03,
                     @base04, @base05, @base06, @base07,
                     @base08, @base09, @base0A, @base0B,
                     @base0C, @base0D, @base0E, @base0F,
                     burl00 : RGB? = nil, @burl01 : RGB? = nil, @burl02 : RGB? = nil,
                     @burl03 : RGB? = nil, @behaviour : Behaviour = Behaviour.default,
                     @burl04 : RGB? = nil, @burl05 : RGB? = nil, @burl06 : RGB? = nil)
        @burl00 = burl00 || @base09
      end

      # How many slots base16 itself defines. Named because the two
      # counts below have to be told apart in a dozen places, and
      # because "sixteen" now means something narrower than "a scheme":
      # it is the prefix of `#slots` that a base16 `.yaml` describes and
      # that `#accents` is a slice of.
      BASE16_SLOTS = 16

      # How many slots a burl scheme has: base16's sixteen, plus burl's
      # own. `SLOT_NAMES.size` says the same thing; this is the constant
      # the loops read, and `theme_spec.cr` asserts they agree.
      SLOT_COUNT = 17

      # The slot names, in slot order -- what a base16 `.yaml` calls
      # them and what #166's editor labels its swatches with. Written
      # out rather than built from an index, so a swatch's caption and a
      # scheme file's key are literally the same string.
      #
      # `burl00` is the seventeenth and is named in burl's own
      # namespace on purpose: a reader who meets it in a scheme file has
      # to be able to tell at a glance that no base16 author decided
      # anything about it. `base10` -- the next number up -- was the
      # obvious spelling and is the one thing this must not be called,
      # because base24 already means something else by it ("Darker
      # Black").
      SLOT_NAMES = %w[base00 base01 base02 base03 base04 base05 base06 base07
        base08 base09 base0A base0B base0C base0D base0E base0F
        burl00]

      # Which `Palette` role reads each slot, in slot order, or `nil`
      # where burl reads the slot for nothing at all.
      #
      # **This is the reverse of the mapping, and it lives here rather
      # than beside the mapping for the same reason everything else in
      # this file does: no raylib.** `palette.cr` cannot be required by
      # a spec (`checks.burl-ui-spec` vendors no raylib-cr, and
      # `theme_spec.cr`'s header says so), so a table over there would
      # be a second copy of the mapping that nothing could check. Here,
      # `theme_spec.cr`'s `MAPPING` -- which already exists as the
      # declared second opinion on `palette.cr`'s slot decisions --
      # asserts this table entry by entry. Move a role to another slot
      # in `palette.cr` and not here and the spec fails; change both and
      # you moved it on purpose, and the goldens will say so next.
      #
      # **The five `nil`s are the slots no `Palette` role reads.** `base01`,
      # `base02`, `base04`, `base06` and `base07` are slots a base16
      # scheme is obliged to carry and that burl draws no page text with
      # (see "The ramp burl never had" below). Three of them are read by
      # the chrome since #250 (`chrome.cr`), and `CHROME_SLOTS` below
      # names those; `base02` and `base06` are read by nothing, and the
      # editor says so on the swatch rather than letting somebody spend
      # ten minutes tuning a color that cannot appear on screen. `base02`
      # is the one worth knowing about, because burl *does* have a
      # selection band and it is `App::HIGHLIGHT`, a fixed color no
      # scheme reaches (plan 1857, theme item 5d).
      #
      # All five `nil`s are base16's. `burl00` has a role by
      # construction -- burl would not have added a slot it draws
      # nothing with -- so the seventeenth entry is never `nil`, which
      # is worth saying because it is the one line here that could
      # become untrue quietly if a later burl slot were speculative.
      # #173's rule against that is the one above it: one slot, because
      # each is a sentence burl says on a scheme author's behalf.
      SLOT_ROLES = [
        "background",   # base00
        nil,            # base01
        nil,            # base02 -- the selection band is App::HIGHLIGHT, not this (#171)
        "muted",        # base03
        nil,            # base04
        "text",         # base05
        nil,            # base06
        nil,            # base07
        "link",         # base08
        "code_string",  # base09
        "strong",       # base0A
        "code",         # base0B
        "emphasis",     # base0C
        "heading",      # base0D
        "code_keyword", # base0E
        "marker",       # base0F
        "qualifier",    # burl00 -- not base16's; see the getter (#173)
      ] of String?

      # A slot the chrome reads: the words the theme editor captions it
      # with, whether it is a fill (something text sits on) or an ink,
      # and the `Chrome` roles that read it.
      record ChromeSlot, words : String, fill : Bool, roles : Array(String)

      # The base16 slots `SLOT_ROLES` leaves `nil` that the chrome reads
      # (`chrome.cr`, #250), by slot index. Paul ruled the words and the
      # measure on 2026-11-26 (plan 1857, "Decoration review, item 5a",
      # A): each slot names what it draws, and a fill is measured by the
      # body text on it, not against the page. Measured against the page,
      # base01, burl's own rule color at 1.5:1, would read "unreadable".
      #
      # A separate table rather than three more `SLOT_ROLES` entries,
      # because `SLOT_ROLES` is the reverse of `palette.cr`'s mapping and
      # `theme_spec.cr`'s `MAPPING` checks it entry by entry; these are
      # `chrome.cr`'s, and `chrome_slots_spec.cr` checks them against
      # what each `Chrome` role actually draws with.
      CHROME_SLOTS = {
        1 => ChromeSlot.new("rules, fills", true, %w[rule control faint selection_dim]),
        4 => ChromeSlot.new("hints, outlines", false, %w[hint border_quiet thumb]),
        7 => ChromeSlot.new("chrome ink", false, %w[ink]),
      }

      # The words the theme editor captions slot `index` with, or `nil`
      # for a slot burl draws nothing with (base02 and base06). Past the
      # seventeen, the inks' (`INK_WORDS`).
      def self.slot_words(index : Int32) : String?
        return INK_WORDS[index - SLOT_COUNT]? if index >= SLOT_COUNT
        SLOT_ROLES[index] || CHROME_SLOTS[index]?.try(&.words)
      end

      # The name the theme editor captions `index` with: a slot's, or past
      # the seventeen, an ink's.
      def self.editor_name(index : Int32) : String
        index >= SLOT_COUNT ? INK_NAMES[index - SLOT_COUNT] : SLOT_NAMES[index]
      end

      # The two lines #166's editor draws through a contrast ratio, and
      # they come from two different places on purpose.
      #
      # `MIN_CONTRAST` is **WCAG 2.1 SC 1.4.3**, which asks 4.5:1 of
      # normal text and relaxes to 3:1 only at 18pt (or 14pt bold) --
      # and burl is squarely in the first case, since its font size runs
      # `Settings::MIN_FONT_SIZE`..`MAX_FONT_SIZE`, 10 to 20px, so even
      # the largest note is normal text by that definition. It is the
      # standard's number, not one chosen here.
      #
      # `LOW_CONTRAST` is **burl's own line, and it was already drawn**
      # -- by #164, before there was an editor to draw it for. That
      # ticket rejected base16-gruvbox-light partly because its `base03`
      # is 1.9:1 on its page ("comments very nearly invisible") and
      # shipped One Light, whose `base03` is 2.5:1, in its place. So the
      # repository has already decided that somewhere between those two
      # is where a colour stops being a design choice and starts being a
      # mistake, and 2.0 is that decision written as a number rather
      # than a second opinion about it.
      #
      # **Two thresholds rather than one, because the editor has two
      # different things to say.** Under `LOW_CONTRAST` the glyphs are
      # genuinely gone and that is worth interrupting somebody over.
      # Between the two is where a great deal of real, shipped,
      # well-liked design lives -- `SOLARIZED_LIGHT`'s `base0A` is about
      # 3:1 against its own page *by design*, and `ONE_LIGHT`'s `base03`
      # is 2.5:1 -- so calling that band broken would be the editor
      # arguing with Ethan Schoonover about Solarized. It reports the
      # number and calls it low. `theme_spec.cr` asserts that no scheme
      # burl ships trips the lower line, which is the same check by
      # which gruvbox did not ship.
      MIN_CONTRAST = 4.5
      LOW_CONTRAST = 2.0

      # The id a scheme edited in #166's editor carries, and the fourth
      # entry in `Settings::THEME_OPTIONS`. A constant because three
      # files compare against it, and a typo in any of them would
      # silently mean "some other scheme".
      CUSTOM_ID = "custom"

      # A scheme's seventeen in slot order: base16's sixteen, then
      # `burl00`. The one enumeration API on this type, and it exists
      # for #166 (an editor has to walk the slots) and for the spec that
      # asserts every shipped scheme is light. Deliberately *not* a
      # name-to-colour map: a slot's meaning is the mapping in
      # `palette.cr`, and a `Hash(String, Color)` here would invite a
      # second, silent copy of it.
      #
      # **The order is the compatibility rule made positional.** base16's
      # sixteen come first and in base16's order, so `#slots[0, 16]` is
      # exactly what a base16 `.yaml` describes and a sixteen-long array
      # from anywhere -- an old `settings.json`, a scheme file -- is a
      # prefix of this rather than a different thing (see `.derive`).
      def slots : Array(RGB)
        [@base00, @base01, @base02, @base03, @base04, @base05, @base06, @base07,
         @base08, @base09, @base0A, @base0B, @base0C, @base0D, @base0E, @base0F,
         @burl00]
      end

      # The eight accents, `base08`-`base0F`. Named because that is the
      # half `palette.cr` maps burl's eight inks onto as a bijection,
      # and `theme_spec.cr` asserts the bijection over exactly this
      # slice.
      #
      # **`burl00` is not one of them and must not be**, even though it
      # is a ninth non-ramp ink and sits next to `base0F` in `#slots`.
      # The bijection is a claim about *base16* -- that burl spends
      # base16's accents exactly, with none spare -- and it is the claim
      # that made a seventeenth slot necessary in the first place. An
      # `accents` that quietly grew to nine would erase its own reason
      # for existing.
      def accents : Array(RGB)
        slots[8, 8]
      end

      # One slot by index -- the read half of what an editor needs.
      # Bounds are the caller's: every call site clamps into
      # `0...SLOT_COUNT` itself, and a silent `base00` for an
      # out-of-range slot would be a wrong colour rather than a crash.
      def slot(index : Int32) : RGB
        slots[index]
      end

      # This scheme with one slot changed -- the write half, and the
      # only edit #166 ever makes to a `Theme`.
      #
      # A copy rather than an assignment, and that follows from `Theme`
      # being a struct rather than fighting it: a scheme is a *value*,
      # two schemes with the same sixteen colours are the same scheme,
      # and the live one is whatever `Palette.current` was last handed.
      # So the editor holds no mutable theme of its own that could fall
      # out of step with what is on screen -- it reads `Palette.current`,
      # asks for this, and hands the answer straight back to
      # `Palette.current=`. There is nothing in between to be stale.
      def with_slot(index : Int32, colour : RGB) : Theme
        values = slots
        values[index] = colour
        Theme.new(
          id: @id, name: @name, author: @author,
          licence: @licence, licence_source: @licence_source,
          base00: values[0], base01: values[1], base02: values[2], base03: values[3],
          base04: values[4], base05: values[5], base06: values[6], base07: values[7],
          base08: values[8], base09: values[9], base0A: values[10], base0B: values[11],
          base0C: values[12], base0D: values[13], base0E: values[14], base0F: values[15],
          burl00: values[16], burl01: @burl01, burl02: @burl02, burl03: @burl03, behaviour: @behaviour,
          burl04: @burl04, burl05: @burl05, burl06: @burl06)
      end

      # The scheme #166 edits: `parent`'s sixteen colours (or `values`,
      # when they are being restored from `settings.json`) under
      # `CUSTOM_ID`, carrying where they came from.
      #
      # **The attribution is why this is a method and not a `#dup` with
      # a different id.** `#author`, `#licence` and `#licence_source`
      # are on this struct precisely so that a scheme derived in an
      # editor does not lose them on the way through -- their own
      # declarations say so, and they said it before there was an
      # editor. A fork of Solarized Light is still Ethan Schoonover's
      # work under MIT however many slots have since been moved, so the
      # licence travels verbatim and the *author* line records the
      # derivation rather than replacing it. "after Solarized Light" is
      # true the moment it is forked and still true once all sixteen
      # have changed, which is the property a line nobody will ever
      # update has to have.
      #
      # **The derivation goes in `#name`, not in `#author`.** The author
      # line is a claim about who made these colours and it stays
      # literally true; "Custom (after Solarized Light)" is a claim
      # about where they came from, which is a different sentence and
      # belongs in the one field an editor is entitled to write.
      # `Settings::THEME_LABELS` spells the dropdown's "Custom"
      # separately, so this longer name is only ever read where there is
      # room for it -- the editor's own header.
      #
      # Deriving from an already-custom scheme leaves all of it alone
      # rather than growing "Custom (after Custom (after Solarized
      # Light))": the parent already carries the chain.
      #
      # **`values` may be sixteen long rather than seventeen**, and that
      # is the second door the format's compatibility rule comes through
      # (`#initialize` is the first). A `settings.json` written before
      # #173 stores base16's sixteen and nothing else; `v[16]?` is `nil`
      # there, `#initialize` derives `burl00` from `base09`, and a
      # scheme somebody spent an afternoon editing survives the upgrade
      # instead of being thrown away for being the wrong length. One
      # rule, stated once in the `burl00` getter, reached from both
      # sides.
      def self.derive(parent : Theme, values : Array(RGB)? = nil, burl01 : RGB? = parent.burl01,
                      burl02 : RGB? = parent.burl02, burl03 : RGB? = parent.burl03,
                      behaviour : Behaviour = parent.behaviour,
                      burl04 : RGB? = parent.burl04, burl05 : RGB? = parent.burl05,
                      burl06 : RGB? = parent.burl06) : Theme
        v = values || parent.slots
        name = parent.id == CUSTOM_ID ? parent.name : "Custom (after #{parent.name})"
        Theme.new(
          id: CUSTOM_ID, name: name,
          author: parent.author,
          licence: parent.licence, licence_source: parent.licence_source,
          base00: v[0], base01: v[1], base02: v[2], base03: v[3],
          base04: v[4], base05: v[5], base06: v[6], base07: v[7],
          base08: v[8], base09: v[9], base0A: v[10], base0B: v[11],
          base0C: v[12], base0D: v[13], base0E: v[14], base0F: v[15],
          burl00: v[16]?, burl01: burl01, burl02: burl02, burl03: burl03, behaviour: behaviour,
          burl04: burl04, burl05: burl05, burl06: burl06)
      end

      # --- the editor's colors past the seventeen slots ------------------
      #
      # Two rows, both outside `#slots`, so nothing that counts or stores
      # the seventeen moves; the editor reaches them as indices
      # `SLOT_COUNT` and up, and this file calls all six "inks".
      #
      # The third row is burl's three inks (plan 1857, "Decoration review,
      # item 5c", A, 2026-11-26): `burl01` the chrome's ink, `burl02` the
      # error ink, `burl03` the remark ink. The fourth is the three control
      # colors (item 5b, B; REVIEW 2356 item 1, B): `burl04` the fill,
      # `burl05` the outline, `burl06` the text.

      INK_NAMES = %w[burl01 burl02 burl03 burl04 burl05 burl06]
      # What each ink draws, as the editor captions it.
      INK_WORDS = ["chrome ink", "error ink", "remark ink",
                   "control fill", "control outline", "control text"]
      INK_COUNT = INK_NAMES.size
      # How many of the inks are the third row; the rest are the fourth.
      INK_ROW = 3
      # Every color the theme editor shows: the seventeen slots, then the inks.
      EDITOR_COUNT = SLOT_COUNT + INK_COUNT

      # raygui 4.0's own fill, outline and text for a control at rest
      # (`raygui.h`, `GuiLoadStyleDefault`). What `BURL` sets `burl04`-`burl06`
      # to, so burl's controls draw exactly as they did before the slots.
      RAYGUI_CONTROLS = [RGB.hex("#c9c9c9"), RGB.hex("#838383"), RGB.hex("#686868")]

      # Whether a scheme that does not set `burl04`-`burl06` derives them
      # from its own slots (fill base01, outline base04, text base05 50% of
      # the way toward base04: item 5b's option A mapping) rather than
      # taking raygui's grays. Undecided: Paul's call, asked in the REVIEW
      # under plan 1857 (THEME-5B). Until he answers, a scheme that does not
      # set them draws its controls as burl always has.
      CONTROLS_FOLLOW_SCHEME = false

      # Control color `index` (0 fill, 1 outline, 2 text) for a scheme that
      # does not set it.
      def derived_control(index : Int32) : RGB
        return RAYGUI_CONTROLS[index] unless CONTROLS_FOLLOW_SCHEME
        case index
        when 0 then @base01
        when 1 then @base04
        else        @base05.toward(@base04, 50)
        end
      end

      # The control fill, outline and text raygui draws with: the stored
      # ones, or derived.
      def control_fill : RGB
        @burl04 || derived_control(0)
      end

      def control_outline : RGB
        @burl05 || derived_control(1)
      end

      def control_text : RGB
        @burl06 || derived_control(2)
      end

      # The ink `index` draws with (0 is `burl01`): the stored one, or
      # what it derives from.
      def ink(index : Int32) : RGB
        case index
        when 0 then chrome_dark
        when 1 then chrome_error
        when 2 then remark_ink
        when 3 then control_fill
        when 4 then control_outline
        else        control_text
        end
      end

      # The ink the scheme stores, or nil where it derives.
      def stored_ink(index : Int32) : RGB?
        stored_inks[index]
      end

      private def stored_inks : Array(RGB?)
        [@burl01, @burl02, @burl03, @burl04, @burl05, @burl06]
      end

      # This scheme as a custom fork with ink `index` set to `colour`, or
      # derived again when `colour` is nil.
      def with_ink(index : Int32, colour : RGB?) : Theme
        inks = stored_inks
        inks[index] = colour
        Theme.derive(self, slots, inks[0], inks[1], inks[2],
          burl04: inks[3], burl05: inks[4], burl06: inks[5])
      end

      # The editor's color at `index`: a slot, or an ink past `SLOT_COUNT`.
      def editor_color(index : Int32) : RGB
        index < SLOT_COUNT ? slot(index) : ink(index - SLOT_COUNT)
      end

      # How ink `index` reads, and against what. Not in `#illegible_slots`:
      # burl's own remark ink is 2.6:1, a mark rather than text, and the
      # editor reports the number (item 5c's frame) without a warning.
      #
      # The three inks and the control outline read against the page. The
      # control fill and text read against each other, because the text is
      # what sits on the fill: burl's own buttons are 3.4:1 (REVIEW 2356).
      def ink_contrast(index : Int32) : Float64
        return control_text.contrast(control_fill) if index == 3 || index == 5
        ink(index).contrast(@base00)
      end

      # The custom scheme `settings.json` describes: its parent's id, its
      # stored hexes (already validated, or nil), and its stored `burl01`
      # (validated, or nil). Raylib-free, so `theme_spec.cr` can run it;
      # `App#settings_theme` is a one-line call to this.
      #
      # `burl01` is decided in this order: the stored value; else the
      # parent's, but only if the parent id still resolves; else nothing,
      # so `#chrome_dark` derives from this scheme's own base05 and
      # base00. It is never BURL's by fallback. The attribution fallback
      # to `Theme.default` stays, since a name has to come from
      # somewhere, but it is kept apart from the ink: an unresolvable
      # parent must not turn a fork of One Light's borders into BURL's.
      def self.restore(parent_id : String, hexes : Array(String)?, burl01_hex : String?,
                       burl02_hex : String? = nil,
                       behaviour : Hash(String, Bool)? = nil,
                       burl03_hex : String? = nil,
                       control_hexes : Array(String?) = [nil, nil, nil] of String?) : Theme
        found = Theme.find?(parent_id)
        parent = found || Theme.default
        # The stored behaviour fields laid over the parent's, field by field.
        resolved = Behaviour.restore(behaviour, parent.behaviour)
        # No stored colours: the scheme IS its parent (or the default),
        # ink included.
        return Theme.derive(parent, behaviour: resolved) unless hexes
        burl01 = burl01_hex.try { |h| RGB.hex(h) } || found.try(&.burl01)
        # `burl02` in the same order, for the same reason: never BURL's by
        # fallback, so an unresolvable parent derives from its own base08.
        burl02 = burl02_hex.try { |h| RGB.hex(h) } || found.try(&.burl02)
        # `burl03` in the same order since the editor's third row (plan
        # 1857, theme item 5c): the stored one, else the parent's when the
        # parent resolves, else it derives from this scheme's own base09 --
        # never BURL's by fallback. A file from before item 5c has none
        # stored, so it reads as the parent's, as it always did.
        burl03 = burl03_hex.try { |h| RGB.hex(h) } || found.try(&.burl03)
        # The three control colors the same way since the editor's fourth
        # row (THEME-5B), and a file from before it has none, so they read
        # as the parent's.
        controls = (0...3).map { |i| control_hexes[i]?.try { |h| RGB.hex(h) } || found.try(&.stored_ink(INK_ROW + i)) }
        Theme.derive(parent, hexes.map { |h| RGB.hex(h) }, burl01, burl02, burl03, resolved,
          burl04: controls[0], burl05: controls[1], burl06: controls[2])
      end

      # How legible slot `index` is against this scheme's own page, or
      # `nil` for a slot burl draws nothing with -- and for `base00`
      # itself, whose contrast against the page is the page's contrast
      # with itself.
      #
      # **One background answers for all eleven ink roles**, which is not
      # an approximation: nothing in burl fills a rectangle behind a
      # fenced block (checked in `app_markdown.cr` rather than assumed --
      # it draws no `draw_rectangle` at all), so the four code roles sit
      # on exactly the page the prose roles do. `palette.cr` says the
      # code roles are chosen to be legible "against each other"; that
      # is about how they read as a group, and it is still `base00`
      # underneath them.
      #
      # `burl00` answers here like any other slot, which is the point of
      # it being a slot: a `@context` a reader cannot see fails
      # `#illegible_slots` rather than needing a second check that
      # somebody has to remember to write.
      #
      # A chrome fill (`CHROME_SLOTS`, base01) answers with the body text
      # on it instead: a button or a chip's fill is never drawn as text
      # on the page, so its contrast with the page says nothing about
      # whether it can be read, and the text on it does.
      def slot_contrast(index : Int32) : Float64?
        return nil if index == 0
        if chrome = CHROME_SLOTS[index]?
          return chrome.fill ? @base05.contrast(slot(index)) : slot(index).contrast(@base00)
        end
        return nil unless SLOT_ROLES[index]
        slot(index).contrast(@base00)
      end

      # Whether slot `index` is a fill, measured by the text on it.
      def self.fill_slot?(index : Int32) : Bool
        CHROME_SLOTS[index]?.try(&.fill) || false
      end

      # Every slot whose ink would be invisible on this scheme's page.
      # `theme_spec.cr` asserts it is empty for all three shipped
      # schemes -- which is the check base16-gruvbox-light would have
      # failed, and the reason it is not one of them.
      def illegible_slots : Array(Int32)
        (0...SLOT_COUNT).select { |i| (c = slot_contrast(i)) && c < LOW_CONTRAST }
      end

      # Shorthand at the two call sites that read a lot of hex at once.
      def self.hex(value : String) : RGB
        RGB.hex(value)
      end

      # --- the schemes burl ships --------------------------------------
      #
      # Three, and the ticket's ceiling was "two or three, not twenty",
      # for a reason that is not restraint for its own sake: each one is
      # a licence somebody has to establish and keep establishing. All
      # three below were checked against the scheme's **own repository**
      # -- not against its reputation, and not against a downstream port
      # that asserts a licence on the original author's behalf.

      # Burl's own colours -- ten raylib pigments and one navy -- and the
      # default (`Settings::DEFAULT_THEME`).
      #
      # **This was what burl had always looked like**, expressed in the
      # new format rather than changed by it: the mapping in
      # `palette.cr` applied to this scheme yielded exactly the eleven
      # values #163 froze, which is why all 133 goldens held.
      #
      # **One slot has moved since, on purpose: `base0D`, the heading,
      # is navy `#1d4e89` rather than `BLACK`** (Paul, 2026-09-24, note
      # 83 entry 7b). It came with h3 and below losing the bold face
      # (`App::BOLD_HEADING_MAX_LEVEL`): a regular-weight heading in
      # black against dark-grey prose is the "not showing its weight"
      # view #64 was filed about, and the colour is what keeps it a
      # heading. It is the one value here that is not a raylib constant.
      #
      # Every other value is a stock raylib colour, and the name it goes
      # by is in the comment beside it. They are transcribed rather than
      # referenced -- see this file's header for why raylib is not in
      # scope here, and what stops a transcription error from being
      # silent. Read out of
      # `lib/raylib-cr/src/raylib-cr/raylib.cr` (raylib 5.x's
      # `rcore.h` set, unchanged for a decade):
      #
      #     LIGHTGRAY 200,200,200   GRAY 130,130,130   DARKGRAY 80,80,80
      #     MAROON 190,33,55        DARKGREEN 0,117,44
      #     SKYBLUE 102,191,255     BLUE 0,121,241     DARKBLUE 0,82,172
      #     DARKPURPLE 112,31,126   BLACK 0,0,0        RAYWHITE 245,245,245
      #
      # ## The three coincidences, now visible in the data
      #
      # `base09` and `base0A` are both `MAROON`; `base0E`, `base0F` and
      # `burl00` are all `DARKBLUE`. The first two are #163's deliberate
      # coincidences -- `CODE_STRING`/`STRONG` and
      # `CODE_KEYWORD`/`MARKER` -- and this is precisely the shape they
      # were named apart for: one value in two slots, so a *scheme* can
      # move either without the other. Solarized Light below does, in
      # both pairs.
      #
      # **The third is #173's, and it arrived the same way.** `burl00`
      # is `DARKBLUE` because that is the colour burl has drawn a
      # `@context` in since `app_todotxt.cr` existed, chosen there for
      # how it read against `+project` on a task line and with no
      # reference whatever to a keyword or a list bullet. It is
      # `Theme::BURL` that carries this slot rather than deriving it
      # (`base09` is `MAROON`, which would have moved the default), and
      # carrying it is what keeps the value a coincidence instead of a
      # claim -- three slots, one pigment, each free to move alone.
      # Nothing new enters burl's ten colours here: `DARKBLUE` was
      # already two of them.
      #
      # ## The ramp burl never had
      #
      # base16 wants eight ramp slots and burl was never designed with a
      # ramp. `base02` is real (`App::HIGHLIGHT`, the selection band --
      # base16's "Selection Background" is exactly that surface, even
      # though nothing in the *text* palette reads it). The other four
      # are the nearest stock greys, repeating a neighbour where burl
      # has no distinct value rather than interpolating one nobody
      # chose: `base04` repeats `base03`'s grey and `base06` repeats
      # `base07`'s black. Nothing reads any of them today. They are here
      # because a base16 scheme has sixteen slots, and eleven slots plus
      # five holes is not a scheme -- and because #166 is going to let
      # somebody edit all seventeen.
      #
      # `base06`/`base07` run *darker* than `base05` rather than
      # lighter, which looks backwards against the slot names ("Light
      # Foreground", "Light Background") and is what every light-variant
      # base16 rendition actually does -- checked against
      # `solarized-light.yaml` (`base05 #586e75`, `base07 #002b36`) and
      # `one-light.yaml` (`base05 #383a42`, `base07 #090a0b`), not
      # assumed. In a light scheme the ramp continues toward maximum
      # contrast, which is dark.
      BURL = new(
        id: "burl",
        name: "burl",
        author: "burl",
        licence: "the same licence as burl itself",
        licence_source: "this repository",
        base00: RGB.new(245, 245, 245), # RAYWHITE   -- the page, unchanged since burl had one
        base01: RGB.new(200, 200, 200), # LIGHTGRAY  -- the chrome's rules and fills (#250)
        base02: RGB.new(102, 191, 255), # SKYBLUE    -- real: `App::HIGHLIGHT`, the selection band
        base03: RGB.new(130, 130, 130), # GRAY       -- a comment inside a fence
        base04: RGB.new(130, 130, 130), # GRAY again -- the chrome's hints and outlines (#250); repeats base03 rather than inventing a grey
        base05: RGB.new(80, 80, 80),    # DARKGRAY   -- body prose
        base06: RGB.new(0, 0, 0),       # BLACK      -- ramp filler; repeats base07
        base07: RGB.new(0, 0, 0),       # BLACK      -- the chrome's ink (#250); the dark end
        base08: RGB.new(0, 121, 241),   # BLUE       -- a link
        base09: RGB.new(190, 33, 55),   # MAROON     -- a string literal; equal to base0A by coincidence
        base0A: RGB.new(190, 33, 55),   # MAROON     -- `**strong**`; equal to base09 by coincidence
        base0B: RGB.new(0, 117, 44),    # DARKGREEN  -- `code`
        base0C: RGB.new(112, 31, 126),  # DARKPURPLE -- `*emphasis*`
        base0D: RGB.new(29, 78, 137),   # #1d4e89    -- a heading; navy since 2026-09-24, was BLACK
        base0E: RGB.new(0, 82, 172),    # DARKBLUE   -- a keyword; equal to base0F and burl00 by coincidence
        base0F: RGB.new(0, 82, 172),    # DARKBLUE   -- a list bullet; equal to base0E by coincidence
        burl00: RGB.new(0, 82, 172),    # DARKBLUE   -- a `@context`; equal to base0E/base0F by coincidence (#173)
        burl01: RGB.new(80, 80, 80),    # DARKGRAY   -- the chrome's dark ink, so BURL's borders stay put (#250)
        burl02: RGB.new(207, 97, 112),  # MAROON (190,33,55) 30% toward base00 -- the chrome's error ink; base08 is a link blue here
        burl03: RGB.new(208, 138, 26),  # #d08a1a    -- the remark ink, frames A2/A3/C1; base09 is maroon here (plan 185 S2a)
        burl04: RAYGUI_CONTROLS[0],     # #c9c9c9    -- raygui's control fill, so burl's buttons stay put (plan 1857, 5b)
        burl05: RAYGUI_CONTROLS[1],     # #838383    -- raygui's control outline
        burl06: RAYGUI_CONTROLS[2],     # #686868    -- raygui's control text
      )

      # Solarized Light, Ethan Schoonover's, in its base16 rendition.
      #
      # **Licence: MIT.** Two of them, because two pieces of work are
      # being used and they are not the same piece:
      #
      #   * the *palette* is Ethan Schoonover's, MIT, verified by
      #     reading `LICENSE` in <https://github.com/altercation/solarized>
      #     ("Copyright (c) 2011 Ethan Schoonover"), on 2026-08-23;
      #   * the *base16 rendition* -- which of Solarized's sixteen
      #     values lands in which base16 slot, which is a decision and
      #     not a transcription -- is
      #     `base16/solarized-light.yaml` in
      #     <https://github.com/tinted-theming/schemes>, MIT, verified
      #     by reading that repository's `LICENSE` ("Copyright (c) 2022
      #     Tinted Theming"), same date. Its `author:` field reads
      #     "Ethan Schoonover (modified by aramisgithub)".
      #
      # Both texts are reproduced in `THIRD-PARTY-LICENSES.md`.
      #
      # Worth knowing before picking it: Solarized tunes its accents for
      # a deliberately narrow contrast range, so `base0A` (`#b58900`,
      # which `palette.cr` maps `strong` to) sits around 3:1 against the
      # page. That is Solarized behaving as designed, not the mapping
      # misfiring -- and it is exactly the sort of thing #166 exists to
      # let somebody adjust.
      #
      # **Sixteen values and no `burl00`, deliberately.** This is
      # `base16/solarized-light.yaml` transcribed, and adding a
      # seventeenth here would be burl putting a colour in Ethan
      # Schoonover's mouth. The slot derives to `base09` (`#cb4b16`,
      # Solarized's orange), which reads clearly apart from the
      # `#dc322f` red a `+project` takes as `link` -- checked, because
      # "a scheme that wants them apart sets `burl00`" is only a fair
      # rule if the derivation is not usually broken.
      SOLARIZED_LIGHT = new(
        id: "solarized-light",
        name: "Solarized Light",
        author: "Ethan Schoonover (base16 rendition modified by aramisgithub)",
        licence: "MIT",
        licence_source: "github.com/altercation/solarized LICENSE; github.com/tinted-theming/schemes LICENSE",
        base00: hex("#fdf6e3"), base01: hex("#eee8d5"), base02: hex("#93a1a1"), base03: hex("#839496"),
        base04: hex("#657b83"), base05: hex("#586e75"), base06: hex("#073642"), base07: hex("#002b36"),
        base08: hex("#dc322f"), base09: hex("#cb4b16"), base0A: hex("#b58900"), base0B: hex("#859900"),
        base0C: hex("#2aa198"), base0D: hex("#268bd2"), base0E: hex("#6c71c4"), base0F: hex("#d33682"),
      )

      # One Light -- Atom's light syntax theme, in its base16 rendition.
      #
      # **Licence: MIT**, and again along a chain of two, plus the
      # original:
      #
      #   * the colours derive from Atom's One Light syntax theme, MIT,
      #     verified by reading `LICENSE.md` in
      #     <https://github.com/atom/one-light-syntax> ("Copyright (c)
      #     2016 GitHub Inc."), on 2026-08-23;
      #   * the base16 rendition is `base16/one-light.yaml` in
      #     <https://github.com/tinted-theming/schemes>, MIT (same
      #     `LICENSE` as above), `author:` "Daniel Pfeifer
      #     (http://github.com/purpleKarrot)".
      #
      # Chosen over Gruvbox Light -- the third scheme the ticket
      # suggested -- on two grounds checked rather than assumed.
      # `morhetz/gruvbox` carries **no `LICENSE` file at all**; its
      # licence is a `"license": "MIT"` field in `package.json` and
      # nothing else, which is establishable but thinner than a licence
      # text, and the ticket's bar is that a scheme whose licence cannot
      # be established does not ship. And base16-gruvbox-light's
      # `base03` is `#bdae93` on a `#fbf1c7` page -- 1.9:1, which
      # `palette.cr` maps to code comments and which would ship a
      # scheme whose comments are very nearly invisible. One Light's
      # `base03` is `#a0a1a7` on `#fafafa`, 2.5:1, and every one of its
      # accents is dark enough to read as prose.
      #
      # Sixteen values and no `burl00`, for the reason `SOLARIZED_LIGHT`
      # gives. It derives to `base09` (`#d75f00`), against `#ca1243` for
      # `link` -- orange and crimson, told apart at 14px.
      ONE_LIGHT = new(
        id: "one-light",
        name: "One Light",
        author: "Daniel Pfeifer, after Atom One Light (GitHub Inc.)",
        licence: "MIT",
        licence_source: "github.com/atom/one-light-syntax LICENSE.md; github.com/tinted-theming/schemes LICENSE",
        base00: hex("#fafafa"), base01: hex("#f0f0f1"), base02: hex("#e5e5e6"), base03: hex("#a0a1a7"),
        base04: hex("#696c77"), base05: hex("#383a42"), base06: hex("#202227"), base07: hex("#090a0b"),
        base08: hex("#ca1243"), base09: hex("#d75f00"), base0A: hex("#c18401"), base0B: hex("#50a14f"),
        base0C: hex("#0184bc"), base0D: hex("#4078f2"), base0E: hex("#a626a4"), base0F: hex("#986801"),
      )

      # Every scheme burl ships, in the order the settings dropdown
      # lists them -- the default first, then alphabetically by name.
      #
      # `Settings::THEME_OPTIONS` and `THEME_LABELS` are written out
      # literally rather than derived from this, which follows
      # `WRAP_AT_OPTIONS`/`WRAP_AT_LABELS` whole (`settings.cr` stays
      # free of raylib, so it cannot see this file) -- and `theme_spec.cr`
      # asserts the two agree with this list in length, order and text,
      # which is the same guard the wrap pair already has.
      ALL = [BURL, SOLARIZED_LIGHT, ONE_LIGHT]

      # The scheme `id` names, or `nil`. Unknown ids are the caller's to
      # handle: `settings.json` is a file a person can edit and a typo
      # there should cost the setting, not the app -- the same tolerance
      # `Settings#wrap_columns` extends to an unparseable `wrap_at`.
      def self.find?(id : String) : Theme?
        ALL.find { |t| t.id == id }
      end

      def self.default : Theme
        BURL
      end
    end
  end
end

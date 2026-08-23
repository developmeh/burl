module Burl
  module UI
    # A base16 colour scheme: sixteen colours, a name, and the licence
    # that lets burl ship them (ticket #164).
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
    # Burl draws eleven kinds of ink and `body_tokens.cr` emits four
    # code token kinds. Editor themes in the TextMate lineage (VSCode,
    # Sublime, Pygments) define scopes burl cannot render at all --
    # `entity.name.function` against `entity.name.type`, `variable`
    # against `variable.parameter` -- so porting one means inventing an
    # answer for every scope burl has no opinion about, which is a guess
    # dressed as a mapping. base16 asks for sixteen colours with stated
    # jobs; hundreds of schemes share that one structure; and the
    # mapping burl has to write is eleven decisions, each of which can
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
    # burl has exactly eight roles that are neither the page, the body
    # text, nor the comment grey -- so the accents and burl's ink are the
    # same count, and the mapping over them is a bijection with no slot
    # spare and none doubled up.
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
    # ## There is no italic atlas, so a scheme is colour and nothing else
    #
    # `Fonts.load` bakes regular and bold over ~95 ASCII glyphs and
    # raylib does no synthetic slanting. base16 describes `base0E` as
    # "Keywords, Storage, Selector, Markup Italic, Diff Changed" and
    # several schemes are authored expecting comments or emphasis to be
    # *slanted* as well as coloured. Burl takes the colour and drops the
    # slant, silently, because there is no atlas to switch to. That is
    # why `Palette.emphasis` is a colour at all (#163), and it is the
    # one thing a scheme can ask for here that it will not get.
    #
    # ## No raylib in this file, deliberately
    #
    # A `Theme` is three bytes sixteen times over plus some strings. It
    # holds `Theme::RGB`, not `Raylib::Color`, and `palette.cr` is where
    # the two meet -- once per theme change rather than once per glyph,
    # since `Palette.current=` converts all eleven roles up front.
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

        # WCAG relative luminance, 0..1. Used for "is this scheme
        # light?" and for the contrast ratios `theme.cr` and
        # `palette.cr` quote at each other, so that both are computed
        # rather than eyeballed.
        def luminance : Float64
          channel = ->(v : UInt8) do
            s = v.to_f / 255.0
            s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4
          end
          0.2126 * channel.call(@r) + 0.7152 * channel.call(@g) + 0.0722 * channel.call(@b)
        end

        # WCAG contrast ratio against another colour, 1..21.
        def contrast(other : RGB) : Float64
          a, b = luminance, other.luminance
          a, b = b, a if b > a
          (a + 0.05) / (b + 0.05)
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

      def initialize(@id, @name, @author, @licence, @licence_source,
                     @base00, @base01, @base02, @base03,
                     @base04, @base05, @base06, @base07,
                     @base08, @base09, @base0A, @base0B,
                     @base0C, @base0D, @base0E, @base0F)
      end

      # A scheme's sixteen in slot order. The one enumeration API on
      # this type, and it exists for #166 (an editor has to walk the
      # slots) and for the spec that asserts every shipped scheme is
      # light. Deliberately *not* a name-to-colour map: a slot's meaning
      # is the mapping in `palette.cr`, and a `Hash(String, Color)` here
      # would invite a second, silent copy of it.
      def slots : Array(RGB)
        [@base00, @base01, @base02, @base03, @base04, @base05, @base06, @base07,
         @base08, @base09, @base0A, @base0B, @base0C, @base0D, @base0E, @base0F]
      end

      # The eight accents, `base08`-`base0F`. Named because that is the
      # half `palette.cr` maps burl's eight inks onto as a bijection,
      # and `theme_spec.cr` asserts the bijection over exactly this
      # slice.
      def accents : Array(RGB)
        slots[8, 8]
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

      # Burl's own ten colours, and the default (`Settings::DEFAULT_THEME`).
      #
      # **This is what burl has always looked like**, expressed in the
      # new format rather than changed by it: the mapping in
      # `palette.cr` applied to this scheme yields exactly the eleven
      # values #163 froze, which is why all 133 goldens hold.
      #
      # Every value is a stock raylib colour, and the name it goes by is
      # in the comment beside it. They are transcribed rather than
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
      # ## The two coincidences, now visible in the data
      #
      # `base09` and `base0A` are both `MAROON`; `base0E` and `base0F`
      # are both `DARKBLUE`. Those are #163's two deliberate
      # coincidences -- `CODE_STRING`/`STRONG` and
      # `CODE_KEYWORD`/`MARKER` -- and this is precisely the shape they
      # were named apart for: one value in two slots, so a *scheme* can
      # move either without the other. Solarized Light below does, in
      # both pairs.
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
      # somebody edit all sixteen.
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
        base01: RGB.new(200, 200, 200), # LIGHTGRAY  -- ramp filler; nothing reads it
        base02: RGB.new(102, 191, 255), # SKYBLUE    -- real: `App::HIGHLIGHT`, the selection band
        base03: RGB.new(130, 130, 130), # GRAY       -- a comment inside a fence
        base04: RGB.new(130, 130, 130), # GRAY again -- ramp filler; repeats base03 rather than inventing a grey
        base05: RGB.new(80, 80, 80),    # DARKGRAY   -- body prose
        base06: RGB.new(0, 0, 0),       # BLACK      -- ramp filler; repeats base07
        base07: RGB.new(0, 0, 0),       # BLACK      -- ramp filler; the dark end
        base08: RGB.new(0, 121, 241),   # BLUE       -- a link
        base09: RGB.new(190, 33, 55),   # MAROON     -- a string literal; equal to base0A by coincidence
        base0A: RGB.new(190, 33, 55),   # MAROON     -- `**strong**`; equal to base09 by coincidence
        base0B: RGB.new(0, 117, 44),    # DARKGREEN  -- `code`
        base0C: RGB.new(112, 31, 126),  # DARKPURPLE -- `*emphasis*`
        base0D: RGB.new(0, 0, 0),       # BLACK      -- a heading
        base0E: RGB.new(0, 82, 172),    # DARKBLUE   -- a keyword; equal to base0F by coincidence
        base0F: RGB.new(0, 82, 172),    # DARKBLUE   -- a list bullet; equal to base0E by coincidence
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

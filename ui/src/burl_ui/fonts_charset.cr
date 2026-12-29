module Burl
  module UI
    # Reopened here, raylib-free, so the charset is data the spec build
    # can reach. `fonts.cr` requires raylib-cr on its first line —
    # necessarily, everything else in it wants a GL context — but
    # `checks.burl-ui-spec` deliberately vendors no raylib, so the one
    # constant a spec can meaningfully assert about was trapped behind a
    # require it can never compile (#272). Same separability rule
    # `markdown.cr` states for itself: the moment something in this file
    # wants a font metric or a texture, it belongs back in `fonts.cr`.
    module Fonts
      # The charset the atlas bakes, ordered, and handed to `LoadFontEx`
      # explicitly. A null codepoint list makes raylib rasterise its
      # default 95 ASCII glyphs and nothing else -- every em dash, curly
      # quote or real bullet a note contained then drew as the fallback
      # glyph (the standing fact in HANDOFF.md, confirmed by rendering
      # one; a codepoint missing from the atlas draws as `?`, measured by
      # plan note 255's probe). The list is the app's statement of what
      # body text may contain, so it lives here and not at a call site:
      # `#load` and `#load_bold` must bake the same atlas or a bold heading
      # would silently draw `?` for a character the regular face drew.
      #
      # Three parts, in one order: ASCII printable (32..126); all of
      # Latin-1 Supplement and Latin Extended-A (U+00A0..U+017F), so a
      # note in French, Spanish, German, Polish or Czech draws its
      # accented letters rather than `?` (plan note 255, slice 1; all four
      # DejaVu faces cover U+00A0..U+02E9, by `fc-query` on the flake's
      # own `dejavu_fonts`); then the General Punctuation characters a
      # markdown note in English actually meets — curly quotes and apostrophe, en/em
      # dashes, the ellipsis, bullets and daggers, the degree and
      # plus-minus signs, and the arrows draw sites keep being tempted
      # by. Emoji is *deliberately absent*: DejaVu covers almost none of
      # it, so an emoji codepoint in the list would still draw
      # as `?`, and the MCP server's instructions ask assistants for plain
      # ASCII instead (see `backend/src/burl/mcp/protocol.cr`).
      #
      # Sorted ascending rather than grouped, which keeps the atlas'
      # glyph array ordered and `GetGlyphIndex`'s scan predictable; the
      # draw path validates `glyphs[i].value == codepoint` either way
      # (`ui/bench/draw_text_bench.cr`'s `glyph_index`).
      CODEPOINTS = begin
        cps = (32..126).to_a
        cps.concat((0xA0..0x17F).to_a)
        # U+03A3 GREEK CAPITAL LETTER SIGMA -- the muted Σ under each column
        # of a table, which a click turns into a count or a sum (plan 1009,
        # TABLE-TOTALS, frames totals-control and totals-count-and-sum on
        # review 1459, approved 2026-11-18). Both DejaVu faces cover it:
        # `fc-query` on the flake's `dejavu_fonts` reports `3a3-525`.
        cps << 0x03A3
        cps.concat([0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D,
                    0x2020, 0x2021, 0x2022, 0x2026, 0x2030,
                    0x2032, 0x2033, 0x2039, 0x203A,
                    0x20AC,
                    0x2190, 0x2191, 0x2192, 0x2193,
                    0x2194, 0x2195,
                    0x21D0, 0x21D1, 0x21D2, 0x21D3,
                    0x21D4, 0x21D5,
                    0x2212, 0x221E,
                    # U+22EF MIDLINE HORIZONTAL ELLIPSIS -- a fence card's
                    # `⋯ 7 more lines` row (plan note 188, frame Q6b-2,
                    # approved). DejaVuSans covers it: `fc-query` on the
                    # flake's `dejavu_fonts` reports the range `2190-2311`.
                    0x22EF,
                    0x270E,
                    # U+FFFC OBJECT REPLACEMENT CHARACTER -- the anchor a richtext
                    # image occupies (#91). Unicode's own "an object is here",
                    # and chosen because it is the one thing in this list a person
                    # CANNOT type: a marker somebody can retype invites them to,
                    # after an accidental delete, and retyping it produces no image
                    # because nothing parses the body for image syntax. DejaVuSans
                    # covers it -- `fc-query` reports the range `fff9-fffd` on the
                    # exact font this flake references -- so it draws rather than
                    # drawing the `?` this comment warns about above.
                    0xFFFC])
        cps.sort!
        cps.uniq!
        cps
      end

      # Glyphs DejaVu does not have, taken from another font file and
      # packed into the same atlas as `CODEPOINTS` (plan note 255, slice
      # 2): the two burl's decorations need, `¯\_(ツ)_/¯` for an unknown
      # state and `ಠ_ಠ` for an error. Paul, 2026-09-26: *"Start 1-2, JP
      # first"* and *"No emoji"*. Each entry is a file in the
      # `burl-fonts` store path (`BURL_UI_FALLBACK_FONT_DIR`) and the
      # codepoints taken from it; `fc-query` on the flake's own
      # `ipaexfont` and `noto-fonts` confirms each file has its
      # codepoint.
      #
      # A static list, not the on-demand bake of the plan's slice 3,
      # which is not approved: a character outside `CODEPOINTS` and this
      # list still draws as `?`. The same glyphs go into all four faces,
      # so a fallback glyph in a bold or slanted run draws upright and
      # regular rather than as `?` -- these files have one weight.
      FALLBACKS = [
        {"ipaexg.ttf", [0x30C4]},          # ツ KATAKANA LETTER TU (IPAex Gothic)
        {"NotoSansKannada.ttf", [0x0CA0]}, # ಠ KANNADA LETTER TTHA
      ]

      # Every codepoint the atlas holds.
      DRAWN = (CODEPOINTS + FALLBACKS.flat_map(&.[1])).to_set

      # Whether the window has a glyph for `char`; without one it draws `?`.
      def self.draws?(char : Char) : Bool
        DRAWN.includes?(char.ord)
      end
    end
  end
end

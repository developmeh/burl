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
      # default 95 ASCII glyphs and nothing else — every em dash, curly
      # quote or real bullet a note contained then drew as tofu (the
      # standing fact in HANDOFF.md, confirmed by rendering one). The
      # list is the app's statement of what body text may contain, so it
      # lives here and not at a call site: `#load` and `#load_bold` must
      # bake the same atlas or a bold heading would silently tofu a
      # character the regular face drew.
      #
      # Two ranges, in one order: ASCII printable (32..126), then the
      # Latin-1 / General Punctuation characters a markdown note in
      # English actually meets — curly quotes and apostrophe, en/em
      # dashes, the ellipsis, bullets and daggers, the degree and
      # plus-minus signs, and the arrows draw sites keep being tempted
      # by. Emoji is *deliberately absent*: DejaVu covers almost none of
      # it, so an emoji codepoint in the list would bake another tofu
      # box, and the MCP server's instructions ask assistants for plain
      # ASCII instead (see `backend/src/burl/mcp/protocol.cr`).
      #
      # Sorted ascending rather than grouped, which keeps the atlas'
      # glyph array ordered and `GetGlyphIndex`'s scan predictable; the
      # draw path validates `glyphs[i].value == codepoint` either way
      # (`ui/bench/draw_text_bench.cr`'s `glyph_index`).
      CODEPOINTS = begin
        cps = (32..126).to_a
        cps.concat([0xA0, 0xA9, 0xAE, 0xB0, 0xB1, 0xB7,
                    0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D,
                    0x2020, 0x2021, 0x2022, 0x2026, 0x2030,
                    0x2032, 0x2033, 0x2039, 0x203A,
                    0x20AC,
                    0x2190, 0x2191, 0x2192, 0x2193,
                    0x2194, 0x2195,
                    0x21D0, 0x21D1, 0x21D2, 0x21D3,
                    0x21D4, 0x21D5,
                    0x2212, 0x221E,
                    # U+FFFC OBJECT REPLACEMENT CHARACTER -- the anchor a richtext
                    # image occupies (#91). Unicode's own "an object is here",
                    # and chosen because it is the one thing in this list a person
                    # CANNOT type: a marker somebody can retype invites them to,
                    # after an accidental delete, and retyping it produces no image
                    # because nothing parses the body for image syntax. DejaVuSans
                    # covers it -- `fc-query` reports the range `fff9-fffd` on the
                    # exact font this flake references -- so it draws rather than
                    # baking the tofu box this comment warns about above.
                    0xFFFC])
        cps.sort!
        cps
      end
    end
  end
end

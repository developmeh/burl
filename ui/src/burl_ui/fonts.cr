require "raylib-cr"
require "raylib-cr/raygui"
require "./settings"
require "./fonts_charset"
require "./fonts_face"

module Burl
  module UI
    # The one real font the whole UI draws with.
    #
    # Everything used to go through `Raylib.draw_text`/`measure_text`,
    # which means raylib's *built-in* font: a 10px bitmap atlas baked
    # into the library, never meant to look good and impossible to
    # antialias (scaling it just makes bigger blocks). This loads a real
    # TrueType face instead, once, and every draw/measure call site in
    # `app.cr`/`app_draw.cr` now goes through `App#draw_text`/
    # `#measure_text` against it.
    module Fonts
      # Loaded once at this size and *scaled down* per draw, rather than
      # reloaded whenever the settings panel changes the font size:
      # raylib rasterises a TTF into a bitmap atlas once, at load time,
      # and every later draw just samples that texture.
      #
      # Exactly the top of the settings range, not a big round number
      # comfortably above it. That is the opposite of the obvious guess,
      # and it was settled by looking at real 3x-zoomed screenshots of
      # the running app at each end of the range, not by reasoning:
      #
      #   - at 48 (tried first), size 10 was visibly mangled -- 'E' lost
      #     its middle bar, 'A' rendered as a lambda, the counters of
      #     'e'/'o' filled in. A GPU bilinear tap reads a 2x2 texel
      #     neighbourhood, which is the right filter for a 2x reduction
      #     and badly undersampled at the 4.8x this needs; raylib
      #     generates no mipmaps for a font atlas, so nothing else was
      #     covering that gap.
      #   - at 48 *plus* `GenTextureMipmaps` and trilinear (also tried,
      #     also looked at) size 10 came back cleanly, but size 20 was
      #     softer than it is below, and mipmapping a tightly packed
      #     glyph atlas invites neighbour bleed at the higher levels.
      #   - here, `MAX_FONT_SIZE` is drawn texel-for-pixel with no
      #     resampling at all, and `MIN_FONT_SIZE` (half of it) is an
      #     exact 2x reduction, which is precisely the case a bilinear
      #     tap computes correctly. Both ends came out crisp.
      #
      # Derived from `Settings::MAX_FONT_SIZE` rather than hardcoded to
      # its current 20 specifically so this stays true if the range is
      # ever widened: raising the maximum raises the atlas with it,
      # instead of silently starting to magnify a too-small atlas.
      BASE_FONT_SIZE = Settings::MAX_FONT_SIZE

      # Extra tracking between glyphs, in pixels, for `DrawTextEx`/
      # `MeasureTextEx`. Zero on purpose, and it is *not* a stylistic
      # preference:
      #
      #   - a real TTF already carries per-glyph advance widths with
      #     sidebearings built in, so added tracking is a designer's
      #     spacing being second-guessed by an arbitrary constant;
      #   - `DrawTextEx` advances by `advance + spacing` per glyph while
      #     `MeasureTextEx` returns `sum(advance) + (n-1)*spacing`, so
      #     any non-zero value makes "where the caret is drawn" and
      #     "where the text measures to" disagree by exactly one
      #     `spacing`. That is a smaller version of the very bug this
      #     codebase already had to find by hand once (the body cursor
      #     drifting off the glyphs), and there is no reason to
      #     reintroduce a scaled-down copy of it.
      TEXT_SPACING = 0.0_f32

      # The nix-built default, baked into the binary at *compile* time.
      #
      # `{{ env("...") }}` is a Crystal macro: it reads the environment
      # of the `crystal build` process and substitutes the value as a
      # string literal into the compiled program. Nothing reads this
      # variable when the app runs. This is the first use of the macro
      # in this codebase, hence the long note.
      #
      # Compile time rather than runtime *for the default* because the
      # font is a build input, exactly like `raygui-lib` or nixpkgs'
      # `cmark-gfm` archives: `ui/flake-module.nix` exports
      # `BURL_UI_FONT_PATH=${pkgs.dejavu_fonts}/...` before `crystal
      # build`, the literal lands in the binary, and nix's own reference
      # scanner then finds that store path *in the executable* and
      # registers dejavu_fonts as a runtime dependency of the closure —
      # so the font cannot be garbage-collected out from under an
      # installed `burl-ui`. A runtime-only lookup would give up all of
      # that and make the packaged binary depend on whoever's shell
      # happened to launch it.
      #
      # `|| ""` because an *unset* variable makes `env()` expand to
      # `nil`, which is not a `String` and would not compile below. A
      # bare `crystal build`/`crystal run` outside nix therefore gets an
      # empty string here and falls back to raylib's default font rather
      # than failing to build.
      COMPILED_IN_PATH = {{ env("BURL_UI_FONT_PATH") || "" }}

      # Runtime override first, compile-time default second, nothing
      # third. `BURL_UI_FONT_PATH` in the environment is a real override
      # for a real user (or the render harness, or anyone checking how
      # a different face looks) — the same testability pattern
      # `BURL_UI_SETTINGS`/`SCREENSHOT`/`MANIFEST`/`SCRIPT` already use,
      # which is why it deliberately shares the variable name with the
      # build-time one instead of inventing a second.
      def self.default_path : String?
        ENV["BURL_UI_FONT_PATH"]?.presence || COMPILED_IN_PATH.presence
      end

      # `CODEPOINTS` — the charset the atlas bakes — lives in
      # `fonts_charset.cr`, required above, so the spec build can assert
      # over it without this file's raylib require (#272). Everything
      # about *why* the list holds what it holds is documented there.

      # The bold face, on exactly the pattern above (ticket #64).
      BOLD_COMPILED_IN_PATH = {{ env("BURL_UI_FONT_BOLD_PATH") || "" }}

      def self.bold_default_path : String?
        ENV["BURL_UI_FONT_BOLD_PATH"]?.presence || BOLD_COMPILED_IN_PATH.presence
      end

      # A second atlas, at the same size, for text that is actually
      # bold rather than merely a different colour (ticket #64).
      #
      # **A second face, not a bigger atlas.** #64 listed "rasterise
      # above `MAX_FONT_SIZE`" as the fix; it is not, and the reason is
      # already written 60 lines above: `BASE_FONT_SIZE == MAX_FONT_SIZE`
      # was settled by looking at 3x-zoomed screenshots, and a 40px atlas
      # would put `MIN_FONT_SIZE` back on the wrong side of the 2x
      # reduction that constant exists to hold. A heading also cannot
      # grow past `ROW_HEIGHT` without overlapping the row below it. So
      # size was never going to carry the signal, and weight is what the
      # bug report asked for by name.
      #
      # Returns nil rather than falling back to the regular face itself,
      # because it has no way to reach the loaded one -- `ui.cr` owns
      # that pairing, and the fallback it applies (bold *is* the regular
      # face) is what makes a build with no bold path merely look like
      # burl did before rather than fail.
      #
      # Deliberately does not call `#use`: raygui gets the regular face
      # and keeps it. Nothing raygui draws is bold, and handing it this
      # one would silently embolden the rename field.
      def self.load_bold(path : String? = bold_default_path) : Raylib::Font?
        load_face(path)
      end

      # The oblique pair (ticket #96), on exactly the pattern above.
      #
      # `*emphasis*` was `Palette.emphasis` and nothing else until now,
      # for the reason this file used to state as a fact about the
      # world: there was no oblique atlas, and raylib offers no
      # synthetic slanting -- `Fonts` loads faces, it does not transform
      # them. The second half is still true. The first stopped being
      # true here.
      #
      # `DejaVuSans-Oblique.ttf` and `DejaVuSans-BoldOblique.ttf` are in
      # the **same** `pkgs.dejavu_fonts` store path the regular and bold
      # faces already come from, verified against the path the flake
      # actually pins rather than against whatever `nixpkgs` the
      # registry resolves to -- those are different store paths on this
      # machine, same version. So the closure does not grow.
      OBLIQUE_COMPILED_IN_PATH = {{ env("BURL_UI_FONT_OBLIQUE_PATH") || "" }}

      def self.oblique_default_path : String?
        ENV["BURL_UI_FONT_OBLIQUE_PATH"]?.presence || OBLIQUE_COMPILED_IN_PATH.presence
      end

      BOLD_OBLIQUE_COMPILED_IN_PATH = {{ env("BURL_UI_FONT_BOLD_OBLIQUE_PATH") || "" }}

      def self.bold_oblique_default_path : String?
        ENV["BURL_UI_FONT_BOLD_OBLIQUE_PATH"]?.presence ||
          BOLD_OBLIQUE_COMPILED_IN_PATH.presence
      end

      def self.load_oblique(path : String? = oblique_default_path) : Raylib::Font?
        load_face(path)
      end

      def self.load_bold_oblique(path : String? = bold_oblique_default_path) : Raylib::Font?
        load_face(path)
      end

      # One body for all three, extracted when the second and third
      # arrived rather than copied a third time. The regular face keeps
      # its own `#load`, because that one also calls `#use` to hand
      # raygui its font and this one deliberately must not: nothing
      # raygui draws is styled, and handing it any of these would
      # silently embolden or slant the rename field.
      #
      # Returns nil rather than falling back to the regular face itself,
      # because it has no way to reach the loaded one -- `ui.cr` owns
      # that pairing, and the fallback it applies is what makes a build
      # missing a face merely look like burl did before rather than fail.
      private def self.load_face(path : String?) : Raylib::Font?
        return nil unless path && File.exists?(path)
        font = Raylib.load_font_ex(path, BASE_FONT_SIZE, CODEPOINTS.to_unsafe, CODEPOINTS.size)
        # Same `LoadFontEx`-returns-the-default-silently check `#load`
        # documents at length; see there.
        return nil unless font.base_size == BASE_FONT_SIZE
        Raylib.set_texture_filter(font.texture, Raylib::TextureFilter::Bilinear.value)
        font
      end

      # Degrade, don't crash. A missing or unreadable font file leaves
      # the app looking like it did before this change instead of
      # refusing to start — the same stance `Settings.load` already
      # takes for a missing or corrupt preferences file, and for the
      # same reason: neither of these is document data, so neither is
      # worth losing the session over.
      #
      # Requires a live GL context (the atlas becomes a texture), so
      # `ui.cr` calls this only after `Raylib.window_ready?` passes.
      def self.load(path : String? = default_path) : Raylib::Font
        return use(Raylib.get_font_default) unless path && File.exists?(path)

        font = Raylib.load_font_ex(path, BASE_FONT_SIZE, CODEPOINTS.to_unsafe, CODEPOINTS.size)
        # raylib's own failure mode for `LoadFontEx` is to silently
        # return `GetFontDefault()` (e.g. the file exists but isn't a
        # font it can parse), reporting nothing to the caller. It sets
        # `baseSize` to whatever was asked for on success and the
        # built-in font's own 10 otherwise, so that is what actually
        # distinguishes the two — checking a null pointer or a zero
        # glyph count would not. Worth detecting rather than shrugging
        # at: bilinear-filtering the built-in bitmap font's atlas would
        # make it blurry as well as blocky.
        return use(Raylib.get_font_default) unless font.base_size == BASE_FONT_SIZE

        # Without this the atlas is sampled nearest-neighbour, and every
        # size below BASE_FONT_SIZE comes out with ragged, aliased stems
        # — visibly worse than the bitmap font this is replacing. This
        # filter is what does the antialiasing on the way down; see
        # BASE_FONT_SIZE above for why the reduction it has to cope with
        # is deliberately kept to 2x or less.
        Raylib.set_texture_filter(font.texture, Raylib::TextureFilter::Bilinear.value)
        use(font)
      end

      # raygui keeps its *own* global font (`guiFont`) and does not
      # consult raylib's, so every `Raygui.*` control — here, the
      # Rename-mode `Raygui.text_box` — would keep drawing in the
      # built-in bitmap font unless told separately. Note `GuiSetFont`
      # ignores a font whose texture id is 0, so the pre-window default
      # is a harmless no-op rather than a corrupt global.
      #
      # It deliberately does *not* touch raygui's `TextSize` style
      # (raygui 4.0's `GuiSetFont` leaves it at the default 10, checked
      # in the header rather than assumed) — `app_draw.cr` sets that per
      # draw from `@settings.font_size`, since the user can change that
      # between any two frames and this runs once.
      private def self.use(font : Raylib::Font) : Raylib::Font
        Raygui.set_font(font)
        font
      end

      # A memo in front of `MeasureTextEx`, and the only thing in this
      # codebase allowed to call it.
      #
      # raylib measures a string by looking every codepoint up with
      # `GetGlyphIndex`, which is a **linear scan** over `font.glyphCount`
      # comparing codepoints — no lookup table, upstream. Our atlas is 95
      # glyphs ordered from codepoint 32, so a lowercase Latin letter sits
      # around index 65 and costs ~65 comparisons; a profile of the idle
      # app put `GetGlyphIndex` at 15.3% of all cycles and `MeasureTextEx`
      # at another 4.5%, on both a six-note demo file and a 60 KB note.
      # None of that is layout the app did not already know: the same
      # strings, at the same size, in the same font, are re-measured every
      # frame for as long as somebody leaves the window open, and
      # `#draw_structured` measures some spans *twice* in a single frame
      # (once to place them, once for the link's hit rectangle).
      #
      # What this must not do is change any *answer*. The value cached is
      # the exact `Int32` the uncached expression produced, from the same
      # `(font, size, spacing)` triple `App#draw_text` draws with — a
      # measured width that disagreed with the drawn glyphs by even one
      # pixel is the shape of bug that once put burl's body caret off its
      # characters, and the 77 committed golden renders are what actually
      # holds that line.
      class MeasureCache
        # The one thing a keyed memo cannot express: the font itself is
        # part of the key and is not hashable. Rather than ask every
        # caller to remember to invalidate — the "one call site nobody
        # remembered" bug this repo keeps finding by hand — the identity
        # of the font handed in is re-checked on every lookup and a
        # different one empties the cache. Three integer comparisons
        # against a call that scans the whole string.
        #
        # `texture.id` alone would not do it: raylib recycles GL texture
        # names, so a font unloaded and another loaded can land on the
        # same id. `base_size` and `glyph_count` are the two other fields
        # that change what a measurement means.
        record FontToken, texture_id : UInt32, base_size : Int32, glyph_count : Int32

        # Above any plausible steady-state working set (a frame measures
        # the visible tree rows, the visible body lines, and one entry per
        # *distinct word* in the wrapped document — vocabulary, not
        # length), and small enough that the worst case is a few hundred
        # KB of retained keys.
        MAX_ENTRIES = 16_384

        getter hits : Int64 = 0_i64
        getter misses : Int64 = 0_i64

        def initialize
          @widths = Hash({String, Int32}, Int32).new
          @token = nil.as(FontToken?)
        end

        def measure(font : Raylib::Font, text : String, size : Int32) : Int32
          token = FontToken.new(font.texture.id, font.base_size, font.glyph_count)
          if @token != token
            @token = token
            @widths.clear
          end

          key = {text, size}
          if cached = @widths[key]?
            @hits += 1
            return cached
          end
          @misses += 1

          width = Raylib.measure_text_ex(font, text, size.to_f32, TEXT_SPACING).x.round.to_i
          # Dropped wholesale rather than evicted one at a time: there is
          # no recency information here worth the bookkeeping, the bound
          # is only there to stop unbounded growth across a long editing
          # session, and the frame that pays for a refill pays exactly
          # what *every* frame cost before this cache existed.
          @widths.clear if @widths.size >= MAX_ENTRIES
          @widths[key] = width
          width
        end
      end

      # Where `DrawTextEx`'s pen ends up after drawing `text` -- the
      # exact `Float32` x offset raylib itself would have accumulated,
      # replicated operation for operation.
      #
      # **This exists because `MeasureTextEx` is the wrong number, and
      # `App#measure_text` is the wrong number twice over.** Anybody
      # looking at this and reaching for "simplify: just measure the
      # prefix" is about to reintroduce a sub-pixel bug the render
      # goldens will catch and nothing else will, so here is the whole
      # argument in one place:
      #
      #   1. `BASE_FONT_SIZE == Settings::MAX_FONT_SIZE == 20` and the
      #      default `font_size` is 18, so `scaleFactor` is 0.9 and
      #      **every glyph advance is fractional**. A prefix's width is
      #      not an integer at any size but the maximum.
      #   2. `App#measure_text` rounds to `Int32` (it must -- see
      #      `MeasureCache`, whose whole contract is that the cached
      #      value is the exact integer the caller would have computed).
      #      Placing the title at `TEXT_X + measure_text(prefix)` is
      #      therefore off by up to **half a pixel**, and the golden
      #      harness runs at `MAX_DIFF_PIXELS=0`.
      #   3. Even unrounded it is the wrong float. `DrawTextEx`
      #      accumulates `advanceX*scaleFactor + spacing` **per glyph**,
      #      in float32, left to right. `MeasureTextEx` sums the
      #      *unscaled* advances, scales the total once, and then adds
      #      `spacing*(n-1)`. Different expression, different rounding,
      #      and a different number of `spacing` terms. See
      #      raylib's `src/rtext.c` -- `DrawTextEx` at the top of the
      #      file's text section, `MeasureTextEx` a few functions below
      #      it. `TEXT_SPACING` being 0 removes the second discrepancy
      #      and not the first.
      #
      # So: replicate the pen, do not measure it. Splitting a row into
      # `[marker][title]` and drawing the second piece at
      # `x + pen_advance(prefix)` puts the marker's glyphs at
      # bit-identical positions (same adds, same order, from the same
      # zero) and the title's within one ULP of where the single
      # `DrawTextEx` put them -- float addition re-associated, which is
      # unavoidable in *any* split and is ~7.6e-6 px at these
      # magnitudes.
      #
      # Returns the x offset only. A `'\n'` resets it to zero exactly as
      # raylib does; the y offset raylib also tracks is not modelled,
      # because nothing in this codebase draws a multi-line string
      # through one `DrawTextEx` call.
      #
      # Iterates Crystal `Char`s where raylib iterates `GetCodepointNext`
      # results. Identical for well-formed UTF-8, which a Crystal
      # `String` is; the two disagree only on how they spell an invalid
      # byte (U+FFFD here, `'?'` there), and both spellings land on
      # whatever `GetGlyphIndex` falls back to.
      def self.pen_advance(font : Raylib::Font, text : String, size : Int32) : Float32
        return 0.0_f32 if text.empty?
        # raylib's own first line: a font with no texture is silently
        # swapped for the built-in one, whose advances are different.
        # Drawing and pen-walking have to agree about which font that
        # was, so the swap is replicated rather than assumed away.
        font = Raylib.get_font_default if font.texture.id == 0

        scale_factor = size.to_f32 / font.base_size.to_f32
        offset_x = 0.0_f32
        text.each_char do |ch|
          codepoint = ch.ord
          if codepoint == 0x0A # '\n'
            offset_x = 0.0_f32
            next
          end
          # Always a valid index: raylib returns the '?' glyph's index
          # for anything the atlas does not carry, so `glyphs`/`recs`
          # are never indexed out of range here.
          index = Raylib.get_glyph_index(font, codepoint)
          advance = font.glyphs[index].advance_x
          # The zero-advance fallback is not hypothetical padding: a
          # glyph rasterised from an image font carries no advance at
          # all and raylib falls back to its atlas rectangle's width.
          # Dropping this branch would silently collapse such a glyph to
          # zero width here while raylib still advanced past it.
          offset_x += if advance == 0
                        font.recs[index].width * scale_factor + TEXT_SPACING
                      else
                        advance.to_f32 * scale_factor + TEXT_SPACING
                      end
        end
        offset_x
      end

      # The memo in front of `pen_advance`, on exactly the pattern
      # `MeasureCache` establishes -- and deliberately a **separate hash
      # holding `Float32`**, not a second life for that one.
      #
      # `MeasureCache#measure` must keep caching the final `Int32`: its
      # comment argues, correctly, that caching the float and rounding on
      # read would be a second place for the drawn caret and the measured
      # width to drift apart. That reasoning is untouched by this class
      # existing. These are two different quantities -- "how wide does
      # this string measure" and "where does the pen stand after it" --
      # and they are cached separately because they *are* different
      # numbers, which is the entire point of `pen_advance` above.
      #
      # It needs a memo for the same reason its neighbour does: the tree
      # walks a prefix for every visible row, every frame, and
      # `GetGlyphIndex` is a linear scan over the atlas (15.3% of all
      # cycles in a profile of the *idle* app). The set of distinct
      # prefixes is tiny -- tree depth times three markers times the font
      # sizes a session uses -- so the bound below is generous rather
      # than load-bearing.
      class PenCache
        # `MeasureCache`'s, not a copy: the thing being keyed on is the
        # same font identity, for the same reason (raylib recycles GL
        # texture names, so `texture.id` alone cannot tell two fonts
        # apart).
        alias FontToken = MeasureCache::FontToken

        MAX_ENTRIES = 1_024

        getter hits : Int64 = 0_i64
        getter misses : Int64 = 0_i64

        def initialize
          @advances = Hash({String, Int32}, Float32).new
          @token = nil.as(FontToken?)
        end

        def advance(font : Raylib::Font, text : String, size : Int32) : Float32
          token = FontToken.new(font.texture.id, font.base_size, font.glyph_count)
          if @token != token
            @token = token
            @advances.clear
          end

          key = {text, size}
          # `0.0_f32` is truthy in Crystal, so an empty prefix's cached
          # zero is returned as a hit rather than silently recomputed.
          if cached = @advances[key]?
            @hits += 1
            return cached
          end
          @misses += 1

          value = Fonts.pen_advance(font, text, size)
          @advances.clear if @advances.size >= MAX_ENTRIES
          @advances[key] = value
          value
        end
      end
    end
  end
end

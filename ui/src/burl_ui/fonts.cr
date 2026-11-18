require "raylib-cr"
require "raylib-cr/raygui"
require "./settings"
require "./fonts_charset"
require "./fonts_face"
require "./bundled"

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

      # Runtime override first, then a face shipped beside the executable
      # (`Bundled`, plan 282 slice A: a distributable with no `/nix`), then
      # the compile-time default, then nothing. `BURL_UI_FONT_PATH` in the
      # environment is a real override for a real user (or the render
      # harness, or anyone checking how a different face looks) — the
      # same testability pattern `BURL_UI_SETTINGS`/`SCREENSHOT`/
      # `MANIFEST`/`SCRIPT` already use, which is why it deliberately
      # shares the variable name with the build-time one instead of
      # inventing a second.
      def self.default_path : String?
        ENV["BURL_UI_FONT_PATH"]?.presence || Bundled.file("fonts", "DejaVuSans.ttf") ||
          COMPILED_IN_PATH.presence
      end

      # `CODEPOINTS` — the charset the atlas bakes — lives in
      # `fonts_charset.cr`, required above, so the spec build can assert
      # over it without this file's raylib require (#272). Everything
      # about *why* the list holds what it holds is documented there.

      # The bold face, on exactly the pattern above (ticket #64).
      BOLD_COMPILED_IN_PATH = {{ env("BURL_UI_FONT_BOLD_PATH") || "" }}

      def self.bold_default_path : String?
        ENV["BURL_UI_FONT_BOLD_PATH"]?.presence || Bundled.file("fonts", "DejaVuSans-Bold.ttf") ||
          BOLD_COMPILED_IN_PATH.presence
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
        ENV["BURL_UI_FONT_OBLIQUE_PATH"]?.presence || Bundled.file("fonts", "DejaVuSans-Oblique.ttf") ||
          OBLIQUE_COMPILED_IN_PATH.presence
      end

      BOLD_OBLIQUE_COMPILED_IN_PATH = {{ env("BURL_UI_FONT_BOLD_OBLIQUE_PATH") || "" }}

      def self.bold_oblique_default_path : String?
        ENV["BURL_UI_FONT_BOLD_OBLIQUE_PATH"]?.presence ||
          Bundled.file("fonts", "DejaVuSans-BoldOblique.ttf") ||
          BOLD_OBLIQUE_COMPILED_IN_PATH.presence
      end

      def self.load_oblique(path : String? = oblique_default_path) : Raylib::Font?
        load_face(path)
      end

      def self.load_bold_oblique(path : String? = bold_oblique_default_path) : Raylib::Font?
        load_face(path)
      end

      # The shader editor's face (plan 186 slice 10; Paul, REVIEW 1506,
      # question 3). A fixed pitch is what makes the compile log's line
      # number and its column point at the character they name, which a
      # proportional face cannot do. It is not a fifth style of the body
      # face: nothing in a note's text draws in it.
      #
      # From the same pinned `pkgs.dejavu_fonts` store path as the four
      # above, so the nix closure does not grow; the dist bundles copy
      # one more file. It is not one of `svg_font_paths`: handing it to
      # resvg would change how every SVG with monospace text draws.
      #
      # Loaded on demand by whatever first needs it, never at startup,
      # so that before the shader flip it costs nothing (REVIEW 1506,
      # question 3's measurement).
      #
      # Every call to `load_mono` loads a new atlas and uploads a new
      # texture. The caller loads it once, keeps it, and unloads it when
      # done; calling this per editor open leaks a texture each time.
      #
      # Until something calls `mono_default_path`, Crystal compiles none
      # of it, so the store path below is not in the binary even though
      # the build exports it. Finding it absent from `burl-ui` says
      # nothing about the wiring until the editor calls it.
      MONO_COMPILED_IN_PATH = {{ env("BURL_UI_FONT_MONO_PATH") || "" }}

      def self.mono_default_path : String?
        ENV["BURL_UI_FONT_MONO_PATH"]?.presence || Bundled.file("fonts", "DejaVuSansMono.ttf") ||
          MONO_COMPILED_IN_PATH.presence
      end

      def self.load_mono(path : String? = mono_default_path) : Raylib::Font?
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
        font = load_atlas(path)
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

        font = load_atlas(path)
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

      # Where `FALLBACKS`' files are, compiled in as a store path on the
      # `BURL_UI_FONT_PATH` pattern, so `burl-fonts` lands in burl-ui's
      # runtime closure. Empty in a build that does not set it (a bare
      # `crystal build`, the benches), and then every face loads exactly
      # as it did before plan note 255 slice 2.
      FALLBACK_DIR = {{ env("BURL_UI_FALLBACK_FONT_DIR") || "" }}

      # Where one fallback face is: shipped beside the executable first
      # (`Bundled`, plan 282 slice A), so a distributable with no `/nix`
      # draws ツ and ಠ rather than `?`, then `FALLBACK_DIR`. Nil when
      # neither has the file.
      def self.fallback_file(file : String) : String?
        if bundled = Bundled.file("fonts", file)
          return bundled
        end
        full = File.join(FALLBACK_DIR, file)
        full if !FALLBACK_DIR.empty? && File.exists?(full)
      end

      # One face's atlas: `CODEPOINTS` from `path`, plus each of
      # `FALLBACKS`' codepoints from its own file, packed into ONE atlas
      # that raylib's unchanged `DrawTextEx` draws. With no fallback file
      # present this is the `LoadFontEx` call it replaced, byte for byte.
      #
      # Otherwise it is `LoadFontFromMemory`'s own pipeline (raylib 6.0's
      # `rtext.c`, read, not recalled) run over a concatenated glyph
      # array: `LoadFontData` per file, `GenImageFontAtlas` with raylib's
      # TTF padding of 4 and its default packing, the texture, then each
      # glyph's image re-cut from the atlas as raylib does. Every glyph
      # is rasterised by the same stb call either way; only its place in
      # the atlas moves, and the padding keeps bilinear sampling from
      # reaching a neighbour. `LoadFontData` drops a codepoint its file
      # lacks, so a fallback file without its glyph adds nothing.
      #
      # A fallback glyph sits on its own font's ascent (raylib offsets it
      # by that file's metrics), so its baseline can differ from
      # DejaVu's by a pixel; plan note 255 accepts that.
      private def self.load_atlas(path : String) : Raylib::Font
        extras = FALLBACKS.compact_map do |(file, cps)|
          if full = fallback_file(file)
            {full, cps}
          end
        end
        if extras.empty?
          return Raylib.load_font_ex(path, BASE_FONT_SIZE, CODEPOINTS.to_unsafe, CODEPOINTS.size)
        end

        parts = [glyph_data(path, CODEPOINTS)]
        extras.each { |(file, cps)| parts << glyph_data(file, cps) }
        # The base face failed to parse: take `LoadFontEx`'s own answer,
        # which the callers already know how to recognise and refuse.
        if parts[0][1] == 0
          return Raylib.load_font_ex(path, BASE_FONT_SIZE, CODEPOINTS.to_unsafe, CODEPOINTS.size)
        end

        total = parts.sum(&.[1])
        glyphs = Raylib.mem_alloc((total * sizeof(Raylib::GlyphInfo)).to_u32).as(Raylib::GlyphInfo*)
        at = 0
        parts.each do |(ptr, count)|
          next if ptr.null?
          glyphs.+(at).copy_from(ptr, count)
          at += count
          # The images now belong to `glyphs`; only the array is freed.
          Raylib.mem_free(ptr.as(Void*))
        end

        recs = Pointer(Raylib::Rectangle).null
        atlas = Raylib.gen_image_font_atlas(glyphs, pointerof(recs), total, BASE_FONT_SIZE, FONT_TTF_PADDING, 0)
        texture = Raylib.load_texture_from_image(atlas)
        total.times do |i|
          Raylib.unload_image(glyphs[i].image)
          glyph = glyphs[i]
          glyph.image = Raylib.image_from_image(atlas, recs[i])
          glyphs[i] = glyph
        end
        Raylib.unload_image(atlas)
        Raylib::Font.new(base_size: BASE_FONT_SIZE, glyph_count: total,
          glyph_padding: FONT_TTF_PADDING, texture: texture, recs: recs, glyphs: glyphs)
      end

      # raylib's `FONT_TTF_DEFAULT_CHARS_PADDING`, the padding
      # `LoadFontFromMemory` gives every TTF atlas.
      FONT_TTF_PADDING = 4

      # One file's glyphs for `cps`, as `LoadFontData` returns them: a
      # pointer and a count, the count 0 when the file could not be read
      # or holds none of them.
      private def self.glyph_data(path : String, cps : Array(Int32)) : {Pointer(Raylib::GlyphInfo), Int32}
        bytes = File.open(path, &.getb_to_end)
        count = 0
        ptr = Raylib.load_font_data(bytes.to_unsafe, bytes.size, BASE_FONT_SIZE,
          cps.to_unsafe, cps.size, Raylib::FontType::Default.value, pointerof(count))
        {ptr, ptr.null? ? 0 : count}
      rescue File::Error
        {Pointer(Raylib::GlyphInfo).null, 0}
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
    end
  end
end

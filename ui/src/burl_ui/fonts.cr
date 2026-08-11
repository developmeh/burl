require "raylib-cr"
require "raylib-cr/raygui"
require "./settings"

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

        font = Raylib.load_font_ex(path, BASE_FONT_SIZE, Pointer(LibC::Int).null, 0)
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
    end
  end
end

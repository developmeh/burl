require "raylib-cr"
require "raylib-cr/raygui"
require "./canvas"
require "./generational_cache"
require "./face"
require "./input"
require "./thin_lines"

# The renderer adapter: the one file in this shard that may name a raylib
# type (#571). Everything else in `src/raylib-compose/` is plain Crystal,
# and `raylib-compose.cr` does not require this file, so a consumer that
# wants the protocol without raylib -- a spec binary, say -- never links
# it. `nix/arch/layering-check.sh` holds the rule.
module RaylibCompose
  # A `Canvas` that paints with raylib.
  #
  # Every call is the raylib call the consumer made before the kit
  # existed, in the same order with the same arguments, because a
  # consumer's goldens were recorded from those calls (ADR-0046). In
  # particular `#outline` and `#hrule` fill `ThinLines`' rectangles with
  # `draw_rectangle`, never a GL line primitive, which rasterises
  # differently per framebuffer (#326, #329).
  class RaylibCanvas < Canvas
    # What the consumer supplies: its faces, its colours and its region
    # list.
    #
    # An interface rather than procs, on burl's own argument for its
    # Clay target (`App`'s `clay_draw_text`): the thing this seam must
    # never become is a second text pipeline, and a proc parameter makes
    # the shortest thing to pass a raw raylib closure. Text goes further
    # since plan note 251 slice 3: the host hands over its `FaceSet`, the
    # same object its own drawing calls, so the canvas and the host are
    # one text pipeline by construction rather than two that agree.
    # Every method is asked on every call, so a font reload or a theme
    # edit shows on the next frame.
    module Host
      abstract def kit_faces : FaceSet
      abstract def kit_colour(role : Role) : Raylib::Color
      abstract def kit_record(name : String, rect : Rect) : Nil

      # An outline's ring is drawn and not yet recorded. A host may paint
      # inside the ring here, as burl paints a panel's ground: after the
      # surface's fill and before anything it draws on top. Does nothing
      # unless the host overrides it.
      def kit_outlined(name : String, rect : Rect) : Nil
      end

      # The colour a piece of text is drawn in, given the role's colour. A
      # host may change it, as burl does for text over a ground, where the
      # letters change and the ground does not. Unchanged unless the host
      # overrides it.
      def kit_text_colour(text : String, x : Int32, y : Int32, size : Int32, colour : Raylib::Color) : Raylib::Color
        colour
      end
    end

    def initialize(@host : Host)
    end

    def fill(rect : Rect, role : Role) : Nil
      Raylib.draw_rectangle(rect.x, rect.y, rect.w, rect.h, @host.kit_colour(role))
    end

    # All four fills, then all four records, which is the order burl's
    # `draw_thin_outline` followed by `record_thin_outline` produced. The
    # host's `kit_outlined` runs between them, where burl's
    # `record_thin_outline` paints a panel's ground.
    def outline(name : String, rect : Rect, role : Role) : Nil
      colour = @host.kit_colour(role)
      ThinLines.each_outline_rect(rect.x, rect.y, rect.w, rect.h) do |rx, ry, rw, rh|
        Raylib.draw_rectangle(rx, ry, rw, rh, colour)
      end
      @host.kit_outlined(name, rect)
      ThinLines.each_outline_rect(rect.x, rect.y, rect.w, rect.h) do |rx, ry, rw, rh|
        @host.kit_record(name, Rect.new(rx, ry, rw, rh))
      end
    end

    # The fill, then the record: burl's `draw_hrule` then `record_hrule`.
    def hrule(name : String, x : Int32, y : Int32, w : Int32, role : Role) : Nil
      return unless r = ThinLines.hrule_rect(x, y, w)
      Raylib.draw_rectangle(r[0], r[1], r[2], r[3], @host.kit_colour(role))
      @host.kit_record(name, Rect.new(r[0], r[1], r[2], r[3]))
    end

    def text(text : String, x : Int32, y : Int32, size : Int32, role : Role) : Nil
      @host.kit_faces.draw(text, x.to_f32, y, size, @host.kit_text_colour(text, x, y, size, @host.kit_colour(role)))
    end

    def measure(text : String, size : Int32) : Int32
      @host.kit_faces.measure(text, size)
    end

    def record(name : String, rect : Rect) : Nil
      @host.kit_record(name, rect)
    end

    # A real `Raygui.button`. raygui sizes its text from a global style
    # property rather than from the font it was handed, and that default
    # is 10px, so the size is set on every call: other controls set it
    # to other values on frames they draw.
    def button(name : String, rect : Rect, label : String, size : Int32) : Bool
      @host.kit_record(name, rect)
      Raygui.set_style(Raygui::Control::Default.value,
        Raygui::DefaultProperty::TextSize.value, size)
      bounds = Raylib::Rectangle.new(x: rect.x.to_f32, y: rect.y.to_f32,
        width: rect.w.to_f32, height: rect.h.to_f32)
      Raygui.button(bounds, label) != 0
    end
  end

  # This frame's `Input`, read from raylib's per-frame state. Every read
  # is a query of state raylib already polled, so reading all of them is
  # the same as reading the ones a panel happens to look at.
  #
  # That "non-consuming" is a property of raylib's C API, not something
  # this kit arranges, and it was read rather than assumed because the
  # bindings are 5.x over raylib 6.0. raylib 6.0's `src/rcore.c` (the
  # flake's `nixpkgs#raylib.src`): `IsKeyPressed`, `IsMouseButtonPressed`,
  # `GetMouseWheelMove`, `GetMouseX` and `GetMouseY` each only read
  # `CORE.Input` and write nothing. raylib-cr at `efaf862` binds
  # `KeyboardKey#pressed?` and `MouseButton#pressed?` to `IsKeyPressed`
  # and `IsMouseButtonPressed`, not the `...Repeat` variants. A binding
  # change that swapped either would change what a panel sees.
  module RaylibInput
    def self.poll : Input
      Input.new(
        escape_pressed: Raylib::KeyboardKey::Escape.pressed?,
        left_pressed: Raylib::MouseButton::Left.pressed?,
        wheel: Raylib.get_mouse_wheel_move,
        mouse_x: Raylib.get_mouse_x,
        mouse_y: Raylib.get_mouse_y,
      )
    end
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

    # One generation's size (`GenerationalCache`): up to twice this is
    # kept. The old comment here held that a frame's working set was
    # "vocabulary, not length" and so far below 16,384. It was not, on
    # Paul's notebook of 2026-11-18: the tree, the context and the wrap's
    # probes went past it, and a wholesale clear at 16,384 made typing
    # 144-216 ms a frame (plan 1509). With generations, a string drawn
    # every frame is not dropped by growth, whatever the total, so long
    # as one frame alone measures fewer distinct strings than a
    # generation holds.
    MAX_ENTRIES = 16_384

    def hits : Int64
      @widths.hits
    end

    def misses : Int64
      @widths.misses
    end

    def initialize(@spacing : Float32)
      @widths = GenerationalCache({String, Int32}, Int32).new(MAX_ENTRIES)
      @token = nil.as(FontToken?)
    end

    def measure(font : Raylib::Font, text : String, size : Int32) : Int32
      token = FontToken.new(font.texture.id, font.base_size, font.glyph_count)
      if @token != token
        @token = token
        @widths.clear
      end

      @widths.fetch({text, size}) do
        Raylib.measure_text_ex(font, text, size.to_f32, @spacing).x.round.to_i
      end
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
  def self.pen_advance(font : Raylib::Font, text : String, size : Int32,
                       spacing : Float32) : Float32
    return 0.0_f32 if text.empty?
    # raylib's own first line: a font with no texture is silently
    # swapped for the built-in one, whose advances are different.
    # Drawing and pen-walking have to agree about which font that
    # was, so the swap is replicated rather than assumed away.
    font = Raylib.get_font_default if font.texture.id == 0
    # And before a window exists the default font is not loaded either:
    # no glyph table at all, which `MeasureTextEx` answers with zero for
    # a font with no texture. This answers the same rather than reading
    # through a null `glyphs`, which is what an `App` built by a spec did
    # once the wrap began walking the pen (lane-wrapdrop) -- signal 11 in
    # the ui suite, the first time a spec laid out a heading.
    return 0.0_f32 if font.glyphs.null?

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
                    font.recs[index].width * scale_factor + spacing
                  else
                    advance.to_f32 * scale_factor + spacing
                  end
    end
    offset_x
  end

  # What `MeasureCache#measure` answers for each prefix of `text`, in one
  # pass: element k is the width of `text[0, k + 1]`, the same `Int32` that
  # measuring that prefix on its own returns.
  #
  # The reading view's caret needs a stop at every character, and getting
  # them by measuring each prefix costs one `MeasureTextEx` call per
  # character, over a string as long as the prefix. That is quadratic in a
  # row's length. On the 3,000-line synthetic note it made the first click
  # into a note a frame of about 540 ms (plan 1509), and it also flooded
  # the measure cache with strings nothing else asks for.
  #
  # This copies `MeasureTextEx` from the pinned raylib's `src/rtext.c`,
  # operation for operation, and reads its total after each codepoint. The
  # adds happen in the same order from the same zero, so every prefix's
  # float is the one `MeasureTextEx` would compute for that prefix alone.
  # `x.round.to_i` is `MeasureCache`'s own rounding.
  #
  # It is not `pen_advance`, which copies `DrawTextEx`; that comment says
  # why the two are different numbers. Four differences from that copy
  # are raylib's own and are kept:
  #   - A font with no texture measures as zero; it is not swapped for
  #     the default font.
  #   - The advance falls back to the atlas rectangle when it is not
  #     positive (`> 0` here, `== 0` there), and adds `offsetX`.
  #   - The scale is applied once to the total.
  #   - The spacing is counted per codepoint minus one, on the longest
  #     line.
  # A `'\n'` starts a new line, as in raylib; the widest line wins.
  def self.measure_prefixes(font : Raylib::Font, text : String, size : Int32,
                            spacing : Float32) : Array(Int32)
    widths = Array(Int32).new(text.size)
    return widths if text.empty?
    if font.texture.id == 0
      text.size.times { widths << 0 }
      return widths
    end

    scale_factor = size.to_f32 / font.base_size.to_f32
    text_width = 0.0_f32
    temp_text_width = 0.0_f32
    byte_counter = 0
    temp_byte_counter = 0
    text.each_char do |ch|
      byte_counter += 1
      codepoint = ch.ord
      index = Raylib.get_glyph_index(font, codepoint)
      if codepoint != 0x0A # '\n'
        glyph = font.glyphs[index]
        if glyph.advance_x > 0
          text_width += glyph.advance_x.to_f32
        else
          text_width += font.recs[index].width + glyph.offset_x.to_f32
        end
      else
        temp_text_width = text_width if temp_text_width < text_width
        byte_counter = 0
        text_width = 0.0_f32
      end
      temp_byte_counter = byte_counter if temp_byte_counter < byte_counter
      widest = temp_text_width < text_width ? text_width : temp_text_width
      x = widest * scale_factor + ((temp_byte_counter - 1) * spacing).to_f32
      widths << x.round.to_i
    end
    widths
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

    def initialize(@spacing : Float32)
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

      value = RaylibCompose.pen_advance(font, text, size, @spacing)
      @advances.clear if @advances.size >= MAX_ENTRIES
      @advances[key] = value
      value
    end
  end

  # The four faces a consumer draws text in, and the one place in this
  # kit that turns (text, size, face) into glyphs, a width or a pen
  # position. Moved here from burl's `App` (plan note 251, slice 3), where
  # it was three resolvers and twelve instance variables; burl's tickets
  # are the numbers below.
  #
  # ## One triple, so the caret lands where the glyph is
  #
  # `draw_text_ex`/`measure_text_ex` take a font *and* a spacing on top
  # of the size, and a caret's whole correctness rests on the drawn
  # glyphs and the measured width having been produced from an identical
  # (font, size, spacing) triple. Every open-coded call site would be
  # another chance for one of those three to drift out of step -- which
  # is exactly how burl's cursor-misalignment bug got in, back when the
  # "measurement" was a flat 10px-per-character constant sitting next to
  # a proportional font. So the spacing is fixed when the set is made,
  # and every draw and every measurement asks this object.
  #
  # ## The face is an argument, never a mode
  #
  # It is a parameter on every call rather than a field somewhere
  # because a *mode* somebody could forget to set back would be a fourth
  # way for the triple to drift apart. Passing the face makes every call
  # site state which one it means.
  #
  # ## The resolver is the only place that knows the mapping
  #
  # There are three parallel sets of four -- the fonts, the pen caches,
  # the measure caches -- and before burl had one resolver each was
  # unpacked at the point of use by a ternary on a `Bool`. Now they are
  # storage and `#font_for`/`#pen_cache_for`/`#measure_cache_for` are the
  # lookup. **Each is `in`, not `when`**, so a fifth `Face` is a compile
  # error in exactly three places rather than a silent fallthrough to the
  # regular atlas in any of them. That is the completeness guarantee the
  # enum was widened for; `Face` argues the rest.
  #
  # ## One cache per face
  #
  # A *second* cache rather than a face component in the first one's key
  # (burl's #64). `MeasureCache` invalidates by comparing the font it was
  # handed against the one it last saw and clearing on a mismatch --
  # which is exactly right for one face and pathological for two, since
  # alternating regular and bold spans in a single line would empty the
  # cache on every call and turn a memo into a slowdown. The pen caches
  # are separate from the measure caches on purpose: a measured width
  # and a drawn pen position are different numbers (see `pen_advance`),
  # and merging the two memos would force one of them to be rounded on
  # read.
  #
  # ## The fonts are settable
  #
  # Loading a font needs a live GL context, and a host may construct
  # before its window exists (burl's `App.new` runs before
  # `Raylib.init_window` so that an App can exist with no window at all).
  # So the set starts with raylib's default font in all four places --
  # `GetFontDefault` reads a static global and simply returns it zeroed
  # before `InitWindow` fills it in, which is safe this early -- and the
  # host assigns the real faces once the window is ready. Each cache
  # keys on the font, so a later assignment needs no cooperation from
  # here. A host with no bold or oblique atlas assigns a face that can
  # draw (burl: regular for a missing bold or oblique, bold for a missing
  # bold-oblique), so no member ever resolves to a font that cannot.
  class FaceSet
    property font : Raylib::Font
    property bold_font : Raylib::Font
    property oblique_font : Raylib::Font
    property bold_oblique_font : Raylib::Font
    getter spacing : Float32

    def initialize(@spacing : Float32)
      @font = Raylib.get_font_default
      @bold_font = Raylib.get_font_default
      @oblique_font = Raylib.get_font_default
      @bold_oblique_font = Raylib.get_font_default
      @measure_cache = MeasureCache.new(@spacing)
      @bold_measure_cache = MeasureCache.new(@spacing)
      @oblique_measure_cache = MeasureCache.new(@spacing)
      @bold_oblique_measure_cache = MeasureCache.new(@spacing)
      @pen_cache = PenCache.new(@spacing)
      @bold_pen_cache = PenCache.new(@spacing)
      @oblique_pen_cache = PenCache.new(@spacing)
      @bold_oblique_pen_cache = PenCache.new(@spacing)
    end

    def font_for(face : Face) : Raylib::Font
      case face
      in .regular?      then @font
      in .bold?         then @bold_font
      in .oblique?      then @oblique_font
      in .bold_oblique? then @bold_oblique_font
      end
    end

    private def pen_cache_for(face : Face) : PenCache
      case face
      in .regular?      then @pen_cache
      in .bold?         then @bold_pen_cache
      in .oblique?      then @oblique_pen_cache
      in .bold_oblique? then @bold_oblique_pen_cache
      end
    end

    private def measure_cache_for(face : Face) : MeasureCache
      case face
      in .regular?      then @measure_cache
      in .bold?         then @bold_measure_cache
      in .oblique?      then @oblique_measure_cache
      in .bold_oblique? then @bold_oblique_measure_cache
      end
    end

    # One run of text with its pen starting at `x, y`. `x` is a float so
    # a host that places a run at a pen position (`#advance`) keeps the
    # sub-pixel it came with; a host laying out in whole pixels converts
    # at its own call site.
    def draw(text : String, x : Float32, y : Int32, size : Int32,
             color : Raylib::Color, face : Face = Face::Regular) : Nil
      Raylib.draw_text_ex(font_for(face), text,
        Raylib::Vector2.new(x: x, y: y.to_f32),
        size.to_f32, @spacing, color)
    end

    # How wide `#draw` would draw `text`, in whole pixels, rounded rather
    # than truncated. See `MeasureCache`.
    def measure(text : String, size : Int32, face : Face = Face::Regular) : Int32
      measure_cache_for(face).measure(font_for(face), text, size)
    end

    # `#measure` of every prefix of `text`, in one pass and uncached. See
    # `RaylibCompose.measure_prefixes`.
    def measure_prefixes(text : String, size : Int32, face : Face = Face::Regular) : Array(Int32)
      RaylibCompose.measure_prefixes(font_for(face), text, size, @spacing)
    end

    # Where the pen stands after `text`, which is not `#measure`'s
    # number. See `RaylibCompose.pen_advance`.
    def advance(text : String, size : Int32, face : Face = Face::Regular) : Float32
      pen_cache_for(face).advance(font_for(face), text, size)
    end
  end
end

# Ticket #53, measured rather than argued: what the *draw* side of text
# costs, and whether moving raylib's glyph loop onto our side of the FFI
# boundary is faster or slower than leaving it there.
#
#   nix develop .#ui
#   cd ui && crystal run bench/draw_text_bench.cr --release --link-flags -lraygui
#
# `--link-flags -lraygui` is not optional and is not this file's fault --
# `bench/measure_text_bench.cr`'s header explains why at length (nixpkgs'
# `raygui.pc` has an empty `Libs:`, and Crystal prefers pkg-config's
# answer to its own `-lraygui`). It needs `lib/raylib-cr` and a display;
# any X server will do, including `Xvfb :99` with `DISPLAY=:99`. Nothing
# here is looked at, but the atlas has to be a real GL texture and the
# quads have to go somewhere.
#
# ## What is being compared, and why there are three arms and not two
#
# raylib's `GetGlyphIndex` (`rtext.c:1452`) is a linear scan over
# `font.glyphs` looking for `.value == codepoint`. For DejaVu's default
# 95-glyph ASCII atlas ordered from 32, a lowercase letter sits ~65
# entries in, so every drawn character walks ~65 `GlyphInfo` structs.
# The O(1) path -- `index = codepoint - 32` -- is already in the file at
# `rtext.c:1475`, behind an `#else` whose `#define` is written
# unconditionally two lines above the `#if` that tests it, so it is dead.
#
# `DrawTextEx` calls `GetGlyphIndex` **twice** per drawn non-space glyph:
# once in its own loop for the advance (`rtext.c:1221`) and once inside
# `DrawTextCodepoint` (`rtext.c:1263`), recomputing the same index from
# the same codepoint.
#
# There are three ways to stop paying for that, and they trade different
# things, so all three are timed here against the same workload:
#
#   A   what burl does today: one `Raylib.draw_text_ex` per string. One
#       FFI crossing per *string*; raylib then loops in C, paying two
#       scans per glyph.
#   B-  replace only `DrawTextEx`'s outer loop. Compute the O(1) index
#       for the *advance*, and still call raylib's `DrawTextCodepoint`
#       for the pixels. Deletes the `1221` scan, keeps the `1263` one,
#       and leaves every glyph-quad float op inside raylib where it
#       cannot drift. One FFI crossing per *glyph*.
#   B   replace the whole thing: O(1) index, and `draw_texture_pro` with
#       the quad arithmetic replicated in Crystal. Deletes both scans.
#       One FFI crossing per glyph, and twelve float ops per glyph that
#       have to match raylib's bit for bit.
#
# The variable A cannot separate on its own is the FFI crossing: A pays
# one per string, B- and B pay one per glyph, and a 60-character line
# therefore goes from 1 crossing to 60 to save some L1-resident integer
# compares. That is the trade this benchmark exists to price, and it is
# genuinely open in both directions.
#
# ## The fourth measurement: `s`, the cost of one scan
#
# `#bench_index` times `GetGlyphIndex` against `codepoint - 32` over the
# same character distribution, with no drawing at all. That number is
# what converts a profile's "`GetGlyphIndex` is N ms of a frame" into
# "the frame draws C characters", and it is what predicts B from B-
# without building B: B = B- - s (per glyph), give or take the float
# work the third arm actually measures.
#
# ## Correctness is checked before any timing is printed
#
# All three arms render the same workload into a `RenderTexture` and the
# resulting images are compared byte for byte. An arm that is fast
# because it draws the wrong glyphs -- which is the exact failure mode
# `codepoint - 32` invites, see below -- would otherwise look like a
# win. The 105 committed golden renders are the real guard; this is the
# cheap one that runs here.
#
# ## Why the index is validated and not merely bounds-checked
#
# `LoadFontData` **compacts** the glyph array (`rtext.c:670-690`: `k`
# advances only when `stbtt_FindGlyphIndex` finds the codepoint, under
# the comment "Only storing glyphs for codepoints found in the font").
# So `glyphs[i].value == i + 32` holds only for a face that supplies
# every codepoint 32..126. One missing glyph shifts every later index
# and draws the *wrong character*, in bounds, with no crash. A bounds
# check does not catch that; `glyphs[index].value == codepoint` does,
# costs one compare, and falls back to raylib's own scan when it fails.
# That is not hypothetical here: `Fonts.default_path` reads
# `BURL_UI_FONT_PATH` at run time, and `Fonts.load`'s failure path
# returns raylib's 224-glyph default atlas.

require "raylib-cr"
require "../src/burl_ui/fonts"

# A frame at 60fps. Every number below is worth reading as a share of
# this, the same way `bench/body_frame_bench.cr` reports.
FRAME_BUDGET_MS = 1000.0 / 60.0

FONT_SIZE = 14
FRAMES    = 240

# The workload: one frame's worth of drawn body text, as the app draws
# it -- a list of (string, x, y) spans, not one big blob. burl draws per
# span (`App#draw_structured`), and span length is what decides how the
# per-string and per-glyph costs trade, so the shape matters as much as
# the total character count.
#
# 26 lines of ~86 columns is a body pane at the 800x450 the render
# harness opens (`ui/src/ui.cr:168`), which is also where #53's
# re-profile was taken. `SPANS_PER_LINE` splits each line the way
# markdown inline styling does; a line drawn as one span and the same
# line drawn as five cost the same in raylib and differently across the
# FFI boundary, which is the point.
LINES          =  26
COLS           =  86
SPANS_PER_LINE =   3

WORDS = %w[
  the quick brown fox jumps over a lazy dog burl note tree outline
  knowledge base sqlite polyglot attachment wikilink markdown export
  frame glyph measure cache raylib widget editor caret selection
  paragraph heading emphasis code span list item checkbox project
  and or but if then when while because although before after until
  file path folder window pane column row line text string buffer
  open close save read write delete restore rename move copy paste
]

record Span, text : String, x : Float32, y : Float32

def build_workload : Array(Span)
  rng = Random.new(53)
  spans = [] of Span
  LINES.times do |row|
    line = String.build do |io|
      while io.bytesize < COLS
        io << WORDS[rng.rand(WORDS.size)] << ' '
      end
    end[0, COLS]
    # Split into SPANS_PER_LINE pieces at whole-character boundaries.
    per = COLS // SPANS_PER_LINE
    SPANS_PER_LINE.times do |i|
      from = i * per
      len = (i == SPANS_PER_LINE - 1) ? COLS - from : per
      # x is a placeholder: the arms all lay their own spans out from
      # the same origin, and none of them reads the neighbour's advance.
      spans << Span.new(line[from, len], (8 + from * 7).to_f32, (8 + row * 17).to_f32)
    end
  end
  spans
end

# ---------------------------------------------------------------------
# The three arms.
# ---------------------------------------------------------------------

SPACING = Burl::UI::Fonts::TEXT_SPACING
INK     = Raylib::Color.new(r: 20, g: 20, b: 20, a: 255)

# A: what `App#draw_text` does today (app.cr:1231).
def arm_a(font : Raylib::Font, spans : Array(Span), size : Int32)
  spans.each do |s|
    Raylib.draw_text_ex(font, s.text,
      Raylib::Vector2.new(x: s.x, y: s.y), size.to_f32, SPACING, INK)
  end
end

# The O(1) index, with the validation the compacted-atlas note above
# explains. Falls back to raylib's own scan, so a face that breaks the
# `value == i + 32` assumption is slower, never wrong.
@[AlwaysInline]
def glyph_index(font : Raylib::Font, codepoint : Int32) : Int32
  i = codepoint - 32
  return i if 0 <= i && i < font.glyph_count && font.glyphs[i].value == codepoint
  Raylib.get_glyph_index(font, codepoint)
end

# The decoder is its own FFI crossing, and it is a *second* one per
# glyph -- which inflates exactly the term this benchmark exists to
# price. So it is a variable, not a constant, and both settings are
# timed.
#
# `ascii_fast` decodes a byte below 0x80 inline (UTF-8 makes that
# exact and unambiguous) and hands everything else to raylib's own
# decoder. That is not a shortcut with a divergence to manage: for
# non-ASCII it *is* raylib's decoder, and for ASCII the two cannot
# disagree. Crystal's decoder differs from raylib's only on overlong
# and surrogate forms, which are multi-byte, so they never reach the
# fast path.
@[AlwaysInline]
def next_codepoint(ptr : UInt8*, i : Int32, step : Int32*, ascii_fast : Bool) : Int32
  if ascii_fast
    b = ptr[i]
    if b < 0x80_u8
      step.value = 1
      return b.to_i
    end
  end
  Raylib.get_codepoint_next((ptr + i).as(LibC::Char*), step)
end

# B-: raylib's `DrawTextEx` outer loop, in Crystal, still calling
# raylib's `DrawTextCodepoint` for the pixels. Mirrors rtext.c:1205-1245
# statement for statement, left to right -- see the header on why
# reassociating any of this is not free.
#
# `Raylib.get_codepoint_next` rather than Crystal's own UTF-8 decoding:
# on malformed input raylib returns '?' and advances one byte where
# Crystal yields U+FFFD, and calling raylib's decoder deletes that
# behaviour difference instead of managing it.
def arm_b_minus(font : Raylib::Font, spans : Array(Span), size : Int32, ascii_fast : Bool = false)
  font_size = size.to_f32
  scale = font_size / font.base_size
  spans.each do |s|
    off_x = 0.0_f32
    off_y = 0.0_f32
    ptr = s.text.to_unsafe
    bytes = s.text.bytesize
    i = 0
    step = 0
    while i < bytes
      codepoint = next_codepoint(ptr, i, pointerof(step), ascii_fast)
      index = glyph_index(font, codepoint)
      if codepoint == 10
        off_y += font_size + 2.0_f32 # raylib's textLineSpacing default (rtext.c:131)
        off_x = 0.0_f32
      else
        if codepoint != 32 && codepoint != 9
          Raylib.draw_text_codepoint(font, codepoint,
            Raylib::Vector2.new(x: s.x + off_x, y: s.y + off_y), font_size, INK)
        end
        advance = font.glyphs[index].advance_x
        if advance == 0
          off_x += font.recs[index].width * scale + SPACING
        else
          off_x += advance * scale + SPACING
        end
      end
      i += step
    end
  end
end

# B: the whole loop, including `DrawTextCodepoint`'s quad arithmetic
# (rtext.c:1259-1281). `glyph_padding` is 4 for a TTF face
# (FONT_TTF_DEFAULT_CHARS_PADDING), so none of the padding terms fold
# away.
def arm_b(font : Raylib::Font, spans : Array(Span), size : Int32, ascii_fast : Bool = false)
  font_size = size.to_f32
  scale = font_size / font.base_size
  pad = font.glyph_padding.to_f32
  texture = font.texture
  spans.each do |s|
    off_x = 0.0_f32
    off_y = 0.0_f32
    ptr = s.text.to_unsafe
    bytes = s.text.bytesize
    i = 0
    step = 0
    while i < bytes
      codepoint = next_codepoint(ptr, i, pointerof(step), ascii_fast)
      index = glyph_index(font, codepoint)
      if codepoint == 10
        off_y += font_size + 2.0_f32
        off_x = 0.0_f32
      else
        if codepoint != 32 && codepoint != 9
          g = font.glyphs[index]
          rec = font.recs[index]
          px = s.x + off_x
          py = s.y + off_y
          dst = Raylib::Rectangle.new(
            x: px + g.offset_x * scale - pad * scale,
            y: py + g.offset_y * scale - pad * scale,
            width: (rec.width + 2.0_f32 * pad) * scale,
            height: (rec.height + 2.0_f32 * pad) * scale)
          src = Raylib::Rectangle.new(
            x: rec.x - pad,
            y: rec.y - pad,
            width: rec.width + 2.0_f32 * pad,
            height: rec.height + 2.0_f32 * pad)
          Raylib.draw_texture_pro(texture, src, dst,
            Raylib::Vector2.new(x: 0.0_f32, y: 0.0_f32), 0.0_f32, INK)
        end
        advance = font.glyphs[index].advance_x
        if advance == 0
          off_x += font.recs[index].width * scale + SPACING
        else
          off_x += advance * scale + SPACING
        end
      end
      i += step
    end
  end
end

# ---------------------------------------------------------------------
# Harness.
# ---------------------------------------------------------------------

Raylib.set_trace_log_level(Raylib::TraceLogLevel::Warning)
Raylib.init_window(900, 520, "burl draw_text bench")
Raylib.set_target_fps(0)

font = Burl::UI::Fonts.load
abort "no font: set BURL_UI_FONT_PATH (nix develop .#ui does)" unless font
font = font.not_nil!

spans = build_workload
chars = spans.sum(&.text.size)
drawn = spans.sum { |s| s.text.count { |c| c != ' ' && c != '\t' && c != '\n' } }

alias Arm = Proc(Raylib::Font, Array(Span), Int32, Nil)

ARMS = {
  "A   draw_text_ex per string"        => Arm.new { |f, s, z| arm_a(f, s, z) },
  "B-  raylib decode + DrawTextCdpt"   => Arm.new { |f, s, z| arm_b_minus(f, s, z, false) },
  "B-f ascii decode + DrawTextCdpt"    => Arm.new { |f, s, z| arm_b_minus(f, s, z, true) },
  "B   raylib decode + draw_tex_pro"   => Arm.new { |f, s, z| arm_b(f, s, z, false) },
  "Bf  ascii decode + draw_tex_pro"    => Arm.new { |f, s, z| arm_b(f, s, z, true) },
}

# --- correctness first: identical pixels, or the timings are noise ---

def render_to_image(font, spans, size, arm) : Bytes
  target = Raylib.load_render_texture(900, 520)
  Raylib.begin_texture_mode(target)
  Raylib.clear_background(Raylib::RAYWHITE)
  arm.call(font, spans, size)
  Raylib.end_texture_mode
  image = Raylib.load_image_from_texture(target.texture)
  bytes = Bytes.new(image.data.as(UInt8*), 900 * 520 * 4)
  copy = Bytes.new(bytes.size)
  bytes.copy_to(copy)
  Raylib.unload_image(image)
  Raylib.unload_render_texture(target)
  copy
end

puts "burl draw_text bench -- ticket #53"
puts "font size #{FONT_SIZE}, #{spans.size} spans, #{chars} chars/frame (#{drawn} drawn), #{FRAMES} frames/arm"
puts

reference = nil
ARMS.each do |name, arm|
  img = render_to_image(font, spans, FONT_SIZE, arm)
  if reference.nil?
    reference = img
    puts "pixels: #{name} is the reference"
  else
    differing = 0
    img.each_with_index { |b, i| differing += 1 if b != reference.not_nil![i] }
    if differing == 0
      puts "pixels: #{name} -- IDENTICAL to A"
    else
      puts "pixels: #{name} -- #{differing} of #{img.size} bytes DIFFER from A"
    end
  end
end
puts

# --- timing ---
#
# Three defences against artefacts, all of them things this wave has
# watched bite somebody:
#
#   * **Arm order is alternated.** Running the same arm first in every
#     round produced a 9% apparent speedup elsewhere in this wave on an
#     operation the change could not touch. Odd rounds run the ladder
#     backwards.
#   * **A null operation runs beside every arm.** `#null_batch` draws a
#     fixed count of rectangles and shares no data structure with the
#     glyph array, so its delta across arms is pure ambient drift. If
#     the null moves as much as the arms do, nothing here is resolvable
#     and the honest answer is "too noisy", not a small number.
#     `MeasureCache#measure` was considered for this and rejected: in A,
#     `GetGlyphIndex` keeps the ~3.8 KB glyph array hot, and the fast
#     path does not, so a measure-cache miss walks a colder array in the
#     fast arms. That is a real second-order effect, not bias, and it
#     would inflate the floor for the wrong reason.
#   * **Every number carries its spread.** Min/median/max across rounds,
#     not a point estimate. A delta smaller than the spread is
#     unresolvable and must be reported as such.
#
# One artefact this benchmark is structurally free of, which is worth
# stating because it was a live worry: all arms are procs in **one
# binary**, timed in one process, so arm is not confounded with code
# layout the way three separately-linked binaries would be.
#
# `end_drawing` is excluded from the timed region: it swaps buffers and
# paces the frame, which is identical across arms and would bury the
# difference under vsync. All arms emit the same quads, so the
# rasteriser's share is a constant as well.

ROUNDS = 7
NULL_RECTS = 2000

def null_batch
  NULL_RECTS.times do |i|
    Raylib.draw_rectangle(i % 800, (i // 800) * 3, 4, 2,
      Raylib::Color.new(r: 200, g: 200, b: 200, a: 255))
  end
end

def time_one(font, spans, size, &block) : Float64
  total = Time::Span.zero
  FRAMES.times do
    Raylib.begin_drawing
    Raylib.clear_background(Raylib::RAYWHITE)
    started = Time.monotonic
    yield
    total += Time.monotonic - started
    Raylib.end_drawing
  end
  total.total_milliseconds / FRAMES
end

names = ARMS.keys
samples = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }

# warm: the first frame pays the batch's first flush and any lazy paging.
Raylib.begin_drawing
Raylib.clear_background(Raylib::RAYWHITE)
ARMS.each_value { |a| a.call(font, spans, FONT_SIZE) }
null_batch
Raylib.end_drawing

ROUNDS.times do |round|
  order = round.odd? ? names.reverse : names
  order.each do |name|
    samples["null"] << time_one(font, spans, FONT_SIZE) { null_batch }
    samples[name] << time_one(font, spans, FONT_SIZE) { ARMS[name].call(font, spans, FONT_SIZE) }
  end
end

def stats(xs : Array(Float64))
  s = xs.sort
  {s.first, s[s.size // 2], s.last}
end

null_min, null_med, null_max = stats(samples["null"])
base_med = stats(samples[names.first])[1]

puts "per frame (#{chars} chars, #{FRAMES} frames x #{ROUNDS} rounds, order alternated), draw loop only:"
puts "  %-36s %s" % ["arm", "   min     med     max   |  vs A(med)   ns/char  | delta/null-spread"]
names.each do |name|
  lo, med, hi = stats(samples[name])
  delta = med - base_med
  puts "  %-36s %7.3f %7.3f %7.3f |  %+7.3f  %7.1f  | %s" % [
    name, lo, med, hi, delta, med * 1_000_000 / chars,
    delta.abs < (null_max - null_min) ? "UNRESOLVABLE" : "%.1fx spread" % (delta.abs / (null_max - null_min)),
  ]
end
puts "  %-36s %7.3f %7.3f %7.3f |  spread %.3f ms -- this is the error bar" % [
  "NULL  #{NULL_RECTS} x draw_rectangle", null_min, null_med, null_max, null_max - null_min,
]
puts

# The null's spread is a *proxy* for the noise floor and it has a scale
# problem: an absolute spread grows with the magnitude of whatever
# produced it, so "null spread exceeds the arm delta" is suggestive
# rather than conclusive. The scale-matched instrument is the spread of
# the paired difference itself -- same units, same magnitude, same
# ambient load, no proxy step. Rounds are the pairs, because every arm
# is sampled once per round with the order alternated.
#
# The sign is the part that survives contention. Load inflates both arms
# and widens the spread, but it does not systematically reverse an
# ordering, so a delta whose *magnitude* is unresolvable can still have
# a direction worth reporting -- or visibly not have one.
puts "paired differences, per round (A - arm), the scale-matched noise floor:"
names.each do |name|
  next if name == names.first
  diffs = samples[names.first].zip(samples[name]).map { |a, b| a - b }
  wins = diffs.count(&.positive?)
  mean = diffs.sum / diffs.size
  puts "  %-36s mean %+7.3f  min %+7.3f  max %+7.3f  | A slower in %d/%d rounds" % [
    name, mean, diffs.min, diffs.max, wins, diffs.size,
  ]
end
puts "  raw per-round samples (ms), round order:"
(names + ["null"]).each do |name|
  puts "    %-36s %s" % [name, samples[name].map { |v| "%.3f" % v }.join(" ")]
end
puts

# --- the FFI crossing, priced on its own ---
#
# `GetGlyphIndex` takes `Font` **by value** -- 48 bytes (three ints, a
# 20-byte `Texture2D`, two pointers), which the SysV ABI classes MEMORY
# and therefore copies to the stack on every call. Inside raylib that is
# C calling C; from Crystal it is a crossing. Timing
# `Raylib.get_glyph_index` alone conflates the two, and the conflated
# number is far too slow to be the scan, so it is separated here:
# `TextLength` over a one-byte string is a crossing with a pointer
# argument and essentially no work behind it, which brackets the
# crossing cost from below.

def bench_lookup(font, codepoints, reps)
  sink = 0_i64
  one = "x"
  t0 = Time.monotonic
  reps.times { codepoints.each { |cp| sink &+= Raylib.get_glyph_index(font, cp) } }
  scan = Time.monotonic - t0
  t0 = Time.monotonic
  reps.times { codepoints.each { |cp| sink &+= glyph_index(font, cp) } }
  o1 = Time.monotonic - t0
  t0 = Time.monotonic
  reps.times { codepoints.each { |cp| sink &+= Raylib.text_length(one.to_unsafe.as(LibC::Char*)).to_i64 &+ (cp & 0) } }
  crossing = Time.monotonic - t0
  t0 = Time.monotonic
  reps.times { codepoints.each { |cp| sink &+= (cp - 32).to_i64 } }
  bare = Time.monotonic - t0
  {scan, o1, crossing, bare, sink}
end

codepoints = spans.flat_map { |s| s.text.chars.map(&.ord) }.reject { |c| c == 32 }
reps = 60
rows = [] of Tuple(Float64, Float64, Float64, Float64)
3.times do
  scan, o1, crossing, bare, _ = bench_lookup(font, codepoints, reps)
  n = codepoints.size.to_f * reps
  rows << {scan.total_nanoseconds / n, o1.total_nanoseconds / n,
           crossing.total_nanoseconds / n, bare.total_nanoseconds / n}
end
med = ->(f : Proc(Tuple(Float64, Float64, Float64, Float64), Float64)) {
  rows.map { |r| f.call(r) }.sort[1]
}
scan_ns = med.call(->(r : Tuple(Float64, Float64, Float64, Float64)) { r[0] })
o1_ns = med.call(->(r : Tuple(Float64, Float64, Float64, Float64)) { r[1] })
cross_ns = med.call(->(r : Tuple(Float64, Float64, Float64, Float64)) { r[2] })
bare_ns = med.call(->(r : Tuple(Float64, Float64, Float64, Float64)) { r[3] })

puts "one lookup, over this workload's character distribution (#{codepoints.size} codepoints x #{reps} x 3, median):"
puts "  Raylib.get_glyph_index   (crossing + by-value Font + scan)  %7.2f ns" % scan_ns
puts "  Raylib.text_length       (crossing, pointer arg, no work)   %7.2f ns" % cross_ns
puts "  codepoint - 32 + guard   (no crossing)                      %7.2f ns" % o1_ns
puts "  codepoint - 32           (loop floor, no guard)             %7.2f ns" % bare_ns
puts
puts "  => scan alone, crossing subtracted:  %7.2f ns" % (scan_ns - cross_ns)
puts "  => s, the saving per scan:           %7.2f ns" % (scan_ns - o1_ns)
puts "  A pays 2 scans per drawn glyph + 1 per space."

Raylib.unload_font(font)
Raylib.close_window

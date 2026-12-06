# Ticket #125, and ADR-0023's Consequences section: what a per-row
# `BeginShaderMode` actually costs, measured before shader icons become
# anything's default.
#
# Extended by plan 186 slice 11 (ADR-0024 §6, #146) to **chrome plus
# rows**: decorated edges at burl's 1280x800 geometry beside the tree's
# rows, and the cost of compiling a shader on selection, which the bind
# panel's preview makes a per-selection cost. That section is the last
# before the slow control, and reuses everything above it.
#
#   nix run .#shader-icon-bench
#
# (or, in a shell that already has the vendored `ui/lib`:
# `cd ui && crystal run bench/shader_icon_bench.cr --release --link-flags -lraygui`)
#
# `--link-flags -lraygui` is not optional and is not this file's fault --
# `bench/measure_text_bench.cr`'s header explains why at length. It needs
# `lib/raylib-cr` (a `shards install` in `ui/`) and a **display**: unlike
# the other two benches here, this one's whole subject is what the GPU
# driver does with a program change, so the quads have to go somewhere
# real. Any X server will do, including `Xvfb :99`, but the number an
# Xvfb/llvmpipe run reports is llvmpipe's number and not a user's -- the
# renderer string is printed at the top of the output for exactly that
# reason.
#
# ## Why this bench exists at all, and why it is standalone
#
# ADR-0023 proposes that a note's icon can be a fragment shader. Drawing
# one means `BeginShaderMode` per visible row where the tree currently
# spends one `DrawTextEx` on a two-character marker string. That is
# almost certainly fine, and this project has been wrong about "almost
# certainly fine" twice this month, both times in the same direction and
# both times found only by measuring (#65's blob walk: 44 ms a frame,
# 264% of budget, on a query argued to be cheap; the frame pacer's
# residual spin: 57.2% of all idle samples in the 5% that looked
# finished).
#
# Nothing here requires the icon feature to exist. Every shader below is
# compiled from a string in this file and driven by this file's own draw
# loop, which is not a compromise -- it is the better instrument. It
# prices **the primitive**, so the answer survives whatever #121-#123
# decide the icon cache and the uniform contract look like.
#
# ## What `BeginShaderMode` is, which is the reason for the order axis
#
# `BeginShaderMode` is `rlSetShader(shader.id, shader.locs)`
# (`rcore.c:1070`), and `rlSetShader` **flushes the entire pending render
# batch whenever the program id changes** (`rlgl.h:4598-4608`):
#
#     if (RLGL.State.currentShaderId != id) {
#         rlDrawRenderBatch(RLGL.currentBatch);   // <- the whole frame so far
#         RLGL.State.currentShaderId = id;
#     }
#
# `EndShaderMode` restores the default program and so flushes again. So N
# rows with N distinct icons is **2N batch flushes a frame**, not 2N cheap
# state sets -- but the `if` is an early-out, so rows sharing a program
# and drawn *consecutively* collapse to one flush pair, and a text row
# drawn between two icon rows breaks that. Whether reordering the draws
# is worth doing is therefore a real question with a free answer if it is
# yes, and it is the axis the ticket text does not have.
#
# ## The five orderings, and the trap in the middle of them
#
#   interleaved   what the naive implementation writes: per row, push
#                 uniforms, begin, quad, end, then the row's title text.
#                 2N flushes.
#   grouped-naive the obvious optimisation: one begin/end pair per
#                 distinct program, every icon quad inside it, then every
#                 title. 2K flushes. **It renders the wrong pixels**, and
#                 the pixel section below catches it. Timed anyway,
#                 because "what it would have cost if it were free" is
#                 the number that says whether the correct version is
#                 worth writing.
#   grouped-flush the correct version of that: same shape, with an
#                 explicit `rlDrawRenderBatchActive` after each quad so
#                 it is drawn under its own uniforms. N + 2K flushes
#                 instead of 2N, and identical pixels.
#   grouped-share the case where rows share an icon *and* its state, so
#                 the uniforms hoist out of the loop entirely and one
#                 begin/end covers the whole group. 2K flushes, and the
#                 only arm that is both correct and free.
#   chained       every row a different icon, `BeginShaderMode` called
#                 straight after the previous one with no `EndShaderMode`
#                 between. N+1 flushes rather than 2N, and correct: the
#                 flush inside `rlSetShader` happens *before* the current
#                 id changes, so the pending quad is still drawn under
#                 the program it was queued for.
#
# The trap is worth stating on its own, because it is the thing that
# makes "group the draws" not simply free: **uniforms are not per-draw
# state on this side of rlgl.** `SetShaderValue` issues `glUseProgram`
# and the uniform call immediately (`rcore.c:1383-1387`) while the quads
# sit in a CPU-side vertex buffer that is only submitted on a flush, so
# every quad batched between two flushes renders with the *last*
# uniform values pushed. An icon that spins faster when its row is open
# -- ADR-0023's own motivating example -- has per-row uniform state, and
# therefore cannot be grouped without a flush per row.
#
# ## Two timers, because one of them is structurally blind
#
# `cpu` is the wall time inside the arm's own draw calls, `end_drawing`
# excluded, exactly as `bench/draw_text_bench.cr` measures. It is what
# the frame's CPU budget pays.
#
# `frame` is the whole loop divided by the frame count, `end_drawing`
# and the buffer swap included. It exists because a GL draw call is
# asynchronous: the CPU timer cannot see GPU cost at all, and a shader
# icon's cost is partly GPU. An arm that is cheap on `cpu` and expensive
# on `frame` is GPU-bound, and reporting only `cpu` would have called it
# free. The slow-control section proves both timers can say "slow",
# separately, because a harness that cannot report slow is not evidence
# when it reports fast.
#
# ## What is deliberately not measured
#
# Compilation. `LoadShaderFromMemory` is a `glCompileShader` plus a
# `glLinkProgram` and costs milliseconds, but #121 caches by content
# hash and a cached icon compiles once per process, not once per frame.
# This file compiles its programs before the timing starts, which is the
# shape the feature has.

require "raylib-cr"
require "raylib-cr/rlgl"
require "../src/burl_ui/fonts"
require "raylib-compose/raylib_adapter"
require "../src/burl_ui/settings"
require "../src/burl_ui/picture_atlas"
require "../src/burl_ui/sticker_pictures"

# A frame at 60fps. Every number below is worth reading as a share of
# this, the same way the other two benches here report.
FRAME_BUDGET_MS = 1000.0 / 60.0

# The app's own tree geometry (`app.cr:115,163-164`, `settings.cr:17`),
# so a "row" here is the size of a row there rather than a round number.
ROW_HEIGHT = 22
TEXT_X     = 10
TEXT_TOP   = 10
FONT_SIZE  = Burl::UI::Settings::DEFAULT_FONT_SIZE

# Row counts worth having an answer for:
#
#   10  a small notebook's visible tree
#   20  ADR-0023's own number, and roughly what the 800x450 render
#       harness shows
#   46  a maximised window on a 1080p screen -- (1080 - chrome) / 22
#  100  not realistic, and included precisely for that: a per-row cost
#       that is invisible at 20 and linear at 100 has been measured,
#       whereas one that is invisible at 20 has only been guessed at.
ROW_COUNTS = [10, 20, 46, 100]

# `K` distinct icons cycled across the rows, for the "a handful of
# different icons" case that sits between "everything is a chevron" and
# "every row is unique".
DISTINCT_K = 4

FRAMES = 90
ROUNDS =  7

# Window big enough that every quad is on screen at 100 rows. raylib
# does not cull, so an offscreen row costs the same CPU either way --
# but it costs no *rasterisation*, and half this bench's subject is the
# GPU side. Rows wrap into columns rather than growing the window past
# what a display can hold.
WIN_W        = 1280
WIN_H        = 1024
ROWS_PER_COL = (WIN_H - TEXT_TOP - 8) // ROW_HEIGHT
COL_W        = 300

# ---------------------------------------------------------------------
# The icon shaders.
# ---------------------------------------------------------------------

# `#version 330` is the first line and is not negotiable: raylib prepends
# nothing, and the linked library is built `GRAPHICS_API_OPENGL_33`
# (verified against `libraylib.so.600` itself, not inferred from the
# defaults). The rest of the preamble is raylib's own default-fragment
# contract -- `fragTexCoord`/`fragColor` in, `finalColor` out,
# `texture0`/`colDiffuse` uniforms -- because a fragment-only shader
# links against rlgl's fixed default vertex shader.
#
# The eight-uniform block is ADR-0023 §3's fixed contract, and every one
# of them is *used*: a uniform GLSL optimises away resolves to location
# -1, `SetShaderValue` skips it silently (`rcore.c:1383`), and an icon
# whose uniforms all fold away would make the per-row uniform push look
# free when for a real icon it is not. `#check_locations` asserts all
# eight resolved before any timing runs.
#
# `variant` differs per icon only in a constant. That is enough for
# distinct program *ids*, which is the only property the ordering axis
# depends on, and it deliberately does not make one icon more expensive
# to rasterise than another -- the axis is "how many programs", not "how
# heavy a program".
def icon_source(variant : Int32) : String
  <<-GLSL
  #version 330
  in vec2 fragTexCoord;
  in vec4 fragColor;
  out vec4 finalColor;
  uniform sampler2D texture0;
  uniform vec4 colDiffuse;
  uniform float open;
  uniform float phase;
  uniform float frame;
  uniform float time;
  uniform vec2 size;
  uniform vec4 fg;
  uniform vec4 bg;
  uniform vec4 accent;
  void main() {
      vec2 p = fragTexCoord * 2.0 - 1.0;
      float spin = phase + open * 1.7 + time * 0.001 + frame * 0.0001 + #{variant}.0 * 0.37;
      float c = cos(spin);
      float s = sin(spin);
      vec2 q = vec2(c * p.x - s * p.y, s * p.x + c * p.y);
      float d = abs(q.x) + abs(q.y);
      // The antialias width is one pixel of the slot, which is what
      // `size` is for -- a real use, so the uniform survives compilation.
      float aa = 2.0 / max(size.x, 1.0);
      float m = smoothstep(0.85 + aa, 0.85 - aa, d);
      vec4 tint = mix(fg, accent, 0.5 + 0.5 * s);
      vec4 col = mix(bg, tint, m);
      finalColor = vec4(col.rgb, col.a * m);
  }
  GLSL
end

# One compiled program plus its eight cached uniform locations. #121
# will hold something shaped like this; the point here is that
# `GetShaderLocation` is a driver-side string lookup
# (`rlgl.h:4483-4491`) and doing it per row per frame would be a cost
# the feature has no reason to pay, so measuring it that way would
# measure a mistake rather than the primitive.
struct Icon
  getter shader : Raylib::Shader
  getter locs : Array(Int32)

  UNIFORMS = %w[open phase frame time size fg bg accent]

  def initialize(@shader : Raylib::Shader)
    @locs = UNIFORMS.map { |n| Raylib.get_shader_location(@shader, n) }
  end

  def missing : Array(String)
    UNIFORMS.zip(@locs).select { |(_, l)| l < 0 }.map { |(n, _)| n }
  end
end

# Compile, and gate on **both** conditions. `IsShaderValid` is
# `(id > 0) && (locs != NULL)` (`rcore.c:1320`), which catches a compile
# error -- but a *link* error makes `rlLoadShaderProgram` hand back
# `RLGL.State.defaultShaderId` (`rlgl.h:4307-4312`) with the shared
# default locs, and `IsShaderValid` then says true about a shader that is
# not yours. A fragment-only icon linking against a fixed vertex shader
# is exactly where link errors live, so the id comparison is the half of
# the gate that matters here.
def compile_icon(variant : Int32) : Icon
  shader = Raylib.load_shader_from_memory(Pointer(UInt8).null, icon_source(variant))
  unless Raylib.shader_valid?(shader) && shader.id != RLGL.get_shader_id_default
    # Unload even on failure: `LoadShaderFromMemory` calloc's a locs
    # array on the failure path (`rcore.c:1261-1265`) and dropping the
    # struct leaks it. `UnloadShader`'s own guard is what makes this safe
    # to call on a default-id shader.
    Raylib.unload_shader(shader)
    Raylib.close_window
    abort "icon shader #{variant} did not compile or did not link (id=#{shader.id})"
  end
  Icon.new(shader)
end

# ---------------------------------------------------------------------
# The workload: one frame's worth of tree rows.
# ---------------------------------------------------------------------

TITLES = %w[
  Storage engine Getting started Release notes Design mockups Frame budget
  Shader icons Attachments Wiki links Markdown Outline Sync Merkle diff
  Settings panel Keyboard map Render harness Golden images Tickets ADRs
]

record Row,
  slot_x : Float32,
  title_x : Float32,
  y : Float32,
  marker : String,
  title : String,
  icon : Int32,
  open : Float32,
  phase : Float32

def build_rows(n : Int32, font : Raylib::Font, distinct : Int32) : Array(Row)
  rng = Random.new(125)
  Array(Row).new(n) do |i|
    col = i // ROWS_PER_COL
    depth = i % 4
    indent = "  " * depth
    expanded = (i % 3) != 2
    marker = expanded ? "v " : "> "
    slot_x = (TEXT_X + col * COL_W).to_f32 +
             RaylibCompose.pen_advance(font, indent, FONT_SIZE, Burl::UI::Fonts::TEXT_SPACING)
    title_x = (TEXT_X + col * COL_W).to_f32 +
              RaylibCompose.pen_advance(font, indent + marker, FONT_SIZE, Burl::UI::Fonts::TEXT_SPACING)
    Row.new(
      slot_x: slot_x,
      title_x: title_x,
      y: ((i % ROWS_PER_COL) * ROW_HEIGHT + TEXT_TOP).to_f32,
      marker: marker,
      title: TITLES[rng.rand(TITLES.size)],
      # `distinct` icons cycled across rows. Cycled rather than blocked
      # on purpose: a tree whose icons happen to arrive already grouped
      # would make the interleaved arm accidentally cheap.
      icon: distinct <= 1 ? 0 : i % distinct,
      open: expanded ? 1.0_f32 : 0.0_f32,
      phase: (i * 0.31).to_f32,
    )
  end
end

# ---------------------------------------------------------------------
# Drawing primitives shared by every arm.
# ---------------------------------------------------------------------

SPACING = Burl::UI::Fonts::TEXT_SPACING
INK     = Raylib::Color.new(r: 20, g: 20, b: 20, a: 255)
SLOT_W  = FONT_SIZE.to_f32
SLOT_H  = FONT_SIZE.to_f32

# The slot's quad. `DrawTexturePro` over a 1x1 texture rather than
# `DrawRectangle`: raylib's rectangle path uses the shapes texture with a
# sub-pixel source rect, so `fragTexCoord` arrives as an almost-constant
# and every icon would shade flat. `DrawTexturePro` computes UVs from the
# source rectangle over the texture's dimensions, so a (0,0,1,1) source
# on a 1x1 texture gives a clean 0..1 across the quad. Verified by
# rendering it, not by reading it.
@[AlwaysInline]
def icon_quad(tex : Raylib::Texture2D, r : Row)
  Raylib.draw_texture_pro(tex,
    Raylib::Rectangle.new(x: 0f32, y: 0f32, width: 1f32, height: 1f32),
    Raylib::Rectangle.new(x: r.slot_x, y: r.y, width: SLOT_W, height: SLOT_H),
    Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
end

@[AlwaysInline]
def draw_title(font : Raylib::Font, r : Row)
  Raylib.draw_text_ex(font, r.title,
    Raylib::Vector2.new(x: r.title_x, y: r.y), FONT_SIZE.to_f32, SPACING, INK)
end

# ADR-0023 §3's eight uniforms, pushed at every icon every frame. Two of
# them (`open`, `phase`) are per-row; the rest are per-frame constants,
# which is why the "hoisted" arm can exist for the case where the
# per-row ones happen to agree.
#
# Every value is a `Float32` held in a local that outlives the call:
# `pointerof` on a `Float64` hands the driver two halves of a double and
# reads as garbage, and `pointerof` on a temporary is a dangling read.
FG     = StaticArray[0.10f32, 0.10f32, 0.10f32, 1.0f32]
BG     = StaticArray[0.98f32, 0.98f32, 0.98f32, 0.0f32]
ACCENT = StaticArray[0.20f32, 0.45f32, 0.90f32, 1.0f32]
SIZE   = StaticArray[SLOT_W, SLOT_H]

@[AlwaysInline]
def push_uniforms(icon : Icon, open : Float32, phase : Float32, frame : Float32, time : Float32)
  o = open
  p = phase
  f = frame
  t = time
  fg = FG
  bg = BG
  ac = ACCENT
  sz = SIZE
  l = icon.locs
  Raylib.set_shader_value(icon.shader, l[0], pointerof(o), Raylib::ShaderUniformDataType::Float.to_i)
  Raylib.set_shader_value(icon.shader, l[1], pointerof(p), Raylib::ShaderUniformDataType::Float.to_i)
  Raylib.set_shader_value(icon.shader, l[2], pointerof(f), Raylib::ShaderUniformDataType::Float.to_i)
  Raylib.set_shader_value(icon.shader, l[3], pointerof(t), Raylib::ShaderUniformDataType::Float.to_i)
  Raylib.set_shader_value(icon.shader, l[4], sz.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec2.to_i)
  Raylib.set_shader_value(icon.shader, l[5], fg.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec4.to_i)
  Raylib.set_shader_value(icon.shader, l[6], bg.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec4.to_i)
  Raylib.set_shader_value(icon.shader, l[7], ac.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec4.to_i)
end

# ---------------------------------------------------------------------
# The arms.
# ---------------------------------------------------------------------

# Preallocated buckets for the grouped arms. Grouping happens *inside*
# the timed region -- the feature would have to do it every frame, and
# charging the optimisation for its own bookkeeping is the difference
# between a benchmark and an advertisement -- but the arrays themselves
# are allocated once, because a real implementation would keep them too.
BUCKETS = Array(Array(Int32)).new(ROW_COUNTS.max) { [] of Int32 }

@[AlwaysInline]
def bucket_rows(rows : Array(Row), distinct : Int32)
  distinct.times { |k| BUCKETS[k].clear }
  rows.each_with_index { |r, i| BUCKETS[r.icon] << i }
end

# 0. The control: what the tree draws today (`app_draw.cr:282-283`).
# Two `DrawTextEx` per row -- the marker in its slot, then the title.
# One program for the whole frame, so raylib batches every glyph of
# every row into one flush at `EndDrawing`.
def arm_text(font, rows : Array(Row), tex, icons : Array(Icon), frame : Float32)
  rows.each do |r|
    Raylib.draw_text_ex(font, r.marker,
      Raylib::Vector2.new(x: r.slot_x, y: r.y), FONT_SIZE.to_f32, SPACING, INK)
    draw_title(font, r)
  end
end

# 0b. A quad in the slot and no shader at all. The separator between
# "drawing a thing in the slot" and "binding a program to draw it with":
# every shader arm below draws exactly this quad, so anything above this
# line is the shader's, not the quad's.
def arm_quad(font, rows : Array(Row), tex, icons : Array(Icon), frame : Float32)
  rows.each do |r|
    icon_quad(tex, r)
    draw_title(font, r)
  end
end

# 1. Interleaved: the naive implementation. 2N flushes.
def arm_interleaved(font, rows : Array(Row), tex, icons : Array(Icon), frame : Float32)
  rows.each do |r|
    icon = icons[r.icon]
    # Uniforms before `BeginShaderMode`, which is the ordering the
    # frame-effects prototype uses and which is safe because
    # `SetShaderValue` does its own `glUseProgram` and the next batch
    # flush re-issues the current one (`rlgl.h:2983`).
    push_uniforms(icon, r.open, r.phase, frame, frame * 16.6f32)
    Raylib.begin_shader_mode(icon.shader)
    icon_quad(tex, r)
    Raylib.end_shader_mode
    draw_title(font, r)
  end
end

# 1b. Interleaved with no uniforms pushed at all. Not a proposal --
# ADR-0023 §3's contract is eight uniforms -- but the difference between
# this and the arm above *is* the price of the uniform contract, and
# nothing else measures it.
def arm_interleaved_nouni(font, rows : Array(Row), tex, icons : Array(Icon), frame : Float32)
  rows.each do |r|
    Raylib.begin_shader_mode(icons[r.icon].shader)
    icon_quad(tex, r)
    Raylib.end_shader_mode
    draw_title(font, r)
  end
end

# 2. Grouped, naive: one begin/end pair per distinct program, all icons
# before any text. 2K flushes -- and **wrong**, because the uniforms of
# the last row in each group apply to every quad in it. Kept and timed
# because it is the version somebody writes first, and because the gap
# between it and `arm_grouped_flush` is the price of correctness.
def arm_grouped_naive(font, rows : Array(Row), tex, icons : Array(Icon), frame : Float32)
  distinct = icons.size
  bucket_rows(rows, distinct)
  distinct.times do |k|
    idxs = BUCKETS[k]
    next if idxs.empty?
    icon = icons[k]
    Raylib.begin_shader_mode(icon.shader)
    idxs.each do |i|
      r = rows[i]
      push_uniforms(icon, r.open, r.phase, frame, frame * 16.6f32)
      icon_quad(tex, r)
    end
    Raylib.end_shader_mode
  end
  rows.each { |r| draw_title(font, r) }
end

# 3. Grouped, correct: same shape, with an explicit batch flush after
# each quad so it is drawn under its own uniforms. N + 2K flushes rather
# than 2N -- which is not obviously a win once N is much larger than K,
# and that is the point of measuring it.
def arm_grouped_flush(font, rows : Array(Row), tex, icons : Array(Icon), frame : Float32)
  distinct = icons.size
  bucket_rows(rows, distinct)
  distinct.times do |k|
    idxs = BUCKETS[k]
    next if idxs.empty?
    icon = icons[k]
    Raylib.begin_shader_mode(icon.shader)
    idxs.each do |i|
      r = rows[i]
      push_uniforms(icon, r.open, r.phase, frame, frame * 16.6f32)
      icon_quad(tex, r)
      RLGL.draw_render_batch_active
    end
    Raylib.end_shader_mode
  end
  rows.each { |r| draw_title(font, r) }
end

# 4. Grouped with the uniforms hoisted: the case where every row sharing
# an icon also shares its state, so one push covers the group. 2K
# flushes and correct. This is the ceiling on what grouping can buy, and
# it is only reachable for icons that do not animate per row -- which
# rules out ADR-0023's own "spins faster when the row is open".
def arm_grouped_share(font, rows : Array(Row), tex, icons : Array(Icon), frame : Float32)
  distinct = icons.size
  bucket_rows(rows, distinct)
  distinct.times do |k|
    idxs = BUCKETS[k]
    next if idxs.empty?
    icon = icons[k]
    push_uniforms(icon, 1.0f32, 0.0f32, frame, frame * 16.6f32)
    Raylib.begin_shader_mode(icon.shader)
    idxs.each { |i| icon_quad(tex, rows[i]) }
    Raylib.end_shader_mode
  end
  rows.each { |r| draw_title(font, r) }
end

# 5. Chained: icons first, in row order, with `BeginShaderMode` called
# straight after the previous one and a single `EndShaderMode` at the
# end. N+1 flushes instead of 2N and correct even with per-row uniforms,
# because `rlSetShader` flushes *before* it changes the current id, so
# the pending quad still draws under the program it was queued for.
def arm_chained(font, rows : Array(Row), tex, icons : Array(Icon), frame : Float32)
  rows.each do |r|
    icon = icons[r.icon]
    push_uniforms(icon, r.open, r.phase, frame, frame * 16.6f32)
    Raylib.begin_shader_mode(icon.shader)
    icon_quad(tex, r)
  end
  Raylib.end_shader_mode
  rows.each { |r| draw_title(font, r) }
end

alias Arm = Proc(Raylib::Font, Array(Row), Raylib::Texture2D, Array(Icon), Float32, Nil)

# ---------------------------------------------------------------------
# Harness.
# ---------------------------------------------------------------------

# Mesa reads this at context creation, so it has to be set before
# `InitWindow`. Without it a compositor or driver that forces vsync pins
# every `frame` number at 16.67 ms and the GPU-side timer measures the
# refresh rate instead of the work. The null arm's frame time is checked
# against that below, so a driver that ignores this is reported rather
# than silently believed.
ENV["vblank_mode"] = "0"

# Mesa's on-disk shader cache would turn the compile-on-select timing
# (the chrome section) into a cache read on every run after the first.
# Off unless the caller has said otherwise, so the default number is a
# real compile and link; `MESA_SHADER_CACHE_DISABLE=false` measures the
# warm case. Read at context creation, so it is set here.
ENV["MESA_SHADER_CACHE_DISABLE"] ||= "true"

# raylib's own INFO banner is left on for exactly one call, because it
# is the only thing in reach that names the GL vendor and renderer --
# and this bench's answer depends on which one is under it. An
# Xvfb/llvmpipe run and a real GPU run are different numbers and neither
# is wrong; a run whose output does not say which it was is useless.
# raylib has no accessor for the strings (they are logged and freed) and
# `SetTraceLogCallback` is not bound by raylib-cr, so this is the
# available answer rather than the tidy one.
Raylib.set_trace_log_level(Raylib::TraceLogLevel::Info)
Raylib.init_window(WIN_W, WIN_H, "burl shader-icon bench")
Raylib.set_trace_log_level(Raylib::TraceLogLevel::Warning)
Raylib.set_target_fps(0)

font = Burl::UI::Fonts.load
if font.base_size != Burl::UI::Fonts::BASE_FONT_SIZE
  STDERR.puts "warning: BURL_UI_FONT_PATH did not resolve; benching raylib's built-in"
  STDERR.puts "         bitmap font. Run this inside `nix develop .#ui`."
end

img = Raylib.gen_image_color(1, 1, Raylib::WHITE)
white = Raylib.load_texture_from_image(img)
Raylib.unload_image(img)

puts
puts "burl shader-icon bench -- ticket #125, ADR-0023 Consequences"
puts "rlgl GL version enum #{RLGL.get_version}, window #{WIN_W}x#{WIN_H}, " \
     "font #{FONT_SIZE}px (base #{font.base_size})"
puts "#{FRAMES} frames x #{ROUNDS} rounds per arm, order alternated"
puts "frame budget at 60fps: #{"%.2f" % FRAME_BUDGET_MS} ms"
puts

# The programs. `MAX_DISTINCT` of them so the "every row is a different
# icon" arm at the largest row count has one each.
MAX_DISTINCT = ROW_COUNTS.max
puts "compiling #{MAX_DISTINCT} distinct icon programs..."
compile_started = Time.instant
ICONS = Array(Icon).new(MAX_DISTINCT) { |i| compile_icon(i) }
compile_ms = (Time.instant - compile_started).total_milliseconds
puts "  #{"%.1f" % compile_ms} ms total, #{"%.2f" % (compile_ms / MAX_DISTINCT)} ms per program"
puts "  (not in any timing below: #121 caches compiled programs, so this" \
     " is a once-per-process cost)"

missing = ICONS.first.missing
if missing.empty?
  puts "  all #{Icon::UNIFORMS.size} uniforms resolved to real locations"
else
  puts "  WARNING: #{missing.join(", ")} resolved to -1 -- SetShaderValue will"
  puts "           skip them and the uniform cost below is understated"
end
puts

# --- correctness before any timing --------------------------------------
#
# Three claims have to hold before a timing table means anything:
#
#   * every arm actually paints its slots. A shader arm that draws
#     nothing is fast for the wrong reason, and a link failure that
#     slipped past the gate would look exactly like that.
#   * the reordered arms paint the *same* pixels as the interleaved one.
#     Nothing overlaps, so a correct reordering cannot change a pixel;
#     an incorrect one changes many. This is the check that catches
#     `arm_grouped_naive`, and it caught it.
#   * the K-distinct arm paints something different from the 1-icon arm,
#     which is what proves the K programs are genuinely different rather
#     than K handles on one.

# Every correctness frame, written raw (RGBA, WIN_W by WIN_H) to
# `BURL_BENCH_FRAMES_DIR` as frame-NNN.rgba in the order they are drawn,
# when that is set (plan 1857, DESKGPU). Two runs that wrote the same
# files drew the same frames: it is how the headless EGL run is checked
# against the windowed one.
module KeptFrames
  @@count = 0

  def self.keep(bytes : Bytes) : Bytes
    if dir = ENV["BURL_BENCH_FRAMES_DIR"]?
      File.write(File.join(dir, "frame-%03d.rgba" % @@count), bytes)
      @@count += 1
    end
    bytes
  end
end

def render_arm(font, rows, tex, icons, arm : Arm) : Bytes
  target = Raylib.load_render_texture(WIN_W, WIN_H)
  Raylib.begin_texture_mode(target)
  Raylib.clear_background(Raylib::RAYWHITE)
  arm.call(font, rows, tex, icons, 7.0f32)
  Raylib.end_texture_mode
  image = Raylib.load_image_from_texture(target.texture)
  bytes = Bytes.new(image.data.as(UInt8*), WIN_W * WIN_H * 4)
  copy = Bytes.new(bytes.size)
  bytes.copy_to(copy)
  Raylib.unload_image(image)
  Raylib.unload_render_texture(target)
  KeptFrames.keep(copy)
end

def differing(a : Bytes, b : Bytes) : Int32
  n = 0
  i = 0
  while i < a.size
    n += 1 if a[i] != b[i]
    i += 1
  end
  n
end

# Where two frames differ, as "x0..x1 x y0..y1" in screen coordinates,
# or nil when they match. A render texture reads back bottom row first
# (GL's origin), so image row r is screen row WIN_H - 1 - r.
def differing_box(a : Bytes, b : Bytes) : String?
  x0, y0, x1, y1 = WIN_W, WIN_H, -1, -1
  WIN_H.times do |r|
    WIN_W.times do |x|
      i = (r * WIN_W + x) * 4
      next if a[i] == b[i] && a[i + 1] == b[i + 1] && a[i + 2] == b[i + 2] && a[i + 3] == b[i + 3]
      y = WIN_H - 1 - r
      x0 = {x0, x}.min
      x1 = {x1, x}.max
      y0 = {y0, y}.min
      y1 = {y1, y}.max
    end
  end
  x1 < 0 ? nil : "#{x0}..#{x1} x #{y0}..#{y1}"
end

def non_background(a : Bytes) : Int32
  n = 0
  i = 0
  while i < a.size
    n += 1 if a[i] != 245u8 || a[i + 1] != 245u8 || a[i + 2] != 245u8
    i += 4
  end
  n
end

# ---------------------------------------------------------------------
# The measurement.
# ---------------------------------------------------------------------
#
# Three defences, all of them things this measurement wave has watched
# bite somebody:
#
#   * **Arm order is alternated.** Running the same arm first in every
#     round produced a 9% apparent speedup elsewhere in this wave on an
#     operation the change could not touch. Odd rounds run the ladder
#     backwards, so drift over the run cannot be read as a difference
#     between arms.
#   * **A null operation runs beside every arm.** `#null_batch` draws a
#     fixed count of rectangles in a corner, shares no shader, no
#     texture and no row data, and is measured once per arm per round.
#     Its spread is the error bar. If the null moves as much as the arms
#     do, the honest answer is "too noisy", not a small number.
#   * **Every number carries its spread.** Min/median/max across rounds.
#     A delta smaller than the spread is unresolvable and is reported as
#     such rather than rounded into a claim.

NULL_RECTS = 1500

def null_batch
  NULL_RECTS.times do |i|
    Raylib.draw_rectangle(900 + (i % 300), 700 + (i // 300) % 300, 3, 2,
      Raylib::Color.new(r: 210, g: 210, b: 210, a: 255))
  end
end

# Returns {cpu ms/frame, whole-frame ms/frame}. `cpu` excludes
# `end_drawing` because the swap is identical across arms and would bury
# the difference; `frame` includes it because a GL draw call is
# asynchronous and the CPU timer cannot see the GPU at all.
def time_one(&block) : {Float64, Float64}
  inside = Time::Span.zero
  wall_started = Time.instant
  FRAMES.times do |f|
    Raylib.begin_drawing
    Raylib.clear_background(Raylib::RAYWHITE)
    started = Time.instant
    yield f.to_f32
    inside += Time.instant - started
    Raylib.end_drawing
  end
  wall = Time.instant - wall_started
  {inside.total_milliseconds / FRAMES, wall.total_milliseconds / FRAMES}
end

def stats(xs : Array(Float64))
  s = xs.sort
  {s.first, s[s.size // 2], s.last}
end

# The arm ladder, per row count. `icons_for` decides how many distinct
# programs the arm sees, which is the second axis: 1 (every row the same
# icon), K (a handful), N (every row different).
# `flushes` is the count of `rlDrawRenderBatch` calls the arm forces per
# frame, worked out from `rlgl.h:4598-4608` rather than measured -- rlgl
# exposes no counter. It is in the table because it is the model the
# timings either confirm or refute, and a model that is never written
# down cannot be refuted. Every arm also pays one final flush at
# `EndDrawing`, counted here.
record ArmSpec, name : String, flushes : Int32, distinct : Int32, fn : Arm

def ladder(n : Int32) : Array(ArmSpec)
  k = DISTINCT_K
  [
    ArmSpec.new("text marker (control, today)", 1, 1, Arm.new { |f, r, t, i, fr| arm_text(f, r, t, i, fr) }),
    ArmSpec.new("quad in slot, no shader", 1, 1, Arm.new { |f, r, t, i, fr| arm_quad(f, r, t, i, fr) }),
    ArmSpec.new("1 icon  interleaved", 2 * n + 1, 1, Arm.new { |f, r, t, i, fr| arm_interleaved(f, r, t, i, fr) }),
    ArmSpec.new("1 icon  interleaved, no uniforms", 2 * n + 1, 1, Arm.new { |f, r, t, i, fr| arm_interleaved_nouni(f, r, t, i, fr) }),
    ArmSpec.new("1 icon  grouped, naive (WRONG)", 3, 1, Arm.new { |f, r, t, i, fr| arm_grouped_naive(f, r, t, i, fr) }),
    ArmSpec.new("1 icon  grouped + flush", n + 3, 1, Arm.new { |f, r, t, i, fr| arm_grouped_flush(f, r, t, i, fr) }),
    ArmSpec.new("1 icon  grouped, uniforms hoisted", 3, 1, Arm.new { |f, r, t, i, fr| arm_grouped_share(f, r, t, i, fr) }),
    ArmSpec.new("#{k} icons interleaved", 2 * n + 1, k, Arm.new { |f, r, t, i, fr| arm_interleaved(f, r, t, i, fr) }),
    ArmSpec.new("#{k} icons grouped + flush", n + 2 * k + 1, k, Arm.new { |f, r, t, i, fr| arm_grouped_flush(f, r, t, i, fr) }),
    ArmSpec.new("#{k} icons grouped, hoisted", 2 * k + 1, k, Arm.new { |f, r, t, i, fr| arm_grouped_share(f, r, t, i, fr) }),
    ArmSpec.new("N icons interleaved (all distinct)", 2 * n + 1, n, Arm.new { |f, r, t, i, fr| arm_interleaved(f, r, t, i, fr) }),
    ArmSpec.new("N icons chained (no End between)", n + 2, n, Arm.new { |f, r, t, i, fr| arm_chained(f, r, t, i, fr) }),
  ]
end

# One entry per (row count, arm) so the summary at the bottom can be
# assembled without re-running anything.
results = {} of {Int32, String} => {Array(Float64), Array(Float64)}
null_samples = [] of Float64
null_frames = [] of Float64

ROW_COUNTS.each do |n|
  specs = ladder(n)
  rows_for = {} of Int32 => Array(Row)
  specs.each { |s| rows_for[s.distinct] ||= build_rows(n, font, s.distinct) }
  icons_for = {} of Int32 => Array(Icon)
  specs.each { |s| icons_for[s.distinct] ||= ICONS.first(s.distinct) }

  puts "=" * 100
  puts "#{n} visible rows  (#{(n + ROWS_PER_COL - 1) // ROWS_PER_COL} column#{(n > ROWS_PER_COL) ? "s" : ""})"
  puts "=" * 100

  # --- pixels ---
  #
  # Each claim is stated as an expectation and then checked, rather than
  # printing a diff count and leaving the reader to decide what it should
  # have been. Two of the arms are *supposed* to render differently --
  # the no-uniform arm leaves every uniform at zero and the hoisted arm
  # deliberately gives every row the same state -- and an unlabelled
  # "differs" next to those would make the one that matters
  # (`grouped, naive`) look like more of the same.
  reference = render_arm(font, rows_for[1], white, icons_for[1], specs[2].fn)
  ref_ink = non_background(reference)
  control_img = render_arm(font, rows_for[1], white, icons_for[1], specs[0].fn)
  puts "pixels: 1-icon interleaved paints #{ref_ink} non-background pixels " \
       "(text control: #{non_background(control_img)})"
  if ref_ink < n * 20
    abort "the shader arms are not painting: #{ref_ink} pixels for #{n} rows -- " \
          "a shader arm that draws nothing is fast for the wrong reason"
  end

  # {arm, what it is compared against, must it match?, why}
  claims = [
    {3, 2, false, "no uniforms pushed -- every uniform reads 0, so of course it differs"},
    {4, 2, false, "THE TRAP: one begin/end batches every quad, so all of them take the LAST row's uniforms"},
    {5, 2, true, "grouped + an explicit flush per quad must be pixel-identical to interleaved"},
    {6, 2, false, "uniforms hoisted -- every row is given the same state on purpose"},
    {8, 7, true, "#{DISTINCT_K} icons grouped + flush must match #{DISTINCT_K} icons interleaved"},
    {11, 10, true, "chained begins must match all-distinct interleaved"},
  ]
  claims.each do |(ai, ri, must_match, why)|
    a = specs[ai]
    r = specs[ri]
    ai_img = render_arm(font, rows_for[a.distinct], white, icons_for[a.distinct], a.fn)
    ri_img = ri == 2 ? reference : render_arm(font, rows_for[r.distinct], white, icons_for[r.distinct], r.fn)
    d = differing(ai_img, ri_img)
    ok = must_match ? d.zero? : d > 0
    puts "  %-36s %-4s %s" % [
      a.name, ok ? "ok" : "FAIL",
      d.zero? ? "identical to `#{r.name}`" : "#{d} bytes differ from `#{r.name}`",
    ]
    puts "  %-36s      #{why}" % ""
  end

  kd = differing(render_arm(font, rows_for[DISTINCT_K], white, icons_for[DISTINCT_K], specs[7].fn), reference)
  puts "  %-36s %-4s %s" % ["#{DISTINCT_K} icons interleaved", kd.zero? ? "FAIL" : "ok",
                            kd.zero? ? "identical to the 1-icon arm -- the programs are not distinct!" : "#{kd} bytes differ from the 1-icon arm, as they must"]
  puts

  # --- warm: first frame pays the batch's first flush and any paging ---
  Raylib.begin_drawing
  Raylib.clear_background(Raylib::RAYWHITE)
  specs.each { |s| s.fn.call(font, rows_for[s.distinct], white, icons_for[s.distinct], 1.0f32) }
  null_batch
  Raylib.end_drawing

  # --- timing ---
  cpu = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
  frame = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }

  ROUNDS.times do |round|
    order = round.odd? ? specs.reverse : specs
    order.each do |s|
      nc, nf = time_one { |_| null_batch }
      null_samples << nc
      null_frames << nf
      c, w = time_one { |fr| s.fn.call(font, rows_for[s.distinct], white, icons_for[s.distinct], fr) }
      cpu[s.name] << c
      frame[s.name] << w
    end
  end

  specs.each { |s| results[{n, s.name}] = {cpu[s.name], frame[s.name]} }

  base = stats(cpu[specs.first.name])[1]
  base_frame = stats(frame[specs.first.name])[1]
  null_spread = stats(null_samples.last(specs.size * ROUNDS))
  spread = null_spread[2] - null_spread[0]

  # `~` marks a delta this run cannot resolve, and the test behind it is
  # the **paired** one rather than the null's spread. The null is a
  # proxy with a scale problem: an absolute spread grows with the
  # magnitude of whatever produced it, and 1500 rectangles are an order
  # of magnitude more work than ten rows of anything, so at the small row
  # counts "the null spread exceeds the delta" would mark everything
  # unresolvable including differences that are visibly consistent. The
  # scale-matched instrument is the sign of the per-round paired
  # difference: same units, same magnitude, same ambient load, no proxy
  # step. A delta that has the same sign in every one of the ROUNDS
  # pairs is resolved; one that changes sign is not, whatever its
  # magnitude. The null's spread is still printed underneath, because it
  # is what says whether the machine was quiet enough for any of this.
  puts "  %-36s %-6s %s" % ["arm", "flush", "  cpu min   med   max  | vs control | us/row | frame med  vs ctl"]
  specs.each do |s|
    lo, med, hi = stats(cpu[s.name])
    _flo, fmed, _fhi = stats(frame[s.name])
    delta = med - base
    per_row = delta * 1000.0 / n
    wins = cpu[specs.first.name].zip(cpu[s.name]).count { |(a, b)| a > b }
    mark = (wins.zero? || wins == ROUNDS) ? " " : "~"
    puts "  %-36s %-6d %6.3f %6.3f %6.3f |%s%+8.3f | %6.1f | %8.3f %+8.3f" % [
      s.name, s.flushes, lo, med, hi, mark, delta, per_row, fmed, fmed - base_frame,
    ]
  end
  nlo, nmed, nhi = null_spread
  puts "  %-36s %-6d %6.3f %6.3f %6.3f |  spread %.3f ms -- ambient noise; `~` marks a delta whose per-round sign flips" % [
    "NULL #{NULL_RECTS} x draw_rectangle", 1, nlo, nmed, nhi, spread,
  ]
  nfl, _, nfh = stats(null_frames.last(specs.size * ROUNDS))
  if (nfl - FRAME_BUDGET_MS).abs < 0.8 && (nfh - FRAME_BUDGET_MS).abs < 0.8
    puts "  WARNING: the null arm's frame time is pinned at #{"%.2f" % nmed} ms -- this run is"
    puts "           vsync-limited and every `frame` column above measures the refresh"
    puts "           rate rather than the work. The `cpu` columns are unaffected."
  end
  puts

  # The model, tested. Every arm's flush count is known in advance from
  # rlgl's source, so if the batch flush really is what a shader icon
  # costs then each arm's delta over the control should be proportional
  # to its flush count and to nothing else -- and one number, the cost of
  # a flush, should predict all twelve rows of the table above.
  #
  # This is the same move `bench/draw_text_bench.cr` makes with `s`, the
  # cost of one glyph-index scan: a per-unit price is what converts a
  # future profile's "N ms in the tree" into "the tree draws C icons",
  # and it is what makes the answer survive a different row count, a
  # different icon count and a different machine.
  #
  # Least squares through the origin, over the eleven non-control arms:
  # a flush count of one is the control's own single flush at
  # `EndDrawing`, so `x` is the *extra* flushes and the fit is forced
  # through (0, 0) rather than given a free intercept to absorb a
  # misspecified model with.
  sx2 = 0.0
  sxy_cpu = 0.0
  sxy_frame = 0.0
  specs.each_with_index do |s, si|
    next if si.zero?
    x = (s.flushes - 1).to_f
    sx2 += x * x
    sxy_cpu += x * (stats(cpu[s.name])[1] - base)
    sxy_frame += x * (stats(frame[s.name])[1] - base_frame)
  end
  cpu_per_flush = sxy_cpu / sx2 * 1000.0
  frame_per_flush = sxy_frame / sx2 * 1000.0
  puts "  one batch flush, fitted across all eleven arms: " \
       "%.2f us cpu, %.2f us frame" % [cpu_per_flush, frame_per_flush]
  puts "  residuals (measured - predicted), frame, us:"
  specs.each_with_index do |s, si|
    next if si.zero?
    x = (s.flushes - 1).to_f
    predicted = x * frame_per_flush / 1000.0
    actual = stats(frame[s.name])[1] - base_frame
    puts "    %-36s %+8.1f  (%d extra flushes)" % [s.name, (actual - predicted) * 1000.0, s.flushes - 1]
  end
  puts

  # Paired differences, the scale-matched noise floor: same units, same
  # magnitude, same ambient load, no proxy step. The null's absolute
  # spread grows with whatever produced it, so "the null spread exceeds
  # the delta" is suggestive; a paired per-round difference is not. The
  # *sign* is the part that survives contention -- load inflates both
  # arms and widens the spread but does not systematically reverse an
  # ordering.
  puts "  paired per-round differences vs the text control (control - arm), cpu:"
  specs.each_with_index do |s, si|
    next if si.zero?
    diffs = cpu[specs.first.name].zip(cpu[s.name]).map { |a, b| a - b }
    puts "    %-36s mean %+7.3f  min %+7.3f  max %+7.3f  | control slower in %d/%d" % [
      s.name, diffs.sum / diffs.size, diffs.min, diffs.max, diffs.count(&.positive?), diffs.size,
    ]
  end
  puts
end

# ---------------------------------------------------------------------
# Chrome plus rows -- plan 186 slice 11, ADR-0024 §6.
# ---------------------------------------------------------------------
#
# ADR-0024 §6: "#146 extends `ui/bench/shader_icon_bench.cr` to
# chrome-plus-rows, and the number goes in the ticket before decoration
# is anything's default." Edges first, because D2 rules edges first: the
# eight edges below are the ones a person decorates before anything else,
# at the rectangles burl's own manifest records at 1280x800 (d8e773cc):
#
#   divider               379,0    2x780   transclusion-embed-kinds-a
#   context.rule         1059,0    1x780   (same)
#   footer.rule             0,780 1280x1   (same)
#   context.header_rule  1060,22   220x1   (same)
#   panel.file_browser.border, four edges   inapp-open-held-behind
#     400,240 480x1 / 400,539 480x1 / 400,241 1x298 / 879,241 1x298
#
# **Each edge paints a band wider than its line**, as ruled 2026-09-25
# ("an edge's paint band may be wider than the drawn line"). How much
# wider was ruled 2026-11-24: 3 px (REVIEW 1727 Q1). EDGE_BAND_W is a
# constant so the number can be re-run at another width.
#
# The rows are the 1280x800 tree's: (780 - 10) / 22 = 35 visible rows.
#
# **Ground (pane fills) is not measured here** (coordinator, 2026-10-06):
# it is D2's second material, a few large quads rather than many thin
# ones, and its cost is fill rate. The grounds section, after compile on
# select, prices it (plan 1857 G1).
#
# The uniform push is ADR-0024 §2's universal set -- frame, time,
# resolution, fg, bg, accent -- and `resolution` is each edge's OWN band,
# which is exactly what makes one shared shader ungroupable without a
# flush per edge: the same trap `arm_grouped_naive` has with `open`.

# Ruled 2026-11-24 (Paul, REVIEW 1727 Q1): a 3 px band centered on the
# 1 px line. `EdgeBand::WIDTH` is the shipped number; this stays a bench
# constant so the figure can be re-run at another width, and the line
# below quotes it. It was 8 until then, the pick target's width.
EDGE_BAND_W   =  3
CHROME_ROWS   = 35
EDGE_INK      = Raylib::Color.new(r: 200, g: 200, b: 200, a: 255)
EDGE_UNIFORMS = %w[frame time resolution fg bg accent]

record Edge, name : String, x : Int32, y : Int32, w : Int32, h : Int32 do
  def vertical? : Bool
    h > w
  end

  # The drawn line, as burl draws it today.
  def line : Raylib::Rectangle
    Raylib::Rectangle.new(x: x.to_f32, y: y.to_f32, width: w.to_f32, height: h.to_f32)
  end

  # The paint band: the thin dimension widened to EDGE_BAND_W about the
  # line's centre.
  def band : Raylib::Rectangle
    if vertical?
      cx = x + w / 2.0
      Raylib::Rectangle.new(x: (cx - EDGE_BAND_W / 2.0).to_f32, y: y.to_f32,
        width: EDGE_BAND_W.to_f32, height: h.to_f32)
    else
      cy = y + h / 2.0
      Raylib::Rectangle.new(x: x.to_f32, y: (cy - EDGE_BAND_W / 2.0).to_f32,
        width: w.to_f32, height: EDGE_BAND_W.to_f32)
    end
  end
end

EDGES = [
  Edge.new("divider", 379, 0, 2, 780),
  Edge.new("context.rule", 1059, 0, 1, 780),
  Edge.new("footer.rule", 0, 780, 1280, 1),
  Edge.new("context.header_rule", 1060, 22, 220, 1),
  Edge.new("panel.file_browser.border", 400, 240, 480, 1),
  Edge.new("panel.file_browser.border", 400, 539, 480, 1),
  Edge.new("panel.file_browser.border", 400, 241, 1, 298),
  Edge.new("panel.file_browser.border", 879, 241, 1, 298),
]

# An edge with character, ADR-0024's own words for AC 2: "not perfectly
# straight and has grain". Every universal uniform is used, so none folds
# away to -1 and the push is priced at its full size (the same reason
# `icon_source` uses all eight). `variant` changes only a constant, so a
# distinct variant is a distinct program id at equal raster cost.
def edge_source(variant : Int32) : String
  <<-GLSL
  #version 330
  in vec2 fragTexCoord;
  in vec4 fragColor;
  out vec4 finalColor;
  uniform sampler2D texture0;
  uniform vec4 colDiffuse;
  uniform float frame;
  uniform float time;
  uniform vec2 resolution;
  uniform vec4 fg;
  uniform vec4 bg;
  uniform vec4 accent;
  float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
  void main() {
      vec2 px = fragTexCoord * resolution;
      bool vertical = resolution.y > resolution.x;
      float along = vertical ? px.y : px.x;
      float across = vertical ? fragTexCoord.x : fragTexCoord.y;
      float wobble = 0.5 + 0.12 * sin(along * 0.05 + time * 0.5 + #{variant}.0 * 0.7)
                         + 0.06 * sin(along * 0.13 + frame * 0.001);
      float grain = hash(floor(px) + #{variant}.0);
      float ink = smoothstep(0.22, 0.0, abs(across - wobble)) * (0.7 + 0.3 * grain);
      vec4 col = mix(bg, mix(fg, accent, 0.15 * grain), ink);
      finalColor = vec4(col.rgb, ink);
  }
  GLSL
end

struct EdgeShader
  getter shader : Raylib::Shader
  getter locs : Array(Int32)

  def initialize(@shader : Raylib::Shader)
    @locs = EDGE_UNIFORMS.map { |n| Raylib.get_shader_location(@shader, n) }
  end
end

# The same two-condition gate as `compile_icon`, for the same reason: a
# link error hands back the default program with the default locs.
def compile_edge(variant : Int32) : EdgeShader
  shader = Raylib.load_shader_from_memory(Pointer(UInt8).null, edge_source(variant))
  unless Raylib.shader_valid?(shader) && shader.id != RLGL.get_shader_id_default
    Raylib.unload_shader(shader)
    Raylib.close_window
    abort "edge shader #{variant} did not compile or did not link (id=#{shader.id})"
  end
  EdgeShader.new(shader)
end

EDGE_FG = StaticArray[0.31f32, 0.31f32, 0.31f32, 1.0f32]
EDGE_BG = StaticArray[0.96f32, 0.96f32, 0.96f32, 0.0f32]

@[AlwaysInline]
def push_edge_uniforms(es : EdgeShader, band : Raylib::Rectangle, frame : Float32, time : Float32)
  f = frame
  t = time
  res = StaticArray[band.width, band.height]
  fg = EDGE_FG
  bg = EDGE_BG
  ac = ACCENT
  l = es.locs
  Raylib.set_shader_value(es.shader, l[0], pointerof(f), Raylib::ShaderUniformDataType::Float.to_i)
  Raylib.set_shader_value(es.shader, l[1], pointerof(t), Raylib::ShaderUniformDataType::Float.to_i)
  Raylib.set_shader_value(es.shader, l[2], res.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec2.to_i)
  Raylib.set_shader_value(es.shader, l[3], fg.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec4.to_i)
  Raylib.set_shader_value(es.shader, l[4], bg.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec4.to_i)
  Raylib.set_shader_value(es.shader, l[5], ac.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec4.to_i)
end

@[AlwaysInline]
def band_quad(tex : Raylib::Texture2D, rect : Raylib::Rectangle)
  Raylib.draw_texture_pro(tex,
    Raylib::Rectangle.new(x: 0f32, y: 0f32, width: 1f32, height: 1f32),
    rect, Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
end

# The pinned clock: seconds as a function of the frame number, which is
# `App#elapsed` under `BURL_UI_FRAME_TIME` (#268) -- so an animated edge
# draws the same pixels for the same frame on every run. Fixed-step
# animation costs the draw exactly what a still edge costs; what it adds
# in the app is a repaint every frame (the composite gate, #324/#326),
# which this bench cannot see and does not claim to.
@[AlwaysInline]
def pinned_time(frame : Float32) : Float32
  frame / 60f32
end

EDGE_SHADERS = [] of EdgeShader

# The arms. Every one draws the same 35 tree rows as today's text, so
# the rows are the constant and the edges are the variable, except the
# last arm, which decorates both.
def chrome_rows_text(font, rows : Array(Row))
  rows.each do |r|
    Raylib.draw_text_ex(font, r.marker,
      Raylib::Vector2.new(x: r.slot_x, y: r.y), FONT_SIZE.to_f32, SPACING, INK)
    draw_title(font, r)
  end
end

# c0. Today: the edges as burl draws them, plain rectangles.
def chrome_control(font, rows, icon_rows, tex, frame : Float32)
  chrome_rows_text(font, rows)
  EDGES.each { |e| Raylib.draw_rectangle_rec(e.line, EDGE_INK) }
end

# c1. The bands drawn, no shader: what the wider band costs as geometry.
def chrome_bands_plain(font, rows, icon_rows, tex, frame : Float32)
  chrome_rows_text(font, rows)
  EDGES.each { |e| band_quad(tex, e.band) }
end

# c2. One shader on every edge, begin/end per edge. 2E flushes.
def chrome_shared_interleaved(font, rows, icon_rows, tex, frame : Float32)
  chrome_rows_text(font, rows)
  es = EDGE_SHADERS[0]
  EDGES.each do |e|
    b = e.band
    push_edge_uniforms(es, b, frame, frame * 16.6f32)
    Raylib.begin_shader_mode(es.shader)
    band_quad(tex, b)
    Raylib.end_shader_mode
  end
end

# c3. One shader, one begin/end: WRONG, every band takes the last edge's
# `resolution`. Timed because it is what somebody writes first.
def chrome_shared_naive(font, rows, icon_rows, tex, frame : Float32)
  chrome_rows_text(font, rows)
  es = EDGE_SHADERS[0]
  Raylib.begin_shader_mode(es.shader)
  EDGES.each do |e|
    b = e.band
    push_edge_uniforms(es, b, frame, frame * 16.6f32)
    band_quad(tex, b)
  end
  Raylib.end_shader_mode
end

# c4. One shader, one begin/end, a flush per edge: correct. E+2 flushes.
def chrome_shared_flush(font, rows, icon_rows, tex, frame : Float32)
  chrome_rows_text(font, rows)
  es = EDGE_SHADERS[0]
  Raylib.begin_shader_mode(es.shader)
  EDGES.each do |e|
    b = e.band
    push_edge_uniforms(es, b, frame, frame * 16.6f32)
    band_quad(tex, b)
    RLGL.draw_render_batch_active
  end
  Raylib.end_shader_mode
end

# c5. A distinct shader on every edge, begin/end per edge -- ADR-0024
# §6's bad case: "decorating every surface with a different shader is
# precisely the case where [programs do] not [repeat]". 2E flushes.
def chrome_distinct_interleaved(font, rows, icon_rows, tex, frame : Float32)
  chrome_rows_text(font, rows)
  EDGES.each_with_index do |e, i|
    es = EDGE_SHADERS[i]
    b = e.band
    push_edge_uniforms(es, b, frame, frame * 16.6f32)
    Raylib.begin_shader_mode(es.shader)
    band_quad(tex, b)
    Raylib.end_shader_mode
  end
end

# c6. Distinct shaders, chained: E+1 flushes, correct for the reason
# `arm_chained` is.
def chrome_distinct_chained(font, rows, icon_rows, tex, frame : Float32)
  chrome_rows_text(font, rows)
  EDGES.each_with_index do |e, i|
    es = EDGE_SHADERS[i]
    b = e.band
    push_edge_uniforms(es, b, frame, frame * 16.6f32)
    Raylib.begin_shader_mode(es.shader)
    band_quad(tex, b)
  end
  Raylib.end_shader_mode
end

# c7. c2 animated on the pinned clock: `time` moves every frame.
def chrome_animated(font, rows, icon_rows, tex, frame : Float32)
  chrome_rows_text(font, rows)
  es = EDGE_SHADERS[0]
  EDGES.each do |e|
    b = e.band
    push_edge_uniforms(es, b, frame, pinned_time(frame))
    Raylib.begin_shader_mode(es.shader)
    band_quad(tex, b)
    Raylib.end_shader_mode
  end
end

# c8. Everything decorated: a distinct shader per edge AND a distinct
# icon per row, interleaved. The ceiling of what slices 12-13 could ask
# of one frame at this window.
def chrome_everything(font, rows, icon_rows, tex, frame : Float32)
  arm_interleaved(font, icon_rows, tex, ICONS.first(CHROME_ROWS), frame)
  EDGES.each_with_index do |e, i|
    es = EDGE_SHADERS[i]
    b = e.band
    push_edge_uniforms(es, b, frame, frame * 16.6f32)
    Raylib.begin_shader_mode(es.shader)
    band_quad(tex, b)
    Raylib.end_shader_mode
  end
end

# Edge reach (REVIEW 1947 B, Paul 2026-11-28; the ruling asks for this
# arm): a shader declaring `// burl: reach 64` on the divider and the
# footer rule, the bigger quads the option costs. Every other edge keeps
# its 3 px band, as in c2.
REACH       = 64
REACH_EDGES = %w[divider footer.rule]

# The band grown by REACH on both sides of its thin axis.
def reach_band(e : Edge) : Raylib::Rectangle
  b = e.band
  if e.vertical?
    Raylib::Rectangle.new(x: b.x - REACH, y: b.y, width: b.width + 2 * REACH, height: b.height)
  else
    Raylib::Rectangle.new(x: b.x, y: b.y - REACH, width: b.width, height: b.height + 2 * REACH)
  end
end

# The panes at this geometry, tiling the window as burl's `reach_panes`
# do: the tree, body and CONTEXT columns, then the footer.
REACH_PANES = [
  {0, 0, 379, 780}, {379, 0, 680, 780}, {1059, 0, 221, 780}, {0, 780, 1280, 20},
]

# The window those panes tile: burl's 1280x800, not the bench's taller
# render target. Below it there is no window, so nothing of a band may
# show there in either arm (REACH-STITCH).
REACH_WINDOW = {0, 0, 1280, 800}

def irect(r : Raylib::Rectangle) : {Int32, Int32, Int32, Int32}
  x0 = r.x.floor.to_i
  y0 = r.y.floor.to_i
  {x0, y0, (r.x + r.width).ceil.to_i - x0, (r.y + r.height).ceil.to_i - y0}
end

def rect_and(a : {Int32, Int32, Int32, Int32}, b : {Int32, Int32, Int32, Int32}) : {Int32, Int32, Int32, Int32}?
  x0 = {a[0], b[0]}.max
  y0 = {a[1], b[1]}.max
  x1 = {a[0] + a[2], b[0] + b[2]}.min
  y1 = {a[1] + a[3], b[1] + b[3]}.min
  x1 > x0 && y1 > y0 ? {x0, y0, x1 - x0, y1 - y0} : nil
end

# `a` less `hole`, as up to four rectangles, as `EdgeBand.subtract`.
def rect_minus(a : {Int32, Int32, Int32, Int32}, hole : {Int32, Int32, Int32, Int32}) : Array({Int32, Int32, Int32, Int32})
  cut = rect_and(a, hole) || return [a]
  ax, ay, aw, ah = a
  cx, cy, cw, ch = cut
  out = [] of {Int32, Int32, Int32, Int32}
  out << {ax, ay, aw, cy - ay} if cy > ay
  out << {ax, cy + ch, aw, ay + ah - cy - ch} if cy + ch < ay + ah
  out << {ax, cy, cx - ax, ch} if cx > ax
  out << {cx + cw, cy, ax + aw - cx - cw, ch} if cx + cw < ax + aw
  out
end

def reach_quad(es, tex, full : Raylib::Rectangle, frame : Float32)
  push_edge_uniforms(es, full, frame, frame * 16.6f32)
  Raylib.begin_shader_mode(es.shader)
  band_quad(tex, full)
  Raylib.end_shader_mode
end

# c9. Reach 64 drawn as one quad per edge, over everything: the beta's
# order (REVIEW 1947 arm A), and the floor for what the bigger quads cost.
# Clipped to the window, as burl's own window clips it: the footer rule's
# band reaches 64 px below y 780, past the window's foot at 800, and the
# bench's render target is 1024 tall. Unclipped, this arm painted rows
# 800-831 there, which arm B (whose panes end at 800) rightly never
# does, and the stitch check failed on that strip alone (REACH-STITCH,
# plan 1857: 45188 bytes, all of them at x 0-1279, y 800-831).
def chrome_reach_one_quad(font, rows, icon_rows, tex, frame : Float32)
  chrome_rows_text(font, rows)
  es = EDGE_SHADERS[0]
  wx, wy, ww, wh = REACH_WINDOW
  Raylib.begin_scissor_mode(wx, wy, ww, wh)
  EDGES.each do |e|
    reach_quad(es, tex, REACH_EDGES.includes?(e.name) ? reach_band(e) : e.band, frame)
  end
  Raylib.end_scissor_mode
end

# c10. Reach 64 as burl draws it (arm B): the 3 px core where the edge is
# drawn, and each pane's piece of the band, core cut out, each its own
# scissored quad of the whole band. The pieces are what B adds over c9.
def chrome_reach_per_pane(font, rows, icon_rows, tex, frame : Float32)
  chrome_rows_text(font, rows)
  es = EDGE_SHADERS[0]
  EDGES.each do |e|
    unless REACH_EDGES.includes?(e.name)
      reach_quad(es, tex, e.band, frame)
      next
    end
    full = reach_band(e)
    core = irect(e.band)
    pieces = [core]
    REACH_PANES.each do |pane|
      piece = rect_and(irect(full), pane) || next
      pieces.concat(rect_minus(piece, core))
    end
    pieces.each do |(x, y, w, h)|
      Raylib.begin_scissor_mode(x, y, w, h)
      reach_quad(es, tex, full, frame)
      Raylib.end_scissor_mode
    end
  end
end

alias ChromeArm = Proc(Raylib::Font, Array(Row), Array(Row), Raylib::Texture2D, Float32, Nil)
record ChromeSpec, name : String, flushes : Int32, fn : ChromeArm

def chrome_render(font, rows, icon_rows, tex, arm : ChromeArm) : Bytes
  target = Raylib.load_render_texture(WIN_W, WIN_H)
  Raylib.begin_texture_mode(target)
  Raylib.clear_background(Raylib::RAYWHITE)
  arm.call(font, rows, icon_rows, tex, 7.0f32)
  Raylib.end_texture_mode
  image = Raylib.load_image_from_texture(target.texture)
  bytes = Bytes.new(image.data.as(UInt8*), WIN_W * WIN_H * 4)
  copy = Bytes.new(bytes.size)
  bytes.copy_to(copy)
  Raylib.unload_image(image)
  Raylib.unload_render_texture(target)
  KeptFrames.keep(copy)
end

NE           = EDGES.size
CHROME_SPECS = [
  ChromeSpec.new("edges as today (control)", 1, ChromeArm.new { |f, r, ir, t, fr| chrome_control(f, r, ir, t, fr) }),
  ChromeSpec.new("bands, no shader", 1, ChromeArm.new { |f, r, ir, t, fr| chrome_bands_plain(f, r, ir, t, fr) }),
  ChromeSpec.new("1 shader  interleaved", 2 * NE + 1, ChromeArm.new { |f, r, ir, t, fr| chrome_shared_interleaved(f, r, ir, t, fr) }),
  ChromeSpec.new("1 shader  one begin (WRONG)", 3, ChromeArm.new { |f, r, ir, t, fr| chrome_shared_naive(f, r, ir, t, fr) }),
  ChromeSpec.new("1 shader  one begin + flush", NE + 3, ChromeArm.new { |f, r, ir, t, fr| chrome_shared_flush(f, r, ir, t, fr) }),
  ChromeSpec.new("#{NE} shaders interleaved", 2 * NE + 1, ChromeArm.new { |f, r, ir, t, fr| chrome_distinct_interleaved(f, r, ir, t, fr) }),
  ChromeSpec.new("#{NE} shaders chained", NE + 2, ChromeArm.new { |f, r, ir, t, fr| chrome_distinct_chained(f, r, ir, t, fr) }),
  ChromeSpec.new("1 shader  animated, pinned clock", 2 * NE + 1, ChromeArm.new { |f, r, ir, t, fr| chrome_animated(f, r, ir, t, fr) }),
  ChromeSpec.new("#{NE} edge + #{CHROME_ROWS} icon shaders", 2 * NE + 2 * CHROME_ROWS + 1, ChromeArm.new { |f, r, ir, t, fr| chrome_everything(f, r, ir, t, fr) }),
  ChromeSpec.new("reach 64, one quad (arm A)", 2 * NE + 3, ChromeArm.new { |f, r, ir, t, fr| chrome_reach_one_quad(f, r, ir, t, fr) }),
  ChromeSpec.new("reach 64, per pane (arm B)", 2 * NE + 1 + 2 * 6, ChromeArm.new { |f, r, ir, t, fr| chrome_reach_per_pane(f, r, ir, t, fr) }),
]

puts "=" * 100
puts "chrome plus rows -- plan 186 slice 11, ADR-0024 §6: #{NE} edges at 1280x800 manifest geometry,"
puts "bands #{EDGE_BAND_W} px wide (ruled 2026-11-24, REVIEW 1727 Q1), #{CHROME_ROWS} tree rows as today's text"
puts "ground (pane fills) is measured in its own section, below"
puts "=" * 100

NE.times { |i| EDGE_SHADERS << compile_edge(i) }
missing_edge = EDGE_UNIFORMS.zip(EDGE_SHADERS.first.locs).select { |(_, l)| l < 0 }.map(&.[0])
puts missing_edge.empty? ? "  all #{EDGE_UNIFORMS.size} universal uniforms resolved" : "  WARNING: #{missing_edge.join(", ")} resolved to -1"

chrome_rows = build_rows(CHROME_ROWS, font, 1)
chrome_icon_rows = build_rows(CHROME_ROWS, font, CHROME_ROWS)

# --- pixels, the same discipline as the row section ---
shared_ref = chrome_render(font, chrome_rows, chrome_icon_rows, white, CHROME_SPECS[2].fn)
control_ref = chrome_render(font, chrome_rows, chrome_icon_rows, white, CHROME_SPECS[0].fn)
band_ink = differing(shared_ref, control_ref)
puts "pixels: the shaded bands change #{band_ink} bytes against today's edges"
abort "the edge shaders are not painting -- a band that draws nothing is fast for the wrong reason" if band_ink < NE * 400
chrome_claims = [
  {3, 2, false, "THE TRAP: one begin batches every band, so all of them take the LAST edge's resolution"},
  {4, 2, true, "one begin + a flush per band must be pixel-identical to interleaved"},
  {6, 5, true, "chained must match distinct interleaved"},
  {5, 2, false, "#{NE} distinct shaders must paint differently from one shared shader"},
  {10, 9, true, "reach per pane must stitch back to the one-quad band exactly (the pieces neither gap nor overlap)"},
  {9, 2, false, "reach 64 must paint more than the 3 px bands"},
]
chrome_claims.each do |(ai, ri, must_match, why)|
  a = chrome_render(font, chrome_rows, chrome_icon_rows, white, CHROME_SPECS[ai].fn)
  r = ai == 2 ? shared_ref : chrome_render(font, chrome_rows, chrome_icon_rows, white, CHROME_SPECS[ri].fn)
  d = differing(a, ri == 2 ? shared_ref : r)
  ok = must_match ? d.zero? : d > 0
  puts "  %-36s %-4s %s" % [CHROME_SPECS[ai].name, ok ? "ok" : "FAIL",
                            d.zero? ? "identical to `#{CHROME_SPECS[ri].name}`" : "#{d} bytes differ from `#{CHROME_SPECS[ri].name}`"]
  puts "  %-36s      #{why}" % ""
  if must_match && !ok
    puts "  %-36s      they differ in #{differing_box(a, ri == 2 ? shared_ref : r)}" % ""
  end
end
puts

# --- warm, then time: alternated order, a null beside every arm ---
Raylib.begin_drawing
CHROME_SPECS.each { |s| s.fn.call(font, chrome_rows, chrome_icon_rows, white, 1.0f32) }
null_batch
Raylib.end_drawing

ccpu = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
cframe = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
cnull = [] of Float64
ROUNDS.times do |round|
  (round.odd? ? CHROME_SPECS.reverse : CHROME_SPECS).each do |s|
    nc, _ = time_one { |_| null_batch }
    cnull << nc
    c, w = time_one { |fr| s.fn.call(font, chrome_rows, chrome_icon_rows, white, fr) }
    ccpu[s.name] << c
    cframe[s.name] << w
  end
end

cbase = stats(ccpu[CHROME_SPECS.first.name])[1]
cbase_frame = stats(cframe[CHROME_SPECS.first.name])[1]
puts "  %-36s %-6s %s" % ["arm", "flush", "  cpu min   med   max  | vs today | frame min   med   max | vs today | headroom"]
CHROME_SPECS.each do |s|
  lo, med, hi = stats(ccpu[s.name])
  flo, fmed, fhi = stats(cframe[s.name])
  wins = ccpu[CHROME_SPECS.first.name].zip(ccpu[s.name]).count { |(a, b)| a > b }
  mark = (wins.zero? || wins == ROUNDS) ? " " : "~"
  puts "  %-36s %-6d %6.3f %6.3f %6.3f |%s%+8.3f | %6.3f %6.3f %6.3f |%+8.3f | %5.1f%%" % [
    s.name, s.flushes, lo, med, hi, mark, med - cbase, flo, fmed, fhi, fmed - cbase_frame,
    (FRAME_BUDGET_MS - fmed) * 100.0 / FRAME_BUDGET_MS,
  ]
end
clo, cmed, chi = stats(cnull)
puts "  %-36s %-6d %6.3f %6.3f %6.3f |  spread %.3f ms -- ambient noise" % ["NULL #{NULL_RECTS} x draw_rectangle", 1, clo, cmed, chi, chi - clo]
puts "  headroom: the share of a #{"%.2f" % FRAME_BUDGET_MS} ms frame left after the arm's whole-frame median"
puts

# --- stamps (plan 1857 STAMPS S1b, ADR-0062) ----------------------------
#
# A stamp is one shader quad over a note's text: `size_cells` of
# `ROW_HEIGHT` on a side (3 cells = 66 px, the scenarios' size), drawn with
# its own begin/end because its uniforms are its own (the trap the chrome
# arms above measured: one begin batches every quad with the last one's
# uniforms). The arms below ask what N of them cost on top of the same 35
# tree rows the other sections draw, and what the open panel costs: its
# six 48 px tiles running, plus the preview's 66 px quad. The shader is the
# edge shader, which is the one a stamp is placed with today (`drift`); the
# stickers of plan 1857's S1c will be heavier or lighter, and this is the
# floor to compare them with.
#
# What this does NOT measure, as the chrome section does not: the repaint
# the composite gate forces while a stamp animates (the app's cost, not the
# draw's), and anything on a real GPU. The output names the GL renderer at
# the top, and an llvmpipe number is llvmpipe's.
# A JPEG's bytes, through a temporary file: raylib 6.0's ExportImageToMemory
# writes PNG only (any other type returns NULL with a size of 0), so the JPEG
# goes through ExportImage, stb's writer at quality 90, the one burl's add uses.
def export_jpg(image : Raylib::Image) : Bytes
  path = File.tempname("bench-photo", ".jpg")
  begin
    abort "raylib could not write #{path}" unless Raylib.export_image?(image, path)
    File.read(path).to_slice
  ensure
    File.delete?(path)
  end
end

STAMP_SIDE = 66
TILE_SIDE  = 48

def stamp_rect(i : Int32, side : Int32) : Raylib::Rectangle
  Raylib::Rectangle.new(x: (420 + (i % 10) * (side + 4)).to_f32,
    y: (60 + (i // 10) * (side + 4)).to_f32, width: side.to_f32, height: side.to_f32)
end

def stamps_arm(count : Int32, side : Int32, extra : Int32 = 0) : ChromeArm
  ChromeArm.new do |font, rows, _icon_rows, tex, frame|
    chrome_rows_text(font, rows)
    es = EDGE_SHADERS[0]
    (count + extra).times do |i|
      r = stamp_rect(i, i < count ? side : STAMP_SIDE)
      push_edge_uniforms(es, r, frame, pinned_time(frame))
      Raylib.begin_shader_mode(es.shader)
      band_quad(tex, r)
      Raylib.end_shader_mode
    end
    nil
  end
end

STAMP_SPECS = [
  ChromeSpec.new("no stamps (control)", 1, ChromeArm.new { |f, r, ir, t, fr| chrome_rows_text(f, r); nil }),
  ChromeSpec.new("1 stamp, 66 px", 3, stamps_arm(1, STAMP_SIDE)),
  ChromeSpec.new("10 stamps, 66 px", 21, stamps_arm(10, STAMP_SIDE)),
  ChromeSpec.new("30 stamps, 66 px", 61, stamps_arm(30, STAMP_SIDE)),
  ChromeSpec.new("panel open: 6 tiles 48 px + preview", 15, stamps_arm(6, TILE_SIDE, 1)),
]

puts "=" * 100
puts "stamps -- plan 1857 S1b: N shader quads of 66 px over #{CHROME_ROWS} tree rows, one begin/end each, clock pinned"
puts "the shader is the edge shader (what a stamp is placed with today); stickers are S1c's"
puts "=" * 100

stamp_ref = chrome_render(font, chrome_rows, chrome_icon_rows, white, STAMP_SPECS[0].fn)
stamp_ten = chrome_render(font, chrome_rows, chrome_icon_rows, white, STAMP_SPECS[2].fn)
stamp_ink = differing(stamp_ten, stamp_ref)
puts "pixels: ten stamps change #{stamp_ink} bytes against no stamps"
abort "the stamps are not painting -- a quad that draws nothing is fast for the wrong reason" if stamp_ink < 10 * 400

Raylib.begin_drawing
STAMP_SPECS.each { |s| s.fn.call(font, chrome_rows, chrome_icon_rows, white, 1.0f32) }
null_batch
Raylib.end_drawing

scpu = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
sframe = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
snull = [] of Float64
ROUNDS.times do |round|
  (round.odd? ? STAMP_SPECS.reverse : STAMP_SPECS).each do |s|
    nc, _ = time_one { |_| null_batch }
    snull << nc
    c, w = time_one { |fr| s.fn.call(font, chrome_rows, chrome_icon_rows, white, fr) }
    scpu[s.name] << c
    sframe[s.name] << w
  end
end

sbase = stats(scpu[STAMP_SPECS.first.name])[1]
sbase_frame = stats(sframe[STAMP_SPECS.first.name])[1]
puts "  %-38s %-6s %s" % ["arm", "flush", "  cpu min   med   max  | vs none | frame min   med   max | vs none | headroom"]
STAMP_SPECS.each do |s|
  lo, med, hi = stats(scpu[s.name])
  flo, fmed, fhi = stats(sframe[s.name])
  puts "  %-38s %-6d %6.3f %6.3f %6.3f |%+8.3f | %6.3f %6.3f %6.3f |%+8.3f | %5.1f%%" % [
    s.name, s.flushes, lo, med, hi, med - sbase, flo, fmed, fhi, fmed - sbase_frame,
    (FRAME_BUDGET_MS - fmed) * 100.0 / FRAME_BUDGET_MS,
  ]
end
slo, smed, shi = stats(snull)
puts "  %-38s %-6d %6.3f %6.3f %6.3f |  spread %.3f ms -- ambient noise" % ["NULL #{NULL_RECTS} x draw_rectangle", 1, slo, smed, shi, shi - slo]
puts

# --- adding a large photo as a sticker (ADR-0062, the coordinator's ruling) ---
#
# A still is decoded, scaled to fit 512 px and re-encoded when it is added,
# so a phone photo's cost is a wait at the add and never a cost per frame.
# This times the three steps on a generated 12-megapixel JPEG (4000 x 3000,
# a gradient with noise-free content, so it compresses unusually well and
# the decode figure is a floor, not a typical photo's): decode, resize with
# raylib's bicubic `ImageResize`, and encode JPEG. One round is one add.
photo_src = Raylib.gen_image_gradient_linear(4000, 3000, 30, Raylib::Color.new(r: 200, g: 80, b: 40, a: 255),
  Raylib::Color.new(r: 20, g: 90, b: 220, a: 255))
photo_file = export_jpg(photo_src)
photo_size = photo_file.size
Raylib.unload_image(photo_src)
puts "  generated 4000 x 3000 JPEG: #{photo_size // 1024} KiB (the file a person would add)"
decode_ms = [] of Float64
resize_ms = [] of Float64
encode_ms = [] of Float64
out_kib = 0
5.times do
  t0 = Time.instant
  img = Raylib.load_image_from_memory(".jpg", photo_file.to_unsafe, photo_file.size)
  t1 = Time.instant
  Raylib.image_resize(pointerof(img), 512, 384)
  t2 = Time.instant
  out_size = export_jpg(img).size
  t3 = Time.instant
  out_kib = out_size // 1024
  decode_ms << (t1 - t0).total_milliseconds
  resize_ms << (t2 - t1).total_milliseconds
  encode_ms << (t3 - t2).total_milliseconds
  Raylib.unload_image(img)
end
{"decode 12 MP JPEG" => decode_ms, "resize to 512 x 384" => resize_ms, "encode 512 px JPEG" => encode_ms}.each do |name, xs|
  lo, med, hi = stats(xs)
  puts "  %-22s min %8.2f  med %8.2f  max %8.2f ms" % [name, lo, med, hi]
end
total = stats(decode_ms)[1] + stats(resize_ms)[1] + stats(encode_ms)[1]
puts "  one add, median total: %.0f ms; the stored copy is %d KiB (from %d KiB)" % [total, out_kib, photo_size // 1024]
puts

# --- picture stickers: GIFs playing (plan 1857 STAMPS S1d step 10) -------
#
# A picture sticker is a textured quad with raylib's default shader: its
# GIF's frames sit in one atlas texture (`PictureAtlas`), and the frame
# shown is the quad's source rectangle (the coordinator's ruling A,
# 2026-11-27). So N playing GIFs are N quads from N textures, with no
# shader switch, and the cost to watch is the texture binds between them
# and the memory the atlases hold. The arms draw burl's own six bundled
# GIFs (`StickerPictures`), round-robin, at 66 px, each on its own frame
# of the frame counter, over the same 35 tree rows; and one arm adds each
# sticker's caption band, which is text drawn over the quad.
#
# The load is timed apart, since it is paid once per picture and not per
# frame: decode with `LoadImageAnimFromMemory`, build the atlas, upload.
# The worst case the cap allows, 60 frames of 256 by 256, is measured as
# an atlas of that size (16 MiB) built from a generated image, because no
# bundled sticker is that large.
record GifAtlas, texture : Raylib::Texture2D, columns : Int32, cell_w : Int32, cell_h : Int32, frames : Int32

def gif_atlas(bytes : Bytes) : GifAtlas
  frames = 0
  image = Raylib.load_image_anim_from_memory(".gif", bytes.to_unsafe, bytes.size, pointerof(frames))
  abort "a bundled GIF would not decode" if image.data.null? || frames <= 0
  frame_bytes = image.width * image.height * 4
  cell_w, cell_h = Burl::UI::PictureAtlas.cell(image.width, image.height)
  columns, _ = Burl::UI::PictureAtlas.grid(frames)
  aw, ah = Burl::UI::PictureAtlas.size(frames, cell_w, cell_h)
  atlas = Raylib.gen_image_color(aw, ah, Raylib::Color.new(r: 0, g: 0, b: 0, a: 0))
  frames.times do |i|
    ax, ay, _, _ = Burl::UI::PictureAtlas.frame_rect(i, columns, cell_w, cell_h)
    one = image
    one.data = (image.data.as(UInt8*) + i * frame_bytes).as(Void*)
    Raylib.image_draw(pointerof(atlas), one,
      Raylib::Rectangle.new(x: 0f32, y: 0f32, width: image.width.to_f32, height: image.height.to_f32),
      Raylib::Rectangle.new(x: ax.to_f32, y: ay.to_f32, width: cell_w.to_f32, height: cell_h.to_f32),
      Raylib::WHITE)
  end
  Raylib.unload_image(image)
  texture = Raylib.load_texture_from_image(atlas)
  Raylib.unload_image(atlas)
  GifAtlas.new(texture, columns, cell_w, cell_h, frames)
end

# Each bundled GIF loaded once, with how long the load took. A constant,
# because the arms below are methods; it is first read here, after the
# window is up.
GIF_LOADS = Burl::UI::StickerPictures::ALL.map do |sticker|
  t0 = Time.instant
  atlas = gif_atlas(sticker.bytes)
  {atlas, (Time.instant - t0).total_milliseconds}
end
GIFS = GIF_LOADS.map(&.[0])
load_ms = GIF_LOADS.map(&.[1])
gif_bytes = GIFS.sum(0_i64) { |g| g.texture.width.to_i64 * g.texture.height * 4 }

def gif_quad(g : GifAtlas, i : Int32, frame : Float32) : Nil
  index = (frame.to_i + i) % g.frames
  sx, sy, sw, sh = Burl::UI::PictureAtlas.frame_rect(index, g.columns, g.cell_w, g.cell_h)
  Raylib.draw_texture_pro(g.texture,
    Raylib::Rectangle.new(x: sx.to_f32, y: sy.to_f32, width: sw.to_f32, height: sh.to_f32),
    stamp_rect(i, STAMP_SIDE), Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
end

def gifs_arm(count : Int32, captions : Bool = false) : ChromeArm
  ChromeArm.new do |font, rows, _icon_rows, _tex, frame|
    chrome_rows_text(font, rows)
    count.times do |i|
      gif_quad(GIFS[i % GIFS.size], i, frame)
      next unless captions
      r = stamp_rect(i, STAMP_SIDE)
      Raylib.draw_rectangle(r.x.to_i, (r.y + r.height - 12).to_i, r.width.to_i, 12, Raylib::Color.new(r: 245, g: 245, b: 245, a: 192))
      Raylib.draw_text_ex(font, "all fine", Raylib::Vector2.new(x: r.x + 4, y: r.y + r.height - 11), 10f32, 0f32, Raylib::BLACK)
    end
    nil
  end
end

GIF_SPECS = [
  ChromeSpec.new("no GIFs (control)", 1, ChromeArm.new { |f, r, ir, t, fr| chrome_rows_text(f, r); nil }),
  ChromeSpec.new("1 GIF playing, 66 px", 1, gifs_arm(1)),
  ChromeSpec.new("10 GIFs playing, 66 px", 1, gifs_arm(10)),
  ChromeSpec.new("30 GIFs playing, 66 px", 1, gifs_arm(30)),
  ChromeSpec.new("10 GIFs playing, with captions", 1, gifs_arm(10, true)),
]

puts "=" * 100
puts "picture stickers -- plan 1857 S1d: N GIFs of 66 px (burl's six, round-robin) over #{CHROME_ROWS} tree rows,"
puts "default shader, each its frame of its atlas; the 'flush' column is not counted for these arms"
puts "=" * 100

gif_ref = chrome_render(font, chrome_rows, chrome_icon_rows, white, GIF_SPECS[0].fn)
gif_ten = chrome_render(font, chrome_rows, chrome_icon_rows, white, GIF_SPECS[2].fn)
gif_ink = differing(gif_ten, gif_ref)
puts "pixels: ten GIFs change #{gif_ink} bytes against none"
abort "the GIFs are not painting -- a quad that draws nothing is fast for the wrong reason" if gif_ink < 10 * 400

Raylib.begin_drawing
GIF_SPECS.each { |s| s.fn.call(font, chrome_rows, chrome_icon_rows, white, 1.0f32) }
null_batch
Raylib.end_drawing

gcpu = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
gframe = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
ROUNDS.times do |round|
  (round.odd? ? GIF_SPECS.reverse : GIF_SPECS).each do |s|
    c, w = time_one { |fr| s.fn.call(font, chrome_rows, chrome_icon_rows, white, fr) }
    gcpu[s.name] << c
    gframe[s.name] << w
  end
end
gbase = stats(gcpu[GIF_SPECS.first.name])[1]
gbase_frame = stats(gframe[GIF_SPECS.first.name])[1]
puts "  %-38s %s" % ["arm", "  cpu min   med   max  | vs none | frame min   med   max | vs none | headroom"]
GIF_SPECS.each do |s|
  lo, med, hi = stats(gcpu[s.name])
  flo, fmed, fhi = stats(gframe[s.name])
  puts "  %-38s %6.3f %6.3f %6.3f |%+8.3f | %6.3f %6.3f %6.3f |%+8.3f | %5.1f%%" % [
    s.name, lo, med, hi, med - gbase, flo, fmed, fhi, fmed - gbase_frame,
    (FRAME_BUDGET_MS - fmed) * 100.0 / FRAME_BUDGET_MS,
  ]
end
llo, lmed, lhi = stats(load_ms)
puts "  load one bundled GIF (decode, atlas, upload): min %.2f  med %.2f  max %.2f ms" % [llo, lmed, lhi]
puts "  texture memory for all six bundled GIFs: %d KiB" % (gif_bytes // 1024)

# The cap's worst case: an atlas of 60 cells of 256, built and uploaded.
t0 = Time.instant
big = Raylib.gen_image_color(2048, 2048, Raylib::Color.new(r: 40, g: 120, b: 200, a: 255))
60.times do |i|
  ax, ay, _, _ = Burl::UI::PictureAtlas.frame_rect(i, 8, 256, 256)
  Raylib.image_draw_rectangle(pointerof(big), ax, ay, 256, 256, Raylib::Color.new(r: (i * 4).to_u8, g: 80, b: 160, a: 255))
end
big_tex = Raylib.load_texture_from_image(big)
big_ms = (Time.instant - t0).total_milliseconds
Raylib.unload_image(big)
puts "  the cap's worst case, 60 frames of 256 px: an atlas of 2048 x 2048, %d MiB, built and uploaded in %.1f ms" % [
  Burl::UI::PictureAtlas.bytes(60, 256, 256) // (1024 * 1024), big_ms,
]
Raylib.unload_texture(big_tex)
GIFS.each { |g| Raylib.unload_texture(g.texture) }
puts

# --- compile on select ---
#
# Paul, 2026-10-06 (plan 186): the bind panel PREVIEWS the selected
# shader live on the region -- and only a TRUSTED one ("no preview until
# trusted"; an untrusted row compiles nothing). For a trusted shader a
# compile is therefore the cost of moving the selection, not a
# once-per-process cost, so it is timed here. These programs are the
# bench's own source, which is the trusted case by construction. A fresh
# program per sample (a new variant constant, so no two sources match),
# with Mesa's disk cache off unless the caller turned it on (see the
# harness), so a sample is a real compile and link.
compile_samples = [] of Float64
12.times do |k|
  started = Time.instant
  es = compile_edge(1000 + k)
  compile_samples << (Time.instant - started).total_milliseconds
  Raylib.unload_shader(es.shader)
end
klo, kmed, khi = stats(compile_samples)
puts "  compile + link one edge shader (a preview's selection step): min %.2f  med %.2f  max %.2f ms" % [klo, kmed, khi]
puts "    = %.1f%% of a frame at the median; shader cache %s" % [kmed * 100.0 / FRAME_BUDGET_MS,
                                                                 ENV["MESA_SHADER_CACHE_DISABLE"]? == "true" ? "disabled" : "ON (warm case)"]
puts

EDGE_SHADERS.each { |es| Raylib.unload_shader(es.shader) }

# ---------------------------------------------------------------------
# Grounds -- plan 1857 G1, REVIEW 2047.
# ---------------------------------------------------------------------
#
# A ground is a shader painted as a pane's background, after the pane's
# fill and before its text (REVIEW 2047, item 1 A). It is the first
# decoration that covers a whole pane, so its cost is fill rate: one
# quad of up to half a million pixels, not many small ones.
#
# The two shaders are the review's own mocks, copied byte for byte from
# its `ground-mocks.tar.gz`. They ship as burl's ground starters, so the
# bench reads the copies in `src/burl_ui/grounds/` that the app compiles in:
#
#   dusk-wash     still. It declares `time` and never reads it, so GLSL
#                 drops the uniform and its location is -1.
#   cloud-meadow  animated. It reads `time`, with five-octave noise for
#                 two cloud decks and a loop of six seeds.
#
# Each runs tree-sized (379 by 780, x 0-378) and page-sized (679 by 780,
# x 380-1058), at the 1280x800 layout's geometry. The window is still
# the bench's 1280x1024, as for every section above. The text is the
# 35 tree rows plus 35 page lines in every arm, so only the ground
# varies.
#
# Item 2 A ruled that a ground moves as edges and stickers do. One that
# reads `time` or `frame` is redrawn at Settings' Animation fps (15 by
# default) until Animation stops (60 s by default). One that reads
# neither is drawn once. Between redraws, `Composite` presents the
# frame it kept, which is one window-sized quad
# (`Composite#present`, composite.cr:500). So a ground's cost has two
# parts, and this section measures each:
#
#   per redraw    the frame time a ground adds to a frame that is drawn:
#                 any frame after input, and every frame the gate forces
#                 while an animated ground moves.
#   redraws/s     how many frames the ground forces with no input. This
#                 comes from the app's own `AnimationGate`, fed what the
#                 shader's uniform locations say it is, and stepped
#                 through 120 s of 60 fps ticks with one input at t = 0.
#
# A still ground's per-frame cost once it has drawn is then the
# presented arms: the kept frame with a ground in it against the kept
# frame without one. Both are the same quad, so this should read about
# zero. It is measured anyway, because "the same quad" is the claim
# under test.

require "../src/burl_ui/animation_gate"
require "../src/burl_ui/text_adapt"

GROUND_TREE = Raylib::Rectangle.new(x: 0f32, y: 0f32, width: 379f32, height: 780f32)
GROUND_PAGE = Raylib::Rectangle.new(x: 380f32, y: 0f32, width: 679f32, height: 780f32)
GROUND_FILL = Raylib::Color.new(r: 245, g: 245, b: 245, a: 255)

# The universal uniforms a ground may read (ADR-0024 section 2, as the
# mocks declare them). A name GLSL dropped resolves to -1, and
# `SetShaderValue` skips it, which is the price a real push would pay.
GROUND_UNIFORMS = %w[frame time resolution fg bg accent open phase duration]

struct GroundShader
  getter name : String
  getter shader : Raylib::Shader
  getter locs : Array(Int32)

  def initialize(@name : String, @shader : Raylib::Shader)
    @locs = GROUND_UNIFORMS.map { |n| Raylib.get_shader_location(@shader, n) }
  end

  def loc(uniform : String) : Int32
    @locs[GROUND_UNIFORMS.index!(uniform)]
  end

  # The app's rule for whether a shader moves on its own
  # (`AnimationGate::ANIMATED_UNIFORMS`): it reads `time` or `frame`,
  # and GLSL kept the read.
  def animated? : Bool
    Burl::UI::AnimationGate::ANIMATED_UNIFORMS.any? { |u| loc(u) >= 0 }
  end
end

def compile_ground(name : String, source : String) : GroundShader
  shader = Raylib.load_shader_from_memory(Pointer(UInt8).null, source)
  unless Raylib.shader_valid?(shader) && shader.id != RLGL.get_shader_id_default
    Raylib.unload_shader(shader)
    Raylib.close_window
    abort "ground shader #{name} did not compile or did not link (id=#{shader.id})"
  end
  GroundShader.new(name, shader)
end

GROUND_STILL    = compile_ground("dusk-wash", {{ read_file("#{__DIR__}/../src/burl_ui/grounds/dusk-wash.frag") }})
GROUND_ANIMATED = compile_ground("cloud-meadow", {{ read_file("#{__DIR__}/../src/burl_ui/grounds/cloud-meadow.frag") }})

@[AlwaysInline]
def push_ground_uniforms(g : GroundShader, pane : Raylib::Rectangle, frame : Float32, time : Float32)
  f = frame
  t = time
  res = StaticArray[pane.width, pane.height]
  fg = EDGE_FG
  bg = EDGE_BG
  ac = ACCENT
  zero = 0f32
  one = 1f32
  l = g.locs
  Raylib.set_shader_value(g.shader, l[0], pointerof(f), Raylib::ShaderUniformDataType::Float.to_i)
  Raylib.set_shader_value(g.shader, l[1], pointerof(t), Raylib::ShaderUniformDataType::Float.to_i)
  Raylib.set_shader_value(g.shader, l[2], res.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec2.to_i)
  Raylib.set_shader_value(g.shader, l[3], fg.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec4.to_i)
  Raylib.set_shader_value(g.shader, l[4], bg.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec4.to_i)
  Raylib.set_shader_value(g.shader, l[5], ac.to_unsafe.as(Void*), Raylib::ShaderUniformDataType::Vec4.to_i)
  Raylib.set_shader_value(g.shader, l[6], pointerof(zero), Raylib::ShaderUniformDataType::Float.to_i)
  Raylib.set_shader_value(g.shader, l[7], pointerof(zero), Raylib::ShaderUniformDataType::Float.to_i)
  Raylib.set_shader_value(g.shader, l[8], pointerof(one), Raylib::ShaderUniformDataType::Float.to_i)
end

# The page's text: 35 lines down the page pane, the same titles the
# tree rows use, so the page's glyph count is in every arm.
GROUND_PAGE_LINES = Array(String).new(CHROME_ROWS) { |i| TITLES[i % TITLES.size] + " -- " + TITLES[(i * 7) % TITLES.size] }

def ground_text(font, rows : Array(Row))
  chrome_rows_text(font, rows)
  GROUND_PAGE_LINES.each_with_index do |line, i|
    Raylib.draw_text_ex(font, line,
      Raylib::Vector2.new(x: GROUND_PAGE.x + 20f32, y: (TEXT_TOP + i * ROW_HEIGHT).to_f32),
      FONT_SIZE.to_f32, SPACING, INK)
  end
end

# One pane in the ruled order: its fill, its ground if any, and (once
# both panes are filled) the text over them.
def ground_pane(tex, pane : Raylib::Rectangle, ground : GroundShader?, frame : Float32)
  Raylib.draw_rectangle_rec(pane, GROUND_FILL)
  return unless g = ground
  push_ground_uniforms(g, pane, frame, pinned_time(frame))
  Raylib.begin_shader_mode(g.shader)
  band_quad(tex, pane)
  Raylib.end_shader_mode
end

def ground_arm(tree : GroundShader?, page : GroundShader?) : ChromeArm
  ChromeArm.new do |font, rows, _icon_rows, tex, frame|
    ground_pane(tex, GROUND_TREE, tree, frame)
    ground_pane(tex, GROUND_PAGE, page, frame)
    ground_text(font, rows)
    nil
  end
end

GROUND_SPECS = [
  ChromeSpec.new("no ground (control)", 1, ground_arm(nil, nil)),
  ChromeSpec.new("still, tree 379x780", 3, ground_arm(GROUND_STILL, nil)),
  ChromeSpec.new("still, page 679x780", 3, ground_arm(nil, GROUND_STILL)),
  ChromeSpec.new("animated, tree 379x780", 3, ground_arm(GROUND_ANIMATED, nil)),
  ChromeSpec.new("animated, page 679x780", 3, ground_arm(nil, GROUND_ANIMATED)),
  ChromeSpec.new("animated, tree + page", 5, ground_arm(GROUND_ANIMATED, GROUND_ANIMATED)),
]

puts "=" * 100
puts "grounds -- plan 1857 G1: a shader under a pane's text, tree 379x780 and page 679x780 (1280x800 layout),"
puts "#{CHROME_ROWS} tree rows and #{CHROME_ROWS} page lines over them; shaders from REVIEW 2047's ground-mocks.tar.gz"
puts "=" * 100

[GROUND_STILL, GROUND_ANIMATED].each do |g|
  puts "  %-14s time loc %3d, frame loc %3d -> the app's gate sees it as %s" % [
    g.name, g.loc("time"), g.loc("frame"), g.animated? ? "ANIMATED" : "still",
  ]
end
abort "dusk-wash must read as still and cloud-meadow as animated; the gate arithmetic below would be wrong" \
       if GROUND_STILL.animated? || !GROUND_ANIMATED.animated?

# --- pixels: each ground paints, and only inside its pane ---------------
ground_ref = chrome_render(font, chrome_rows, chrome_icon_rows, white, GROUND_SPECS[0].fn)

# Bytes that differ from the control, split by whether they are inside
# `pane`. `chrome_render` reads a render texture back, and GL's origin is
# bottom-left, so image row 0 is the window's bottom row: the pane's rows
# are flipped before the test.
def ground_split(a : Bytes, b : Bytes, pane : Raylib::Rectangle) : {Int32, Int32}
  inside = 0
  outside = 0
  x0 = pane.x.to_i
  x1 = x0 + pane.width.to_i
  y0 = pane.y.to_i
  y1 = y0 + pane.height.to_i
  i = 0
  while i < a.size
    if a[i] != b[i]
      px = (i // 4) % WIN_W
      py = WIN_H - 1 - (i // 4) // WIN_W
      if px >= x0 && px < x1 && py >= y0 && py < y1
        inside += 1
      else
        outside += 1
      end
    end
    i += 1
  end
  {inside, outside}
end

{ {1, GROUND_TREE}, {2, GROUND_PAGE}, {3, GROUND_TREE}, {4, GROUND_PAGE} }.each do |(ai, pane)|
  ground_img = chrome_render(font, chrome_rows, chrome_icon_rows, white, GROUND_SPECS[ai].fn)
  inside, outside = ground_split(ground_img, ground_ref, pane)
  ok = inside >= (pane.width * pane.height).to_i && outside.zero?
  puts "  %-36s %-4s %d bytes differ inside its pane, %d outside" % [GROUND_SPECS[ai].name, ok ? "ok" : "FAIL", inside, outside]
  abort "a ground did not paint its pane, or painted outside it -- its timing would be for the wrong pixels" unless ok
end
# The animated ground must move between two pinned moments, or its
# `time` read was optimised away and it is a still ground in disguise.
moved = differing(
  chrome_render(font, chrome_rows, chrome_icon_rows, white, ChromeArm.new { |f, r, ir, t, _| ground_arm(GROUND_ANIMATED, nil).call(f, r, ir, t, 60f32); nil }),
  chrome_render(font, chrome_rows, chrome_icon_rows, white, ChromeArm.new { |f, r, ir, t, _| ground_arm(GROUND_ANIMATED, nil).call(f, r, ir, t, 270f32); nil }))
puts "  %-36s %-4s %d bytes differ between t = 1.0 s and t = 4.5 s" % ["animated, tree: it moves", moved > 0 ? "ok" : "FAIL", moved]
abort "cloud-meadow did not move between two moments" if moved.zero?
puts

# --- per redraw: alternated order, a null beside every arm --------------
Raylib.begin_drawing
GROUND_SPECS.each { |s| s.fn.call(font, chrome_rows, chrome_icon_rows, white, 1.0f32) }
null_batch
Raylib.end_drawing

grcpu = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
grframe = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
grnull = [] of Float64
ROUNDS.times do |round|
  (round.odd? ? GROUND_SPECS.reverse : GROUND_SPECS).each do |s|
    nc, _ = time_one { |_| null_batch }
    grnull << nc
    c, w = time_one { |fr| s.fn.call(font, chrome_rows, chrome_icon_rows, white, fr) }
    grcpu[s.name] << c
    grframe[s.name] << w
  end
end

grbase = stats(grcpu[GROUND_SPECS.first.name])[1]
grbase_frame = stats(grframe[GROUND_SPECS.first.name])[1]
puts "  per redraw: a frame that is drawn, with the ground in it"
puts "  %-38s %-6s %s" % ["arm", "flush", "  cpu min   med   max  | vs none | frame min   med   max | vs none | headroom"]
GROUND_SPECS.each do |s|
  lo, med, hi = stats(grcpu[s.name])
  flo, fmed, fhi = stats(grframe[s.name])
  wins = grframe[GROUND_SPECS.first.name].zip(grframe[s.name]).count { |(a, b)| a > b }
  mark = (wins.zero? || wins == ROUNDS) ? " " : "~"
  puts "  %-38s %-6d %6.3f %6.3f %6.3f |%+8.3f | %6.3f %6.3f %6.3f |%s%+7.3f | %5.1f%%" % [
    s.name, s.flushes, lo, med, hi, med - grbase, flo, fmed, fhi, mark, fmed - grbase_frame,
    (FRAME_BUDGET_MS - fmed) * 100.0 / FRAME_BUDGET_MS,
  ]
end
gnlo, gnmed, gnhi = stats(grnull)
puts "  %-38s %-6d %6.3f %6.3f %6.3f |  spread %.3f ms -- ambient noise; `~` marks a frame delta whose per-round sign flips" % [
  "NULL #{NULL_RECTS} x draw_rectangle", 1, gnlo, gnmed, gnhi, gnhi - gnlo,
]
puts

# --- presented: the kept frame, as `Composite#present` draws it ---------
#
# Each arm's frame is drawn once into a window-sized render texture, and
# every timed frame then presents it the way composite.cr:500 does: flush,
# blending off, one flipped quad, flush. This is a still ground's cost on
# every frame after the one it was drawn in, until input redraws it.
def kept_frame(font, rows, icon_rows, tex, arm : ChromeArm) : Raylib::RenderTexture2D
  target = Raylib.load_render_texture(WIN_W, WIN_H)
  Raylib.begin_texture_mode(target)
  Raylib.clear_background(Raylib::RAYWHITE)
  arm.call(font, rows, icon_rows, tex, 7.0f32)
  Raylib.end_texture_mode
  target
end

def present_kept(target : Raylib::RenderTexture2D) : Nil
  t = target.texture
  RLGL.draw_render_batch_active
  RLGL.disable_color_blend
  Raylib.draw_texture_pro(t,
    Raylib::Rectangle.new(x: 0f32, y: 0f32, width: t.width.to_f32, height: -t.height.to_f32),
    Raylib::Rectangle.new(x: 0f32, y: 0f32, width: t.width.to_f32, height: t.height.to_f32),
    Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
  RLGL.draw_render_batch_active
  RLGL.enable_color_blend
end

# The third arm is a control on the control: the same no-ground frame in
# a second render texture, made after the ground's. On the desk's
# llvmpipe the ground's kept frame first read +0.33 ms over the control
# on a draw that is the same quad. If this arm reads the same, the gap
# belongs to which texture is presented, not to the ground in it.
kept_none = kept_frame(font, chrome_rows, chrome_icon_rows, white, GROUND_SPECS[0].fn)
kept_still = kept_frame(font, chrome_rows, chrome_icon_rows, white, ground_arm(GROUND_STILL, GROUND_STILL))
kept_none2 = kept_frame(font, chrome_rows, chrome_icon_rows, white, GROUND_SPECS[0].fn)
kept = [
  {"kept frame, no ground (control)", kept_none},
  {"kept frame, still tree + page", kept_still},
  {"kept frame, no ground, 2nd texture", kept_none2},
]
kcpu = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
kframe = Hash(String, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
ROUNDS.times do |round|
  (round.odd? ? kept.reverse : kept).each do |(name, target)|
    c, w = time_one { |_| present_kept(target) }
    kcpu[name] << c
    kframe[name] << w
  end
end
kbase = stats(kcpu[kept[0][0]])[1]
kbase_frame = stats(kframe[kept[0][0]])[1]
puts "  presented: every frame after a still ground has drawn, with no input"
puts "  %-38s %s" % ["arm", "  cpu min   med   max  | vs none | frame min   med   max | vs none"]
kept.each do |(name, _)|
  lo, med, hi = stats(kcpu[name])
  flo, fmed, fhi = stats(kframe[name])
  wins = kframe[kept[0][0]].zip(kframe[name]).count { |(a, b)| a > b }
  mark = (wins.zero? || wins == ROUNDS) ? " " : "~"
  puts "  %-38s %6.3f %6.3f %6.3f |%+8.3f | %6.3f %6.3f %6.3f |%s%+7.3f" % [
    name, lo, med, hi, med - kbase, flo, fmed, fhi, mark, fmed - kbase_frame,
  ]
end
Raylib.unload_render_texture(kept_none)
Raylib.unload_render_texture(kept_still)
Raylib.unload_render_texture(kept_none2)
puts

# --- redraws a ground forces, from the app's own gate --------------------
#
# The gate is fed what each ground is (its uniform locations, above),
# stepped at 60 fps for 120 s with one input at t = 0, at the default
# Animation fps and Animation stops. A redraw it answers `due?` for is
# recorded again, as the app's draw would.
def forced_redraws(g : GroundShader) : {Int32, Int32, Float64?}
  gate = Burl::UI::AnimationGate.new
  gate.fps = Burl::UI::Settings::DEFAULT_ANIMATION_FPS
  gate.idle_stop_seconds = Burl::UI::Settings::DEFAULT_ANIMATION_STOP_SECONDS.to_f
  gate.input!(0.0)
  redraw = ->(at : Float64) do
    gate.begin_draw!
    gate.record!(g.name, "tree", 0.0, g.animated?)
    gate.end_draw!(at)
  end
  redraw.call(0.0)
  first_minute = 0
  second_minute = 0
  last_forced : Float64? = nil
  (1..(120 * 60)).each do |tick|
    at = tick / 60.0
    next unless gate.due?(at, true)
    redraw.call(at)
    at < 60.0 ? (first_minute += 1) : (second_minute += 1)
    last_forced = at
  end
  {first_minute, second_minute, last_forced}
end

puts "  redraws forced with no input (AnimationGate, Animation fps #{Burl::UI::Settings::DEFAULT_ANIMATION_FPS}, " \
     "Animation stops after #{Burl::UI::Settings::DEFAULT_ANIMATION_STOP_SECONDS} s)"
ground_forced = {} of String => Int32
[GROUND_STILL, GROUND_ANIMATED].each do |g|
  a, b, last = forced_redraws(g)
  ground_forced[g.name] = a
  puts "  %-14s %4d in the first minute (%.2f/s), %d in the second; last at %s" % [
    g.name, a, a / 60.0, b, last ? "%.3f s" % last : "never",
  ]
end
puts

# The headline: what each arm costs a second of a window nobody touches,
# the per-redraw frame delta times the redraws the gate forces.
puts "  while it moves, idle: per-redraw frame delta x forced redraws per second"
GROUND_SPECS.each_with_index do |s, si|
  next if si.zero?
  g = s.name.starts_with?("still") ? GROUND_STILL : GROUND_ANIMATED
  per_s = ground_forced[g.name] / 60.0
  delta = stats(grframe[s.name])[1] - grbase_frame
  puts "  %-38s %+7.3f ms x %5.2f/s = %+7.2f ms per second (%.2f%% of one second)" % [
    s.name, delta, per_s, delta * per_s, delta * per_s / 10.0,
  ]
end
puts

# --- text that adapts: measuring a ground, and each line's ink -----------
#
# Plan 1857 TEXT-ADAPT, which retired the contrast floor (FLOOR-BENCH's
# floored arms timed it; their numbers are on plan 1857). Text over a
# ground now changes color, from a coarse read-back of the ground that
# `App#measure_grounds!` takes between frames. Two costs, timed here:
#
#   measure   drawing the ground into a small texture (32 cells across,
#             one row per 4 pixels) and reading it back. Wall time,
#             because reading a texture back waits for the GPU, and that
#             wait is the cost to see. A still ground pays it once, when
#             it changes; an animated one every frame it draws.
#   lines     `TextAdapt.ink_for` for the 35 page lines, on the CPU, every
#             frame that draws text over a ground.
def measure_once(g : GroundShader, pane : Raylib::Rectangle, frame : Float32, tex : Raylib::Texture2D) : Array(Float64)
  cols = {Burl::UI::TextAdapt::MEASURE_COLS, pane.width.to_i}.min
  rows = {pane.height.to_i // Burl::UI::TextAdapt::MEASURE_ROW, 1}.max
  target = Raylib.load_render_texture(cols, rows)
  Raylib.begin_texture_mode(target)
  Raylib.clear_background(GROUND_FILL)
  push_ground_uniforms(g, pane, frame, pinned_time(frame))
  Raylib.begin_shader_mode(g.shader)
  band_quad(tex, Raylib::Rectangle.new(x: 0f32, y: 0f32, width: cols.to_f32, height: rows.to_f32))
  Raylib.end_shader_mode
  Raylib.end_texture_mode
  image = Raylib.load_image_from_texture(target.texture)
  colors = Raylib.load_image_colors(image)
  lum = Array(Float64).new(cols * rows) do |i|
    px = colors[i]
    Burl::UI::Theme::RGB.new(px.r, px.g, px.b).luminance
  end
  Raylib.unload_image_colors(colors)
  Raylib.unload_image(image)
  Raylib.unload_render_texture(target)
  lum
end

def time_measure(g : GroundShader, pane : Raylib::Rectangle, tex : Raylib::Texture2D) : Array(Float64)
  ROUNDS.times.map do |round|
    started = Time.instant
    measure_once(g, pane, 60f32 + round, tex)
    (Time.instant - started).total_milliseconds
  end.to_a
end

puts "  text that adapts (TEXT-ADAPT): measuring a ground, wall ms (reading back waits for the GPU)"
puts "  %-38s %s" % ["arm", "    min    med    max"]
{ {"still, tree 379x780", GROUND_STILL, GROUND_TREE}, {"still, page 679x780", GROUND_STILL, GROUND_PAGE},
 {"animated, tree 379x780", GROUND_ANIMATED, GROUND_TREE}, {"animated, page 679x780", GROUND_ANIMATED, GROUND_PAGE} }.each do |(name, g, pane)|
  measure_once(g, pane, 1f32, white) # the first, which compiles nothing new but allocates, is not timed
  lo, med, hi = stats(time_measure(g, pane, white))
  puts "  %-38s %6.3f %6.3f %6.3f" % [name, lo, med, hi]
end

ink_profile = Burl::UI::GroundProfile.new(GROUND_PAGE.x.to_i, 0, GROUND_PAGE.width.to_i, GROUND_PAGE.height.to_i,
  Burl::UI::TextAdapt::MEASURE_COLS, GROUND_PAGE.height.to_i // Burl::UI::TextAdapt::MEASURE_ROW,
  measure_once(GROUND_ANIMATED, GROUND_PAGE, 60f32, white))
ink_body = Burl::UI::Theme::RGB.new(80, 80, 80)
ink_fill = Burl::UI::Theme::RGB.new(245, 245, 245)
ink_times = ROUNDS.times.map do
  started = Time.instant
  CHROME_ROWS.times do |i|
    Burl::UI::TextAdapt.ink_for(ink_body, ink_fill, GROUND_PAGE.x.to_i + 20, GROUND_PAGE.x.to_i + 300,
      TEXT_TOP + i * ROW_HEIGHT, ROW_HEIGHT, ink_profile, 4.5)
  end
  (Time.instant - started).total_milliseconds
end.to_a
lo, med, hi = stats(ink_times)
puts "  %-38s %6.3f %6.3f %6.3f" % ["#{CHROME_ROWS} page lines' ink (cpu)", lo, med, hi]
puts

# --- TEXT-ADAPT-N: an animated ground read back once in N frames -------
#
# Plan 1857 TEXT-ADAPT-N. One second of an animated page at Animation fps
# 15, each drawn frame asking `TextAdapt::MeasureSchedule` whether to read
# the ground back: with `every` 1, as at 2984c6fc6, every frame; with the
# app's `ANIMATED_MEASURE_EVERY`, once in N. Read-back ms per second is
# the sum of the wall times of the measures the schedule asked for.
ANIMATION_FPS_DEFAULT = 15

def readback_ms_per_second(every : Int32, second : Int32, tex : Raylib::Texture2D) : {Float64, Int32}
  schedule = Burl::UI::TextAdapt::MeasureSchedule.new(every)
  ms = 0.0
  count = 0
  ANIMATION_FPS_DEFAULT.times do |f|
    next unless schedule.frame_drawn?("page", "cloud-meadow", true)
    started = Time.instant
    measure_once(GROUND_ANIMATED, GROUND_PAGE, ((second * ANIMATION_FPS_DEFAULT + f) * 4).to_f32, tex)
    ms += (Time.instant - started).total_milliseconds
    count += 1
    schedule.measured!("page", "cloud-meadow")
  end
  {ms, count}
end

n_every = Burl::UI::TextAdapt::ANIMATED_MEASURE_EVERY
puts "  TEXT-ADAPT-N: animated page, Animation fps #{ANIMATION_FPS_DEFAULT}, read-back ms per second"
puts "  %-38s %s" % ["arm", "    min    med    max  measures/s"]
{ {"every frame (as at 2984c6fc6)", 1}, {"once in #{n_every} (ANIMATED_MEASURE_EVERY)", n_every} }.each do |(name, every)|
  runs = ROUNDS.times.map { |r| readback_ms_per_second(every, r + 2, white) }.to_a
  lo, med, hi = stats(runs.map(&.[0]))
  puts "  %-38s %6.3f %6.3f %6.3f  %d" % [name, lo, med, hi, runs[0][1]]
end

# How far the page's ink moves while it waits for the next read-back. For
# 12 starting moments a minute apart, each of the 35 page lines' ink is
# worked out from the ground then and from the ground `age` frames later
# (at Animation fps 15); the step between the two is CIE76 delta E. Text
# that is N frames behind jumps by the age-N step when it catches up; a
# step under about 2.3 is the usual just-noticeable difference.
def lab(c : Burl::UI::Theme::RGB) : {Float64, Float64, Float64}
  r = Burl::UI::Theme::RGB.to_linear(c.r)
  g = Burl::UI::Theme::RGB.to_linear(c.g)
  b = Burl::UI::Theme::RGB.to_linear(c.b)
  x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
  y = 0.2126 * r + 0.7152 * g + 0.0722 * b
  z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
  f = ->(t : Float64) { t > 0.008856 ? Math.cbrt(t) : 7.787 * t + 16.0 / 116.0 }
  {116.0 * f.call(y) - 16.0, 500.0 * (f.call(x) - f.call(y)), 200.0 * (f.call(y) - f.call(z))}
end

def delta_e(a : Burl::UI::Theme::RGB, b : Burl::UI::Theme::RGB) : Float64
  la, lb = lab(a), lab(b)
  Math.sqrt((la[0] - lb[0]) ** 2 + (la[1] - lb[1]) ** 2 + (la[2] - lb[2]) ** 2)
end

def page_inks(frame : Float32, tex : Raylib::Texture2D, ink : Burl::UI::Theme::RGB,
              fill : Burl::UI::Theme::RGB) : Array(Burl::UI::Theme::RGB)
  profile = Burl::UI::GroundProfile.new(GROUND_PAGE.x.to_i, 0, GROUND_PAGE.width.to_i, GROUND_PAGE.height.to_i,
    Burl::UI::TextAdapt::MEASURE_COLS, GROUND_PAGE.height.to_i // Burl::UI::TextAdapt::MEASURE_ROW,
    measure_once(GROUND_ANIMATED, GROUND_PAGE, frame, tex))
  Array.new(CHROME_ROWS) do |i|
    Burl::UI::TextAdapt.ink_for(ink, fill, GROUND_PAGE.x.to_i + 20, GROUND_PAGE.x.to_i + 300,
      TEXT_TOP + i * ROW_HEIGHT, ROW_HEIGHT, profile, 4.5)
  end
end

LAG_AGES = [1, 2, 4, 6, 8, 10, 15, 30, 60, 120]
# Body ink (80 gray) mostly keeps 4.5:1 on cloud-meadow's light sky and
# never moves, which says nothing about lag; a muted ink (150 gray) is
# lifted on most lines, so its steps are the ones to read.
{ {"body 80", ink_body}, {"muted 150", Burl::UI::Theme::RGB.new(150, 150, 150)} }.each do |(ink_name, ink)|
  lag_steps = Hash(Int32, Array(Float64)).new { |h, k| h[k] = [] of Float64 }
  adapted = 0
  12.times do |s|
    # `frame` is what the bench's grounds take time from (`pinned_time`,
    # frame / 60); a frame at Animation fps 15 is 4 of those.
    base = 60f32 * 60f32 * s + 37f32
    start = page_inks(base, white, ink, ink_fill)
    adapted += start.count { |c| c != ink }
    LAG_AGES.each do |age|
      later = page_inks(base + 4f32 * age, white, ink, ink_fill)
      start.zip(later) { |a, b| lag_steps[age] << delta_e(a, b) }
    end
  end
  puts "  TEXT-ADAPT-N: #{ink_name} ink's step after `age` frames at 15 fps, CIE76 delta E, " \
       "#{adapted} of #{12 * CHROME_ROWS} lines changed color"
  puts "  %-38s %s" % ["age (frames)", "    med    p95    max"]
  LAG_AGES.each do |age|
    xs = lag_steps[age].sort
    puts "  %-38s %6.3f %6.3f %6.3f" % [age.to_s, xs[xs.size // 2], xs[(xs.size * 95) // 100], xs.last]
  end
end
puts

[GROUND_STILL, GROUND_ANIMATED].each { |g| Raylib.unload_shader(g.shader) }

# ---------------------------------------------------------------------
# The slow control.
# ---------------------------------------------------------------------
#
# A harness that cannot report slow is not evidence when it reports
# fast. Both timers are pointed at something whose cost is known in
# advance, and the two are pointed at *different* known-slow things
# because they are blind to different halves of a frame.
#
#   CPU: a calibrated busy wait of exactly 5 ms inside the timed region.
#        `cpu` must read ~5.00 and `frame` must read at least that.
#   GPU: a fragment shader with a 400-iteration loop, over a quad
#        covering most of the window. `cpu` submits one quad and must
#        stay near zero; `frame` must explode. If `frame` does not move,
#        the swap is not synchronising and every GPU number above is
#        unmeasured rather than small -- which is the failure mode this
#        section exists to rule out.

HEAVY_SRC = <<-GLSL
#version 330
in vec2 fragTexCoord;
out vec4 finalColor;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
void main() {
    vec2 p = fragTexCoord;
    float a = 0.0;
    for (int i = 0; i < 400; i++) {
        a += sin(p.x * float(i) * 0.37) * cos(p.y * float(i) * 0.51);
    }
    finalColor = vec4(fract(abs(a)), 0.2, 0.4, 1.0);
}
GLSL

puts "=" * 100
puts "slow control -- the same two timers, pointed at things that are known to be slow"
puts "=" * 100

# A failed control makes the bench exit 1 after the full log prints. The
# derivations that run it record that status in `$out/rc` rather than
# failing, so a run whose numbers are unmeasured reads as rc 1 and not as
# a clean run (plan 1857, GPUFINISH).
slow_control_failed = false

spin_cpu, spin_frame = time_one do |_|
  target = Time.instant + 5.milliseconds
  while Time.instant < target
  end
end
puts "  5.000 ms calibrated busy wait   cpu %6.3f ms   frame %6.3f ms" % [spin_cpu, spin_frame]
if (spin_cpu - 5.0).abs > 0.25
  puts "  FAIL: the cpu timer does not agree with a wait it can predict; nothing above is evidence."
  slow_control_failed = true
else
  puts "  ok: the cpu timer reports slow when the CPU is slow, to within 0.25 ms."
end

heavy = Raylib.load_shader_from_memory(Pointer(UInt8).null, HEAVY_SRC)
if Raylib.shader_valid?(heavy) && heavy.id != RLGL.get_shader_id_default
  full_src = Raylib::Rectangle.new(x: 0f32, y: 0f32, width: 1f32, height: 1f32)
  full_dst = Raylib::Rectangle.new(x: 0f32, y: 0f32, width: (WIN_W - 40).to_f32, height: (WIN_H - 40).to_f32)
  heavy_cpu, heavy_frame = time_one do |_|
    Raylib.begin_shader_mode(heavy)
    Raylib.draw_texture_pro(white, full_src, full_dst,
      Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
    Raylib.end_shader_mode
  end
  base_cpu, base_frame = time_one do |_|
    Raylib.draw_texture_pro(white, full_src, full_dst,
      Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
  end
  puts
  puts "  one %dx%d quad, 400-iteration fragment loop" % [WIN_W - 40, WIN_H - 40]
  puts "    with the heavy shader        cpu %6.3f ms   frame %6.3f ms" % [heavy_cpu, heavy_frame]
  puts "    the same quad, no shader     cpu %6.3f ms   frame %6.3f ms" % [base_cpu, base_frame]
  puts "    delta                        cpu %+6.3f ms  frame %+6.3f ms" % [heavy_cpu - base_cpu, heavy_frame - base_frame]
  if heavy_frame - base_frame > 1.0
    puts "  ok: the frame timer sees GPU work the cpu timer cannot -- which is why"
    puts "      both columns are reported above and why `cpu` alone would have"
    puts "      called this shader free."
  else
    puts "  FAIL: the frame timer did not move for work that must cost the GPU"
    puts "        milliseconds. Every `frame` number above is unmeasured, not small."
    slow_control_failed = true
  end
else
  puts "  FAIL: the heavy shader did not compile, so the frame timer was never"
  puts "        tested. Every `frame` number above is unmeasured, not small."
  slow_control_failed = true
end
Raylib.unload_shader(heavy)

# ---------------------------------------------------------------------
# The headline.
# ---------------------------------------------------------------------

puts
puts "=" * 100
puts "summary: cost of a shader icon per row, against the text marker the tree draws today"
puts "=" * 100
puts "  %-36s %s" % ["arm", "us/row at #{ROW_COUNTS.join(" / ")} rows (cpu median, control subtracted)"]
ladder(ROW_COUNTS.first).each_with_index do |s, si|
  next if si.zero?
  cells = ROW_COUNTS.map do |n|
    c, _ = results[{n, s.name}]
    base, _ = results[{n, ladder(n).first.name}]
    "%7.1f" % ((stats(c)[1] - stats(base)[1]) * 1000.0 / n)
  end
  puts "  %-36s %s" % [s.name, cells.join(" ")]
end
puts
puts "  the same thing on the timer that can see the GPU -- whole-tree frame time"
puts "  above the text control, as a share of the 16.67 ms budget. **This is the"
puts "  number the decision turns on**: the cpu column above is what the frame's"
puts "  CPU budget pays, and this is what the frame actually takes."
puts "  %-36s %s" % ["arm", "extra share of 16.67 ms at #{ROW_COUNTS.join(" / ")} rows"]
ladder(ROW_COUNTS.first).each_with_index do |s, si|
  next if si.zero?
  cells = ROW_COUNTS.map do |n|
    _, f = results[{n, s.name}]
    _, bf = results[{n, ladder(n).first.name}]
    "%+7.2f%%" % ((stats(f)[1] - stats(bf)[1]) * 100.0 / FRAME_BUDGET_MS)
  end
  puts "  %-36s %s" % [s.name, cells.join(" ")]
end

puts
puts "  and as a share of a 60fps frame, whole-tree:"
puts "  %-36s %s" % ["arm", "share of 16.67 ms at #{ROW_COUNTS.join(" / ")} rows"]
ladder(ROW_COUNTS.first).each_with_index do |s, si|
  cells = ROW_COUNTS.map do |n|
    c, _ = results[{n, s.name}]
    "%6.2f%%" % (stats(c)[1] * 100.0 / FRAME_BUDGET_MS)
  end
  puts "  %-36s %s" % [s.name, cells.join(" ")]
end

# Lifecycle: every program has to go before the context does. `id == 0`
# shaders still take `UnloadShader`'s branch and free the locs array
# `LoadShaderFromMemory` allocated on the failure path, which is why the
# compile-failure path above unloads too.
ICONS.each { |i| Raylib.unload_shader(i.shader) }
Raylib.unload_texture(white)
Raylib.unload_font(font)
Raylib.close_window
exit 1 if slow_control_failed

# Ticket #36's claim, reproduced rather than quoted: text measurement was
# 15-23% of burl's frame because raylib's `GetGlyphIndex` is a linear scan
# over the font's glyph array, and burl re-measured the same strings every
# frame for as long as the window stayed open.
#
#   nix develop .#ui
#   cd ui && crystal run bench/measure_text_bench.cr --release --link-flags -lraygui
#
# `--link-flags -lraygui` is not optional and is not this file's fault:
# `pkg-config` is on the devShell's PATH, nixpkgs' `raygui` ships a
# `raygui.pc` whose `Libs:` is empty (it is a header-only library there --
# see `raygui-lib` in ui/flake-module.nix), and Crystal prefers
# pkg-config's answer to its own `-lraygui` for an `@[Link("raygui")]`.
# The packaged build has no pkg-config and so never hits this. raygui is
# pulled in only because `Fonts.load` hands the loaded face to raygui's
# separate global font, which this bench wants to go through rather than
# around: loading the font a second way here would be a second thing that
# could disagree with what the app draws.
#
# It needs `lib/raylib-cr` (a `shards install` in `ui/`) and a display --
# any X server will do, including `Xvfb :99` with `DISPLAY=:99`, because
# nothing here is rendered. The window exists only because
# `LoadFontEx` uploads the atlas as a GL texture; `MeasureTextEx` itself
# is pure CPU work over that atlas' glyph array.
#
# The workload below is a *model* of the call pattern the profile
# attributed the cost to, not a replay of a real frame -- burl's own
# measure call sites are spread across eight files and half of them need a
# live `App`. What it reproduces is the three shapes that matter, in the
# proportion the profile found them:
#
#   App#append_wrapped   2.9%  -- word wrap, every token of the *whole*
#                                 document, every frame, plus a space
#   App#place_structured 8.8%  -- one measure per span on each *visible*
#                                 line
#   App#draw             2.1%  -- tree row labels, footer chips, and
#                                 `#draw_structured`'s second measure of a
#                                 span it has already placed
#
# The absolute numbers are this machine's; the ratio is the claim. Both
# arms measure the identical list of (text, size) pairs and their answers
# are compared pixel-for-pixel before any timing is reported -- a cache
# that is fast because it is wrong would otherwise look like a win.

require "raylib-cr"
require "../src/burl_ui/fonts"
require "raylib-compose/raylib_adapter"

FONT_SIZE   = 14
FOOTER_SIZE = 10
FRAMES      = 60

# ~60 KB of prose, the size of the note the headless profile in #36 was
# taken against.
#
# The vocabulary is the parameter that decides the answer, so it is
# deliberately large enough not to flatter the cache: ~150 types, which
# makes every generated *line* unique (only the 40 on screen are ever
# measured whole) while the tokens repeat the way tokens in real prose
# do. That repetition is not an artefact of the generator -- it is the
# property being exploited. A document has far fewer distinct words than
# words, and word wrap measures words.
WORDS = %w[
  the quick brown fox jumps over a lazy dog burl note tree outline
  knowledge base sqlite polyglot attachment wikilink markdown export
  frame glyph measure cache raylib widget editor caret selection
  paragraph heading emphasis code span list item checkbox project
  and or but if then when while because although before after until
  every some none each other another first second third last next
  file path folder window pane column row line text string buffer
  open close save read write delete restore rename move copy paste
  small large wide narrow deep shallow quick slow early late plain
  above below inside outside between across through around beyond
  really rather simply mostly always never often seldom usually
  system design record decision context problem answer question
  history version release commit branch merge ticket tracker issue
  keyboard mouse pointer cursor pixel colour border margin padding
  should would could must might shall will does did done doing
  people person reader writer author editor viewer session state
]

def build_document(bytes : Int32) : Array(String)
  rng = Random.new(4321)
  lines = [] of String
  total = 0
  while total < bytes
    line = Array.new(8 + rng.rand(6)) { WORDS[rng.rand(WORDS.size)] }.join(' ')
    lines << line
    total += line.bytesize + 1
  end
  lines
end

# The (text, size) pairs one frame asks for, in order.
def frame_workload(lines : Array(String)) : Array({String, Int32})
  work = [] of {String, Int32}

  # `#append_wrapped`: the whole document is re-wrapped every frame, and
  # wrapping asks for the width of each token and of the space before it.
  lines.each do |line|
    line.split(' ') do |token|
      work << {" ", FONT_SIZE}
      work << {token, FONT_SIZE}
    end
  end

  # `#place_structured`: only the lines actually on screen, one measure
  # per span, to advance x along the row.
  visible = lines.first(40)
  visible.each { |line| work << {line, FONT_SIZE} }
  # `#draw_structured`: a link span gets measured a *second* time in the
  # same frame, for its hit rectangle.
  visible.each_slice(6) { |slice| work << {slice.first, FONT_SIZE} }

  # `#draw_tree_column`: the visible tree rows' labels.
  20.times { |i| work << {"  " * (i % 4) + "> Note #{i}", FONT_SIZE} }

  # The footer's chips and save state, at their own smaller size.
  ["nav", "src", "move", "find", "saved 14:32", "unsaved - autosave in 3s"].each do |s|
    work << {s, FOOTER_SIZE}
  end

  work
end

Raylib.set_trace_log_level(Raylib::TraceLogLevel::Warning)
# Hidden rather than 1x1: `LoadFontEx` needs a GL context, and a window
# nobody has to look at is the cheapest way to have one.
Raylib.set_config_flags(Raylib::ConfigFlags::WindowHidden)
Raylib.init_window(320, 240, "burl measure-text bench")

font = Burl::UI::Fonts.load
if font.base_size != Burl::UI::Fonts::BASE_FONT_SIZE
  STDERR.puts "warning: BURL_UI_FONT_PATH did not resolve; benching raylib's built-in"
  STDERR.puts "         bitmap font, whose atlas is a different size. Run this inside"
  STDERR.puts "         `nix develop .#ui`, which sets that variable."
end
puts "font: base_size=#{font.base_size} glyph_count=#{font.glyph_count}"

lines = build_document(60_000)
work = frame_workload(lines)
distinct = work.to_set.size
puts "document: #{lines.size} lines, ~#{lines.sum(&.bytesize) // 1000} KB"
puts "frame:    #{work.size} measure calls, #{distinct} of them distinct"
puts

# --- arm 1: what `App#measure_text` used to do ------------------------
uncached_widths = [] of Int32
start = Time.instant
FRAMES.times do |f|
  work.each do |(text, size)|
    w = Raylib.measure_text_ex(font, text, size.to_f32, Burl::UI::Fonts::TEXT_SPACING).x.round.to_i
    uncached_widths << w if f.zero?
  end
end
uncached = Time.instant - start

# --- arm 2: what it does now ------------------------------------------
cache = RaylibCompose::MeasureCache.new(Burl::UI::Fonts::TEXT_SPACING)
cached_widths = [] of Int32
start = Time.instant
FRAMES.times do |f|
  work.each do |(text, size)|
    w = cache.measure(font, text, size)
    cached_widths << w if f.zero?
  end
end
cached = Time.instant - start

# The assertion that makes the timings mean anything.
if uncached_widths != cached_widths
  differing = uncached_widths.zip(cached_widths).count { |(a, b)| a != b }
  abort "FAIL: the cache changed #{differing} of #{uncached_widths.size} measured widths"
end
puts "widths identical across all #{uncached_widths.size} measurements (#{FRAMES} frames each)"
puts

u = uncached.total_milliseconds / FRAMES
c = cached.total_milliseconds / FRAMES
puts "uncached: #{u.round(3)} ms/frame"
puts "cached:   #{c.round(3)} ms/frame   (#{(u / c).round(1)}x)"
puts "at 60fps that is #{(u / 16.67 * 100).round(1)}% of the frame budget before, " \
     "#{(c / 16.67 * 100).round(1)}% after"
# MeasureCache no longer reports its size (it became generational, and its
# store is private); every miss stores one entry, so misses bound it.
puts "cache: #{cache.hits} hits / #{cache.misses} misses (at most #{cache.misses} entries)"

Raylib.close_window

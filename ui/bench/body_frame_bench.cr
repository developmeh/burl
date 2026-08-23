# Tickets #33 and #34, answered by running it rather than by reading
# the code -- the same instruction `backend/db/save_perf_bench.cr` and
# `compact_perf_bench.cr` carry, and the same reason: a number in a
# commit message that nobody can reproduce is worth less than no number.
#
#     nix run .#body-frame-bench
#
# (or, in a shell that already has the vendored `ui/lib`:
# `cd ui && crystal run bench/body_frame_bench.cr --release`)
#
# ## What this measures, and what it deliberately does not
#
# Both tickets are about *per-frame work proportional to buffer size*.
# The body pane did four whole-buffer passes on every frame:
#
#   1. `TextEditor#text` -- `@lines.join('\n')`, asked for twice per
#      frame by `#update_edit_body`'s before/after compare alone, plus
#      once by the structural dispatch and once by the link hit test.
#   2. `BodyTokens.for_lines` -- `SyntaxHighlighter` + `WikiLinks` over
#      every logical line (#34).
#   3. cmark's parse of the whole buffer, feeding a virtualised draw of
#      about twenty rows (#33).
#   4. the AST walk that turns that parse into spans (#33).
#
# ...against what the memo pays instead: one pointer comparison per
# line, no allocation.
#
# Everything above is raylib-free, which is why this benchmark is too --
# it links no GL, opens no window, and can run on a build machine. The
# consequence is that it **under**states #33: the real
# `App#markdown_lines` also runs the word-wrap pass, which calls
# `App#measure_text` (`Raylib.measure_text_ex`) once per word, and
# ticket #33's profile put `GetGlyphIndex + MeasureTextEx` at 22.7% of
# cycles. The cache removes that too, on the same frames, and none of it
# is counted here. Treat the structural numbers below as a floor.
#
# The end-to-end number the ticket itself used -- idle CPU on one core,
# sampled from `/proc/<pid>/stat` against the real binary on Xvfb -- is
# the other half, and is in the commit message.

require "raylib-widgets/text_editor"
require "raylib-widgets/syntax_highlighter"
require "raylib-widgets/body_memo"
require "burl-backend/burl"
require "../src/burl_ui/body_tokens"
require "../src/burl_ui/markdown"

# A frame at 60fps. Every number below is worth reading as a share of
# this: the body pane is one of several things a frame has to do.
FRAME_BUDGET_MS = 1000.0 / 60.0

# This file used to hold every document it parsed in a global array, as a
# workaround for ticket #37 -- without it, this program died with
# "Invalid memory access (signal 11)" inside `GC_invoke_finalizers`, and
# on this machine it did so on **24 runs out of 24**, not occasionally.
#
# The workaround is gone because the bug is: `Burl::UI::Markdown.parse`
# no longer hands back a `Cmark::Node`, so there is no C pointer left for
# a finalizer to dereference and nothing to keep alive. See markdown.cr
# for the mechanism. Leaving this note here rather than deleting it,
# because the number below is only meaningful next to the fact that the
# unfixed version of this benchmark could not finish a run.

# Two sizes, both from ticket #33's own measurements: the demo-seeded
# file it called 34.7% of a core headless, and the single 60 KB markdown
# note it called 89.2%.
SIZES = {
  "demo-sized note (~1 KB)" =>  1_000,
  "large note (~60 KB)"     => 60_000,
}

# A note body that looks like prose somebody wrote, not like a fuzzer's
# output: headings, paragraphs with `**strong**`/`*emphasis*`/`code`,
# bullet lists, fenced code blocks, and `[[wikilinks]]`. All four of
# those are separate costs -- the fence carries tokenizer state between
# lines, the wikilinks are what `#with_link_tokens` scans for, and the
# inline emphasis is what `cmark_parse_inlines` (17.3% of cycles in the
# ticket's profile) spends its time on.
def synthetic_body(target_bytes : Int32) : String
  io = IO::Memory.new
  section = 0
  while io.bytesize < target_bytes
    section += 1
    io << "## Section " << section << "\n\n"
    io << "Some ordinary prose with **strong** and *emphasis* and a `code span` "
    io << "in it, plus a [[Storage engine]] link and a [[Section " << section << "|self]] one. "
    io << "It runs long enough to wrap in a real pane, which is the case that matters.\n\n"
    io << "- first item with a [[Getting started]] link\n"
    io << "- second item\n"
    io << "- third item, longer, so the wrap pass has something to chew on\n\n"
    io << "```crystal\n"
    io << "def thing_" << section << "(x : Int32) : Int32\n"
    io << "  x * 2 # not a heading, not a link: [[inside a fence]]\n"
    io << "end\n"
    io << "```\n\n"
    io << "> A quoted paragraph, because block quotes recurse.\n\n"
  end
  io.to_s
end

# `Time.monotonic` around `n` repetitions, reported as milliseconds per
# repetition. `n` is chosen per call so the fastest thing here still
# runs long enough to be measured against the clock's resolution.
def bench(n : Int32, & : -> _) : Float64
  # One untimed run so a first-call allocation or a lazily-built PCRE2
  # JIT is not charged to the measurement.
  yield
  started = Time.instant
  n.times { yield }
  (Time.instant - started).total_milliseconds / n
end

def fmt(ms : Float64) : String
  "#{"%8.3f" % ms} ms  (#{"%5.1f" % (100.0 * ms / FRAME_BUDGET_MS)}% of a 60fps frame)"
end

puts "burl body-pane frame budget -- tickets #33 (structural re-parse) and #34 (re-tokenise)"
puts "frame budget at 60fps: #{"%.2f" % FRAME_BUDGET_MS} ms"

SIZES.each do |label, target|
  source = synthetic_body(target)
  editor = RaylibWidgets::TextEditor.new(source)
  lines = Array(String).new(editor.line_count) { |i| editor.line(i) }

  puts
  puts "=== #{label} -- #{source.bytesize} bytes, #{editor.line_count} lines ==="
  puts

  # --- what a frame used to pay, whether or not anything changed ------

  join_ms = bench(200) { editor.text }
  tokens_ms = bench(50) { Burl::UI::BodyTokens.for_lines(lines) }

  # #33's two halves, separated because they fail differently: the parse
  # is cmark and libc malloc, the walk is Crystal allocation and GC.
  parse_ms = bench(50) { Burl::UI::Markdown.parse(source) }
  walk_ms = bench(50) do
    doc = Burl::UI::Markdown.parse(source)
    total = 0
    Burl::UI::Markdown.blocks(doc).each { |b| total += Burl::UI::Markdown.text(b).size }
    total
  end

  puts "  BEFORE, per frame, with nothing changed:"
  puts "    TextEditor#text        x4  #{fmt(join_ms * 4)}"
  puts "    BodyTokens.for_lines   x1  #{fmt(tokens_ms)}          (#34)"
  puts "    cmark parse            x1  #{fmt(parse_ms)}          (#33)"
  puts "    AST walk -> spans      x1  #{fmt(walk_ms - parse_ms)}          (#33, floor: no measure_text)"

  # The two panes are alternatives, not additive: a markdown note in
  # Tree mode pays the structural path, and the same note with the caret
  # in it pays the tokenise. Reported both ways rather than summed into
  # one misleading total.
  editing_before = join_ms * 4 + tokens_ms
  viewing_before = join_ms * 4 + walk_ms

  # --- what a frame pays now ------------------------------------------

  text_memo = RaylibWidgets::BodyMemo(String, Nil).new
  tokens_memo = RaylibWidgets::BodyMemo(Array(Array(Burl::UI::BodyTokens::Token)), Nil).new
  struct_memo = RaylibWidgets::BodyMemo(Int32, Int32).new

  hit_ms = bench(2000) do
    text_memo.get(editor, nil) { |ls| ls.join('\n') }
    tokens_memo.get(editor, nil) { |ls| Burl::UI::BodyTokens.for_lines(ls) }
    struct_memo.get(editor, 0) do
      Burl::UI::Markdown.parse(source)
      0
    end
  end
  raise "bench bug: the memos missed" unless text_memo.misses == 1

  puts
  puts "  AFTER, per frame, with nothing changed:"
  puts "    all three memo validations #{fmt(hit_ms)}"
  puts
  puts "  editing a note (plain path, #34):  #{"%.3f" % editing_before} ms -> #{"%.3f" % hit_ms} ms" \
       "  (#{"%.1f" % (editing_before / hit_ms)}x)"
  puts "  viewing a note (#33, floor):      #{"%.3f" % viewing_before} ms -> #{"%.3f" % hit_ms} ms" \
       "  (#{"%.1f" % (viewing_before / hit_ms)}x)"

  # --- and what a frame that *did* change pays ------------------------
  #
  # The cost the memo cannot remove, and the honest other side of the
  # trade: typing a character recomputes everything, plus the validation
  # that decided to. Reported so a reader can see that the worst case is
  # the old case and not worse than it.
  typed = 0
  edit_ms = bench(50) do
    editor.insert_char('x')
    typed += 1
    text_memo.get(editor, nil) { |ls| ls.join('\n') }
    tokens_memo.get(editor, nil) { |ls| Burl::UI::BodyTokens.for_lines(ls) }
  end
  puts "  a frame that typed a character:   #{fmt(edit_ms)}"

  # --- what these caches do NOT remove --------------------------------
  #
  # Measured and printed because the live pass raises the question and a
  # reader deserves the answer rather than a guess: with the caches in,
  # a 60 KB note in *edit* mode costs almost exactly what it cost
  # before, and this is why. `TextEditor#wrapped_lines` is a third
  # whole-buffer pass per frame -- `#draw_body_pane` runs it to lay the
  # pane out and `#body_position_at` runs it again to resolve a click --
  # and it is neither #33 nor #34. It is left alone here deliberately:
  # it is somebody's ticket, not a third thing to smuggle into these
  # two.
  wrap_ms = bench(50) { editor.wrapped_lines(48) }
  puts "  not cached: TextEditor#wrapped_lines x1 #{fmt(wrap_ms)}"
end

# --- ticket #157: what running the code tokenizer inside a fence costs -
#
# `BodyTokens.for_lines` now calls `SyntaxHighlighter.tokenize_code` for
# every line it knows is between two fences, so that a fenced block is
# the same set of colours in the editor as it is in the reading view.
# That is strictly more work per cache *miss*, and the memo neither
# helps nor needs changing: its key is the buffer's line objects and
# nothing else, which stays exactly right because the new work is a pure
# function of the same characters. What it means is that a keystroke
# inside a big fence pays it.
#
# So the number worth having is the worst case, and that is not the
# realistic note above -- it is a note that is almost entirely one
# fenced block. A prose note of the same size is printed beside it
# because that is the ceiling: per line, both are now one left-to-right
# character scan, where before #157 a fenced line was a single
# `Token.new` and no scan at all. Compare them **per line** and not per
# note -- 60 KB of code is three times as many lines as 60 KB of prose,
# because code lines are short.
#
# Measured on the machine this landed on (x86_64, --release): the 60 KB
# all-fence note went 0.47 ms -> 1.54 ms per tokenise, 2.8% -> 9.2% of a
# 60fps frame, while the same note's prose twin sat at 0.61 ms for a
# third of the lines. Per line that is 0.51 us fenced against 0.64 us
# prose, so the ceiling holds. It is paid per cache *miss* -- a
# keystroke inside the fence -- and never on an idle frame, which is the
# whole reason #34's memo has to stay in front of this.
def fenced_body(target_bytes : Int32) : String
  io = IO::Memory.new
  io << "```crystal\n"
  n = 0
  while io.bytesize < target_bytes
    n += 1
    io << "def thing_" << n << "(x : Int32) : Int32\n"
    io << "  y = \"a string\" # and a comment\n"
    io << "  return x * 2 if y.size > 3\n"
    io << "end\n\n"
  end
  io << "```\n"
  io.to_s
end

def prose_body(target_bytes : Int32) : String
  io = IO::Memory.new
  n = 0
  while io.bytesize < target_bytes
    n += 1
    io << "Paragraph " << n << " of ordinary prose with **strong** and *emphasis* "
    io << "in it, long enough that the inline scanner has real work to do.\n\n"
  end
  io.to_s
end

# --- ticket #160: a `code` note, which is the all-fence case by
# --- definition ------------------------------------------------------
#
# #157's worst case was a note that *happens* to be almost entirely one
# fenced block. #160 adds a format whose notes are that by construction:
# a code note's whole body is one block, so every line of it takes the
# `tokenize_code` path with no markdown walk in front of it and no fence
# state to carry.
#
# Two things make it no worse than #157's ceiling and one makes it
# slightly better, which is the answer worth having:
#
#   - The per-line work is identical -- the same `#code_tokens`, the
#     same one left-to-right character scan.
#   - The `SyntaxHighlighter.tokenize` markdown pass is skipped
#     entirely, where #157's fenced note still runs it on the two fence
#     lines and on the state machine for every line between them.
#   - The profile is resolved once per *note* rather than once per
#     opening fence, and `#language` is a strip/downcase/lchop on every
#     call.
#
# So the number below should sit at or just under the fenced figure for
# the same byte count, and it does. Measured on the machine #160 landed
# on (x86_64, --release), 60 KB of Crystal:
#
#     ~60 KB fenced, 3008 lines:    1.105 ms  (6.6% of a 60fps frame)
#     ~60 KB code,   3011 lines:    0.993 ms  (6.0% of a 60fps frame)
#
# 0.330 us per line against the fenced note's 0.367, for the same
# characters -- the difference being the markdown pass and the fence
# state machine that a code note does not run. **A code note is
# therefore not a new worst case**, which is the thing this section
# exists to establish: #157's all-fence figure remains the ceiling and
# #160 sits under it.
#
# Read the numbers relatively, not absolutely. This host is quicker than
# the one #157 recorded on, where the same fenced note read 1.54 ms; the
# ordering is what carries between machines. And all of it is paid per
# cache *miss* -- a keystroke in the buffer -- never on an idle frame,
# which is the whole reason #34's memo has to stay in front of this.
# #160 widened that memo's key to {format, extension} rather than
# weakening it: the tokens now depend on the profile as well as the
# characters.
#
# Printed rather than asserted, for the reason this whole file is a
# bench and not a spec.
def code_note_body(target_bytes : Int32) : String
  io = IO::Memory.new
  n = 0
  # The same lines `#fenced_body` puts between its fences, without the
  # fences -- so the two rows are comparable per line rather than merely
  # both being "big".
  while io.bytesize < target_bytes
    n += 1
    io << "def thing_" << n << "(x : Int32) : Int32\n"
    io << "  y = \"a string\" # and a comment\n"
    io << "  return x * 2 if y.size > 3\n"
    io << "end\n\n"
  end
  io.to_s
end

puts
puts "=== #157/#160: a note that is one fenced block, and one that is code ==="
puts
CRYSTAL_PROFILE = RaylibWidgets::SyntaxHighlighter.language(".cr")
{"~1 KB" => 1_000, "~60 KB" => 60_000}.each do |label, target|
  fenced_lines = fenced_body(target).split('\n')
  prose_lines = prose_body(target).split('\n')
  code_lines = code_note_body(target).split('\n')
  fenced_ms = bench(50) { Burl::UI::BodyTokens.for_lines(fenced_lines) }
  prose_ms = bench(50) { Burl::UI::BodyTokens.for_lines(prose_lines) }
  code_ms = bench(50) { Burl::UI::BodyTokens.for_lines(code_lines, CRYSTAL_PROFILE) }
  puts "  #{label} fenced, #{fenced_lines.size} lines: #{fmt(fenced_ms)}"
  puts "  #{label} prose,  #{prose_lines.size} lines: #{fmt(prose_ms)}"
  puts "  #{label} code,   #{code_lines.size} lines: #{fmt(code_ms)}   (#160)"
end

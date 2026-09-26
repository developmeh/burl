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

# A proportional font, in the only sense the measured-wrap arm below
# needs one: a width per character, summed left to right.
#
# The numbers are DejaVu Sans' rough proportions at 14px -- the face
# `Fonts.load` bakes -- rounded to whole pixels, because what is being
# timed is the wrap algorithm's shape and not raylib's glyph lookup. The
# real thing goes through `App#measure_text`; see the arm itself for why
# these numbers make its answer a floor rather than an estimate.
GLYPH_PX = begin
  w = Hash(Char, Int32).new(8)
  "iljI|!.,:;'`".each_char { |c| w[c] = 4 }
  "ftr()[]{}-\\/".each_char { |c| w[c] = 5 }
  " ".each_char { |c| w[c] = 4 }
  "mwMW@".each_char { |c| w[c] = 13 }
  "ABCDEFGHKLNOPQRSTUVXYZ".each_char { |c| w[c] = 10 }
  w
end

# How many times the measured-wrap arm asked. Counted because it is the
# bridge to the *other* bench: `bench/measure_text_bench.cr` prices one
# real `App#measure_text` call against the real font, and this number
# times that price is what the measured wrap actually costs in the app.
# On the machine this landed on, that bench put a `RaylibCompose::MeasureCache`
# hit at ~11ns and a miss at ~0.9us, i.e. an 80x spread -- which is why
# the number that matters for a wrap is not the call count alone but how
# much of it the cache absorbs. Nearly all of it, in the steady state:
# the wrap measures whole logical lines and their prefixes, the same
# strings frame after frame, and only the edited line's are new.
GLYPH_CALLS = [0]

def glyph_width(text : String) : Int32
  GLYPH_CALLS[0] += 1
  total = 0
  text.each_char { |c| total += GLYPH_PX[c] }
  total
end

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
  "demo-sized note (~1 KB)" => 1_000,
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

  # --- the third whole-buffer pass, which was somebody's ticket -------
  #
  # This block used to end with one line and a shrug: `wrapped_lines` is
  # a third whole-buffer pass per frame -- `#draw_body_pane` runs it to
  # lay the pane out and `#body_position_at` runs it again to resolve a
  # click -- it is neither #33 nor #34, and it was left alone as
  # somebody's ticket. That ticket was #209, and it changed both halves
  # of what there is to measure here, so all four numbers are printed
  # rather than the one.
  #
  # **What #209 did.** The pane used to divide its width by an average
  # glyph width and wrap on the quotient as a column count, which is
  # wrong for a proportional font in two ways no column count can fix
  # (see `App#recompute_layout!`). It now wraps on the measured pixel
  # width of each candidate segment. Measuring is strictly more work per
  # wrap, so the wrap is now cached against the buffer's line objects --
  # `BodyMemo`'s argument, applied inside `TextEditor`.
  #
  # **What this arm can and cannot see.** Everything in this file is
  # raylib-free, and the measure function below is a plain per-character
  # width table, not `App#measure_text`. So the *shape* of the cost is
  # right (one left-to-right pass over each candidate prefix, binary
  # search for the break) and the constant is optimistic: the real one
  # calls `RaylibCompose::MeasureCache`, which is a hash lookup on a hit and
  # `Raylib::MeasureTextEx` -- a linear scan of the font's glyph array
  # per character -- on a miss. Read the measured numbers below as a
  # floor, the same way the structural numbers at the top of this file
  # are a floor for the same reason.
  #
  # The pixel budget is chosen to produce roughly the row count 48
  # columns did, so the two arms are laying out the same document into
  # the same shape and the row counts are printed to show it.
  wrap_px = 48 * 8
  measured = RaylibWidgets::TextEditor::WrapWidth.pixels(wrap_px, 1,
    ->(wl : RaylibWidgets::TextEditor::WrappedLine) { glyph_width(wl.text) })

  # `#forget_wrap!` inside the timed block on the two "cold" arms: three
  # nil assignments against a whole-buffer wrap. Without it every
  # iteration after the first would be measuring the cache, which is the
  # next two lines' job.
  cold_cols_ms = bench(50) { editor.forget_wrap!; editor.wrapped_lines(48) }
  warm_cols_ms = bench(2000) { editor.wrapped_lines(48) }
  cold_px_ms = bench(50) { editor.forget_wrap!; editor.wrapped_lines(measured) }
  warm_px_ms = bench(2000) { editor.wrapped_lines(measured) }

  editor.forget_wrap!
  col_rows = editor.wrapped_lines(48).size
  editor.forget_wrap!
  GLYPH_CALLS[0] = 0
  px_rows = editor.wrapped_lines(measured).size
  px_calls = GLYPH_CALLS[0]

  puts
  puts "  TextEditor#wrapped_lines (#209), per whole-buffer wrap:"
  puts "    by columns, cold  x1  #{fmt(cold_cols_ms)}   (#{col_rows} visual rows)"
  puts "    by pixels,  cold  x1  #{fmt(cold_px_ms)}   (#{px_rows} visual rows, floor: no raylib)"
  puts "      ...asking #{px_calls} measurements, #{"%.1f" % (px_calls / px_rows.to_f)} per visual row"
  puts "  ...and per *frame*, which is what the pane actually asks for:"
  puts "    by columns, cached    #{fmt(warm_cols_ms)}"
  puts "    by pixels,  cached    #{fmt(warm_px_ms)}"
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

# --- ticket #344: what naming the attachment list in the key costs -----
#
# #344 put `Array(Attachment)` into `App::StructuredKey`, because
# `#append_image` reads `@attachments` and the key did not name it -- so
# an inline image whose span was laid out while its attachment was
# `Absent` went on drawing `[image absent: ...]` after
# `burl-backend rehydrate` (#337, ADR-0038) filled it in. The ticket
# asked for this number rather than an assurance: the key is compared
# with `==` on **every** frame, and a whole array of structs in it is a
# cost every note pays, including the ones with no attachments and the
# ones with no images.
#
# What is measured is exactly the added work: `Array#==` over two equal
# lists, which is the idle case and therefore the one that runs sixty
# times a second forever. An unequal list short-circuits at the first
# differing row and is strictly cheaper, and it happens once.
#
# Four sizes, and only the last is a guess about the future: 0 is most
# notes, 3 is the CONTEXT column with a normal note in it, 16 is a note
# somebody has been filing things in, and 128 is `MAX_ATTACHMENT_OPENS`
# -- the point past which `#attachment_action_for` stops handing out
# actions at all, i.e. the most rows this list is designed to hold.
#
# `filename` is deliberately a *long* name with a shared prefix: two
# equal strings are compared by `memcmp` after a `same?` and a bytesize
# check, and every row here is a fresh `String` object exactly as the
# per-frame `Attachments#list` query produces. A three-character name
# would price the pointer comparison rather than the compare.
#
# Printed rather than asserted, like everything else in this file.
def attachment_rows(n : Int32) : Array(Burl::Attachment)
  Array(Burl::Attachment).new(n) do |i|
    Burl::Attachment.new(
      kind: Burl::Attachment::Kind::Chunked,
      note_id: 3_i64,
      filename: String.build { |io| io << "a-fairly-ordinary-screenshot-name-" << i << ".png" },
      mime: String.new("image/png".to_slice),
      size: 40_000_i64 + i,
      created_at: String.new("2026-09-06T14:32:00Z".to_slice),
      file_id: (i + 1).to_i64,
      presence: Burl::Attachment::Presence::Present,
    )
  end
end

puts
puts "=== #344: Array(Attachment) == , once per frame, in the structural key ==="
puts
[0, 3, 16, 128].each do |n|
  # Two independently built lists, so nothing here can be answered by
  # `same?` on the arrays or on the strings inside them -- which is what
  # the app has, since `#refresh_attachments` builds a new list off the
  # database every frame and the memo holds the one from its last miss.
  held = attachment_rows(n)
  fresh = attachment_rows(n)
  raise "bench bug: the two lists are not equal" unless held == fresh
  eq_ms = bench(20_000) { held == fresh }
  # Microseconds as well as `fmt`'s share of a frame: this is the one
  # arm in the file whose honest answer rounds to `0.000 ms  ( 0.0%)`,
  # and a column of zeroes is not a measurement anybody can quote.
  puts "  #{"%3d" % n} attachment(s): #{fmt(eq_ms)}   #{"%7.3f" % (eq_ms * 1000)} us"
end

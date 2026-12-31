# perf/complexity.cr -- plan 1509: four complexity guards, as growth exponents.
#
#   burl-perf-complexity N
#
# Times two operations on three non-ASCII bodies at 100 KB and at 800 KB, and
# prints, per run, `<measure>\t<run>\t<value>` (perf/summarize.sh's input):
#
#   complexity.markdown.100k / .800k   ms: Markdown.parse plus its inline
#                                      leaves (#574's body)
#   complexity.markdown.exponent       log(800 KB time / 100 KB time) / log 8
#   complexity.align.100k / .800k      ms: SourceAlign::Source.new plus
#                                      SourceAlign.align
#   complexity.align.exponent          the same exponent
#   complexity.paragraph.*             Markdown.parse on ONE paragraph
#   complexity.fence.*                 Markdown.parse on ONE fenced block
#   complexity.NAME.probe              the 100 KB vs 400 KB partial exponent,
#                                      the highest of its tries
#
# The exponent is the measure: about 1 for linear work and 2 for quadratic,
# on any machine at any load, which a fixed ceiling cannot say. These were
# wall-clock budgets (< 1 s at 100 KB) in ui/spec/markdown_spec.cr and
# ui/spec/source_align_spec.cr; plan 281 LOADBOUNDS moved the timing here
# and left the correctness checks there. The regressions they guard are a
# byte-to-character walk from byte 0 per node (markdown) and `source[j]`
# scanning from byte 0 (align).
#
# **Why an exponent across 8x, and not a ratio across 2x** (plan 1509,
# 2026-11-19). The parse's working set falls out of a cache somewhere in
# this range, and where depends on the machine and on what else is running.
# A 2x ratio that straddles the step reads it whole: correct code read
# 2.24-3.03 at 100/200 KB on the desktop, 2.47-2.73 at 400/800 KB there,
# and 2.80-3.13 at 400/800 KB on the box at load 22, against a quadratic's
# 4.0. A cache step is a bounded factor, so across 8x it shrinks in the
# exponent, and a quadratic term does not: correct code reads about
# 1.07-1.23 (laptop, desktop), the restored regressions 2.0. Pausing the GC
# moved nothing (2.23-2.95 at 100/200 KB), so it is not collection.
#
# An exponent is a QUADRATIC tripwire, not a proof of linearity: an n log n
# regression reads a little over 1, the same as linear, and a quadratic
# term still small at 100 KB reads between 1 and 2 (burl-support2). As
# arithmetic: with t = a*n + b*n^2 and the quadratic 20% of the time at
# 100 KB, t800/t100 = 8 * 3 / 1.25 = 19.2, an exponent of 1.42 -- under the
# 1.5 budget while the quadratic is already 2/3 of the time at 800 KB.
#
# **One long paragraph, and one long fenced block** (burl-support2's P1;
# plan 1509, ruled by burl-coordinator). The markdown body is short
# paragraphs, so a cost quadratic in ONE paragraph's or line's length
# reads linear there: the old spec's single 100 KB paragraph was the
# only shape that timed it, and plan 281 moved that timing out.
# `paragraph` is the same inline markup with no line break at all, so a
# walk from the start of a node's line or paragraph is a walk from byte
# 0; `fence` is one fenced code block of short lines. The red frame is
# SourceIndex#offset counting characters from its LINE's start rather
# than reading the per-byte table (`@char_at_byte[base] +
# @source.byte_slice(base, byte - base).size`): it reads linear on the
# markdown body, and on `paragraph` its probe read 2.09 and 1.94 (40 s at
# 400 KB, laptop) against correct code's 1.24-1.32. The fence has no
# burl mutant of its own (that walk is per line, and its lines are short).
# It guards cmark-gfm's block parser, which moves with every nixpkgs bump
# and is nearly all of its time, and any per-line code-block work added
# to parse later -- highlighting, or a per-line source map from the
# block's start (burl-support2's L1). Not "unguarded nothing": keep it.
#
# Each time is the fastest of REPS tries, the two sizes interleaved, so a
# busy moment slows one try rather than one size, and each try starts
# after a GC.collect: without it the larger parse paid for collections the
# allocations before it had owed, and one linear run read 3.76 as a 2x
# ratio (2026-11-19).
#
# The markdown body is one paragraph per line (a blank line after each),
# not the spec's single 100 KB paragraph, which on its own grew a little
# faster than linear. The regression bites either way, since the walk is
# from byte 0 of the WHOLE source for every node.
#
# **A regression stops in under a minute, not half an hour.** At 800 KB the
# #574 walk costs about 96 s a call (desktop), and every try would wait it
# out. So each run first probes 100 KB and 400 KB, and when that partial
# exponent is over the op's early line (1.8; 2.0 for markdown, 2.2 for
# paragraph) twice, the run ends before any 800 KB call:
# `regression: exponent X over budget between 100k and 400k`. The 800 KB
# calls run only for code that looks linear. Behind that, a call over
# CEILING_MS ends the run too: `regression: over the time ceiling`. A call
# cannot be cut off part way, so a run still pays for the call that trips
# either (burl-coordinator, plan 1509). The probe's partial exponent is
# printed too (`complexity.NAME.probe`, recorded, not judged), so every
# gate log shows the margin under the early-stop line.
#
# A stop is a build failure, not a gate verdict: the run exits 1, run.sh
# stops before summarizing, and the gate never sees the run. So a stop has
# no retake and no per-machine table, and it fails on a builder with no
# budgets too. That is intended: "twice" stands in for the retake, and the
# ceiling is about 45x the laptop's 800 KB call.
#
# Each operation is also checked to have done its work, and a wrong answer
# exits non-zero: an exponent of a broken parse would be a number about
# nothing.
# The window's markdown reader takes its tasks' boxes from the backend's
# parser, so the backend comes first. It is named as the window's files name
# it, which perf/flake-module.nix's build makes resolve.
require "burl-backend/burl"
require "../ui/src/burl_ui/markdown"
require "../ui/src/burl_ui/source_align"

REPS   = 5
SMALL  = 100_000
PROBE  = 400_000
LARGE  = 800_000

# The budget is 1.5 (perf/budgets.tsv); the early stop sits well over it,
# so a noisy single probe of correct code (about 1.1-1.25) cannot trip it,
# and a quadratic (2.0) trips 1.8. Each op names its own line (the ops table);
# BURL_PERF_COMPLEXITY_EARLY_EXPONENT overrides every op's, for the
# selftest. `paragraph`'s is 2.2: its correct probe read up to 1.49 on
# the box, and load inflates a probe for the whole run, so 1.8 left it a
# hard fail with no retake. Its regression is stopped by the ceiling at
# the defaults anyway (the red frame's 400 KB call took 34 s), so the
# early stop there only has to catch what the ceiling does not
# (burl-support2's L2). `markdown`'s is 2.0: its correct probe read a median
# of 1.5-1.6 under load, and the early stop only buys speed. A regression
# that slips past it is still caught by the time ceiling and by the 1.5
# exponent budget, so a higher line costs no detection, while 1.8 over a
# 1.6 baseline costs red checks under load (burl-coordinator).
EARLY_OVERRIDE = ENV["BURL_PERF_COMPLEXITY_EARLY_EXPONENT"]?.try(&.to_f)

# Correct code takes about 110 ms at 800 KB (laptop); 5 s leaves room for a
# loaded box. checks.burl-perf-complexity-selftest overrides both.
CEILING_MS = (ENV["BURL_PERF_COMPLEXITY_CEILING_MS"]? || "5000").to_f

# Seams for checks.burl-perf-complexity-selftest only, unset in the gate.
# CEILING_AT (in KB: 100, 400 or 800) applies the ceiling at that size
# alone, so each site where a call is held to it has its own arm.
# PROBE_STRETCH multiplies the FIRST probe call's time, standing in for one
# busy moment, so an arm can show that one probe over the line is retried
# and not believed.
CEILING_AT    = ENV["BURL_PERF_COMPLEXITY_CEILING_AT"]?.try(&.to_i)
PROBE_STRETCH = (ENV["BURL_PERF_COMPLEXITY_PROBE_STRETCH"]? || "1").to_f

# TIMES_MS, as "<100 KB>,<400 KB>,<800 KB>", is what every call of that
# size is read as having taken. The operation still runs and is still
# checked; only the clock's reading is dropped. The selftest's arms give
# their times this way, so a busy builder cannot change which stop fires.
TIMES_MS = ENV["BURL_PERF_COMPLEXITY_TIMES_MS"]?.presence.try(&.split(',').map(&.to_f))
abort "BURL_PERF_COMPLEXITY_TIMES_MS takes three times" unless TIMES_MS.nil? || TIMES_MS.try(&.size) == 3

usage = "usage: burl-perf-complexity N"

# **Each run in a fresh process.** In one process the times drift up run
# after run, the small size most (100 KB: 8 -> 25 ms over 8 runs, 800 KB:
# 75 -> 120 ms, laptop), so the exponent sank from 1.06 to 0.75 -- low
# enough to hide a mild regression. Each run allocates its bodies and
# trees again, and the heap they leave behind is the likely cause. So the
# parent runs nothing itself: it starts itself once per run with `--run R`
# and passes the output and a failure straight through.
if ARGV[0]? == "--run"
  runs = [(ARGV[1]? || abort usage).to_i]
else
  n = (ARGV[0]? || abort usage).to_i
  abort "N must be positive" unless n > 0
  self_path = Process.executable_path || abort "burl-perf-complexity: cannot find its own executable"
  (1..n).each do |r|
    status = Process.run(self_path, ["--run", r.to_s], output: STDOUT, error: STDERR)
    next if status.success?
    # A signalled child has no exit code (`exit_code` raises in Crystal
    # 1.21), so the signal is named here rather than lost under the
    # parent's own backtrace (burl-support2).
    if code = status.exit_code?
      exit(code.clamp(1, 255))
    end
    STDERR.puts "burl-perf-complexity: run #{r} ended by signal #{status}"
    exit 128 + (status.exit_signal?.try(&.value) || 0)
  end
  exit 0
end

def over_ceiling?(bytes : Int32, ms : Float64) : Bool
  ms > CEILING_MS && (CEILING_AT.nil? || CEILING_AT == bytes // 1000)
end

def under_ceiling(name : String, bytes : Int32, ms : Float64) : Float64
  if over_ceiling?(bytes, ms)
    abort "complexity.#{name}: regression: over the time ceiling: #{ms.round(1)} ms at " \
          "#{bytes // 1000} KB, ceiling #{CEILING_MS} ms"
  end
  ms
end

def timed(op : Proc(String, Float64), source : String, bytes : Int32) : Float64
  measured = op.call(source)
  return measured unless given = TIMES_MS
  given[{SMALL, PROBE, LARGE}.index!(bytes)]
end

def exponent(small_ms : Float64, small : Int32, large_ms : Float64, large : Int32) : Float64
  Math.log(large_ms / small_ms) / Math.log(large.to_f / small)
end

def body(line : String, bytes : Int32) : String
  line * (bytes // line.bytesize + 1)
end

def leaves(node : Burl::UI::Markdown::Node, into = [] of Burl::UI::Markdown::Node)
  into << node if node.type.text? || node.type.code?
  node.children.each { |child| leaves(child, into) }
  into
end

# More leaves than bytesize / per_leaf: the markdown body makes 5 leaves per
# 26 bytes, so /6 fails a parse that loses any one; one paragraph merges
# text across repeats into 4 per 25 bytes, so it is held to /8 (burl-support2).
def markdown_ms(source : String, per_leaf : Int32) : Float64
  found = [] of Burl::UI::Markdown::Node
  elapsed = Time.measure { found = leaves(Burl::UI::Markdown.parse(source)) }
  abort "markdown: #{found.size} leaves for #{source.bytesize} bytes" unless found.size > source.bytesize // per_leaf
  last = found.last
  abort "markdown: the last leaf's range is not its text" unless source[last.source_start...last.source_end] == last.literal
  elapsed.total_milliseconds
end

def align_ms(source : String) : Float64
  drawn = source.gsub("**", "")
  offsets = [] of Int32
  elapsed = Time.measure do
    shared = Burl::UI::SourceAlign::Source.new(source)
    offsets = Burl::UI::SourceAlign.align(drawn, shared, 0, source.size)
  end
  abort "align: #{offsets.size} offsets for #{drawn.size} characters" unless offsets.size == drawn.size
  abort "align: the last offset is #{offsets.last}, not #{source.size - 1}" unless offsets.last == source.size - 1
  elapsed.total_milliseconds
end

# One fenced block: a single node whose literal is the whole body.
def fence_ms(source : String) : Float64
  blocks = [] of Burl::UI::Markdown::Node
  elapsed = Time.measure { blocks = Burl::UI::Markdown.blocks(Burl::UI::Markdown.parse(source)) }
  abort "fence: #{blocks.size} blocks, not one code block" unless blocks.size == 1 && blocks[0].type.code_block?
  block = blocks[0]
  # Exactly the body between the two fence lines, not just its length.
  abort "fence: the literal is not the body between the fences" unless block.literal == source.byte_slice(4, source.bytesize - 8)
  abort "fence: the block's range ends at #{block.source_end}, not near #{source.size}" unless block.source_end >= source.size - 4
  elapsed.total_milliseconds
end

MARKDOWN_LINE = "é *ü* — `漢` 😀 x\n\n"
ALIGN_LINE    = "An em dash — 漢字 and 😀 here, **bold** too.\n"
# The same inline markup with no line break at all: one paragraph, one
# line, so a cost per node that walks from the start of its LINE or its
# paragraph is a walk from byte 0 here.
PARAGRAPH_LINE = "é *ü* — `漢` 😀 x "
FENCE_LINE     = "é ü — 漢 😀 `x` *y*\n"

ops = {
  "markdown"  => {->(bytes : Int32) { body(MARKDOWN_LINE, bytes) }, ->(s : String) { markdown_ms(s, 6) }, 2.0},
  "align"     => {->(bytes : Int32) { body(ALIGN_LINE, bytes) }, ->(s : String) { align_ms(s) }, 1.8},
  "paragraph" => {->(bytes : Int32) { body(PARAGRAPH_LINE, bytes) }, ->(s : String) { markdown_ms(s, 8) }, 2.2},
  "fence"     => {->(bytes : Int32) { "```\n" + body(FENCE_LINE, bytes) + "```\n" }, ->(s : String) { fence_ms(s) }, 1.8},
}

runs.each do |run|
  ops.each do |name, (make, op, own_early)|
    early = EARLY_OVERRIDE || own_early
    small = make.call(SMALL)
    # Once untimed, so the first try is not the one that pays for page
    # faults; under the ceiling all the same, as a regression's first call.
    under_ceiling(name, SMALL, timed(op, small, SMALL))

    # The probe: 100 KB (best of two) against 400 KB. Its 400 KB call is
    # judged by the exponent before the ceiling, so a regression is named
    # as one: the #574 walk's probe call (about 25 s) is over both. A probe
    # over the line is believed at once when its call was also over the
    # ceiling -- slow AND superlinear is not a busy moment -- and otherwise
    # only when a second probe agrees, so one busy moment cannot end a run
    # of linear code.
    probe = make.call(PROBE)
    partial = 0.0
    # The sample is the highest try, not the last: after a retry the last
    # is the one that passed, and the reading over the line -- how close
    # the op came, which is what the sample is for -- would otherwise live
    # only on stderr, which a passing part's run throws away (perf/run.sh;
    # batch 18's paragraph read 2.4, then 1.38, and the summary said 1.38;
    # burl-support2).
    highest = -Float64::INFINITY # no floor: a negative partial is printed as read
    2.times do |try|
      GC.collect
      base = Math.min(under_ceiling(name, SMALL, timed(op, small, SMALL)), under_ceiling(name, SMALL, timed(op, small, SMALL)))
      GC.collect
      probe_ms = timed(op, probe, PROBE)
      probe_ms *= PROBE_STRETCH if try == 0
      partial = exponent(base, SMALL, probe_ms, PROBE)
      highest = Math.max(highest, partial)
      if partial > early && (try == 1 || over_ceiling?(PROBE, probe_ms))
        abort "complexity.#{name}: regression: exponent #{partial.round(2)} over budget between " \
              "#{SMALL // 1000}k and #{PROBE // 1000}k (early stop over #{early}; " \
              "#{probe_ms.round(1)} ms at #{PROBE // 1000} KB)"
      end
      under_ceiling(name, PROBE, probe_ms)
      break unless partial > early
      STDERR.puts "complexity.#{name}: probe exponent #{partial.round(2)} over #{early} once; probing again"
    end

    large = make.call(LARGE)
    best_small = Float64::INFINITY
    best_large = Float64::INFINITY
    REPS.times do
      GC.collect
      best_small = Math.min(best_small, under_ceiling(name, SMALL, timed(op, small, SMALL)))
      GC.collect
      best_large = Math.min(best_large, under_ceiling(name, LARGE, timed(op, large, LARGE)))
    end
    printf "complexity.%s.100k\t%d\t%.3f\n", name, run, best_small
    printf "complexity.%s.800k\t%d\t%.3f\n", name, run, best_large
    printf "complexity.%s.probe\t%d\t%.3f\n", name, run, highest
    printf "complexity.%s.exponent\t%d\t%.3f\n", name, run, exponent(best_small, SMALL, best_large, LARGE)
  end
end

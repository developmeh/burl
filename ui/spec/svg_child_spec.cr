require "./spec_helper"
require "../src/burl_ui/svg_child"
require "../src/burl_ui/jobs"
require "base64"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

class Burl::UI::App
  def sc_drawer : SvgDrawer
    @svg_drawer
  end
end

# Plan 418 slice 2: resvg in a child process. The real child is this spec
# binary started with `--svg-worker` (spec_helper.cr answers the flag, as
# ui.cr does), so these drive the same code burl-ui runs. A child that
# hangs or dies is `sh`, which is what a hostile SVG makes of resvg.

private def sc_key(name : String) : Burl::UI::InlineImages::Key
  Burl::UI::InlineImages::Key.new(note_id: 1_i64, filename: name, size: 1_i64, created_at: "2026-11-20")
end

private def sc_svg(w : Int32, h : Int32) : Bytes
  %(<svg xmlns="http://www.w3.org/2000/svg" width="#{w}" height="#{h}"><rect width="#{w}" height="#{h}" fill="#c00"/><circle cx="#{w // 2}" cy="#{h // 2}" r="#{h // 3}" fill="#08f"/></svg>).to_slice
end

# burl-66's blur box (plan 418, 2026-10-14): one red rect, filtered over a
# region 2e6 units wide. resvg spends most of a second on it at 448 wide,
# all of it on the thread that draws it.
private BLUR = %(<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><filter id="f" x="-1e6" y="-1e6" width="2e6" height="2e6"><feGaussianBlur stdDeviation="1e5"/></filter><rect width="100" height="100" fill="red" filter="url(#f)"/></svg>).to_slice

private FONTS = [] of String

# Running, and not a zombie: an exited child nobody has reaped yet (a
# sandbox's pid 1 may not) still answers kill(pid, 0).
private def sc_running?(pid : Int64) : Bool
  return false unless Process.exists?(pid)
  stat = File.read("/proc/#{pid}/stat") rescue return false
  stat.split(") ", 2)[1]?.try(&.starts_with?("Z")) != true
end

# burl-ff's instancing bomb (plan 418, from lane-svgnest's break pass,
# 2026-10-15): a nested SVG of about 111 KB behind one image in the
# defs, instanced K times by use elements. usvg resolves the image's
# data href once per instance, with no cache, so the work grows with K:
# 31 ms at K=1, 5.4 s at K=1000, 26 s at K=4000, in a document of about
# 212 KB. No byte budget bounds it; only a clock does.
private def sc_use_bomb(k : Int32) : Bytes
  inner = String.build do |io|
    io << %(<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400">)
    2300.times { |i| io << %(<rect x="#{i % 397}" y="#{(i * 7) % 397}" width="3" height="3" fill="#a#{i % 10}#{i % 10}"/>) }
    io << "</svg>"
  end
  href = "data:image/svg+xml;base64,#{Base64.strict_encode(inner)}"
  String.build do |io|
    io << %(<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="400" height="400">)
    io << %(<defs><image id="pic" width="400" height="400" xlink:href="#{href}"/></defs>)
    k.times { io << %(<use xlink:href="#pic"/>) }
    io << "</svg>"
  end.to_slice
end

# The jobs thread's order of landing, for one SVG job and a bell-sized job
# submitted once the SVG job is drawing: which one the thread finished
# first. Submitted after the SVG job has started, not merely after it was
# submitted -- otherwise the bell can simply run before the SVG job begins,
# and the order says nothing about the thread (the first version of this
# example did exactly that, and its red arm came out [:bell, :svg]).
private def sc_landing_order(drawer : Burl::UI::SvgDrawer) : Array(Symbol)
  order = [] of Symbol
  started = Channel(Nil).new(1)
  jobs = Burl::UI::Jobs.new
  jobs.submit("svg") do
    started.send(nil)
    landed = drawer.draw(sc_key("blur.svg"), 448, BLUR, FONTS, nil)
    -> { order << (landed.natural ? :svg : :svg_failed); nil }
  end
  started.receive
  jobs.submit("bell") { -> { order << :bell; nil } }
  jobs.drain(60.seconds)
  order
end

describe Burl::UI::SvgChild::Host do
  # burl-ui draws its SVGs through the child, not in this process: the
  # renders that compare exactly through it are the child's pictures.
  it "is what a window draws its SVGs with" do
    with_test_db do |db|
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.sc_drawer.should be_a(Burl::UI::SvgChild::Host)
    end
  end

  it "draws an SVG in the child exactly as this process draws it" do
    host = Burl::UI::SvgChild::Host.new
    begin
      key = sc_key("a.svg")
      here = Burl::UI::SvgDrawer::InProcess.new.draw(key, 200, sc_svg(120, 60), FONTS, nil)
      there = host.draw(key, 200, sc_svg(120, 60), FONTS, nil)
      there.failure.should be_nil
      there.natural.should eq(here.natural)
      there.raster.not_nil!.width.should eq(here.raster.not_nil!.width)
      there.raster.not_nil!.height.should eq(here.raster.not_nil!.height)
      there.raster.not_nil!.pixels.should eq(here.raster.not_nil!.pixels)
      # A second picture, and the same one at another width, reuse the
      # one child.
      host.draw(sc_key("b.svg"), 128, sc_svg(40, 40), FONTS, nil).natural.should eq({40.0, 40.0})
      host.draw(key, 320, sc_svg(120, 60), FONTS, nil).raster.not_nil!.width.should eq(320)
      host.clear
      host.draw(key, 200, sc_svg(120, 60), FONTS, nil).natural.should eq({120.0, 60.0})
      host.spawned.should eq(1)
    ensure
      host.close
    end
  end

  it "says a document resvg refuses is refused, and keeps the child" do
    host = Burl::UI::SvgChild::Host.new
    begin
      refused = host.draw(sc_key("bad.svg"), 200, "<svg".to_slice, FONTS, nil)
      refused.natural.should be_nil
      refused.failure.should be_nil
      host.draw(sc_key("good.svg"), 200, sc_svg(10, 10), FONTS, nil).natural.should eq({10.0, 10.0})
      host.spawned.should eq(1)
      host.deaths.should eq(0)
    ensure
      host.close
    end
  end

  # The clock: a child that is up but never answers is killed at the
  # timeout, and that picture at that width is not sent again. A timeout is
  # not a death (burl-coordinator's ruling on support2's M2): three in a row
  # leave SVG drawing on.
  it "kills a child that does not answer in time, never sends that picture at that width again, and three timeouts leave drawing on" do
    host = Burl::UI::SvgChild::Host.new("sh", ["-c", "printf U; sleep 30"], timeout: 300.milliseconds)
    begin
      slow = host.draw(sc_key("slow.svg"), 200, sc_svg(10, 10), FONTS, nil)
      slow.failure.should eq(Burl::UI::SvgWorker::Failure::Timeout)
      host.poisoned?(sc_key("slow.svg"), 200).should be_true
      host.poisoned?(sc_key("slow.svg")).should be_false # only that width
      host.draw(sc_key("slow.svg"), 200, sc_svg(10, 10), FONTS, nil).failure.should eq(Burl::UI::SvgWorker::Failure::Timeout)
      host.spawned.should eq(1) # the poisoned width started no child
      host.draw(sc_key("slow.svg"), 264, sc_svg(10, 10), FONTS, nil)
      # Other bytes: the same bytes under another key are a copy, refused
      # since plan 418's residual L1 (the example below).
      host.draw(sc_key("other.svg"), 200, sc_svg(20, 20), FONTS, nil)
      host.spawned.should eq(3) # another width, and another picture, each got a fresh one
      host.deaths.should eq(0)
      host.disabled?.should be_false # three timeouts in a row, drawing still on
    ensure
      host.close
    end
  end

  # Plan 418's residual L1: the same hostile bytes attached again under
  # another name are the same content. A timeout poisons that content at
  # that width, so the copy is refused without a child; a different picture
  # still gets one.
  it "refuses a copy of a picture that timed out, under another key, without starting a child" do
    host = Burl::UI::SvgChild::Host.new("sh", ["-c", "printf U; sleep 30"], timeout: 300.milliseconds)
    begin
      host.draw(sc_key("slow.svg"), 200, sc_svg(10, 10), FONTS, nil).failure.should eq(Burl::UI::SvgWorker::Failure::Timeout)
      host.spawned.should eq(1)
      copy = host.draw(sc_key("slow-copy.svg"), 200, sc_svg(10, 10), FONTS, nil)
      copy.failure.should eq(Burl::UI::SvgWorker::Failure::Timeout)
      host.spawned.should eq(1) # no child for the copy
      host.draw(sc_key("other.svg"), 200, sc_svg(20, 20), FONTS, nil)
      host.spawned.should eq(2) # other bytes, a fresh child
    ensure
      host.close
    end
  end

  # The crash half: a child that dies mid-request (it says it is ready,
  # reads one byte of the request and exits) poisons that content at every
  # width.
  it "refuses a copy of a picture that crashed its child, at any width, without starting a child" do
    host = Burl::UI::SvgChild::Host.new("sh", ["-c", "printf U; head -c 1 > /dev/null; exit 3"])
    begin
      host.draw(sc_key("crash.svg"), 200, sc_svg(10, 10), FONTS, nil).failure.should eq(Burl::UI::SvgWorker::Failure::Crash)
      host.poisoned?(sc_key("crash.svg")).should be_true # the fixture fired: a crash mid-picture, not before ready
      host.draw(sc_key("crash-copy.svg"), 264, sc_svg(10, 10), FONTS, nil).failure.should eq(Burl::UI::SvgWorker::Failure::Crash)
      host.spawned.should eq(1)
    ensure
      host.close
    end
  end

  # support2's M1: a clear asked for while a large request is being written
  # must not land inside it. The child is a reader that says it is ready,
  # waits a second (so the 1 MiB request parks on the full pipe), then
  # copies its stdin to a file; the clear is asked for in that second.
  # What reached the child must be one whole request, and the clear goes
  # first on the next one.
  it "never writes a clear into a request in flight: it goes ahead of the next request" do
    with_test_dir do |dir|
      seen = File.join(dir, "stdin")
      host = Burl::UI::SvgChild::Host.new("sh", ["-c", "printf U; sleep 1; cat > '#{seen}'"], timeout: 3.seconds)
      big = (%(<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><!--) + "x" * (1 << 20) + %(--></svg>)).to_slice
      begin
        spawn { sleep 200.milliseconds; host.clear }
        host.draw(sc_key("big.svg"), 200, big, FONTS, nil).failure.should eq(Burl::UI::SvgWorker::Failure::Timeout)
      ensure
        host.close
      end
      io = IO::Memory.new(File.read(seen).to_slice)
      request = Burl::UI::SvgChild::Wire.read_request(io).not_nil!
      request.clear?.should be_false
      request.bytes.should eq(big) # whole: nothing was written into it
      io.read_byte.should be_nil   # and nothing after it: the clear waits for the next draw
    end
  end

  # support2's L2: the parent does not trust the child's numbers. A frame
  # whose raster is shorter than width * height * 4 would have raylib read
  # past it; one whose size is not finite would overflow on the frame.
  it "refuses an answer whose raster is short or whose size is not finite" do
    short = IO::Memory.new
    short.write_byte(Burl::UI::SvgChild::Wire::DRAWN)
    {100.0, 100.0}.each { |f| short.write_bytes(f, IO::ByteFormat::LittleEndian) }
    short.write_bytes(0_i64, IO::ByteFormat::LittleEndian)
    short.write_bytes(1000, IO::ByteFormat::LittleEndian)
    short.write_bytes(1000, IO::ByteFormat::LittleEndian)
    short.write_bytes(4_i64, IO::ByteFormat::LittleEndian)
    short.write(Bytes.new(4))
    short.rewind
    expect_raises(Burl::UI::SvgChild::Wire::Error, /1000 x 1000 raster in 4 bytes/) do
      Burl::UI::SvgChild::Wire.read_answer(short)
    end
    nan = IO::Memory.new
    nan.write_byte(Burl::UI::SvgChild::Wire::DRAWN)
    {Float64::NAN, 10.0}.each { |f| nan.write_bytes(f, IO::ByteFormat::LittleEndian) }
    nan.write_bytes(0_i64, IO::ByteFormat::LittleEndian)
    nan.write_bytes(-1, IO::ByteFormat::LittleEndian)
    nan.write_bytes(-1, IO::ByteFormat::LittleEndian)
    nan.write_bytes(0_i64, IO::ByteFormat::LittleEndian)
    nan.rewind
    expect_raises(Burl::UI::SvgChild::Wire::Error, /natural size/) do
      Burl::UI::SvgChild::Wire.read_answer(nan)
    end
  end

  # A crash: a child that dies (here before it is even up) fails the
  # picture as a crash, and three in a row turn SVG drawing off for the
  # session.
  it "fails a picture whose child died, and stops starting children after three deaths in a row" do
    host = Burl::UI::SvgChild::Host.new("sh", ["-c", "exit 3"])
    begin
      3.times do |i|
        host.disabled?.should be_false
        host.draw(sc_key("crash#{i}.svg"), 200, sc_svg(10, 10), FONTS, nil).failure.should eq(Burl::UI::SvgWorker::Failure::Crash)
      end
      host.deaths.should eq(3)
      host.disabled?.should be_true
      host.draw(sc_key("after.svg"), 200, sc_svg(10, 10), FONTS, nil).natural.should be_nil
      host.spawned.should eq(3) # none for the fourth
    ensure
      host.close
    end
  end

  # A child that cannot be started at all -- its executable is not there --
  # is not a death to count to three: no later picture would start it
  # either, so drawing turns off at once and nothing is tried again
  # (RESULTS 2083, svg_child.cr:199).
  it "turns drawing off at once when the child cannot be started, and does not try again" do
    host = Burl::UI::SvgChild::Host.new("/nonexistent/burl-svg-child", [] of String)
    begin
      host.draw(sc_key("first.svg"), 200, sc_svg(10, 10), FONTS, nil).failure.should eq(Burl::UI::SvgWorker::Failure::Crash)
      host.disabled?.should be_true
      host.draw(sc_key("second.svg"), 200, sc_svg(10, 10), FONTS, nil).failure.should eq(Burl::UI::SvgWorker::Failure::Crash)
      host.spawned.should eq(1)
    ensure
      host.close
    end
  end

  # The slice's point, on the real file (burl-coordinator): the instancing
  # bomb, drawn by the real child under a short clock. The request ends as
  # a timeout, the child is killed and the bomb's key is never sent again,
  # the next picture draws through a fresh child, and this thread kept
  # running meanwhile (a ticker fiber beside it counted). A drawer with no
  # clock would wait out the whole render, so the spec has a deadline of
  # its own and fails rather than hangs.
  it "times out the real use-instancing bomb in the child, poisons it, and draws the next picture through a fresh child" do
    bomb = sc_use_bomb(4000)
    (bomb.size > 200_000).should be_true # the fixture fired: the 212 KB shape
    host = Burl::UI::SvgChild::Host.new(timeout: 300.milliseconds)
    begin
      ticks = 0
      done = false
      spawn { until done
        ticks += 1; sleep 10.milliseconds
      end }
      answer = Channel(Burl::UI::SvgWorker::Landed).new(1)
      spawn { answer.send(host.draw(sc_key("bomb.svg"), 400, bomb, FONTS, nil)) }
      landed = select
      when got = answer.receive then got
      when timeout(20.seconds) then fail "the drawer was still blocked on the bomb after 20 s"
      end
      done = true
      landed.failure.should eq(Burl::UI::SvgWorker::Failure::Timeout)
      host.poisoned?(sc_key("bomb.svg"), 400).should be_true
      ticks.should be > 5 # this thread ran while the child drew
      host.spawned.should eq(1)
      host.draw(sc_key("after.svg"), 200, sc_svg(120, 60), FONTS, nil).natural.should eq({120.0, 60.0})
      host.spawned.should eq(2) # a fresh child drew it
    ensure
      host.close
    end
  end

  # A child whose parent dies while it is busy drawing ends on its own
  # (support2's L3, by the watcher rather than PR_SET_PDEATHSIG, which
  # follows the thread that spawned the child). The parent here is a
  # stand-in `sh` that starts the real child and says its pid; this spec
  # keeps the child's stdin open, so only the watcher can end it. The child
  # is given the instancing bomb, so it is mid-render, then the stand-in is
  # killed: the child must be gone within the bound.
  it "ends a child whose parent died while it was drawing" do
    exe = Process.executable_path.not_nil!
    # `<&0` matters: a shell starts a background job with its stdin from
    # /dev/null, so without it the child reads its end at once and exits
    # cleanly -- which looked like the watcher working, and on the box hid
    # the request's EPIPE behind it (the first run of this example).
    stand_in = Process.new("sh", ["-c", %("$0" --svg-worker <&0 & echo $! >&2; wait), exe],
      input: Process::Redirect::Pipe, output: Process::Redirect::Pipe, error: Process::Redirect::Pipe)
    child_pid = stand_in.error.gets.not_nil!.strip.to_i64
    begin
      stand_in.output.read_byte.should eq(Burl::UI::SvgChild::Wire::READY) # the fixture fired: the child is up
      Burl::UI::SvgChild::Wire.write_request(stand_in.input, "bomb", 400, sc_use_bomb(4000), FONTS, nil)
      sleep 300.milliseconds # into the render
      sc_running?(child_pid).should be_true
      stand_in.signal(Signal::KILL)
      stand_in.wait
      gone = false
      50.times do
        unless sc_running?(child_pid)
          gone = true
          break
        end
        sleep 100.milliseconds
      end
      gone.should be_true # within 5 s: the watcher polls about once a second
    ensure
      Process.signal(Signal::KILL, child_pid) rescue nil
      stand_in.input.close rescue nil
    end
  end

  # The AC beside the crash (plan 418): while a slow SVG is drawn, the jobs
  # thread's other work still runs. In this process the blur holds the
  # thread, so a job submitted after it lands after it (the red arm); in
  # the child, the job waits on the pipe and the other job lands first.
  it "frees the jobs thread while a slow SVG draws: a job submitted after it lands first" do
    sc_landing_order(Burl::UI::SvgDrawer::InProcess.new).should eq([:svg, :bell])
    host = Burl::UI::SvgChild::Host.new
    begin
      sc_landing_order(host).should eq([:bell, :svg])
    ensure
      host.close
    end
  end
end

# Plan 1591 slice 1: a PlantUML fence goes to the same child as an SVG.
# The child runs burl's PlantUML shard, then resvg on what it drew, so a
# fence is held to the same clock and the same poison as a hostile SVG.

# A sequence of `n` messages. The shard's time grows with the square of
# it, and the shard has no guard of its own, so a big enough fence
# outlasts any clock. Measured on the laptop in a spec (non-release)
# build: 1.5 s at n = 2000, 2.9 s at 3000, 81 s at 16000 (release builds
# are about 5 times faster; burl-puml, 2026-12-06).
private def sc_puml_bomb(n : Int32) : Bytes
  String.build do |io|
    n.times { |i| io << "A" << i << " -> A" << i + 1 << " : m" << i << '\n' }
  end.to_slice
end

describe "Burl::UI::SvgChild::Host and PlantUML" do
  # The size and the raster's shape, not its bytes: this process keeps the
  # first font set any example handed `SvgWorker` (`SvgWorker.fonts`), and
  # the child starts with none, so the faces can differ while the shard's
  # layout cannot.
  it "draws a fence in the child at the size this process draws it" do
    host = Burl::UI::SvgChild::Host.new
    begin
      fence = "Alice -> Bob : hello\n".to_slice
      key = Burl::UI::PumlFence.key("Alice -> Bob : hello\n")
      here = Burl::UI::SvgDrawer::InProcess.new.draw(key, 256, fence, FONTS, nil, puml: true)
      there = host.draw(key, 256, fence, FONTS, nil, puml: true)
      here.natural.should_not be_nil
      there.failure.should be_nil
      there.refused.should be_nil
      there.natural.should eq(here.natural)
      raster = there.raster.not_nil!
      raster.width.should eq(here.raster.not_nil!.width)
      raster.height.should eq(here.raster.not_nil!.height)
      # Ink: the lifelines and arrows, drawn in the child.
      (0...raster.width * raster.height).count { |i| raster.pixels[i * 4 + 3] > 0 && raster.pixels[i * 4] < 128 }.should be > 50
    ensure
      host.close
    end
  end

  it "brings back the shard's reason and line for a fence it would not draw, and keeps the child" do
    host = Burl::UI::SvgChild::Host.new
    begin
      source = "Alice -> Bob : hi\n!theme plain\n"
      key = Burl::UI::PumlFence.key(source)
      landed = host.draw(key, 256, source.to_slice, FONTS, nil, puml: true)
      landed.natural.should be_nil
      landed.failure.should be_nil
      here = Burl::UI::PumlDraw.svg(source).as(Burl::UI::PumlDraw::Refusal)
      landed.refused.should eq(here)
      host.draw(sc_key("good.svg"), 200, sc_svg(10, 10), FONTS, nil).natural.should eq({10.0, 10.0})
      host.spawned.should eq(1)
      host.deaths.should eq(0)
    ensure
      host.close
    end
  end

  it "times out a fence the shard takes too long over, poisons its text at that width, and draws the next picture through a fresh child" do
    # 3000 participants, not more: the shard's time grows with the square of
    # them, and this example draws the bomb once in this process. 40_000
    # cost about 500 s in a spec build and stalled ui-spec under load; 3000
    # costs about 3 s, ten times the clock (FLAKY-SVGCHILD, 2026-12-06).
    bomb = sc_puml_bomb(3_000)
    key = Burl::UI::PumlFence.key(String.new(bomb))
    # The fixture fires: in this process the shard alone takes longer than
    # the clock below. A shard fast enough to beat it fails here, not by
    # quietly drawing the bomb before the clock.
    started = Time.instant
    Burl::UI::PumlDraw.svg(String.new(bomb)).should be_a(Bytes)
    (Time.instant - started).should be > 300.milliseconds
    host = Burl::UI::SvgChild::Host.new(timeout: 300.milliseconds)
    begin
      host.draw(key, 512, bomb, FONTS, nil, puml: true).failure.should eq(Burl::UI::SvgWorker::Failure::Timeout)
      host.poisoned?(key, 512).should be_true
      host.spawned.should eq(1)
      # The same text under another key is not sent again.
      copy = host.draw(sc_key("bomb-copy"), 512, bomb, FONTS, nil, puml: true)
      copy.failure.should eq(Burl::UI::SvgWorker::Failure::Timeout)
      host.spawned.should eq(1)
      host.draw(sc_key("after.svg"), 200, sc_svg(120, 60), FONTS, nil).natural.should eq({120.0, 60.0})
      host.spawned.should eq(2)
    ensure
      host.close
    end
  end

  # Plan 1591 slice 4: a state fence is laid out by a `dot` the child
  # starts. The child's clock kills the child's whole process group, so
  # a `dot` that never exits is ended with it, not left running.
  it "ends the dot a timed-out state fence started, along with the child" do
    dir = File.tempname("burl-spec-dot")
    Dir.mkdir(dir)
    pid_file = File.join(dir, "pid")
    stand_in = File.join(dir, "dot")
    File.write(stand_in, "#!#{Process.find_executable("sh").not_nil!}\necho $$ > '#{pid_file}'\nexec sleep 30\n")
    File.chmod(stand_in, 0o755)
    ENV["BURL_SPEC_PUML_DOT"] = stand_in
    host = Burl::UI::SvgChild::Host.new(timeout: 1.second)
    begin
      source = "[*] --> Idle\nIdle --> Busy\n"
      landed = host.draw(Burl::UI::PumlFence.key(source), 256, source.to_slice, FONTS, nil, puml: true)
      landed.failure.should eq(Burl::UI::SvgWorker::Failure::Timeout)
      # The fixture fired: the child did start the stand-in.
      File.exists?(pid_file).should be_true
      dot_pid = File.read(pid_file).strip.to_i64
      gone = false
      20.times do
        unless sc_running?(dot_pid)
          gone = true
          break
        end
        sleep 100.milliseconds
      end
      gone.should be_true
    ensure
      host.close
      ENV.delete("BURL_SPEC_PUML_DOT")
      if File.exists?(pid_file)
        Process.signal(Signal::KILL, File.read(pid_file).strip.to_i64) rescue nil
      end
      FileUtils.rm_rf(dir)
    end
  end
end

describe Burl::UI::SvgChild::Wire do
  it "carries a fence request and the shard's reason across the pipe" do
    io = IO::Memory.new
    Burl::UI::SvgChild::Wire.write_request(io, "k", 128, "A -> B\n".to_slice, FONTS, nil, puml: true,
      skin: "skinparam backgroundColor #fdf6e3\n")
    io.rewind
    request = Burl::UI::SvgChild::Wire.read_request(io).not_nil!
    request.puml.should be_true
    String.new(request.bytes).should eq("A -> B\n")
    # The scheme travels apart from the fence (plan 1591 slice 4).
    request.skin.should eq("skinparam backgroundColor #fdf6e3\n")

    io = IO::Memory.new
    key = Burl::UI::PumlFence.key("x")
    refusal = Burl::UI::PumlDraw::Refusal.new("not sequence-diagram syntax: x", 3)
    Burl::UI::SvgChild::Wire.write_answer(io, Burl::UI::SvgWorker::Landed.new(key, 128, refused: refusal))
    io.rewind
    Burl::UI::SvgChild::Wire.read_answer(io).should eq(Burl::UI::SvgChild::Wire::NotDrawn.new("not sequence-diagram syntax: x", 3))
  end

  it "refuses a reason longer than it allows, which the parent counts as a crash" do
    io = IO::Memory.new
    io.write_byte(Burl::UI::SvgChild::Wire::NOT_DRAWN)
    io.write_bytes(1_i32, IO::ByteFormat::LittleEndian)
    io.write_bytes((Burl::UI::SvgChild::Wire::MAX_REASON + 1).to_i64, IO::ByteFormat::LittleEndian)
    io.write(Bytes.new(Burl::UI::SvgChild::Wire::MAX_REASON + 1, 'x'.ord.to_u8))
    io.rewind
    expect_raises(Burl::UI::SvgChild::Wire::Error) { Burl::UI::SvgChild::Wire.read_answer(io) }
  end
end

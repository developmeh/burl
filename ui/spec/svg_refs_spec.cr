require "./spec_helper"
require "../src/burl_ui/svg_refs"
require "base64"

# Plan 418 slice 1b: the pictures an SVG names by path, and what burl's
# copy of the SVG names after Copy (frame 1b-6's table, as examples).
private def with_svg_dir(&)
  dir = File.tempname("burl-svg-refs")
  Dir.mkdir_p(File.join(dir, "shots"))
  # Pictures by their first bytes (F1 sniffs them): a PNG signature and
  # a JPEG one, padded to the sizes the examples below assert.
  File.write(File.join(dir, "wide-card.png"), Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x30, 0x30])
  File.write(File.join(dir, "shots", "home.png"), Bytes[0xFF, 0xD8, 0xFF, 0x30, 0x30])
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir) if dir.starts_with?(Dir.tempdir)
  end
end

private def svg(*hrefs : String) : Bytes
  images = hrefs.map { |h| %(<image href="#{h}" width="1" height="1"/>) }.join
  %(<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">#{images}</svg>).to_slice
end

describe Burl::UI::SvgRefs do
  it "lists every path and remote reference once, in document order, and skips fragments and data URIs" do
    with_svg_dir do |dir|
      refs = Burl::UI::SvgRefs.of(svg("wide-card.png", "#frag", "data:image/png;base64,AAAA",
        "shots/home.png", "wide-card.png", "https://cdn.example.org/hero.jpg"), dir).not_nil!
      refs.map(&.href).should eq(["wide-card.png", "shots/home.png", "https://cdn.example.org/hero.jpg"])
    end
  end

  it "resolves a path against the SVG's folder, with its size when found" do
    with_svg_dir do |dir|
      refs = Burl::UI::SvgRefs.of(svg("wide-card.png", "shots/home.png", "../brand/missing.png"), dir).not_nil!
      refs[0].path.should eq(File.join(dir, "wide-card.png"))
      refs[0].size.should eq(10)
      refs[1].size.should eq(5)
      # The control: a path that names nothing is listed, not found.
      refs[2].kind.should eq(Burl::UI::SvgRefs::Kind::Path)
      refs[2].found?.should be_false
    end
  end

  it "reads an absolute path, a file: URL and xlink:href as paths, and a URL as remote" do
    with_svg_dir do |dir|
      abs = File.join(dir, "wide-card.png")
      doc = %(<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="10" height="10">) +
            %(<image href="#{abs}"/><image xlink:href="file://#{abs}"/><image href="https://x.org/a.png"/></svg>)
      refs = Burl::UI::SvgRefs.of(doc.to_slice, dir).not_nil!
      refs.map(&.found?).should eq([true, true, false])
      refs[2].kind.should eq(Burl::UI::SvgRefs::Kind::Remote)
    end
  end

  it "has no references for a document local_only refuses" do
    Burl::UI::SvgRefs.of(%(<!DOCTYPE s [<!ENTITY e "x">]><svg/>).to_slice, nil).should be_nil
  end

  # Frame 1b-6: the three that change, and nothing else.
  it "rewrites each copied href to its attachment's name and leaves every other byte" do
    before = %(<svg><image href="shots/home.png" x="1"/><image xlink:href='shots/logo.png'/>) +
             %(<image href="logo.png"/><image href="../brand/missing.png"/><text>shots/home.png</text></svg>)
    after = Burl::UI::SvgRefs.rewrite(before.to_slice,
      {"shots/home.png" => "home.png", "shots/logo.png" => "logo-2.png"})
    String.new(after).should eq(
      %(<svg><image href="home.png" x="1"/><image xlink:href='logo-2.png'/>) +
      %(<image href="logo.png"/><image href="../brand/missing.png"/><text>shots/home.png</text></svg>))
  end

  it "names a copy by its file name, and with -2, -3 when that is taken" do
    taken = ["logo.png", "logo-2.png"]
    Burl::UI::SvgRefs.attachment_name("/a/b/home.png") { |n| taken.includes?(n) }.should eq("home.png")
    Burl::UI::SvgRefs.attachment_name("/a/shots/logo.png") { |n| taken.includes?(n) }.should eq("logo-3.png")
  end
end

# burl-ff's break pass of 94df1db8, F1: an href may name ANY readable
# file, and Copy would put it in the notebook, where Save As, serve or a
# pull carries it away. Each example names its own target and asserts
# that it exists first, so a refusal cannot pass because the file was
# never there (the sandbox has no /etc/hostname, say).
describe "Burl::UI::SvgRefs refusing what is not a picture, and what is outside the folder" do
  # Paul's ruling (b) on plan 418, 2026-10-15: pictures only from the
  # SVG's own folder and its subfolders; anything else is "not found".
  # Each target here IS a picture by its bytes, and that is asserted, so
  # confinement is the only reason it can be not found.
  it "does not find a picture at an absolute path outside the folder" do
    with_svg_dir do |dir|
      away = File.join(dir, "..", File.basename(dir) + "-away.png")
      File.copy(File.join(dir, "wide-card.png"), away)
      begin
        Burl::UI::SvgRefs.picture?(Burl::UI::SvgRefs.head(away).not_nil!).should be_true
        ref = Burl::UI::SvgRefs.of(svg(File.expand_path(away)), File.join(dir, "shots")).not_nil!.first
        ref.kind.should eq(Burl::UI::SvgRefs::Kind::Path)
        ref.found?.should be_false
      ensure
        File.delete(away)
      end
    end
  end

  it "does not find a picture a ../ escape names" do
    with_svg_dir do |dir|
      # From shots/, ../wide-card.png is a real picture one folder up.
      href = "../wide-card.png"
      File.expand_path(href, File.join(dir, "shots")).should eq(File.join(dir, "wide-card.png"))
      Burl::UI::SvgRefs.picture?(Burl::UI::SvgRefs.head(File.join(dir, "wide-card.png")).not_nil!).should be_true
      ref = Burl::UI::SvgRefs.of(svg(href), File.join(dir, "shots")).not_nil!.first
      ref.kind.should eq(Burl::UI::SvgRefs::Kind::Path)
      ref.found?.should be_false
    end
  end

  # Judged on the canonical path: a link inside the folder that lands
  # outside it is outside.
  it "does not find a picture through a symlink in the folder that points out of it" do
    with_svg_dir do |dir|
      File.symlink(File.join(dir, "wide-card.png"), File.join(dir, "shots", "link.png"))
      ref = Burl::UI::SvgRefs.of(svg("link.png"), File.join(dir, "shots")).not_nil!.first
      ref.path.should eq(File.realpath(File.join(dir, "wide-card.png")))
      ref.found?.should be_false
    end
  end

  # burl-ff's re-read of d601a51e: confinement is judged on the canonical
  # path, so a picture in the folder, named through another path to that
  # same folder, is in it. macOS reaches /tmp and /var this way.
  it "finds a picture named through a symlinked alias of the SVG's own folder" do
    with_svg_dir do |dir|
      alias_dir = File.join(dir, "alias")
      File.symlink(File.join(dir, "shots"), alias_dir)
      href = File.join(alias_dir, "home.png")
      File.realpath(href).should eq(File.realpath(File.join(dir, "shots", "home.png")))
      ref = Burl::UI::SvgRefs.of(svg(href), File.join(dir, "shots")).not_nil!.first
      ref.found?.should be_true
    end
  end

  # The control for the three above: the folder itself and a subfolder.
  it "finds a picture in the SVG's folder and in a subfolder of it" do
    with_svg_dir do |dir|
      refs = Burl::UI::SvgRefs.of(svg("wide-card.png", "shots/home.png"), dir).not_nil!
      refs.map(&.found?).should eq([true, true])
    end
  end

  # Named outright, /proc is outside the folder, and "not found" like any
  # other outside path (Paul's (b) wording; burl-ff's re-read). Its files
  # read as empty and are not, which is why it is refused at all.
  it "does not find a path with a zero byte, a file: URL that does not parse, or a path in a folder it may not enter" do
    with_svg_dir do |dir|
      shut = File.join(dir, "shut")
      Dir.mkdir(shut)
      File.write(File.join(shut, "a.png"), "x")
      File.chmod(shut, 0o000)
      begin
        ["wide\u0000card.png", "/wide\u0000card.png", "file:///wide\u0000card.png", "file://host:port/a.png",
         "shut/a.png"].each do |href|
          ref = Burl::UI::SvgRefs.classify(href, dir)
          ref.kind.should eq(Burl::UI::SvgRefs::Kind::Path)
          ref.found?.should be_false
        end
      ensure
        File.chmod(shut, 0o700)
      end
    end
  end

  it "does not find /proc named outright from the SVG's folder" do
    File.info?("/proc/self/environ").try(&.file?).should be_true
    with_svg_dir do |dir|
      ref = Burl::UI::SvgRefs.of(svg("/proc/self/environ"), dir).not_nil!.first
      ref.kind.should eq(Burl::UI::SvgRefs::Kind::Path)
      ref.found?.should be_false
    end
  end

  it "refuses a file named .png that is not a picture" do
    with_svg_dir do |dir|
      File.write(File.join(dir, "fake.png"), "not a picture at all")
      ref = Burl::UI::SvgRefs.of(svg("fake.png"), dir).not_nil!.first
      ref.found?.should be_false
    end
  end

  it "says why, on the row" do
    with_svg_dir do |dir|
      File.write(File.join(dir, "fake.png"), "not a picture at all")
      File.symlink("/proc/self/environ", File.join(dir, "env.png"))
      refs = Burl::UI::SvgRefs.of(svg("fake.png", "env.png"), dir).not_nil!
      refs.map(&.kind).should eq([Burl::UI::SvgRefs::Kind::Refused, Burl::UI::SvgRefs::Kind::Refused])
      refs.map(&.reason).should eq(["not a picture: not copied", "a system file: not copied"])
    end
  end

  # A picture nobody may read is not "not a picture" (burl-ff's re-read).
  it "says a picture it cannot read can't be read" do
    with_svg_dir do |dir|
      locked = File.join(dir, "locked.png")
      File.copy(File.join(dir, "wide-card.png"), locked)
      File.chmod(locked, 0o000)
      begin
        # The fixture fired: as root this file would still be readable.
        File.readable?(locked).should be_false
        ref = Burl::UI::SvgRefs.of(svg("locked.png"), dir).not_nil!.first
        ref.kind.should eq(Burl::UI::SvgRefs::Kind::Refused)
        ref.reason.should eq("can't be read: not copied")
      ensure
        File.chmod(locked, 0o644)
      end
    end
  end

  # A symlink is judged where it lands: /dev/stdin is /proc/self/fd/0.
  it "refuses a symlink into /proc or /dev by where it points" do
    with_svg_dir do |dir|
      File.symlink("/proc/self/environ", File.join(dir, "env.png"))
      ref = Burl::UI::SvgRefs.of(svg("env.png"), dir).not_nil!.first
      ref.kind.should eq(Burl::UI::SvgRefs::Kind::Refused)
      ref.path.not_nil!.starts_with?("/proc/").should be_true
    end
  end

  # F1's third ruling: the row shows where the href really points --
  # canonical, relative to the SVG's folder when the href was relative,
  # and absolute when it was absolute or a file: URL.
  it "shows the canonical path, relative when the href was relative" do
    with_svg_dir do |dir|
      shots = File.join(dir, "shots")
      refs = Burl::UI::SvgRefs.of(svg("../wide-card.png", "./../shots/./home.png", "../shots/../wide-card.png",
        File.join(dir, "wide-card.png"), "file://#{dir}/shots/home.png"), shots).not_nil!
      refs.map(&.shown).should eq(["../wide-card.png", "home.png", "../wide-card.png",
                                   File.join(dir, "wide-card.png"), File.join(dir, "shots", "home.png")])
    end
  end

  # The control for the four above: a real picture, by its bytes, is
  # still offered.
  it "still finds a real picture in the SVG's folder" do
    with_svg_dir do |dir|
      Burl::UI::SvgRefs.of(svg("wide-card.png"), dir).not_nil!.first.found?.should be_true
    end
  end
end

# The drawing side's hook (slice 1b): a reference `local_only` would blank
# may be answered with a `data:` URI. The two controls are the guards:
# an answer that is not `data:`, and one that would close the attribute.
describe "Burl::UI::SvgRaster.local_only with a resolver" do
  doc = %(<svg><image href="wide-card.png"/></svg>).to_slice

  it "puts a data: answer in place of the reference" do
    written = Burl::UI::SvgRaster.local_only(doc, resolve: ->(v : String) { v == "wide-card.png" ? "data:image/png;base64,QUJD" : nil.as(String?) })
    String.new(written.not_nil!).should eq(%(<svg><image href="data:image/png;base64,QUJD"/></svg>))
  end

  it "blanks it as before when the answer is not a data: URI" do
    written = Burl::UI::SvgRaster.local_only(doc, resolve: ->(_v : String) { "/etc/passwd".as(String?) })
    String.new(written.not_nil!).should eq(%(<svg><image href=""/></svg>))
  end

  it "blanks it when the answer holds a quote" do
    written = Burl::UI::SvgRaster.local_only(doc, resolve: ->(_v : String) { %(data:x" onload="y).as(String?) })
    String.new(written.not_nil!).should eq(%(<svg><image href=""/></svg>))
  end
end

# burl-p8-svgreview's sanitiser pass of 94df1db8, S3: the resolver was
# asked once per `<image href>`, and every answer was written in full.
# Twenty hrefs to one 16 MB attachment came to 447 MB in 44 s; a hundred
# overflowed String::Builder with an IO::EOFError nothing rescued, and
# burl died. Fan-out is the case: one href passes either way.
describe "Burl::UI::SvgRaster.local_only resolving many references" do
  it "asks the resolver once per distinct href" do
    doc = %(<svg>#{%(<image href="x.png"/>) * 20}</svg>).to_slice
    calls = 0
    Burl::UI::SvgRaster.local_only(doc, resolve: ->(_v : String) { calls += 1; "data:image/png;base64,QUJD".as(String?) })
    calls.should eq(1)
  end

  # Every occurrence is charged to the document's one Budget (64 MiB of
  # decoded payloads), and an answer past it is blanked -- burl-fb's
  # ruling (A). 1 MiB of base64 is 768 KiB decoded, so 85 fit and the
  # last 15 of a hundred are blank.
  it "charges every occurrence to the budget, and blanks the answers past it" do
    answer = "data:image/png;base64,#{Base64.strict_encode(Bytes.new(768 * 1024))}" # 1 MiB of text
    doc = %(<svg>#{%(<image href="x.png"/>) * 100}</svg>).to_slice
    written = String.new(Burl::UI::SvgRaster.local_only(doc, resolve: ->(_v : String) { answer.as(String?) }).not_nil!)
    written.scan(%(href="")).size.should eq(15)
    written.scan(answer).size.should eq(85)
  end

  it "answers nil from parse when the scan raises, rather than ending the process" do
    fonts = Burl::UI::SvgRaster::Fonts.new([] of String, system: false)
    doc = %(<svg width="10" height="10"><image href="x.png" width="1" height="1"/></svg>).to_slice
    Burl::UI::SvgRaster.parse(doc, fonts, ->(_v : String) { raise IO::EOFError.new; nil.as(String?) }).should be_nil
  end
end

# SvgRefs.of runs on every note open (refresh_svg_reoffers!), so an SVG
# naming 40,000 pictures must not stall it: past MAX_REFS it answers nil
# without classifying any reference, and it dedupes with a Set, because
# `Array#includes?` is quadratic (burl-p8-svgreview's S4). The call's CPU
# time is bounded against the bare scan's, measured just before it on the
# same thread, so a loaded or slower machine slows both alike. Measured
# 2026-10-16 on 14 cores: the call took 0.99 to 1.34 times the scan at
# load 4.4 to 43; classifying every reference first, 9.1 to 12.9 times;
# the `Array#includes?` dedupe, 72 to 83 times. A slower scan slows both
# sides, so the scan has its own ceiling of 4 s: 8 times the worst
# measured, 0.50 s at load 40. Time off the CPU, such as a blocking read,
# is not counted.
describe "Burl::UI::SvgRefs.of with very many references" do
  it "gives no offer past the cap, at under four times the scan's CPU" do
    # CPU seconds this thread has used: Linux's RUSAGE_THREAD (1), which
    # Crystal's LibC does not name, leaves out every other thread in the
    # spec process. Elsewhere the whole process is counted. The reads are
    # of one thread only while nothing between them suspends the fiber
    # (IO, sleep, a channel), which could resume it on another thread.
    cpu = -> do
      {% if flag?(:linux) %}
        LibC.getrusage(1, out usage).should eq(0)
        usage.ru_utime.tv_sec + usage.ru_stime.tv_sec + (usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
      {% else %}
        times = Process.times
        times.utime + times.stime
      {% end %}
    end
    doc = %(<svg>#{(1..40_000).map { |i| %(<image href="p#{i}.png"/>) }.join}</svg>).to_slice
    GC.collect
    started = cpu.call
    Burl::UI::SvgRaster.local_only(doc, resolve: ->(_v : String) { nil.as(String?) }).should_not be_nil
    scan = cpu.call - started
    scan.should be < 4.0
    GC.collect
    resumed = cpu.call
    Burl::UI::SvgRefs.of(doc, "/nonexistent-p8probe").should be_nil
    ((cpu.call - resumed) / scan).should be < 4
  end
end

# S3's other half: what an SVG's reference to another attachment draws
# is typed by the attachment's bytes, and nothing that is not a picture
# goes in (it used to, as application/octet-stream, typed by its name).
describe "Burl::UI::SvgRefs.data_uri" do
  it "types a picture by its bytes, whatever its name" do
    png = Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x30]
    Burl::UI::SvgRefs.data_uri(png).not_nil!.should start_with("data:image/png;base64,")
    Burl::UI::SvgRefs.data_uri(%(<?xml version="1.0"?><svg/>).to_slice).not_nil!.should start_with("data:image/svg+xml;base64,")
  end

  it "answers nil for bytes that are not a picture" do
    Burl::UI::SvgRefs.data_uri(Bytes.new(64)).should be_nil
    Burl::UI::SvgRefs.data_uri("a notes file".to_slice).should be_nil
  end
end

# The integration with lane-svgnest (plan 418, N1 and N2): a resolver's
# answer is a `data:` payload like one written in the document, so it goes
# through `nested_data` -- re-encoded, scanned, charged. burl-fb's rulings
# of 2026-10-15: over budget, an ANSWER blanks and an INLINE payload
# refuses; any other refusal refuses either way.
describe "Burl::UI::SvgRaster.local_only, a resolver's answer as a nested payload" do
  png = Base64.decode("iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVQI12P8z8DAwMDAxMDAwMDAAAANHQEDK+mmyAAAAABJRU5ErkJggg==")
  ns = %(xmlns="http://www.w3.org/2000/svg")

  # Red if an answer is written raw: resvg would get the 15,000-deep
  # document and overflow its stack (N1), through an attachment.
  it "refuses an SVG attachment nested 15,000 deep, as it would inline" do
    deep = ->(n : Int32) { %(<svg #{ns} width="10" height="10">#{"<g>" * n}<rect width="1" height="1"/>#{"</g>" * n}</svg>) }
    answer = ->(inner : String) { "data:image/svg+xml;base64,#{Base64.strict_encode(inner)}" }
    doc = %(<svg #{ns} width="20" height="20"><image href="frame.svg" width="20" height="20"/></svg>).to_slice
    Burl::UI::SvgRaster.local_only(doc, resolve: ->(_v : String) { answer.call(deep.call(15_000)).as(String?) }).should be_nil
    # The control: the same attachment ten deep is drawn.
    Burl::UI::SvgRaster.local_only(doc, resolve: ->(_v : String) { answer.call(deep.call(10)).as(String?) }).should_not be_nil
  end

  # The two arms of ruling (A)/(B) on one payload and one small budget.
  it "blanks an answer over budget, where the same payload inline refuses" do
    payload = Base64.strict_encode(png + Bytes.new(2000))
    inline = %(<svg #{ns}><image href="data:image/png;base64,#{payload}"/></svg>).to_slice
    named = %(<svg #{ns}><image href="x.png"/></svg>).to_slice
    answer = ->(_v : String) { "data:image/png;base64,#{payload}".as(String?) }
    small = -> { Burl::UI::SvgRaster::Budget.new(1000) }
    Burl::UI::SvgRaster.local_only(inline, small.call).should be_nil
    String.new(Burl::UI::SvgRaster.local_only(named, small.call, resolve: answer).not_nil!).should contain(%(href=""))
    # The control: with room for it, both carry the payload.
    roomy = -> { Burl::UI::SvgRaster::Budget.new(10_000) }
    String.new(Burl::UI::SvgRaster.local_only(inline, roomy.call).not_nil!).should contain(payload)
    String.new(Burl::UI::SvgRaster.local_only(named, roomy.call, resolve: answer).not_nil!).should contain(payload)
  end

  # Twenty references to one 16 MB attachment (burl-p8's S3): four fit
  # the 64 MiB budget, the other sixteen are blanked, and the frame
  # around them still draws.
  #
  # An answer past the budget is judged by its base64 length and never
  # decoded, so the sixteen allocate nothing: twenty references allocate
  # what the four that fit do. Measured 2026-10-16: the four allocated
  # 749 MB, the twenty 8 KB more, and one answer decoded alone 162 MB.
  # The bound, one answer's size (16 MiB), sits far above the 8 KB and
  # far below one decode. Bytes allocated are counted rather than seconds
  # because load does not change them; the same day, load took this
  # example from 13 s alone to 68 s.
  it "draws the frame of twenty 16 MB references, blanking the ones past the budget without decoding them" do
    big = png + Bytes.new(16 * 1024 * 1024 - png.size)
    answer = "data:image/png;base64,#{Base64.strict_encode(big)}"
    frame = ->(refs : Int32) { %(<svg #{ns} width="40" height="40"><rect width="40" height="40" fill="#08f"/>#{%(<image href="big.png" width="1" height="1"/>) * refs}</svg>).to_slice }
    scan = ->(doc : Bytes) do
      before = GC.stats.total_bytes
      written = Burl::UI::SvgRaster.local_only(doc, resolve: ->(_v : String) { answer.as(String?) }).not_nil!
      {String.new(written), (GC.stats.total_bytes - before).to_i64}
    end
    doc = frame.call(20)
    written, twenty = scan.call(doc)
    _, four = scan.call(frame.call(4))
    (twenty - four).should be < big.size
    written.scan(%(href="")).size.should eq(16)
    fonts = Burl::UI::SvgRaster::Fonts.new([] of String, system: false)
    tree = Burl::UI::SvgRaster.parse(doc, fonts, ->(_v : String) { answer.as(String?) })
    tree.should_not be_nil
    tree.try(&.destroy)
  end
end

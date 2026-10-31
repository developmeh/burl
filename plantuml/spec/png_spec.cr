require "./spec_helper"
require "compress/zlib"
require "file_utils"
require "digest/crc32"
require "../src/plantuml/render"
require "../src/plantuml/png"
require "../src/plantuml/cli"

# Plan 318 slice 10a: PNG from the shard's own display list, rasterised
# in Crystal with stored deflate (Paul, 2026-10-04, ruling L: "Pure-
# Crystal rasteriser"). These read the file back with Crystal's own zlib
# and CRC, a decoder the shard does not link, so a writer bug cannot hide
# behind the same code reading it; `plantumlChecks.plantuml-png-raster` compares
# the pixels with an SVG rasteriser.
module PNGSpec
  P02 = "@startuml\n!pragma teoz true\nAlice -> Bob : hello\n@enduml\n"

  record Image, width : Int32, height : Int32, rgb : Bytes, chunks : Array({String, Bytes})

  def self.decode(png : Bytes) : Image
    png[0, 8].should eq(Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    chunks = [] of {String, Bytes}
    o = 8
    while o < png.size
      len = IO::ByteFormat::BigEndian.decode(UInt32, png[o, 4]).to_i
      type = String.new(png[o + 4, 4])
      data = png[o + 8, len]
      crc = IO::ByteFormat::BigEndian.decode(UInt32, png[o + 8 + len, 4])
      crc.should eq(Digest::CRC32.checksum(png[o + 4, 4 + len]))
      chunks << {type, data}
      o += 12 + len
    end
    ihdr = chunks.first[1]
    w = IO::ByteFormat::BigEndian.decode(UInt32, ihdr[0, 4]).to_i
    h = IO::ByteFormat::BigEndian.decode(UInt32, ihdr[4, 4]).to_i
    ihdr[8, 5].should eq(Bytes[8, 2, 0, 0, 0])
    raw = inflate(chunks.select(&.[0].==("IDAT")).map(&.[1]).reduce(Bytes.empty) { |a, b| concat(a, b) })
    raw.size.should eq((w * 3 + 1) * h)
    rgb = Bytes.new(w * h * 3)
    h.times do |y|
      raw[y * (w * 3 + 1)].should eq(0) # filter None
      raw[y * (w * 3 + 1) + 1, w * 3].copy_to(rgb + y * w * 3)
    end
    Image.new(w, h, rgb, chunks)
  end

  # A PNG `decode` refuses because it is RGBA (colour type 6): its
  # width, height and 4 bytes a pixel.
  def self.decode_rgba(png : Bytes) : {Int32, Int32, Bytes}
    ihdr = png[16, 13]
    w = IO::ByteFormat::BigEndian.decode(UInt32, ihdr[0, 4]).to_i
    h = IO::ByteFormat::BigEndian.decode(UInt32, ihdr[4, 4]).to_i
    ihdr[8, 5].should eq(Bytes[8, 6, 0, 0, 0])
    idat = [] of Bytes
    o = 8
    while o < png.size
      len = IO::ByteFormat::BigEndian.decode(UInt32, png[o, 4]).to_i
      idat << png[o + 8, len] if String.new(png[o + 4, 4]) == "IDAT"
      o += 12 + len
    end
    raw = inflate(idat.reduce(Bytes.empty) { |a, b| concat(a, b) })
    raw.size.should eq((w * 4 + 1) * h)
    px = Bytes.new(w * h * 4)
    h.times { |y| raw[y * (w * 4 + 1) + 1, w * 4].copy_to(px + y * w * 4) }
    {w, h, px}
  end

  def self.inflate(b : Bytes) : Bytes
    Compress::Zlib::Reader.open(IO::Memory.new(b)) { |r| r.getb_to_end }
  end

  def self.concat(a : Bytes, b : Bytes) : Bytes
    c = Bytes.new(a.size + b.size)
    a.copy_to(c)
    b.copy_to(c + a.size)
    c
  end

  def self.pixel(img : Image, x : Int32, y : Int32) : {UInt8, UInt8, UInt8}
    i = (y * img.width + x) * 3
    {img.rgb[i], img.rgb[i + 1], img.rgb[i + 2]}
  end

  def self.cli(args : Array(String), source : String) : {Int32, Bytes, String}
    o, e = IO::Memory.new, IO::Memory.new
    rc = PlantUML::CLI.run(args, IO::Memory.new(source), o, e)
    {rc, o.to_slice, e.to_s}
  end

  def self.page(source : String) : PlantUML::Render::DL::Document
    PlantUML::Render::Page.build(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end
end

describe "PNG from the display list (slices 10a and 10b)" do
  it "is p02 at 116x137, the SVG's canvas minus one, as plantuml -tpng -pipe writes it" do
    rc, png, _ = PNGSpec.cli(["-tpng", "-pipe"], PNGSpec::P02)
    rc.should eq(0)
    img = PNGSpec.decode(png)
    {img.width, img.height}.should eq({116, 137})
    img.chunks.map(&.[0]).should eq(%w(IHDR iTXt IDAT IEND))
  end

  it "carries the block's text in an iTXt plantuml chunk, as the oracle does" do
    _, png, _ = PNGSpec.cli(["-tpng", "-pipe"], PNGSpec::P02)
    itxt = PNGSpec.decode(png).chunks.find!(&.[0].==("iTXt"))[1]
    String.new(itxt[0, 9]).should eq("plantuml\0")
    itxt[9, 4].should eq(Bytes[1, 0, 0, 0]) # compressed, zlib, no language, no translation
    String.new(PNGSpec.inflate(itxt[13..])).should eq("#{PNGSpec::P02}\n#{PlantUML::VERSION}")
  end

  # What the SVG says p02 draws, read at pixels the shapes cover wholly.
  it "draws what the SVG shows: white ground, the head's fill and border, lifeline dashes, the arrow, the text" do
    _, png, _ = PNGSpec.cli(["-tpng", "-pipe"], PNGSpec::P02)
    img = PNGSpec.decode(png)
    white = {255_u8, 255_u8, 255_u8}
    PNGSpec.pixel(img, 2, 2).should eq(white)
    PNGSpec.pixel(img, 115, 136).should eq(white)
    # Alice's head: #E2E2F0 at 10..54.79 x 10..43.07, its 0.5 border at x 10.
    PNGSpec.pixel(img, 12, 40).should eq({0xE2_u8, 0xE2_u8, 0xF0_u8})
    PNGSpec.pixel(img, 10, 25)[0].should be < 0xE2
    # Alice's lifeline at x 32.39, dashed 5,5 from y 44.07: on at 45, off at 51.
    PNGSpec.pixel(img, 32, 45)[0].should be < 240
    PNGSpec.pixel(img, 32, 51).should eq(white)
    # The shaft at y 75.77 between 32.39 and 85.33, and the head filled.
    PNGSpec.pixel(img, 50, 75)[0].should be < 200
    PNGSpec.pixel(img, 80, 75)[0].should be < 100
    # `hello`: ink in its box, none above the cap height.
    ink = (40..70).sum { |x| (58..69).count { |y| PNGSpec.pixel(img, x, y)[0] < 128 } }
    ink.should be > 20
    (40..70).count { |x| PNGSpec.pixel(img, x, 50)[0] < 250 }.should eq(0)
  end

  it "is the same image whichever way it is asked for: pipe, file, and the list painted directly" do
    piped = PNGSpec.cli(["-tpng", "-pipe"], PNGSpec::P02)[1]
    direct = PlantUML::PNG.from_list(PNGSpec.page(PNGSpec::P02), PlantUML::CLI.png_source(PNGSpec::P02))
    piped.should eq(direct)
    dir = File.tempname("png-spec")
    Dir.mkdir_p(dir)
    begin
      File.write(File.join(dir, "p02.puml"), PNGSpec::P02)
      o, e = IO::Memory.new, IO::Memory.new
      PlantUML::CLI.run(["-tpng", File.join(dir, "p02.puml")], IO::Memory.new, o, e).should eq(0)
      Dir.children(dir).sort.should eq(%w(p02.png p02.puml))
      PNGSpec.decode(File.read(File.join(dir, "p02.png")).to_slice).width.should eq(116)
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  # Pages as the SVG has them: pipe mode writes page 1 only, file mode a
  # PNG per page, named as the oracle names them (09 T143).
  it "writes page 1 to a pipe and every page to files, np.png and np_001.png" do
    np = "@startuml\n!pragma teoz true\nA -> B : one\nnewpage\nA -> B : two\n@enduml\n"
    pages = (0..1).map { |i| PlantUML::PNG.from_list(PlantUML::Render::Page.build(PlantUML::Render::Layout.compute(PlantUML.parse(np), page: i)), PlantUML::CLI.png_source(np)) }
    pages[0].should_not eq(pages[1])
    PNGSpec.cli(["-tpng", "-pipe"], np)[1].should eq(pages[0])
    dir = File.tempname("png-pages")
    Dir.mkdir_p(dir)
    begin
      File.write(File.join(dir, "np.puml"), np)
      PlantUML::CLI.run(["-tpng", File.join(dir, "np.puml")], IO::Memory.new, IO::Memory.new, IO::Memory.new).should eq(0)
      Dir.children(dir).sort.should eq(%w(np.png np.puml np_001.png))
      File.read(File.join(dir, "np_001.png")).to_slice.should eq(pages[1])
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  # The oracle's own chunks, measured 2026-10-11 on 1.2026.3 (`-tpng
  # -pipe`, then the iTXt inflated), with its version for ours.
  it "writes the iTXt chunk the oracle writes, comments, bare bodies and refusals included" do
    {
      "@startuml\n!pragma teoz true\n' a line comment\nAlice -> Bob : hello ' not a comment?\n/' a block\n   comment '/\nBob -> Alice : back\n@enduml\n" => "@startuml\n!pragma teoz true\n' a line comment\nAlice -> Bob : hello ' not a comment?\n/' a block\n   comment '/\nBob -> Alice : back\n@enduml\n\n@startuml\n!pragma teoz true\nAlice -> Bob : hello ' not a comment?\nBob -> Alice : back\n@enduml",
      "@startuml\n   ' indented comment\nA -> B\n@enduml\n"                                                                                              => "@startuml\n   ' indented comment\nA -> B\n@enduml\n\n@startuml\nA -> B\n@enduml",
      "@startuml\nA -> B /' inline '/ : y\n@enduml\n"                                                                                                    => "@startuml\nA -> B /' inline '/ : y\n@enduml",
      "@startuml\nA -> B\n/' one-line block '/\nB -> A\n@enduml\n"                                                                                       => "@startuml\nA -> B\n/' one-line block '/\nB -> A\n@enduml\n\n@startuml\nA -> B\nB -> A\n@enduml",
      "@startuml\n\n'only\n\nA -> B\n@enduml\n"                                                                                                          => "@startuml\n\n'only\n\nA -> B\n@enduml\n\n@startuml\n\n\nA -> B\n@enduml",
      "@startuml\nA -> B\n   \n@enduml\n"                                                                                                                => "@startuml\nA -> B\n   \n@enduml",
      "\n\n@startuml\nA -> B\n@enduml\ntrailing text\n"                                                                                                  => "@startuml\nA -> B\n@enduml",
      "A -> B : bare\n"                                                                                                                                  => "@startuml\nA -> B : bare\n@enduml",
      "@startuml\nA -> B\nfoo bar baz\n@enduml\n"                                                                                                        => "@startuml\nA -> B\nfoo bar baz\n@enduml",
      # burl-ff's three edge forms (PNG pass, 2026-10-11), and what pins
      # each rule down, measured the same day.
      "@startuml\n/' c '/ A -> B : x\n@enduml\n"                                     => "@startuml\n/' c '/ A -> B : x\n@enduml\n\n@startuml\n A -> B : x\n@enduml",
      "@startuml\nA -> B : x\n/' c '/ B -> A : y\n/' e\nf '/\nA -> B : z\n@enduml\n" => "@startuml\nA -> B : x\n/' c '/ B -> A : y\n/' e\nf '/\nA -> B : z\n@enduml\n\n@startuml\nA -> B : x\n B -> A : y\nA -> B : z\n@enduml",
      "@startuml\n/' c\nd '/ A -> B : x\n@enduml\n"                                  => "@startuml\n/' c\nd '/ A -> B : x\n@enduml\n\n@startuml",
      "@startuml\nA -> B : x\n/' c\nd '/ B -> A : y\nA -> B : z\n@enduml\n"          => "@startuml\nA -> B : x\n/' c\nd '/ B -> A : y\nA -> B : z\n@enduml\n\n@startuml\nA -> B : x",
      "@startuml\nA -> B : x\n@enduml   \n"                                          => "@startuml\nA -> B : x\n@enduml   ",
      "  @startuml\nA -> B : x\n' n\n@enduml  \n\n\n"                                => "  @startuml\nA -> B : x\n' n\n@enduml  \n\n  @startuml\nA -> B : x\n@enduml  ",
    }.each do |source, oracle|
      _, png, _ = PNGSpec.cli(["-tpng", "-pipe"], source)
      itxt = PNGSpec.decode(png).chunks.find!(&.[0].==("iTXt"))[1]
      String.new(PNGSpec.inflate(itxt[13..])).should eq("#{oracle}\n\n#{PlantUML::VERSION}"), source.inspect
    end
  end

  it "draws a refused diagram as the refusal picture, exit 200" do
    rc, png, err = PNGSpec.cli(["-tpng", "-pipe"], "@startuml\nA -> B\nfoo bar baz\n@enduml\n")
    rc.should eq(200)
    err.lines[0, 2].should eq(["ERROR", "2"])
    img = PNGSpec.decode(png)
    doc = PlantUML::CLI.refusal_list(PlantUML::CLI::Refusal.new("foo bar baz", 3, "x"))
    img.width.should be > 100
    # Black text on white: some ink, and the ground white.
    PNGSpec.pixel(img, 1, 1).should eq({255_u8, 255_u8, 255_u8})
    (0...img.width).sum { |x| (0...img.height).count { |y| PNGSpec.pixel(img, x, y)[0] < 128 } }.should be > 50
    doc.kind.should eq("REFUSED")
  end

  # Slice 10b: bold is Java's synthetic bold (the outline filled and
  # stroked size/32 wide, as the PDF draws it), italic the pinned italic
  # face. Read as ink: bold puts down more of it than regular in the same
  # place, and italic leans, its `l` further right at the top than at the
  # foot, where regular's stands upright.
  it "draws bold heavier than regular, and italic leaning where regular stands" do
    run = ->(t : PlantUML::Render::DL::Text) { PNGSpec.decode(PlantUML::PNG.from_list(PlantUML::Render::DL::Document.new(40, 40, [t] of PlantUML::Render::DL::Prim))) }
    ink = ->(img : PNGSpec::Image, rows : Range(Int32, Int32)) do
      rows.sum { |y| (0...img.width).sum { |x| 255 - PNGSpec.pixel(img, x, y)[0].to_i } }
    end
    centre = ->(img : PNGSpec::Image, rows : Range(Int32, Int32)) do
      w = 0.0
      s = 0.0
      rows.each { |y| (0...img.width).each { |x| d = 255 - PNGSpec.pixel(img, x, y)[0].to_i; w += d; s += d * x } }
      s / w
    end
    inked = ->(img : PNGSpec::Image) { (0...img.height).select { |y| (0...img.width).any? { |x| PNGSpec.pixel(img, x, y)[0] < 128 } } }
    lean = ->(img : PNGSpec::Image) do
      rows = inked.call(img)
      rows.size.should be > 10
      centre.call(img, rows[0]..rows[3]) - centre.call(img, rows[-4]..rows[-1])
    end
    regular = run.call(PlantUML::Render::DL::Text.new("l", 10.0, 30.0, 24.0, nil))
    bold = run.call(PlantUML::Render::DL::Text.new("l", 10.0, 30.0, 24.0, nil, weight: 700))
    italic = run.call(PlantUML::Render::DL::Text.new("l", 10.0, 30.0, 24.0, nil, style: "italic"))
    (ink.call(bold, 0..38) - ink.call(regular, 0..38)).should be > ink.call(regular, 0..38) // 10
    lean.call(regular).abs.should be < 0.5
    lean.call(italic).should be > 2
  end

  # Since slice 8 a colour reaches the list only as a `DL::Colour`, which
  # refuses a malformed one when it is built, so the PNG never sees it;
  # the forms it accepts reach the PNG as their six-digit value.
  it "draws every colour the list can carry, and the list refuses the rest when it is built" do
    rect = ->(fill : String) { PlantUML::Render::DL::Rect.new(1.0, 1.0, 5.0, 5.0, PlantUML::Render::DL::Paint.new(fill: fill)) }
    page = ->(fill : String) { PlantUML::Render::DL::Document.new(10, 10, [rect.call(fill)] of PlantUML::Render::DL::Prim) }
    ["#GGGGGG", "#FFFFFFFF", %(#FF0000"/><rect)].each do |bad|
      expect_raises(PlantUML::Render::Refused, "a colour") { rect.call(bad) }
    end
    {"#E2E2F0" => {0xE2_u8, 0xE2_u8, 0xF0_u8}, "#e2e2f0" => {0xE2_u8, 0xE2_u8, 0xF0_u8},
     "#ABC" => {0xAA_u8, 0xBB_u8, 0xCC_u8}, "red" => {0xFF_u8, 0_u8, 0_u8}}.each do |good, rgb|
      {good, PNGSpec.pixel(PNGSpec.decode(PlantUML::PNG.from_list(page.call(good))), 3, 3)}.should eq({good, rgb})
    end
  end

  # `sequenceParticipant underline` (slice 8) underlines a head's name;
  # the PNG draws the PDF's line, 0.05 em thick, centred 0.1 em under the
  # baseline (at 40 pt: 2 px, from y 33 to 35 under a baseline at 30).
  # The control is the same run undecorated; any other decoration is
  # refused by name, as the PDF refuses it.
  it "underlines a run as the PDF does, and refuses any other decoration" do
    page = ->(d : String?) {
      run = PlantUML::Render::DL::Text.new("mm", 5.0, 30.0, 40.0, nil, decoration: d)
      PNGSpec.decode(PlantUML::PNG.from_list(PlantUML::Render::DL::Document.new(80, 50, [run] of PlantUML::Render::DL::Prim)))
    }
    PNGSpec.pixel(page.call("underline"), 20, 34).should eq({0_u8, 0_u8, 0_u8})
    PNGSpec.pixel(page.call(nil), 20, 34).should eq({255_u8, 255_u8, 255_u8})
    PNGSpec.pixel(page.call("underline"), 20, 31).should eq({255_u8, 255_u8, 255_u8})
    expect_raises(PlantUML::PNG::NotDrawn, "text-decoration line-through") { page.call("line-through") }
  end

  # The warnings banner's monospace text (07 T138), in the committed
  # Hack: its `i` sits centred in a 1233-unit cell, where Noto Sans's
  # starts near the run's x (258 units wide), so the first inked column
  # is further right. Styled monospace and any other family are refused
  # by name, as the PDF refuses them.
  it "draws monospace text in Hack, and refuses styled monospace" do
    page = ->(family : String, weight : Int32?) {
      run = PlantUML::Render::DL::Text.new("i", 2.0, 30.0, 40.0, nil, family: family, weight: weight)
      PNGSpec.decode(PlantUML::PNG.from_list(PlantUML::Render::DL::Document.new(40, 40, [run] of PlantUML::Render::DL::Prim)))
    }
    first = ->(f : String) { (0...40).find! { |x| PNGSpec.pixel(page.call(f, nil), x, 25) != {255_u8, 255_u8, 255_u8} } }
    first.call("monospace").should be > first.call("sans-serif") + 4
    expect_raises(PlantUML::PNG::NotDrawn, "styled monospace text") { page.call("monospace", 700) }
    expect_raises(PlantUML::PNG::NotDrawn, "serif text") { page.call("serif", nil) }
  end

  # The PDF's Hack gate, in the PNG: a monospace run Java shapes is
  # refused, naming the codepoint. The controls: the same text in
  # sans-serif draws, and monospace without a trigger draws.
  it "refuses a monospace run Java shapes, naming the codepoint" do
    page = ->(text : String, family : String) {
      run = PlantUML::Render::DL::Text.new(text, 2.0, 20.0, 14.0, nil, family: family)
      PlantUML::PNG.from_list(PlantUML::Render::DL::Document.new(30, 26, [run] of PlantUML::Render::DL::Prim))
    }
    expect_raises(PlantUML::PNG::NotDrawn, "monospace text Java shapes, U+0301 (Hack's shaping is not measured)") do
      page.call("ab́", "monospace")
    end
    PNGSpec.decode(page.call("ab́", "sans-serif")).width.should eq(29)
    PNGSpec.decode(page.call("ab", "monospace")).width.should eq(29)
  end

  # Combining marks, as the PDF places them (plan 318 slice C;
  # formal-spec 10): the same shaped glyphs, rasterised. o + U+0302 is the
  # one glyph a precomposed U+00F4 is, so its pixels are the same; a +
  # U+0301 U+0301 U+0308 stacks its second acute and its diaeresis 3.22
  # and 6.426 px above the composed `aacute` (Java's T6), so its ink
  # reaches at least 6 rows higher than a single precomposed U+00E1's.
  # U+1DC4 alone, which Java leaves unshaped, draws. Through the CLI, a
  # marked label draws and exits 0.
  it "draws a shaped run's glyphs where the PDF places them" do
    page = ->(text : String) {
      run = PlantUML::Render::DL::Text.new(text, 2.0, 20.0, 14.0, nil)
      PNGSpec.decode(PlantUML::PNG.from_list(PlantUML::Render::DL::Document.new(30, 26, [run] of PlantUML::Render::DL::Prim)))
    }
    top = ->(text : String) {
      img = page.call(text)
      (0...25).find { |y| (0...29).any? { |x| PNGSpec.pixel(img, x, y) != {255_u8, 255_u8, 255_u8} } } || 99
    }
    page.call("ô").should eq(page.call("ô"))
    (top.call("á") - top.call("á́̈")).should be >= 6
    top.call("b᷄").should be < 99
    rc, png, err = PNGSpec.cli(["-tpng", "-pipe"], "@startuml\nAlice -> Bob : xáx\n@enduml\n")
    rc.should eq(0)
    err.should eq("")
    PNGSpec.decode(png).width.should be > 100
  end

  # 1.2026.3's PNG is the background throughout (measured 2026-10-11,
  # p02's every corner): black under `monochrome reverse`, which draws no
  # background rect, and #FFEEDD under `backgroundColor #FFEEDD`. The
  # control is the plain diagram's white.
  it "fills the image with the page's background, as the oracle's PNG is" do
    {"skinparam monochrome reverse\n"      => {0_u8, 0_u8, 0_u8},
     "skinparam backgroundColor #FFEEDD\n" => {0xFF_u8, 0xEE_u8, 0xDD_u8},
     ""                                    => {0xFF_u8, 0xFF_u8, 0xFF_u8}}.each do |skin, rgb|
      source = PNGSpec::P02.sub("Alice", "#{skin}Alice")
      img = PNGSpec.decode(PlantUML::PNG.from_list(PNGSpec.page(source)))
      [{0, 0}, {img.width - 1, 0}, {0, img.height - 1}, {img.width - 1, img.height - 1}].each do |x, y|
        {skin, x, y, PNGSpec.pixel(img, x, y)}.should eq({skin, x, y, rgb})
      end
    end
  end

  # burl-ff's PNG pass (2026-10-11): under `backgroundColor transparent`
  # or `none`, 1.2026.8's PNG (and 1.2026.3's) is RGBA with a transparent
  # page, where ours was opaque white. Measured on p02 that day: a corner
  # is (0,0,0,0), and colour is straight, not premultiplied -- the
  # #181818 arrow's anti-aliased edge keeps #181818 at partial alpha. The
  # controls: the plain page and a refusal stay RGB, so `decode`'s own
  # colour-type check holds of them.
  it "writes a transparent page as RGBA, and every other page as RGB" do
    {"transparent", "none"}.each do |bg|
      source = PNGSpec::P02.sub("Alice", "skinparam backgroundColor #{bg}\nAlice")
      w, h, px = PNGSpec.decode_rgba(PlantUML::PNG.from_list(PNGSpec.page(source)))
      {w, h}.should eq({116, 137})
      [{0, 0}, {w - 1, 0}, {0, h - 1}, {w - 1, h - 1}].each do |x, y|
        i = (y * w + x) * 4
        {bg, x, y, px[i, 4].to_a}.should eq({bg, x, y, [0, 0, 0, 0]})
      end
      partial = (0...w * h).select { |p| 0 < px[p * 4 + 3] < 255 }
      partial.should_not be_empty
      # Some half-covered pixel of a #181818 line keeps #181818 (premultiplied, it would be about half that).
      partial.any? { |p| px[p * 4 + 3] <= 128 && px[p * 4, 3].to_a == [0x18, 0x18, 0x18] }.should be_true
      # And something is drawn opaque: the heads' fill.
      (0...w * h).count { |p| px[p * 4 + 3] == 255 }.should be > 100
    end
    PNGSpec.decode(PlantUML::PNG.from_list(PNGSpec.page(PNGSpec::P02))).width.should eq(116)
    _, png, _ = PNGSpec.cli(["-tpng", "-pipe"], "@startuml\nskinparam backgroundColor transparent\nA -> B\nfoo bar baz\n@enduml\n")
    PNGSpec.decode(png).chunks.first[0].should eq("IHDR")
  end

  it "splits image data over stored blocks of at most 65,535 bytes, the last one final" do
    z = PlantUML::PNG::Writer.zlib(Bytes.new(70_000, 7_u8))
    z[2].should eq(0) # not final
    IO::ByteFormat::LittleEndian.decode(UInt16, z[3, 2]).should eq(65_535)
    z[2 + 5 + 65_535].should eq(1) # final
    PNGSpec.inflate(z).should eq(Bytes.new(70_000, 7_u8))
  end
end

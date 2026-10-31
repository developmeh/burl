require "./spec_helper"
require "file_utils"
require "../src/plantuml/render"
require "../src/plantuml/pdf"
require "../src/plantuml/cli"

# Plan 318 slice 9a: PDF from the shard's own layout, Noto Sans embedded
# (Paul, 2026-10-04, ruling M: "Own layout, Noto embedded"; 2026-10-05:
# "Commit generated data"). No PlantUML the flake runs makes a PDF
# (1.2026.3 refuses `-tpdf`), so these read the file back for what it
# must say; `plantumlChecks.plantuml-pdf` adds qpdf, pdftotext and a raster
# comparison against the SVG.
module PDFSpec
  P02 = "@startuml\n!pragma teoz true\nAlice -> Bob : hello\n@enduml\n"

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # The PDF one character per byte (Latin-1): its streams are binary,
  # and this way a character offset is the byte offset the xref names.
  def self.latin1(b : Bytes) : String
    String.build { |io| b.each { |c| io << c.chr } }
  end

  def self.pdf(source : String) : String
    latin1(PlantUML::PDF.from_list(PlantUML::Render::Page.build(PlantUML::Render::Layout.compute(PlantUML.parse(source)))))
  end

  alias DL = PlantUML::Render::DL

  # A page of `w` by `h` holding `prims`, as a PDF.
  def self.page(w : Int32, h : Int32, *prims : DL::Prim) : String
    latin1(PlantUML::PDF.from_list(DL::Document.new(w, h, prims.to_a.map(&.as(DL::Prim)))))
  end

  # The objects of a PDF this writer made, by number.
  def self.objects(pdf : String) : Hash(Int32, String)
    h = {} of Int32 => String
    pdf.scan(/(\d+) 0 obj\n(.*?)\nendobj\n/m) { |m| h[m[1].to_i] = m[2] }
    h
  end
end

describe "PDF from the shard's SVG (slice 9a)" do
  it "is one page the size of the SVG's canvas, in points" do
    pdf = PDFSpec.pdf(PDFSpec::P02)
    pdf.should start_with("%PDF-1.7\n")
    pdf.should contain("/MediaBox [0 0 117 138]")
    pdf.should contain("/Type /Pages /Kids [")
    pdf.should contain("/Count 1 >>")
  end

  it "has an xref whose every offset points at its object" do
    pdf = PDFSpec.pdf(PDFSpec::P02)
    xref = pdf.match(/startxref\n(\d+)\n%%EOF\n\z/).not_nil![1].to_i
    pdf[xref, 4].should eq("xref")
    offsets = pdf[xref..].scan(/(\d{10}) 00000 n /).map(&.[1].to_i)
    offsets.each_with_index { |o, i| pdf[o, "#{i + 1} 0 obj".size].should eq("#{i + 1} 0 obj") }
    offsets.size.should eq(PDFSpec.objects(pdf).size)
  end

  it "embeds the subset of Noto Sans the page uses, and maps it back to text" do
    pdf = PDFSpec.pdf(PDFSpec::P02)
    pdf.should contain("/Subtype /CIDFontType2 /BaseFont /BURLAA+NotoSans")
    pdf.should contain("/FontFile2 ")
    used = "AliceBobhello".chars.uniq
    cmap = PDFSpec.objects(pdf).values.find!(&.includes?("beginbfchar"))
    mapped = cmap.scan(/<([0-9a-f]{4})> <([0-9a-f]{4})>/).map { |m| m[2].to_i(16).chr }
    mapped.sort.should eq(used.sort)
    font = PlantUML::PDF::NOTO_SANS
    used.each { |c| cmap.should contain("<#{font.gid(c.ord).to_s(16).rjust(4, '0')}> <#{c.ord.to_s(16).rjust(4, '0')}>") }
  end

  it "keeps only the glyphs it uses in the embedded font, ids unchanged" do
    font = PlantUML::PDF::NOTO_SANS
    keep = font.closure(Set{0, font.gid('A'.ord), font.gid('b'.ord)})
    sub = PlantUML::PDF::TTF.new(font.subset(keep))
    sub.num_glyphs.should eq(keep.max + 1)
    sub.advance(font.gid('A'.ord)).should eq(font.advance(font.gid('A'.ord)))
    # Each kept outline is padded to four bytes, as TrueType allows.
    sub.outline_size(font.gid('A'.ord)).should eq((font.outline_size(font.gid('A'.ord)) + 3) & ~3)
    # `B` lies between kept ids and is not used: its outline is left out.
    (font.gid('B'.ord) < keep.max).should be_true
    sub.outline_size(font.gid('B'.ord)).should eq(0)
    font.subset(keep).size.should be < 10_000
  end

  it "keeps a composite glyph's components (é is e and an acute in Noto Sans)" do
    font = PlantUML::PDF::NOTO_SANS
    e = font.gid('é'.ord)
    font.closure(Set{e}).should contain(font.gid('e'.ord))
    font.closure(Set{e}).size.should eq(3)
  end

  it "draws each SVG text at its x and baseline, the y axis turned over" do
    pdf = PDFSpec.pdf(PDFSpec::P02)
    label = PDFSpec.svg(PDFSpec::P02).match(/<text[^>]*x="([\d.]+)" y="([\d.]+)">hello</).not_nil!
    x, y = label[1].to_f, 138 - label[2].to_f
    pdf.should contain("Tc #{PlantUML::Render::Svg.num(x)} #{PlantUML::Render::Svg.num(y)} Td <")
  end

  it "rounds a rect's corners as its rx says" do
    PDFSpec.svg(PDFSpec::P02).should contain(%(rx="2.5"))
    PDFSpec.pdf(PDFSpec::P02).should contain(" c ")
  end

  # A shape with neither fill nor stroke draws nothing: SequenceMessagePadding's
  # label rect (`fill="none"`, `stroke:none`) is invisible in the SVG, and
  # PDF's default paint would otherwise stroke it in black. The control:
  # the same rect stroked is drawn.
  it "draws nothing for a shape with no fill and no stroke" do
    rect = ->(stroke : String) { PDFSpec::DL::Rect.new(5.0, 5.0, 20.0, 10.0, PDFSpec::DL::Paint.new(fill: "none", stroke: PDFSpec::DL::Stroke.new(stroke, 1.0))) }
    PDFSpec.page(50, 50, rect.call("#181818")).should contain(" re S")
    PDFSpec.page(50, 50, rect.call("none")).should_not contain(" re ")
  end

  it "draws no outline round a padded message label" do
    src = "@startuml\n!pragma teoz true\nskinparam SequenceMessagePadding 10\nAlice -> Bob : hello\n@enduml\n"
    PDFSpec.svg(src).should contain(%(style="stroke:none;stroke-width:1;"))
    PDFSpec.pdf(src).should_not contain("re S")
  end

  # Slice 9b: bold is Java's synthetic bold, each glyph filled and stroked
  # size/32 wide (text render mode 2), spread to its textLength.
  it "draws bold text filled and stroked size/32 wide" do
    pdf = PDFSpec.page(40, 20, PDFSpec::DL::Text.new("b", 2.0, 15.0, 16.0, nil, weight: 700))
    pdf.should contain("2 Tr 0.5 w ")
    plain = PDFSpec.page(40, 20, PDFSpec::DL::Text.new("b", 2.0, 15.0, 16.0, nil))
    plain.should_not contain(" Tr ")
  end

  # Paul, 2026-10-05: "Embed real italic". Italic text is drawn in the
  # pinned Noto Sans Italic, a second embedded font with its own map.
  it "draws italic text in the embedded italic face" do
    pdf = PDFSpec.page(60, 20, PDFSpec::DL::Text.new("ab", 2.0, 15.0, 13.0, nil), PDFSpec::DL::Text.new("ab", 30.0, 15.0, 13.0, nil, style: "italic"))
    pdf.should contain("/F1 ")
    pdf.should contain("/BaseFont /BURLAB+NotoSans-Italic")
    pdf.should contain("/ItalicAngle -12")
    pdf.should contain("BT /F2 13 Tf")
    italic = PlantUML::PDF::NOTO_SANS_ITALIC
    pdf.should contain("<#{italic.gid('a'.ord).to_s(16).rjust(4, '0')}> <0061>")
    PDFSpec.page(60, 20, PDFSpec::DL::Text.new("ab", 2.0, 15.0, 13.0, nil)).should_not contain("NotoSans-Italic")
  end

  # The faces share glyph ids, so it is the advances that tell them
  # apart: italic text is spread to its textLength from the italic's.
  it "spreads italic text from the italic face's advances" do
    it = PlantUML::PDF::NOTO_SANS_ITALIC
    natural = "ab".chars.sum { |c| it.advance(it.gid(c.ord)) } * 13.0 / it.units_per_em
    pdf = PDFSpec.page(60, 20, PDFSpec::DL::Text.new("ab", 2.0, 15.0, 13.0, 20.0, style: "italic"))
    pdf.should contain("BT /F2 13 Tf #{PlantUML::Render::Svg.num(20 - natural)} Tc ")
  end

  # The warnings banner (07 T138) is the only monospace text: drawn in
  # the committed Hack, a third embedded font, fixed-pitch, with its own
  # map. A page without it embeds no Hack.
  it "draws monospace text in the embedded Hack" do
    pdf = PDFSpec.page(60, 20, PDFSpec::DL::Text.new("ab", 2.0, 15.0, 10.0, nil, family: "monospace"))
    pdf.should contain("/BaseFont /BURLAC+Hack")
    pdf.should contain("/Flags 33 ")
    pdf.should contain("BT /F3 10 Tf")
    hack = PlantUML::PDF::HACK
    pdf.should contain("<#{hack.gid('a'.ord).to_s(16).rjust(4, '0')}> <0061>")
    PDFSpec.page(60, 20, PDFSpec::DL::Text.new("ab", 2.0, 15.0, 13.0, nil)).should_not contain("Hack")
  end

  # Java shapes a Hack run that passes its gate (formal-spec 10 S3) with
  # Hack's own tables, which nobody has measured: such a run is refused,
  # naming the first codepoint that shapes it. The banner, the only
  # monospace text today, is ASCII and never reaches this, so the run is
  # built here. The controls: the same text in sans-serif draws (it is the
  # gate that refuses, not a missing glyph), and monospace without a
  # trigger draws in Hack.
  it "refuses a monospace run Java shapes, naming the codepoint" do
    expect_raises(PlantUML::PDF::NotDrawn, "monospace text Java shapes, U+0301 (Hack's shaping is not measured)") do
      PDFSpec.page(60, 20, PDFSpec::DL::Text.new("ab́", 2.0, 15.0, 10.0, nil, family: "monospace"))
    end
    PDFSpec.page(60, 20, PDFSpec::DL::Text.new("ab́", 2.0, 15.0, 10.0, nil)).should contain(" Tm <")
    PDFSpec.page(60, 20, PDFSpec::DL::Text.new("ab", 2.0, 15.0, 10.0, nil, family: "monospace")).should contain("BT /F3 10 Tf")
  end

  it "refuses what the PDF does not draw yet, by name" do
    {
      PDFSpec::DL::Text.new("m", 0.0, 9.0, 13.0, nil, family: "serif")                      => "serif text",
      PDFSpec::DL::Text.new("m", 0.0, 9.0, 13.0, nil, family: "monospace", weight: 700)     => "styled monospace text",
      PDFSpec::DL::Text.new("m", 0.0, 9.0, 13.0, nil, family: "monospace", style: "italic") => "styled monospace text",
      PDFSpec::DL::Path.new([PDFSpec::DL::Segment.new('M', [0.0, 0.0]), PDFSpec::DL::Segment.new('Q', [1.0, 1.0, 2.0, 2.0])],
        PDFSpec::DL::Paint.new(stroke: PDFSpec::DL::Stroke.new("#000000", 1.0))) => "a path command Q",
    }.each do |prim, construct|
      expect_raises(PlantUML::PDF::NotDrawn, construct) { PDFSpec.page(10, 10, prim) }
    end
  end

  # Combining marks, shaped as 1.2026.8's PNG shapes them (plan 318
  # slice C; formal-spec 10): each glyph of a run Java shapes has its own
  # text matrix. The numbers are Java's own, read off the oracle's JVM
  # (T6, T10): at 14 px from x 2, baseline 15 on a 20-high page, a + U+0301
  # U+0301 U+0308 is `aacute` with an acute 7.742 right and 3.22 up and a
  # diaeresis 3.948 right and 6.426 up; a b U+0301 c in bold moves `b` and
  # its acute 0.4375 and `c` 0.875, the size/32 of Java's bold, which the
  # mark does not add to.
  it "places a shaped run's glyphs where 1.2026.8's PNG puts them" do
    stacked = PDFSpec.page(40, 20, PDFSpec::DL::Text.new("á́̈", 2.0, 15.0, 14.0, nil))
    stacked.should contain("BT /F1 14 Tf 1 0 0 1 2 5 Tm <00a3> Tj 1 0 0 1 9.742 8.22 Tm <0a69> Tj 1 0 0 1 5.948 11.426 Tm <0a66> Tj ET")
    bold = PDFSpec.page(40, 20, PDFSpec::DL::Text.new("ab́c", 2.0, 15.0, 14.0, nil, weight: 700))
    bold.should contain("1 0 0 1 10.2915 5 Tm <0045> Tj 1 0 0 1 18.8315 8.136 Tm <0a69> Tj 1 0 0 1 19.339 5 Tm <0046> Tj")
    # o + U+0302 is the one glyph `ocircumflex`, as a precomposed U+00F4 is.
    PDFSpec.page(40, 20, PDFSpec::DL::Text.new("ô", 2.0, 15.0, 14.0, nil)).should contain("<00b6> Tj ET")
  end

  # Java shapes a run only if a codepoint passes its gate (S3): U+1DC4
  # alone is drawn glyph by glyph, at the pen, as an unshaped run always
  # was. The control is the same mark beside a U+0301, which shapes it.
  it "draws a mark Java does not shape at the pen, glyph by glyph" do
    PDFSpec.page(40, 20, PDFSpec::DL::Text.new("b᷄", 2.0, 15.0, 14.0, nil)).should contain("2 5 Td <00450ad1> Tj ET")
    PDFSpec.page(40, 20, PDFSpec::DL::Text.new("b᷄́", 2.0, 15.0, 14.0, nil)).should contain(" Tm <0ad1> Tj")
  end

  # What the shaper does not reproduce is refused by name: a joiner in a
  # shaped run, and a run the layout measured at another width. The
  # control is the same run at the width Java shapes it to.
  it "refuses a shaped run it cannot place as Java does, by name" do
    expect_raises(PlantUML::PDF::NotDrawn, "a default-ignorable codepoint, U+200D, in a run Java shapes") do
      PDFSpec.page(40, 20, PDFSpec::DL::Text.new("a‍b́", 2.0, 15.0, 14.0, nil))
    end
    expect_raises(PlantUML::PDF::NotDrawn, "a run Java shapes to 7.854 px where the layout measured 20.0") do
      PDFSpec.page(40, 20, PDFSpec::DL::Text.new("á", 2.0, 15.0, 14.0, 20.0))
    end
    PDFSpec.page(40, 20, PDFSpec::DL::Text.new("á", 2.0, 15.0, 14.0, 7.854)).should contain("<00a3> Tj ET")
  end

  it "draws a label with a combining mark in -tpdf and -tsvg, and a refusal quoting one" do
    marked = "@startuml\nAlice -> Bob : xá́̈x\n@enduml\n"
    o, e = IO::Memory.new, IO::Memory.new
    PlantUML::CLI.run(["-tpdf", "-pipe"], IO::Memory.new(marked), o, e).should eq(0)
    PDFSpec.latin1(o.to_slice).should contain("<00a3> Tj")
    PlantUML::CLI.run(["-tsvg", "-pipe"], IO::Memory.new(marked), IO::Memory.new, IO::Memory.new).should eq(0)
    # A parser refusal quoting a mark: its picture writes `<U+0301>`.
    quoting = "@startuml\nskinparam ArrowColor réd\nAlice -> Bob : x\n@enduml\n"
    o, e = IO::Memory.new, IO::Memory.new
    PlantUML::CLI.run(["-tpdf", "-pipe"], IO::Memory.new(quoting), o, e).should eq(200)
    PDFSpec.latin1(o.to_slice).should start_with("%PDF-1.7\n")
    PlantUML::CLI.refusal_text(PlantUML::CLI::Refusal.new("x", 1, "réd")).should contain("réd")
    PlantUML::CLI.refusal_list(PlantUML::CLI::Refusal.new("x", 1, "réd")).items.any? { |i|
      i.is_a?(PlantUML::Render::DL::Text) && i.text.includes?("re<U+0301>d")
    }.should be_true
  end

  it "is what plantuml -tpdf writes, and a refusal an error PDF with exit 200" do
    o, e = IO::Memory.new, IO::Memory.new
    PlantUML::CLI.run(["-tpdf", "-pipe"], IO::Memory.new(PDFSpec::P02), o, e).should eq(0)
    PDFSpec.latin1(o.to_slice).should eq(PDFSpec.pdf(PDFSpec::P02))
    o, e = IO::Memory.new, IO::Memory.new
    PlantUML::CLI.run(["-tpdf", "-pipe"], IO::Memory.new("@startuml\nA -> B\nfoo bar baz\n@enduml\n"), o, e).should eq(200)
    PDFSpec.latin1(o.to_slice).should start_with("%PDF-1.7\n")
    PDFSpec.latin1(o.to_slice).should contain("/MediaBox [0 0 ")
    e.to_s.lines[0, 2].should eq(["ERROR", "2"])
  end

  it "writes a two-page diagram as np.pdf and np_001.pdf, each its page's size" do
    np = "@startuml\n!pragma teoz true\nA -> B : one\nnewpage\nA -> B : two\nB -> A : three\n@enduml\n"
    dir = File.tempname("pdf-spec")
    Dir.mkdir_p(dir)
    File.write(File.join(dir, "np.puml"), np)
    PlantUML::CLI.run(["-tpdf", File.join(dir, "np.puml")], IO::Memory.new, IO::Memory.new, IO::Memory.new).should eq(0)
    Dir.children(dir).sort.should eq(["np.pdf", "np.puml", "np_001.pdf"])
    pages = PlantUML::Render::Svg.render_pages(PlantUML.parse(np))
    {"np.pdf" => pages[0], "np_001.pdf" => pages[1]}.each do |name, svg|
      w, h = svg.match(/viewBox="0 0 (\S+) (\S+)"/).not_nil!.captures
      pdf = PDFSpec.latin1(File.read(File.join(dir, name)).to_slice)
      {name, pdf.includes?("/MediaBox [0 0 #{w} #{h}]"), pdf.scan("/Type /Page ").size}.should eq({name, true, 1})
    end
    PDFSpec.latin1(File.read(File.join(dir, "np_001.pdf")).to_slice).should_not eq(PDFSpec.latin1(File.read(File.join(dir, "np.pdf")).to_slice))
  ensure
    FileUtils.rm_rf(dir) if dir
  end
end

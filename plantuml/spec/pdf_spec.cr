require "./spec_helper"
require "../src/plantuml/render"
require "../src/plantuml/pdf"
require "../src/plantuml/cli"

# Plan 318 slice 9a: PDF from the shard's own layout, Noto Sans embedded
# (Paul, 2026-10-04, ruling M: "Own layout, Noto embedded"; 2026-10-05:
# "Commit generated data"). No PlantUML the flake runs makes a PDF
# (1.2026.3 refuses `-tpdf`), so these read the file back for what it
# must say; `checks.plantuml-pdf` adds qpdf, pdftotext and a raster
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
    latin1(PlantUML::PDF.from_svg(svg(source)))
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

  it "refuses what 9a does not draw yet, by name" do
    {
      %(<svg viewBox="0 0 10 10"><text font-size="13" font-weight="700" x="0" y="9">b</text></svg>)       => "bold text",
      %(<svg viewBox="0 0 10 10"><text font-size="13" font-style="italic" x="0" y="9">i</text></svg>)     => "italic text",
      %(<svg viewBox="0 0 10 10"><text font-size="13" font-family="monospace" x="0" y="9">m</text></svg>) => "monospace text",
      %(<svg viewBox="0 0 10 10"><path d="M0,0 Q1,1 2,2" stroke="#000000"/></svg>)                        => "an SVG path command Q",
    }.each do |svg, construct|
      expect_raises(PlantUML::PDF::NotDrawn, construct) { PlantUML::PDF.from_svg(svg) }
    end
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

  it "still refuses PNG by name, exit 1" do
    o, e = IO::Memory.new, IO::Memory.new
    PlantUML::CLI.run(["-tpng", "-pipe"], IO::Memory.new(PDFSpec::P02), o, e).should eq(1)
    e.to_s.should contain("PNG")
  end
end

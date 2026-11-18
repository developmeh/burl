require "./spec_helper"
require "./render_provenance_spec"
require "../src/plantuml/render"
require "../tools/svg_list"

# Plan 318 slice DL (Paul, 2026-10-11: the display list goes first): a
# page is a list of backend-neutral primitives in the oracle's draw
# order. `Svg` serialises it and `PDF` paints it; nothing reads SVG back
# on the way to either.
module DisplayListSpec
  alias R = PlantUML::Render
  alias DL = PlantUML::Render::DL

  P02 = "@startuml\n!pragma teoz true\nAlice -> Bob : hello\n@enduml\n"

  def self.page(source : String) : DL::Document
    R::Page.build(R::Layout.compute(PlantUML.parse(source)))
  end

  def self.shapes(doc : DL::Document) : Array(DL::Prim)
    a = [] of DL::Prim
    doc.each_shape { |p| a << p }
    a
  end

  RENDER = Path[__DIR__, "fixtures", "render"]

  # The files that make up the renderer, but for the one that writes SVG.
  SOURCES = Dir.glob(Path[__DIR__, "..", "src", "plantuml", "render", "**", "*.cr"].to_s).sort.reject(&.ends_with?("/render/svg.cr"))

  # What writing SVG looks like in source: the old sink, an IO written to,
  # a string literal opening an SVG tag, or a call into the writer.
  SVG_WRITE = /SvgOut|\bio\s*<<|%\(<|"<\/?(?:svg|g|rect|line|polygon|polyline|path|ellipse|text|title)\b|\bSvg\./

  # The lines of `source` that write SVG, comments left out.
  def self.svg_writes(source : String) : Array(String)
    source.lines.reject(&.strip.starts_with?("#")).select { |l| SVG_WRITE.matches?(l) }
  end

  PLANTUML = Path[__DIR__, ".."].normalize
  ENTRY    = "spec/no_svg/renderer.cr"

  # `render.cr`'s requires, and the entry's, as paths under `src/plantuml`.
  def self.render_requires : Array(String)
    File.read(PLANTUML / "src" / "plantuml" / "render.cr").lines.compact_map { |l| l[/\Arequire "([^"]+)"/, 1]? }.reject(&.==("../plantuml"))
  end

  def self.entry_requires : Array(String)
    File.read(PLANTUML / ENTRY).lines.compact_map { |l| l[/\Arequire "\.\.\/\.\.\/src\/plantuml\/?([^"]*)"/, 1]? }.reject(&.empty?).map { |r| r.starts_with?("render") ? "./#{r}" : r }
  end

  # `crystal build --no-codegen` on a file under the shard: its exit code
  # and what it printed.
  def self.build(file : String) : {Int32, String}
    log = IO::Memory.new
    status = Process.run("crystal", ["build", "--no-codegen", "--no-color", file], chdir: PLANTUML.to_s, output: log, error: log)
    {status.exit_code, log.to_s}
  end

  # The entry, then `NewpageTile` reopened with `head` in its body and its
  # `draw` redefined to run `line`.
  def self.probe(line : String, head : String = "") : {Int32, String}
    name = "spec/no_svg/probe-#{Random::Secure.hex(4)}.cr"
    path = PLANTUML / name
    File.write(path, <<-CR)
      require "./renderer"

      module PlantUML::Render
        class NewpageTile
          #{head}

          def draw(layout : Layout, sink : DL::Sink) : Nil
            #{line}
          end
        end
      end
      CR
    build(name)
  ensure
    path.try { |p| File.delete?(p) }
  end
end

describe "the display list (slice DL)" do
  it "lists p02 as the oracle draws it, with no SVG in the path" do
    doc = DisplayListSpec.page(DisplayListSpec::P02)
    {doc.width, doc.height}.should eq({117, 138})
    doc.items.map(&.class.name.split("::").last).should eq(
      %w(Group Group Rect Text Rect Text Rect Text Rect Text Poly Line Text))
    alice = doc.items[0].as(DisplayListSpec::DL::Group)
    alice.title.should eq("Alice")
    hit, line = alice.children
    hit.as(DisplayListSpec::DL::Rect).paint.fill_opacity.should eq(0.0)
    line.as(DisplayListSpec::DL::Line).paint.stroke.not_nil!.dash.should eq([5.0, 5.0])
    head = doc.items[2].as(DisplayListSpec::DL::Rect)
    {head.x, head.y, head.rx}.should eq({10.0, 10.0, 2.5})
    head.w.should be_close(44.7859, 0.0001)
    head.paint.fill.should eq("#E2E2F0")
    head.paint.stroke.should eq(DisplayListSpec::DL::Stroke.new("#181818", 0.5))
    hello = doc.items.last.as(DisplayListSpec::DL::Text)
    {hello.text, hello.size, hello.weight}.should eq({"hello", 13.0, nil})
    shaft = doc.items[-2].as(DisplayListSpec::DL::Line)
    shaft.y1.should eq(shaft.y2)
    (shaft.x2 - shaft.x1).should be > 0
  end

  it "keeps the oracle's grouping: a bar in an untitled group after its lifeline" do
    doc = DisplayListSpec.page("@startuml\n!pragma teoz true\nA -> B ++ : x\nB --> A -- : y\n@enduml\n")
    kinds = doc.items.map { |p| p.as?(DisplayListSpec::DL::Group).try(&.title) }
    kinds[0, 3].should eq(["A", "B", ""])
    doc.items[2].as(DisplayListSpec::DL::Group).children.first.as(DisplayListSpec::DL::Rect).paint.fill.should eq("#FFFFFF")
  end

  it "draws text as drawn: an en dash as a hyphen" do
    doc = DisplayListSpec.page("@startuml\n!pragma teoz true\nA -> B : a–b\n@enduml\n")
    DisplayListSpec.shapes(doc).compact_map(&.as?(DisplayListSpec::DL::Text)).map(&.text).should contain("a-b")
  end

  # Every shard fixture read back into a list and written out again is the
  # same bytes, so the writer is pinned to the primitives the reader
  # finds, and the reader the raster checks use reads what is written.
  it "writes every render fixture back byte for byte from the list it reads to" do
    files = Dir.glob((DisplayListSpec::RENDER / "*.svg").to_s).sort
    files.size.should be > 80
    files.each do |f|
      svg = File.read(f)
      RenderProvenanceSpec.beside(f, PlantUML::Render::Svg.serialise(SvgList.read(svg))).should eq(svg), "#{File.basename(f)} did not round-trip"
    end
  end

  # (d), the gate: the renderer, the PDF writer and the PNG compile without
  # `svg.cr` (`spec/no_svg/renderer.cr`), so nothing in them can reach the
  # SVG writer, by any spelling. burl-ff's review of the first gate (a
  # regex, below) got 12 of 15 bypasses past it, an alias among them.
  it "compiles the renderer, the PDF writer and the PNG rasteriser with no SVG writer in the program" do
    DisplayListSpec.entry_requires.should eq(DisplayListSpec.render_requires.reject(&.==("./render/svg")) + ["pdf", "png"])
    rc, log = DisplayListSpec.build(DisplayListSpec::ENTRY)
    {rc, log}.should eq({0, ""})
  end

  # The gate's controls. Each probe reopens a tile after the entry and
  # gives its `draw` one line: the bypasses must fail to compile, AT the
  # probe and for the missing constant; the same probe with a harmless
  # line must compile, so a failure is the line's and not the probe's.
  it "fails to compile a tile that reaches the SVG writer, by alias, by name or in full, and only then" do
    {
      "alias"     => {"alias W = Svg", "W.num(1.0)"},
      "direct"    => {"", "Svg.num(1.0)"},
      "full name" => {"", "PlantUML::Render::Svg.render(layout)"},
    }.each do |what, (head, line)|
      rc, log = DisplayListSpec.probe(line, head)
      rc.should_not eq(0), "#{what}: compiled"
      log.should match(/In spec\/no_svg\/probe-\w+\.cr:\d+:\d+\n(?:[^\n]*\n){1,4}Error: undefined constant (PlantUML::Render::)?Svg\b/), "#{what}: #{log}"
    end
    DisplayListSpec.probe("DL.num(1.0)").should eq({0, ""})
  end

  # An early warning only, superseded by the compile above: it reads lines
  # for the usual ways of writing SVG, and misses the unusual ones.
  it "has no file in the renderer but svg.cr that writes SVG in an obvious way" do
    %w(render/heads.cr render/page.cr render/frame.cr render/tiles/message.cr render/tiles/lifeline.cr).each do |f|
      DisplayListSpec::SOURCES.any?(&.ends_with?("/#{f}")).should be_true
    end
    DisplayListSpec::SOURCES.each do |f|
      DisplayListSpec.svg_writes(File.read(f)).should eq([] of String), "#{f} writes SVG"
    end
  end

  it "would see a tile that wrote SVG (the gate's positive control)" do
    {
      %(    def draw(layout : Layout, sink : SvgOut) : Nil),
      %(      io << %(<line style="stroke:#181818;" x1="0"/>)),
      %(      s = "<rect height=\\"3\\"/>"),
      %(      Svg.text(sink.body, run)),
    }.each { |line| DisplayListSpec.svg_writes(line).should eq([line]) }
    DisplayListSpec.svg_writes(%(    # writes a <rect> as io << would)).should be_empty
    DisplayListSpec.svg_writes(%(      l << DL::Rect.new(x, y, w, h, BOX))).should be_empty
  end
end

require "./spec_helper"
require "../src/plantuml/render"
require "./gherkin/oracle_svg"

# Plan 318, lane-puml-act2 item 2: 1.2026.8 draws every lifeline piece of
# the whole diagram on each page and lets the page's `UClip` trim it
# (`PlayingSpaceWithParticipants.drawU`, `MutingLine.drawLine`, read at the
# v1.2026.8 tag). A piece on another page leaves its titled group, empty.
# A delay or a destroyed lifeline that ends on the page's first row leaves
# a zero-length line there. Neither shows, but both are elements of the
# oracle's page (probes z1-z9, 2026-10-11, burl-3a). The fixtures are
# 1.2026.8's own pages, from `-tsvg -o` file mode.
module PagesSpec
  DIR = Path[__DIR__, "fixtures", "pages"]

  CASES = {
    "delay-last-p2"    => {"A -> B : x\n...\nnewpage\nA -> B : y", 1},
    "destroy-last-p2"  => {"A -> B : x\ndestroy B\nnewpage\nA -> A : y", 1},
    "delay-earlier-p2" => {"A -> B : x\n...\nA -> B : x2\nnewpage\nA -> B : y", 1},
    "delay-later-p1"   => {"A -> B : x\nnewpage\nA -> B : y\n...\nA -> B : z", 0},
  }

  IGNORED = {"fill", "fill-opacity", "font-family", "font-size", "font-weight", "lengthAdjust", "textLength", "rx", "ry"}

  def self.source(body : String) : String
    "@startuml\n!pragma teoz true\n#{body}\n@enduml"
  end

  # Every element of the page under its outer `<g>`, in document order: its
  # name, its geometry to three decimals, and a dash, which is the only part
  # of a style that says which line it is. Fill and font are other slices'.
  def self.elements(svg : String) : Array(String)
    root = OracleSvg.parse(svg)
    body = root.children.find(&.name.==("g")) || raise "no outer <g>"
    out = [] of String
    walk = uninitialized OracleSvg::Node -> Nil
    walk = ->(n : OracleSvg::Node) do
      attrs = n.attrs.keys.sort!.reject(&.in?(IGNORED)).compact_map do |k|
        if k == "style"
          n.style("stroke-dasharray").try { |d| "dash=#{d}" }
        else
          v = n.attrs[k].gsub(/-?\d+\.\d+/) { |num| (num.to_f.round(3)).to_s.sub(/\.0\z/, "") }
          "#{k}=#{v}"
        end
      end
      text = n.name.in?("text", "title") && !n.text.empty? ? " #{n.text.inspect}" : ""
      out << "#{n.name} #{attrs.join(' ')}#{text}"
      n.children.each { |c| walk.call(c) }
      out << "/#{n.name}"
    end
    body.children.each { |c| walk.call(c) }
    out
  end
end

describe "lifelines on a page of a newpage diagram" do
  PagesSpec::CASES.each do |name, (body, page)|
    # F1: the shard's SVG of that page, read as the oracle's is.
    it "draws page #{page + 1} of #{body.inspect} element for element as 1.2026.8 (F1)" do
      want = PagesSpec.elements(File.read((PagesSpec::DIR / "#{name}.svg").to_s))
      got = PagesSpec.elements(PlantUML::Render::Svg.render_pages(PlantUML.parse(PagesSpec.source(body)))[page])
      got.should eq(want)
    end
  end

  # The layout's own list, with no SVG in the path: page 2 of the delay case
  # opens each column with the empty group of the piece above the delay, the
  # delay's dotted line clamped to the page's lifeline top, then the piece on
  # the page.
  it "lists the empty piece and the zero-length delay line first on page 2 (display list)" do
    layout = PlantUML::Render::Layout.compute(PlantUML.parse(PagesSpec.source("A -> B : x\n...\nnewpage\nA -> B : y")), page: 1)
    doc = PlantUML::Render::Page.build(layout)
    a = layout.columns.first
    first = doc.items.select { |i| i.is_a?(PlantUML::Render::DL::Group) || i.is_a?(PlantUML::Render::DL::Line) }.first(3)
    g0 = first[0].as(PlantUML::Render::DL::Group)
    {g0.title, g0.children.size}.should eq({"A", 0})
    l = first[1].as(PlantUML::Render::DL::Line)
    {l.x1, l.y1, l.y2}.should eq({a.x, a.top, a.top})
    g2 = first[2].as(PlantUML::Render::DL::Group)
    {g2.title, g2.children.size}.should eq({"A", 2})
  end

  # Absence control: a page with no delay or destroy before it opens with
  # the piece on the page, and nothing empty.
  it "lists no empty piece on a page with nothing cut before it" do
    layout = PlantUML::Render::Layout.compute(PlantUML.parse(PagesSpec.source("A -> B : x\nnewpage\nA -> B : y")), page: 1)
    groups = PlantUML::Render::Page.build(layout).items.compact_map(&.as?(PlantUML::Render::DL::Group))
    groups.select(&.title.==("A")).map(&.children.size).should eq([2])
  end
end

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
# the picture oracle's own pages, from `-tsvg -o` file mode.
module PagesSpec
  DIR = Path[__DIR__, "fixtures", "pages"]

  CASES = {
    "delay-last-p2"    => {"A -> B : x\n...\nnewpage\nA -> B : y", 1},
    "destroy-last-p2"  => {"A -> B : x\ndestroy B\nnewpage\nA -> A : y", 1},
    "delay-earlier-p2" => {"A -> B : x\n...\nA -> B : x2\nnewpage\nA -> B : y", 1},
    "delay-later-p1"   => {"A -> B : x\nnewpage\nA -> B : y\n...\nA -> B : z", 0},
  }

  # Plan 318, lane-puml-pageclip (08 T191): every tile is drawn on every
  # page under the same clip, and each primitive is kept, cut or dropped
  # by its own SVG driver's rule (`Pages.prim`). A ref or a created head
  # first on a page leaves its rect's top pixel at the foot of the page
  # before, without its text, its tab or an actor's figure; a created head
  # is not drawn on a page after its own. Probes r1, r4, r5, c1, c2, c8,
  # c9 (2026-11-07).
  #
  # The third field says whether the order is compared too. 1.2026.8
  # draws a created head with its message's tile, and the shard draws
  # every created head before the body, on a one-page diagram as well
  # (plan 318's Backlog). So a page with a created head on it is compared
  # as a set of top-level elements, and every other page in order.
  TILES = {
    "create-first-p1"  => {"A -> B : x\nnewpage\ncreate C\nA -> C : new\nA -> C : y", 0, false},
    "create-first-p2"  => {"A -> B : x\nnewpage\ncreate C\nA -> C : new\nA -> C : y", 1, false},
    "create-before-p2" => {"A -> B : x\ncreate C\nA -> C : new\nnewpage\nA -> C : y", 1, true},
    "create-actor-p1"  => {"actor C\nA -> B : x\nnewpage\ncreate C\nA -> C : new\nA -> C : y", 0, true},
    "create-stereo-p1" => {"participant C <<Big>>\nA -> B : x\nnewpage\ncreate C\nA -> C : new", 0, false},
    "ref-first-p1"     => {"A -> B : x\nnewpage\nref over A, B : r\nA -> B : y", 0, true},
    "ref-lines-p1"     => {"A -> B : x\nnewpage\nref over A, B\nline one\nline two\nend ref\nA -> B : y", 0, true},
    "ref-three-p1"     => {"A -> B : x\nnewpage\nref over B : r\nnewpage\nref over A : s", 0, true},
    "ref-three-p2"     => {"A -> B : x\nnewpage\nref over B : r\nnewpage\nref over A : s", 1, true},
  }

  IGNORED = {"fill", "fill-opacity", "font-family", "font-size", "font-weight", "lengthAdjust", "textLength", "rx", "ry"}

  def self.source(body : String) : String
    "@startuml\n!pragma teoz true\n#{body}\n@enduml"
  end

  # Every element of the page under its outer `<g>`, in document order: its
  # name, its geometry to three decimals, and a dash, which is the only part
  # of a style that says which line it is. Fill and font are other slices'.
  def self.elements(svg : String) : Array(String)
    top_level(svg).flatten
  end

  # Whether `n` is one of 1.2026.9's wrappers: it puts each participant's
  # lifeline, head and tail, and each message, in a `<g class="participant…">`
  # or `<g class="message">` that draws nothing (upstream 0862a60a). The
  # shard writes none, so the listing below reads through them, as if their
  # children stood in their place.
  def self.wrapper?(n : OracleSvg::Node) : Bool
    n.name == "g" && !!n.attrs["class"]?.try(&.matches?(/\A(participant|message)\b/))
  end

  # The same, one entry per element directly under the outer `<g>`, each
  # holding that element and everything inside it.
  def self.top_level(svg : String) : Array(Array(String))
    root = OracleSvg.parse(svg)
    body = root.children.find(&.name.==("g")) || raise "no outer <g>"
    unwrap = uninitialized Array(OracleSvg::Node) -> Array(OracleSvg::Node)
    unwrap = ->(ns : Array(OracleSvg::Node)) do
      ns.flat_map { |n| wrapper?(n) ? unwrap.call(n.children) : [n] }
    end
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
      unwrap.call(n.children).each { |c| walk.call(c) }
      out << "/#{n.name}"
    end
    unwrap.call(body.children).map do |c|
      out = [] of String
      walk.call(c)
      out
    end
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

describe "tiles on a page of a newpage diagram" do
  PagesSpec::TILES.each do |name, (body, page, ordered)|
    how = ordered ? "element for element" : "with the same elements"
    it "draws page #{page + 1} of #{body.inspect} #{how} as 1.2026.8 (F1)" do
      want = PagesSpec.top_level(File.read((PagesSpec::DIR / "#{name}.svg").to_s))
      got = PagesSpec.top_level(PlantUML::Render::Svg.render_pages(PlantUML.parse(PagesSpec.source(body)))[page])
      ordered ? got.should(eq(want)) : got.sort.should(eq(want.sort))
    end
  end

  # The display list of page 1, with no SVG in the path: the page-2 ref's
  # frame cut to its top pixel, at the page's clip edge, and none of its
  # tab or text.
  it "keeps only the top pixel of the next page's ref frame (display list)" do
    layout = PlantUML::Render::Layout.compute(PlantUML.parse(PagesSpec.source("A -> B : x\nnewpage\nref over A, B : r\nA -> B : y")))
    clip = PlantUML::Render::Pages.clip(layout).not_nil!
    doc = PlantUML::Render::Page.build(layout)
    rects = [] of PlantUML::Render::DL::Rect
    doc.each_shape { |s| rects << s if s.is_a?(PlantUML::Render::DL::Rect) && s.y >= clip[1] - 1.0 - 1e-9 && s.h <= 1.0 + 1e-9 }
    rects.map { |r| {r.y.round(3), r.h.round(3)} }.should contain({(clip[1] - 1.0).round(3), 1.0})
    texts = [] of String
    doc.each_shape { |s| texts << s.text if s.is_a?(PlantUML::Render::DL::Text) }
    texts.should_not contain("r")
  end
end

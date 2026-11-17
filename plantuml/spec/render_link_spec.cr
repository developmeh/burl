require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# A `[[…]]` link in a message label (formal-spec 11 T22; plan 318,
# c4-h-props L). Each fixture is a probe's source (`oracle/link-*.puml`) and
# the picture oracle's own SVG of it (`.svg`), recorded 2026-11-08 from the
# jar at `149874a` with the oracle's fonts.conf: each of `UrlBuilder`'s forms,
# a tooltip, a link inside bold, italic, `<u>` and `<size>`, beside text and
# beside another link, on a line of its own, in a self, return, found and
# reversed message, under autonumber, under each wrap key, and under
# `hyperlinkColor` and `hyperlinkUnderline`, each written before the link
# (`hp5`, after a plain message); `hyperlinkUnderline` at 21 values (`u*`) and
# 25 more (`v*`: its digit rule, a block, the last one winning);
# `%autonumber]]%` and `%date%` beside a link (`a07`, `a08`); `%AUTONUMBER%`,
# `%date%` and `%foo%` in a link (`pct*`); and a `<`, a `>`, an unpaired `<<`
# or `>>`, an entity in a tooltip, a lowercase `<u+…>` and a `<U+…>` only
# in a target with a tooltip and a label (`g*`, `e*`), a `>>` before a `<<`
# (`q06`), and a hex or named entity in a drawn target (`x08`-`x10`, `q01`,
# `q02`, `h1`, `h3`, `h5`, `h6`): burl-support-2's and burl-support-3's break
# passes of L.
module LinkSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "link-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("link-") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # What `difference` does not compare and a link is: each `<a>`'s target
  # and tooltip, and each text's weight, style, fill, decoration and text,
  # in order. A fill is written `#00F` by the jar and `#0000FF` here.
  def self.links(svg : String) : Array(String)
    found = [] of String
    OracleSvg.parse(svg).each_descendant do |n|
      case n.name
      when "a"
        found << "a #{n["href"]?}|#{n["xlink:href"]?}|#{n["title"]?}|#{n["xlink:title"]?}|#{n["target"]?}"
      when "text"
        fill = (n["fill"]? || "-").upcase.sub(/\A#([0-9A-F])([0-9A-F])([0-9A-F])\z/, "#\\1\\1\\2\\2\\3\\3")
        found << "text #{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{fill}/#{n["text-decoration"]? || "-"}/#{n.text}"
      end
    end
    found
  end
end

describe "a link in a message label" do
  it "has the fixtures it was measured on" do
    LinkSpec.names.size.should eq(165)
  end

  LinkSpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      o = File.read(LinkSpec::DIR / "link-#{name}.svg")
      s = LinkSpec.svg(File.read(LinkSpec::DIR / "link-#{name}.puml"))
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      LinkSpec.links(s).should eq(LinkSpec.links(o))
    end
  end

  # c4-h-props' label, bold: one `<a>` around one bold, blue, underlined text.
  it "draws a link inside bold as one bold underlined text in its own <a>" do
    s = LinkSpec.svg(File.read(LinkSpec::DIR / "link-l02.puml"))
    LinkSpec.links(s).last(2).should eq([
      "a https://example.com|https://example.com|https://example.com|https://example.com|_top",
      "text 700/-/#0000FF/underline/Uses",
    ])
  end

  # Still refused, each by its own name at its line: a label with markup
  # in it, one with nothing to draw, and what no probe measured (monochrome, a colour that draws
  # nothing, a link outside a message's label).
  {
    {"A -> B : [[https://a.org <&star> x]]", "creole or an escape in a link's label in a label", 2},
    {"A -> B : [[https://a.org <b>x</b>]]", "creole or an escape in a link's label in a label", 2},
    {"A -> B : [[{tip}]]", "a link with no label in a label", 2},
    {"skinparam monochrome true\nA -> B : [[https://a.org x]]", "a link under skinparam monochrome", nil},
    {"skinparam hyperlinkColor transparent\nA -> B : [[https://a.org x]]", "skinparam hyperlinkColor transparent", 2},
    {"A -> B : [[https://a.org  x]]", "creole or an escape in a label", 2},
    {"autonumber\nA -> B : [[https://a.org %autonumber%]]", "%autonumber% in a link in a label", 3},
    {"autonumber\nA -> B : [[https://a.org{%autonumber%} x]]", "%autonumber% in a link in a label", 3},
    {"autonumber\nA -> B : [[https://a.org/%autonumber%]]", "%autonumber% in a link in a label", 3},
    {"A -> B : [[https://a.org x]]\nskinparam hyperlinkColor red", "skinparam hyperlinkColor written after the link it would colour (1.2026.8 applies it only from its line onward)", 3},
    {"A -> B : [[https://a.org x]]\nskinparam hyperlinkUnderline false", "skinparam hyperlinkUnderline written after the link it would draw (1.2026.8 applies it only from its line onward)", 3},
    # What 1.2026.8 rewrites in a link (burl-support-2's and -3's break
    # passes): a `<<` paired with a `>>` across the line, through a link's
    # fields and across links, wrapped or not, to `«…»`; a `<U+XXXX>` to
    # its character in the title and the drawn text but not the href; and
    # a decimal `&#NN;` in the drawn text alone.
    {"a -> b : [[https://a.org{a<<b} c>>]]", "a paired <<…>> on a line with a link in a label", 2},
    {"a -> b : [[https://a.org{a<<b}]] and [[https://c.org d>>]]", "a paired <<…>> on a line with a link in a label", 2},
    {"skinparam maxMessageSize 40\na -> b : [[https://a.org{a<<b} c>>]]", "a paired <<…>> on a line with a link in a label", 3},
    {"!pragma teoz true\na -> b : [[http://e.com/&#065;q]]", "a decimal &#…; in a link's drawn target in a label", 3},
    {"a -> b : [[https://a.org/<<x>> y]]", "a paired <<…>> on a line with a link in a label", 2},
    {"a -> b : [[https://a.org/<<x>>]]", "a paired <<…>> on a line with a link in a label", 2},
    {"a -> b : [[https://a.org{<<stereo>>} x]]", "a paired <<…>> on a line with a link in a label", 2},
    {"a -> b : [[https://a.org{~<<b>>} x]]", "a paired <<…>> on a line with a link in a label", 2},
    {"a -> b : [[https://a.org{<U+0041>} x]]", "a <U+…> in a link's title or drawn target in a label", 2},
    {"a -> b : [[https://a.org{<U+1F600>} x]]", "a <U+…> in a link's title or drawn target in a label", 2},
    {"a -> b : [[https://a.org{<U+41>} x]]", "a <U+…> in a link's title or drawn target in a label", 2},
    {"a -> b : [[https://a.org/<U+0041> y]]", "a <U+…> in a link's title or drawn target in a label", 2},
    {"a -> b : [[https://a.org/<U+0041>]]", "a <U+…> in a link's title or drawn target in a label", 2},
    {"a -> b : [[https://a.org/&#65;]]", "a decimal &#…; in a link's drawn target in a label", 2},
    {"note over A : [[https://a.org x]]", "creole or an escape in a note", 2},
    {"participant \"[[https://a.org x]]\" as A", "creole or an escape in a participant name", 2},
  }.each do |(body, construct, line)|
    it "refuses #{body} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused) { LinkSpec.svg("@startuml\n#{body}\n@enduml\n") }
      e.construct.should eq(construct)
      e.line_number.should eq(line)
    end
  end
end

describe PlantUML::Render::Creole do
  link = PlantUML::Render::Creole::Link

  # `UrlBuilder.getUrl`'s five forms, in its order, and `Url`'s defaults:
  # the tooltip and the label are the target when missing.
  it "reads a link in each of UrlBuilder's forms" do
    {
      "[[https://a.org x]]"       => {"x", link.new("https://a.org", "https://a.org")},
      "[[https://a.org]]"         => {"https://a.org", link.new("https://a.org", "https://a.org")},
      "[[https://a.org{tip} x]]"  => {"x", link.new("https://a.org", "tip")},
      "[[https://a.org{tip}]]"    => {"https://a.org", link.new("https://a.org", "tip")},
      "[[\"https://a.org\" x]]"   => {"x", link.new("https://a.org", "https://a.org")},
      "[[{tip} x]]"               => {"x", link.new("", "tip")},
      "[[ https://a.org x ]]"     => {"x ", link.new("https://a.org", "https://a.org")},
      "[[https://a.org **b** c]]" => {"**b** c", link.new("https://a.org", "https://a.org")},
      "[[https://a.org{} x]]"     => {"x", link.new("https://a.org", "")},
    }.each do |line, (text, want)|
      pieces = PlantUML::Render::Creole.pieces(line, 13.0, "label", 1, links: true)
      pieces.map { |p| {p.text, p.link} }.should eq([{text, want}])
    end
  end

  it "reads a link only where a place passes links" do
    expect_raises(PlantUML::Render::Refused, "creole or an escape in a label") do
      PlantUML::Render::Creole.pieces("[[https://a.org x]]", 13.0, "label", 1)
    end
  end
end

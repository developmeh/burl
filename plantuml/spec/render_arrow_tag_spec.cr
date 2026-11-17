require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# A message's `<<S>>` and the `skinparam arrow<<S>>Color` that styles it (07
# T146): C4's `AddRelTag` writes the key and `Rel(..., $tags=...)` the
# message. Each fixture is the picture oracle's own SVG (`oracle/arrow-tag-*`,
# recorded 2026-11-08, the jar at `149874a` under the oracle's fonts).
module ArrowTagSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  def self.source(file : String) : String
    File.read(DIR / "arrow-tag-#{file}.puml")
  end

  def self.difference(file : String) : String?
    o = OracleExpected.read(DIR / "arrow-tag-#{file}.svg")
    s = svg(source(file))
    SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s) || paint_difference(o, s)
  end

  # Each drawn element's fill, stroke, stroke width and dash, in order,
  # 1.2026.8's three-digit hex written out and case folded, as
  # `render_arrow_colour_position_spec` reads them: `paint_difference`
  # compares colours as written, which the jar and the shard spell
  # differently. What this unit draws is paint and dashes.
  def self.paint_difference(o : String, s : String) : String?
    a, b = SvgGeometry.elements(o).map { |n| paint(n) }, SvgGeometry.elements(s).map { |n| paint(n) }
    i = a.zip?(b).index { |x, y| x != y }
    i ? "element #{i}: #{a[i]} against #{b[i]? || "nothing"}" : (a.size == b.size ? nil : "#{a.size} elements against #{b.size}")
  end

  private def self.paint(n : OracleSvg::Node) : String
    style = n["style"]? || ""
    dash = style[/stroke-dasharray:([^;]+)/, 1]?.try(&.split(',').map(&.to_f).join(','))
    "#{n.name} fill=#{hex(n["fill"]?)} stroke=#{hex(style[/stroke:([^;]+)/, 1]?)} " \
    "width=#{style[/stroke-width:([^;]+)/, 1]?.try(&.to_f)} dash=#{dash}"
  end

  private def self.hex(v : String?) : String
    return "-" unless v
    v = v.strip.upcase
    (m = /\A#([0-9A-F])([0-9A-F])([0-9A-F])\z/.match(v)) ? "##{m[1] * 2}#{m[2] * 2}#{m[3] * 2}" : v
  end

  # Each label's fill in the shard's page, in order.
  def self.text_fills(file : String) : Array(String)
    svg(source(file)).scan(/<text [^>]*fill="([^"]+)"/).map(&.[1])
  end

  def self.page(body : String) : String
    svg("@startuml\nparticipant u\nparticipant s\n#{body}\n@enduml\n")
  end
end

describe "a message's stereotype and its arrow<<S>>Color tag" do
  %w(no-key c4-block c4-reltag late-key other-tag two-keys-merge labels-merge label-order dotted self
    self-dotted-dashed self-bold async async-bold cross both-ends inline-colour over-inline-dotted
    thickness bold-over-thickness autonumber over-arrow-font over-arrow-color named-colours monochrome
    over-arrow-style keeps-arrow-style teoz return-untagged multicast parallel slanted
    later-wins amp-key).each do |file|
    it "draws arrow-tag-#{file} as the oracle does" do
      OracleExpected.check("render/oracle/arrow-tag-#{file}.svg") do
        ArrowTagSpec.difference(file).should be_nil
      end
    end
  end

  # The label colour is a text's fill, held directly too.
  it "colours the tagged label and its autonumber, and nothing else" do
    ArrowTagSpec.text_fills("autonumber").last(2).should eq(%w(#008000 #008000))
    ArrowTagSpec.text_fills("over-arrow-font").last(2).should eq(%w(#008000 #0000FF))
  end

  it "draws a stereotype with no key as the message without it" do
    plain = ArrowTagSpec.page("u -> s : hi")
    ArrowTagSpec.page("u -> s <<async>> : hi").should eq(plain)
    ArrowTagSpec.page("u -> s <<a>><<b>> : hi").should eq(plain)
  end

  # A key written after a message reaches only the messages after it, and a
  # key for another tag none of them (`late-key` and `other-tag`, above).
  it "styles only the messages written after the key, and only its own tag" do
    late = ArrowTagSpec.page("u -> s <<async>> : hi\nskinparam arrow<<async>>Color #FF0000\ns -> u <<async>> : back")
    late.scan(/stroke:#FF0000/).size.should eq(2) # the second arrow's head and shaft
    late.index!("stroke:#FF0000").should be > late.index!(">hi<")
    other = ArrowTagSpec.page("skinparam arrow<<sync>>Color #FF0000\nu -> s <<async>> : hi")
    other.should_not contain("#FF0000")
  end

  {
    "skinparam arrow<<a>>Color #f00 ; text:green" => "skinparam arrow<<a>>Color #f00 ; text:green",
    "skinparam arrow<<a>>Color #f00;line.wavy"    => "skinparam arrow<<a>>Color #f00;line.wavy",
    "skinparam arrow<<a>>Color #f00;back:yellow"  => "skinparam arrow<<a>>Color #f00;back:yellow",
    "skinparam arrow<<a>>Color #f00;TEXT:green"   => "skinparam arrow<<a>>Color #f00;TEXT:green",
    "skinparam arrow<<a>>Color ;text:notacolour"  => "skinparam arrow<<a>>Color",
    "skinparam arrow<<a>>FontColor #0f0"          => "skinparam arrow<<a>>FontColor",
    "skinparam arrow<<a>>Thickness 3"             => "skinparam arrow<<a>>Thickness",
  }.each do |key, name|
    it "refuses #{key.inspect} by name" do
      expect_raises(PlantUML::Render::Refused, name) { ArrowTagSpec.page("#{key}\nu -> s <<a>> : hi") }
    end
  end

  {
    "u ->o s <<a>> : hi"   => "a message tag on an arrow with a circle end",
    "u -\\ s <<a>> : hi"   => "a message tag on a half arrowhead",
    "u -\\\\ s <<a>> : hi" => "a message tag on a half arrowhead",
    "u -/ s <<a>> : hi"    => "a message tag on a half arrowhead",
    "u ->x s <<b>> : hi"   => "a message tag's line.bold on an arrow with a cross end",
  }.each do |message, name|
    it "refuses #{message.inspect} under a tag, by name" do
      keys = "skinparam arrow<<a>>Color #f00\nskinparam arrow<<b>>Color #f00;line.bold"
      expect_raises(PlantUML::Render::Refused, name) { ArrowTagSpec.page("#{keys}\n#{message}") }
    end
  end

  # The same arrows with no key for their tag draw: the refusal is the
  # tag's, not the stereotype's.
  it "draws those arrows when no key names their tag" do
    ["u ->o s <<a>> : hi", "u -\\ s <<a>> : hi", "u -\\\\ s <<a>> : hi", "u ->x s <<b>> : hi"].each { |m| ArrowTagSpec.page(m) }
  end
end

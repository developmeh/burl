require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# Formal spec 11 S26-S29, plan 318's SEQCREOLE unit: creole in four more
# places of a sequence diagram, each family with its own fixtures and its
# own refusals, so each one's proof reads alone. Every fixture is a
# source (`oracle/seqcreole-<row>-<name>.puml`, a probe or a corpus
# source) and the picture oracle's own SVG of it, recorded 2026-12-06
# from 1.2026.10 (a00edda, `picture-oracle.pin`) with the oracle's
# fonts.conf.
module SeqCreoleSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names(row : String) : Array(String)
    Dir.glob((DIR / "seqcreole-#{row}-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each text's size, weight, decoration and text, in order.
  def self.texts(svg : String) : Array(String)
    SvgGeometry.elements(svg).compact_map do |n|
      next unless n.name == "text"
      "#{n["font-size"]? || "-"}/#{n["font-weight"]? || "-"}/#{n["text-decoration"]? || "-"}/#{n.text}"
    end
  end

  def self.refusal(source : String) : String?
    PlantUML::Render::Layout.compute(PlantUML.parse(source))
    nil
  rescue ex : PlantUML::Render::Refused
    ex.message
  end

  def self.check(name : String, frames : Bool = false) : Nil
    o = File.read(DIR / "#{name}.svg")
    s = svg(File.read(DIR / "#{name}.puml"))
    SvgGeometry.difference(o, s, drop_body_frames: frames).should be_nil
    SvgGeometry.size_difference(o, s, drop_body_frames: frames).should be_nil
    texts(s).should eq(texts(o))
    titles(s).should eq(titles(o))
  end

  # Every <title> written, in order: the lifelines' (11 S30).
  def self.titles(svg : String) : Array(String)
    svg.scan(/<title\/>|<title>([^<]*)<\/title>/).map { |m| m[1]? || "" }
  end

  def self.refuses(body : String, name : String) : Nil
    refusal("@startuml\n#{body}\n@enduml\n").to_s.should start_with("not laid out yet: #{name} (line ")
  end
end

describe "S26: a ---- or ==== line in a participant's name" do
  it "has the fixtures it was measured on" do
    SeqCreoleSpec.names("s26").size.should eq(7)
  end

  SeqCreoleSpec.names("s26").each do |name|
    it "draws #{name} as the oracle does" do
      SeqCreoleSpec.check(name)
    end
  end

  it "draws a separator row 10 tall with its line at the middle, across the whole box" do
    svg = SeqCreoleSpec.svg("@startuml\nparticipant Foo [\n  a\n  ----\n  b\n]\nFoo -> X\n@enduml\n")
    lines = SvgGeometry.elements(svg).select { |n| n.name == "line" && n["y1"]? == n["y2"]? && n["x1"]? == "10" }
    rule = lines.first
    {rule["y1"].to_f.round(3), rule["x2"].to_f}.should eq({41.068, 34.0})
    rule["style"].should contain("stroke:#181818;stroke-width:1")
  end

  {
    {"participant Foo [\n  a\n  --s--\n]\nFoo -> X", "a titled rule"},
    {"participant Foo [\n  a\n  ------\n  b\n]\nFoo -> X", "six dashes"},
    {"participant Foo [\n  a\n  ....\n  b\n]\nFoo -> X", "a dotted rule"},
    {"database \"a\\n----\\nb\" as Foo\nFoo -> X", "the line in a database's name"},
    {"participant \"----\" as Foo\nFoo -> X", "a name of that line alone"},
  }.each do |(body, what)|
    it "still refuses #{what}" do
      SeqCreoleSpec.refuses(body, "creole strike-through, a heading or a separator in a participant name")
    end
  end
end

describe "S27: a divider whose label is a creole heading" do
  it "has the fixtures it was measured on" do
    SeqCreoleSpec.names("s27").size.should eq(9)
  end

  SeqCreoleSpec.names("s27").each do |name|
    it "draws #{name} as the oracle does" do
      SeqCreoleSpec.check(name)
    end
  end

  it "draws ===x=== as x= at 17, bold" do
    SeqCreoleSpec.texts(SeqCreoleSpec.svg("@startuml\nA -> B : m1\n===x===\n@enduml\n")).last.should eq("17/700/-/x=")
  end

  it "still refuses a strike-through" do
    SeqCreoleSpec.refuses("A -> B : m\n== --x-- ==", "creole strike-through in a divider")
  end

  it "still refuses a lone = before a blank, which the jar reads as an empty heading" do
    SeqCreoleSpec.refuses("A -> B : m\n== = ==", "a lone = before a blank in a divider")
  end

  it "still refuses a level-4 heading, bold italic" do
    SeqCreoleSpec.refuses("A -> B : m\n== ====h ==", "creole bold italic in a divider")
  end

  it "still refuses creole inside a heading" do
    SeqCreoleSpec.refuses("A -> B : m\n== =h **b** ==", "creole or an escape in a divider")
  end
end

describe "S28: a \\\\ in a message's label" do
  it "has the fixtures it was measured on" do
    SeqCreoleSpec.names("s28").size.should eq(15)
  end

  SeqCreoleSpec.names("s28").each do |name|
    it "draws #{name} as the oracle does" do
      SeqCreoleSpec.check(name)
    end
  end

  it "draws a\\\\nb as a\\nb on one line" do
    SeqCreoleSpec.texts(SeqCreoleSpec.svg("@startuml\nA -> B : a\\\\nb\n@enduml\n")).last.should eq("13/-/-/a\\nb")
  end

  {
    {"A -> B : a\\\\tb", "a \\\\ before t, l or r in a label"},
    {"A -> B : a\\\\~b", "a \\\\ beside a ~, a monospace run or a <U+…> in a label"},
    {"A -> B : a\\\\\\b", "a \\ left unpaired beside a \\\\ in a label"},
    {"A -> B : a\\\\ \"\"m\"\"", "a \\\\ beside a ~, a monospace run or a <U+…> in a label"},
    {"skinparam maxMessageSize 40\nA -> B : a\\\\b", "a \\\\ in a wrapped label"},
  }.each do |(body, name)|
    it "still refuses #{body.split('\n').last}" do
      SeqCreoleSpec.refuses(body, name)
    end
  end
end

describe "S29: a [ or ] in a group's bracketed label" do
  it "has the fixtures it was measured on" do
    SeqCreoleSpec.names("s29").size.should eq(7)
  end

  # 1.2026.10 draws a group's border twice; a group page drops the copy,
  # as render_monospace_spec's do (plan 1354).
  SeqCreoleSpec.names("s29").each do |name|
    it "draws #{name} as the oracle does" do
      SeqCreoleSpec.check(name, frames: true)
    end
  end

  it "draws alt label [bracket] as [label [bracket]]" do
    SeqCreoleSpec.texts(SeqCreoleSpec.svg("@startuml\nalt label [bracket]\nA -> B : m\nend\n@enduml\n")).should contain("11/700/-/[label [bracket]]")
  end

  it "still refuses a label whose brackets make a link" do
    SeqCreoleSpec.refuses("alt [bracket]\nA -> B : m\nend", "a link made by a group label's brackets")
  end

  it "still refuses a bracket beside a monospace run" do
    SeqCreoleSpec.refuses("alt \"\"m\"\" [b]\nA -> B : m\nend", "creole or an escape in a group label")
  end

  it "leaves an else's label as it was" do
    SeqCreoleSpec.refuses("alt x\nA -> B : m\nelse a [b]\nA -> B : n\nend", "creole or an escape in an else label")
  end
end

describe "S30: a multi-line participant's lifeline title" do
  it "has the fixtures it was measured on" do
    SeqCreoleSpec.names("s30").size.should eq(8)
  end

  SeqCreoleSpec.names("s30").each do |name|
    it "titles #{name} as the oracle does" do
      SeqCreoleSpec.check(name)
    end
  end

  it "titles a\\nb by its first line, a" do
    d = PlantUML.parse("@startuml\nparticipant \"a\\nb\" as Foo\nparticipant \"\\nb\" as Bar\nFoo -> Bar\n@enduml\n")
    d.participants.map { |q| PlantUML::Render::Svg.title(PlantUML::Render::Page.title(q)) }.should eq(["a", ""])
  end
end

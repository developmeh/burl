require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# A lone `_`, a `#` inside a line, a lone `"` and a `>` are text, not
# creole (formal-spec 11 S25; PUML plan 1591, finding 1). Each fixture is a
# probe's source (`oracle/plain-<place>-<form>.puml`) and the picture
# oracle's own SVG of it (`.svg`), recorded 2026-11-20 from 1.2026.10
# (a00edda, `picture-oracle.pin`) with the oracle's fonts.conf; 1.2026.9
# writes the same text runs for every one. The four places are a message's
# label, a note, a participant's name and a divider. The design diagrams
# (`plain-design-*`) are copies of this repo's
# `docs/design/sequences/*.puml` at 1ef87e1c, none of which drew before.
# The probe set, with the forms the jar reads as markup, is
# `pumlplain-evidence-2026-11-20.tar.gz` on burl.burl note 1591.
module PlainCharsSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "plain-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("plain-") }.reject(&.starts_with?("design-")).sort
  end

  def self.designs : Array(String)
    Dir.glob((DIR / "plain-design-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("plain-design-") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each text's weight, style, decoration and text, in order.
  def self.styles(svg : String) : Array(String)
    SvgGeometry.elements(svg).compact_map do |n|
      next unless n.name == "text"
      "#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{n["text-decoration"]? || "-"}/#{n.text}"
    end
  end

  def self.refusal(source : String) : String?
    PlantUML::Render::Layout.compute(PlantUML.parse(source))
    nil
  rescue ex : PlantUML::Render::Refused
    ex.message
  end
end

describe "a lone _, a # inside a line, a lone \" and a > in a sequence text" do
  it "has the fixtures it was measured on" do
    PlainCharsSpec.names.size.should eq(48)
    PlainCharsSpec.designs.should eq(%w(announce-mcp-to-ui-proposed announce-ui-peers-proposed concurrent-line-writing-observed event-bus-in-process-proposed))
  end

  PlainCharsSpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      o = File.read(PlainCharsSpec::DIR / "plain-#{name}.svg")
      s = PlainCharsSpec.svg(File.read(PlainCharsSpec::DIR / "plain-#{name}.puml"))
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      PlainCharsSpec.styles(s).should eq(PlainCharsSpec.styles(o))
    end
  end

  PlainCharsSpec.designs.each do |name|
    it "draws docs/design/sequences/#{name} as the oracle does" do
      o = File.read(PlainCharsSpec::DIR / "plain-design-#{name}.svg")
      s = PlainCharsSpec.svg(File.read(PlainCharsSpec::DIR / "plain-design-#{name}.puml"))
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      PlainCharsSpec.styles(s).should eq(PlainCharsSpec.styles(o))
    end
  end

  # Still refused: what the jar reads as markup (an underline pair, a
  # numbered list at a line's start, an entity, guillemets), and what was
  # not measured (`____`, a `#` after blanks, a hex entity, a `""` left
  # over, a `_` inside a monospace run), in each place this lifts.
  {
    {"__u__", "underline pair"}, {"x __u__ y", "underline pair inside a line"},
    {"____", "four underscores"}, {"#lead", "a # at a line's start"},
    {" #lead", "a # after a blank at a line's start"}, {"&#65;", "a decimal entity"},
    {"&#x263A;", "a hex entity"}, {"<<g>>", "guillemets"},
    {"a\"\"b", "an unclosed monospace pair"}, {"\"\"a_b\"\"", "a _ inside a monospace run"},
  }.each do |(text, what)|
    {
      {"A -> B : #{text}", "label", 2},
      {"A -> B : m\nnote over A\n#{text}\nend note", "note", 3},
      {"A -> B : m\n== #{text} ==\nA -> B : n", "divider", 3},
    }.each do |(body, place, line)|
      it "still refuses #{what} in a #{place}" do
        PlainCharsSpec.refusal("@startuml\n#{body}\n@enduml\n").should eq("not laid out yet: creole or an escape in a #{place} (line #{line})")
      end
    end
    next if text.includes?('"')
    it "still refuses #{what} in a participant name" do
      PlainCharsSpec.refusal("@startuml\nparticipant \"#{text}\" as A\nA -> B : m\n@enduml\n").should eq("not laid out yet: creole or an escape in a participant name (line 2)")
    end
  end
end

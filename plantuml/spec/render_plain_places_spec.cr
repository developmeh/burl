require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# 11 S25 in the places render_plain_chars_spec.cr left out: a group's and
# an alt's label, an else label, a ref, a delay, a legend, and the title,
# header, footer and caption. Each fixture is a probe's source
# (`oracle/plain2-<place>-<form>.puml`) and the picture oracle's own SVG
# of it (`.svg`), recorded 2026-11-20 from 1.2026.10 (a00edda,
# `picture-oracle.pin`) with the oracle's fonts.conf; 1.2026.9 writes the
# same text runs for every one. A stereotype is not here: it has its own
# rule and drew these before. The probe set, with the forms the jar reads
# as markup, is `pumlplain2-evidence-2026-11-20.tar.gz` on burl.burl note
# 1591.
module PlainPlacesSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "plain2-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("plain2-") }.sort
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

  # Each place's source around a text, and the name its refusal gives.
  PLACES = {
    "group"   => {"group %s\nA -> B : m\nend", "a group label"},
    "alt"     => {"alt %s\nA -> B : m\nend", "a group label"},
    "else"    => {"alt x\nA -> B : m\nelse %s\nA -> B : n\nend", "an else label"},
    "ref"     => {"ref over A, B : %s", "a ref"},
    "delay"   => {"A -> B : m\n...%s...\nA -> B : n", "a delay"},
    "legend"  => {"A -> B : m\nlegend\n%s\nendlegend", "a legend"},
    "title"   => {"title %s\nA -> B : m", "a title"},
    "header"  => {"header %s\nA -> B : m", "a header"},
    "footer"  => {"footer %s\nA -> B : m", "a footer"},
    "caption" => {"caption %s\nA -> B : m", "a caption"},
  }
end

describe "a lone _, a # inside a line, a lone \" and a > in the other places" do
  it "has the fixtures it was measured on" do
    PlainPlacesSpec.names.size.should eq(110)
  end

  PlainPlacesSpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      o = File.read(PlainPlacesSpec::DIR / "plain2-#{name}.svg")
      s = PlainPlacesSpec.svg(File.read(PlainPlacesSpec::DIR / "plain2-#{name}.puml"))
      # 1.2026.10 draws a group's border twice; a group page drops the
      # copy, as render_monospace_spec's do (plan 1354).
      group = name.starts_with?("group-") || name.starts_with?("alt-") || name.starts_with?("else-")
      SvgGeometry.difference(o, s, drop_body_frames: group).should be_nil
      SvgGeometry.size_difference(o, s, drop_body_frames: group).should be_nil
      PlainPlacesSpec.styles(s).should eq(PlainPlacesSpec.styles(o))
    end
  end

  # Still refused: what the jar reads as markup (an underline pair, a
  # numbered list at a line's start, an entity), and what was not
  # measured (`____`, a `""` no run closes). A `#` opening a group, alt
  # or else label is that label's colour, a syntax error in 1.2026.10, so
  # it is not asked there.
  {
    {"__u__", "an underline pair"}, {"x __u__ y", "an underline pair inside a line"},
    {"____", "four underscores"}, {"#lead", "a # at a line's start"},
    {"&#65;", "a decimal entity"}, {"a\"\"b", "an unclosed monospace pair"},
  }.each do |(text, what)|
    PlainPlacesSpec::PLACES.each do |place, (template, construct)|
      next if text == "#lead" && {"group", "alt", "else"}.includes?(place)
      it "still refuses #{what} in #{construct} (#{place})" do
        source = "@startuml\n#{template % text}\n@enduml\n"
        PlainPlacesSpec.refusal(source).to_s.should start_with("not laid out yet: creole or an escape in #{construct}")
      end
    end
  end
end

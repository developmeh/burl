require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "../src/plantuml/cli"

# `<style>` in a sequence diagram (plan 1354 S12c): a participant's
# Padding, and an arrow's LineColor and MaximumWidth, the forms pop25013
# writes, read by the shared reader (`PlantUML::StyleSheet`, plan 1355
# S12a). Each fixture is the picture oracle's own SVG
# (`fixtures/render/oracle/style-*.svg` beside its `.puml`), recorded
# 2026-11-18 from PlantUML 1.2026.10 (a00eddaf); the first five are
# pop25013's own sources, one per selector form.
module SeqStyleSpec
  def self.dir : Path
    Path[__DIR__, "fixtures", "render", "oracle"]
  end

  def self.source(name : String) : String
    File.read(dir / "style-#{name}.puml")
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each drawn element's paint, sorted: `SvgGeometry.difference` reads no
  # colour, and a style's LineColor is the point of three fixtures.
  def self.paints(svg : String) : Array(String)
    hex = ->(v : String?) { v ? short(v.downcase.delete(' ')) : "-" }
    SvgGeometry.elements(svg).map do |n|
      style = n["style"]? || ""
      fill = style[/fill:([^;]+)/, 1]? || n["fill"]?
      stroke = style[/stroke:([^;]+)/, 1]? || n["stroke"]?
      width = style[/stroke-width:([^;]+)/, 1]?
      "#{n.name} f=#{hex.call(fill)} s=#{hex.call(stroke)} sw=#{width}"
    end.sort
  end

  def self.short(v : String) : String
    v.matches?(/\A#[0-9a-f]{3}\z/) ? "#" + v[1..].chars.map { |c| "#{c}#{c}" }.join : v
  end

  # The refusal the CLI prints for `src`, or nil when it draws.
  def self.refusal(src : String) : String?
    page, err = IO::Memory.new, IO::Memory.new
    return nil if PlantUML::CLI.pipe(src, "svg", page, err) == 0
    err.to_s.lines[2]?
  end

  # The source with its `<style>` blocks taken out, one-line ones too.
  def self.unstyled(source : String) : String
    out = [] of String
    inside = false
    source.each_line do |l|
      s = l.strip
      next if s.matches?(/\A<style>.*<\/style>\z/i)
      if s.matches?(/\A<\/?style>\z/i)
        inside = !inside && s.downcase == "<style>"
        next
      end
      out << l unless inside
    end
    out.join("\n") + "\n"
  end

  def self.txt(source : String) : String
    PlantUML::Txt.render(PlantUML.parse(source)).join("\f")
  end
end

describe "<style> in a sequence diagram, as 1.2026.10 draws it (plan 1354 S12c)" do
  {
    "seq-participant"          => "sequenceDiagram { participant { Padding 20 } } (07-…-1022)",
    "participant-closed"       => "participant { Padding 20 }, its block closed by a second <style> (07-…-1023)",
    "one-line"                 => "a one-line participant { Padding 20 } (07-…-1064)",
    "one-line-nospace"         => "a one-line participant{Padding 20}, no spaces (07 T86)",
    "seq-arrow-width"          => "sequenceDiagram { arrow { MaximumWidth 40 } } (07-…-1029)",
    "arrow-colour-inline"      => "arrow { LineColor green } beside an arrow's own #red (a133)",
    "padding-actor"            => "a participant's Padding beside an actor, which it does not reach",
    "seq-padding-actor"        => "the same, nested in sequenceDiagram",
    "arrow-colour"             => "arrow { LineColor green } on every arrow",
    "arrow-width"              => "arrow { MaximumWidth 40 } wrapping a long label",
    "padding-skinparam-before" => "a participant's Padding after skinparam ParticipantPadding, which only warns",
    "padding-skinparam-after"  => "a participant's Padding before skinparam ParticipantPadding",
  }.each do |name, what|
    it "draws #{what} as the oracle does (style-#{name})" do
      recorded = File.read(SeqStyleSpec.dir / "style-#{name}.svg")
      svg = SeqStyleSpec.svg(SeqStyleSpec.source(name))
      SvgGeometry.size_difference(recorded, svg).should be_nil
      SvgGeometry.difference(recorded, svg).should be_nil
      SeqStyleSpec.paints(svg).should eq(SeqStyleSpec.paints(recorded))
    end
  end
end

# Text art follows its own oracle, 1.2026.3 (decision K), which draws a
# multi-line `<style>` as if it were not there and rejects a one-line one
# (07 T85, T86). Measured 2026-11-18 on pop25013's own sources; ruled by
# burl-coordinator for plan 1354 S12c.
describe "<style> in a sequence diagram's text art (plan 1354 S12c)" do
  %w(seq-participant participant-closed seq-arrow-width arrow-colour arrow-width padding-actor).each do |name|
    it "draws style-#{name} as the same source without its <style> block" do
      src = SeqStyleSpec.source(name)
      SeqStyleSpec.unstyled(src).should_not eq(src)
      SeqStyleSpec.txt(src).should eq(SeqStyleSpec.txt(SeqStyleSpec.unstyled(src)))
    end
  end

  it "refuses a one-line <style> by a reason naming 1.2026.3's text art, and draws its picture" do
    src = SeqStyleSpec.source("one-line")
    expect_raises(PlantUML::Txt::NotDrawn, "a one-line <style>, which 1.2026.3's text art rejects") { SeqStyleSpec.txt(src) }
    SeqStyleSpec.svg(src).should contain("<svg")
  end
end

describe "what a sequence diagram's <style> is refused as (plan 1354 S12c)" do
  base = "participant Alice\nactor Bob\nAlice -> Bob : hi"
  {
    "#{base}\n<style>\narrow { LineColor green }\n</style>"                               => "a <style> written after the diagram's first element",
    "skinparam ArrowColor red\n<style>\narrow { LineColor green }\n</style>\n#{base}"     => "a <style> arrow LineColor beside skinparam ArrowColor",
    "<style>\narrow { MaximumWidth 40 }\n</style>\nskinparam maxMessageSize 100\n#{base}" => "a <style> arrow MaximumWidth beside skinparam maxMessageSize",
    "skinparam padding 4\n<style>\nparticipant { Padding 20 }\n</style>\n#{base}"         => "a <style> participant Padding beside skinparam padding",
    "<style>\nactor { Padding 20 }\n</style>\n#{base}"                                    => "a <style> Padding on an actor in a sequence diagram",
    "<style>\nelement { Padding 3 }\n</style>\nA -> B : hi"                               => "a <style> Padding on an arrow in a sequence diagram",
    "<style>\nparticipant { BackgroundColor red }\n</style>\n#{base}"                     => "a <style> BackGroundColor on a participant in a sequence diagram",
    "<style>\nsequenceDiagram { FontColor red }\n</style>\n#{base}"                       => "a <style> FontColor on the page in a sequence diagram",
    "<style>\nparticipant { Padding 5 10 }\n</style>\n#{base}"                            => "a <style> participant Padding 5 10",
    "<style>\n.x { participant { Padding 20 } }\n</style>\n#{base}"                       => "a stereotype selector .x in a <style> in a sequence diagram",
  }.each do |body, construct|
    it "refuses #{body.inspect} as #{construct}" do
      expect_raises(PlantUML::Render::Refused, construct) { SeqStyleSpec.svg("@startuml\n#{body}\n@enduml\n") }
    end
  end

  it "still refuses a <style> in a description diagram, whole" do
    src = "@startuml\n!include <C4/C4_Context>\n<style>\ncomponentDiagram { LineColor red }\n</style>\nPerson(u, \"U\")\n@enduml\n"
    SeqStyleSpec.refusal(src).should_not be_nil
    SeqStyleSpec.refusal(src).not_nil!.should contain("<style>")
  end
end

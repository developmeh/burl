require "./spec_helper"
require "../src/plantuml/render"

# Plan 318, slice Q21: an autonumber format with no creole draws its
# number in the label's regular weight, and a `<b>…</b>` one bold (08
# T180). The evidence is T180's transcripts, read out of 08 so that the
# spec stays the record: each lists every text 1.2026.8 draws, and the
# shard must draw the same, text for text.
module PlainNumSpec
  record Transcript, name : String, source : String, texts : Array(String)

  def self.transcripts : Array(Transcript)
    text = File.read(Path[__DIR__, "..", "formal-spec", "08-layout.md"])
    section = text[/^### T180\..*?(?=^### |^## )/m]? || raise "08-layout.md has no T180"
    section.scan(/^```\n\$ java .*? < (\w+)\.puml.*?\n(@startuml.*?@enduml)\n--- texts[^\n]*\n(.*?)^```/m).map do |m|
      Transcript.new(m[1], m[2] + "\n", m[3].lines.map(&.chomp).reject(&.empty?))
    end
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # T180's reducer: the SVG's size, then every text as its x, y, size,
  # weight and characters, `&#160;` and U+00A0 read as a space (the
  # shard writes the reference, 1.2026.8 the raw character).
  def self.texts(svg : String) : Array(String)
    size = svg.match(/<svg\b[^>]*? height="([\d.]+)px"[^>]*? width="([\d.]+)px"/) || raise "no SVG size"
    out = ["SVG #{size[2]} x #{size[1]}"]
    svg.scan(/<text\b([^>]*)>([^<]*)<\/text>/) do |m|
      a = {} of String => String
      m[1].scan(/([\w:-]+)="([^"]*)"/) { |q| a[q[1]] = q[2] }
      x, y = a["x"].to_f, a["y"].to_f
      out << %(text x=#{"%.3f" % x} y=#{"%.3f" % y} fs=#{a["font-size"]} w=#{a["font-weight"]? || "400"} "#{m[2].gsub("&#160;", " ").gsub(' ', ' ')}")
    end
    out
  end

  # Within 0.0015, number for number, and the characters exactly.
  def self.close?(a : String, b : String) : Bool
    return false unless a[/"(.*)"\z/, 1]? == b[/"(.*)"\z/, 1]?
    na, nb = a.sub(/"(.*)"\z/, "").scan(/-?\d+(?:\.\d+)?/).map(&.[0].to_f), b.sub(/"(.*)"\z/, "").scan(/-?\d+(?:\.\d+)?/).map(&.[0].to_f)
    na.size == nb.size && na.zip(nb).all? { |x, y| (x - y).abs <= 0.0015 }
  end
end

describe "a plain autonumber format (08 T180)" do
  transcripts = PlainNumSpec.transcripts

  it "reads every transcript T180 shows" do
    transcripts.size.should eq 21
    transcripts.map(&.texts.size).min.should be >= 7
  end

  transcripts.each do |t|
    it "draws #{t.name}'s texts as 1.2026.8 does" do
      got = PlainNumSpec.texts(PlainNumSpec.svg(t.source))
      bad = t.texts.zip?(got).reject { |want, have| have && PlainNumSpec.close?(want, have) }
      if !bad.empty? || got.size != t.texts.size
        fail "#{t.name}: want\n#{t.texts.join('\n')}\ngot\n#{got.join('\n')}"
      end
    end
  end

  it "draws a plain number regular and a <b> one bold, the label 4 past it" do
    plain = PlainNumSpec.texts(PlainNumSpec.svg("@startuml\nautonumber \"0\"\nA -> B : m\n@enduml\n"))
    bold = PlainNumSpec.texts(PlainNumSpec.svg("@startuml\nautonumber \"<b>0</b>\"\nA -> B : m\n@enduml\n"))
    plain.should contain %(text x=28.473 y=69.965 fs=13 w=400 "1")
    plain.should contain %(text x=39.909 y=69.965 fs=13 w=400 "m")
    bold.should contain %(text x=28.473 y=69.965 fs=13 w=700 "1")
    bold.should contain %(text x=40.315 y=69.965 fs=13 w=400 "m")
  end
end
